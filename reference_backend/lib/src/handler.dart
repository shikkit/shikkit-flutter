import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:shelf/shelf.dart';

import 'auth/token_verifier.dart';
import 'config.dart';
import 'limits/allowlist.dart';
import 'limits/kill_switch.dart';
import 'limits/turn_grace.dart';
import 'limits/usage_store.dart';
import 'upstream/upstream_client.dart';
import 'wire/activity.dart';
import 'wire/capped_body.dart';
import 'wire/clamp.dart';
import 'wire/early_close.dart';
import 'wire/errors.dart';

/// Shelf handler for `POST /chat/completions`, `POST /events` and
/// `GET /healthz`.
///
/// Order for a chat request: declared size, kill switch, authenticate,
/// allowlist, capped body read, decode and parse, admit, clamp, forward,
/// relay, record. A report posted to `/events` follows the first steps
/// without the kill switch and stops at the parsed body: it is never
/// admitted, never forwarded and uses none of the user's allowance. A refusal
/// made before the body read answers, drops at most the size limit of the
/// rest of the body, then closes the connection. A malformed body is
/// answered before admission and takes no slot. A follow-up (last message
/// role `tool`) within the turn grace of an accepted user message skips
/// only the limit check. Every admission ends in one [UsageStore.record] or
/// [UsageStore.release].
///
/// [clock] supplies the time of admission, recording and turn grace. It
/// defaults to the system clock.
Handler createHandler({
  required BackendConfig config,
  required TokenVerifier verifier,
  required UsageStore store,
  required KillSwitch killSwitch,
  required UpstreamClient upstream,
  Allowlist allowlist = const AdmitAll(),
  void Function(String line)? logger,
  DateTime Function()? clock,
}) {
  final random = Random.secure();
  final grace = TurnGrace(
    calls: config.turnGraceCalls,
    window: config.turnGraceWindow,
  );
  final chatPath = '${config.basePath}/chat/completions';
  final eventsPath = '${config.basePath}/events';
  final allowancesPath = '${config.basePath}/allowances';
  final healthPath = '${config.basePath}/healthz';
  // A report is capped at the contract's size, and lower when the operator
  // set a smaller body cap.
  final eventsLimit = min(config.maxRequestBytes, maxActivityReportBytes);

  Future<Response> serve(
    Request request,
    _Outcome outcome,
    Stopwatch started,
  ) async {
    var deferred = false;

    // The user's concurrency slot. Kept outside the try below so the
    // catch-all can free a slot that an unexpected failure would otherwise
    // leave taken until the relay restarts.
    var admitted = false;
    // The turn-grace call this request holds until it is accepted. Cleared
    // once it is accepted, so the catch-all returns it only before that.
    GraceReservation? reservation;
    var settled = false;
    String? admittedUser;
    Future<void> release() async {
      if (settled) return;
      settled = true;
      try {
        await store.release(admittedUser!);
      } catch (_) {
        // The answer already decided must not change when the store fails
        // to write.
      }
    }

    try {
      final path = request.requestedUri.path;
      if (path == healthPath || path == '/healthz') {
        if (request.method == 'GET') {
          outcome
            ..status = 200
            ..kind = 'ok';
          return Response(200);
        }
        outcome
          ..status = 405
          ..kind = 'not_found';
        return Response(405);
      }
      final isChat = path == chatPath || path == '$chatPath/';
      final isEvents = path == eventsPath || path == '$eventsPath/';
      final isAllowances = path == allowancesPath || path == '$allowancesPath/';
      if (!isChat && !isEvents && !isAllowances) {
        outcome
          ..status = 404
          ..kind = 'not_found';
        return Response(404);
      }
      if (request.method == 'OPTIONS') {
        if (_originAllowed(request, config)) {
          outcome
            ..status = 204
            ..kind = 'ok';
          return Response(204);
        }
        outcome
          ..status = 405
          ..kind = 'not_found';
        return Response(405);
      }
      if (isAllowances) {
        if (request.method != 'GET') {
          outcome
            ..status = 405
            ..kind = 'not_found';
          return Response(405);
        }
        if (killSwitch.isActive()) {
          outcome
            ..status = 503
            ..kind = 'disabled';
          return assistantDisabled();
        }
        final token = _bearer(request);
        if (token == null) {
          outcome
            ..status = 401
            ..kind = 'unauthenticated';
          return unauthenticated();
        }
        final VerifiedUser? user;
        try {
          user = await verifier.verify(token);
        } catch (_) {
          outcome
            ..status = 503
            ..kind = 'auth_unavailable'
            ..userId = null;
          return authUnavailable();
        }
        if (user == null) {
          outcome
            ..status = 401
            ..kind = 'unauthenticated';
          return unauthenticated();
        }
        outcome.userId = user.id;
        if (!allowlist.admits(user.id)) {
          outcome
            ..status = 503
            ..kind = 'disabled';
          return assistantDisabled();
        }
        outcome
          ..status = 200
          ..kind = 'ok';
        return Response(
          200,
          body: jsonEncode({
            'actions_off': [...config.actionsOff],
          }),
          headers: const {
            'content-type': 'application/json',
            'cache-control': 'no-store',
          },
        );
      }
      if (request.method != 'POST') {
        outcome
          ..status = 405
          ..kind = 'not_found';
        return Response(405);
      }

      // From here on the request may carry a body the relay has not read.
      outcome.bodyUnread = true;

      final bodyLimit = isEvents ? eventsLimit : config.maxRequestBytes;
      final declaredSize = declaredBodySize(request.headers);
      if (declaredSize != null && declaredSize > bodyLimit) {
        outcome
          ..status = 413
          ..kind = 'too_large';
        return requestTooLarge();
      }

      if (isEvents) {
        // Awaited here, not returned: the `finally` below writes the request
        // line, and in an async function it runs as soon as a returned
        // future is made, before that future completes.
        return await _serveEvents(
          request,
          outcome,
          verifier: verifier,
          allowlist: allowlist,
          logger: logger,
          bodyLimit: bodyLimit,
        );
      }

      // The id is kept only when well formed, goes on the request line and
      // is forwarded nowhere: the upstream client builds its own headers.
      outcome.conversationId = checkedConversationId(
        request.headers['x-shikkit-conversation-id'],
      );

      if (killSwitch.isActive()) {
        outcome
          ..status = 503
          ..kind = 'disabled';
        return assistantDisabled();
      }

      final token = _bearer(request);
      if (token == null) {
        outcome
          ..status = 401
          ..kind = 'unauthenticated';
        return unauthenticated();
      }

      final VerifiedUser? user;
      try {
        user = await verifier.verify(token);
      } catch (_) {
        outcome
          ..status = 503
          ..kind = 'auth_unavailable'
          ..userId = null;
        return authUnavailable();
      }
      if (user == null) {
        outcome
          ..status = 401
          ..kind = 'unauthenticated';
        return unauthenticated();
      }
      outcome.userId = user.id;

      if (!allowlist.admits(user.id)) {
        outcome
          ..status = 503
          ..kind = 'disabled';
        return assistantDisabled();
      }

      final read = await readCapped(request.read(), config.maxRequestBytes);
      final List<int> bytes;
      switch (read) {
        case BodyTooLarge():
          // The source is left paused; the rest of the body stays unread, so
          // the answer closes the connection after a bounded drain.
          outcome
            ..status = 413
            ..kind = 'too_large';
          return requestTooLarge();
        case BodyRead():
          bytes = read.bytes;
      }
      outcome.bodyUnread = false;

      // Strict decoding, before admission: a body that is not valid UTF-8 is
      // a client error, and the user has no slot yet, so there is nothing to
      // release.
      final String raw;
      try {
        raw = const Utf8Decoder().convert(bytes);
      } on FormatException {
        outcome
          ..status = 400
          ..kind = 'invalid_request';
        return invalidRequest();
      }

      // The shape is checked before admission too: a body that is not a JSON
      // object with a message list is a client error that takes no slot and
      // no turn-grace call. Sizes and `max_tokens` are checked after.
      final parsed = parseChatRequest(raw);
      if (parsed == null) {
        outcome
          ..status = 400
          ..kind = 'invalid_request';
        return invalidRequest();
      }
      final isUserMessage = _lastRole(parsed) == 'user';
      final isFollowUp = _lastRole(parsed) == 'tool';

      final now = (clock ?? DateTime.now)().toUtc();

      // Turn grace: a follow-up takes one call of the user's allowance
      // before an admission that may wait, so two concurrent follow-ups
      // cannot both take the last call. The call goes back as long as the
      // request is not accepted.
      if (isFollowUp) reservation = grace.reserve(user.id, now);

      final Admission admission;
      try {
        admission = await store.admit(
          user.id,
          now,
          // On an allowance only the limit check is skipped.
          limitTokens: reservation == null ? config.limitTokens : _noLimit,
          window: config.window,
          maxConcurrent: config.maxConcurrentPerUser,
        );
      } catch (_) {
        reservation?.giveBack();
        rethrow;
      }
      switch (admission) {
        case RefusedLimit(:final resetAt):
          reservation?.giveBack();
          outcome
            ..status = 429
            ..kind = 'limit';
          return usageLimitReached(resetAt);
        case RefusedConcurrent():
          reservation?.giveBack();
          outcome
            ..status = 429
            ..kind = 'concurrent';
          return tooManyRequests();
        case Admitted():
          admitted = true;
          admittedUser = user.id;
      }

      Future<void> record(UpstreamUsage usage) async {
        if (settled) return;
        settled = true;
        outcome
          ..promptTokens = usage.promptTokens
          ..completionTokens = usage.completionTokens
          ..estimated = usage.estimated;
        try {
          await store.record(
            user!.id,
            usage.promptTokens + usage.completionTokens,
            now,
            window: config.window,
          );
        } catch (_) {
          // The answer already decided must not change when the store
          // fails to write.
        }
      }

      final clamped = clampParsedChatRequest(
        parsed,
        model: config.model,
        maxOutputTokens: config.maxOutputTokens,
        maxInputTokens: config.maxInputTokens,
      );
      switch (clamped) {
        case ClampRefusal(:final kind):
          // Never about to be forwarded: the call goes back and an
          // allowance starts nothing.
          reservation?.giveBack();
          await release();
          if (kind == ClampRefusalKind.tooLarge) {
            outcome
              ..status = 413
              ..kind = 'too_large';
            return requestTooLarge();
          }
          outcome
            ..status = 400
            ..kind = 'invalid_request';
          return invalidRequest();
        case ClampedRequest():
          break;
      }

      // Accepted. A user message that passed the limit starts a new
      // allowance, dated at its admission.
      if (isUserMessage) grace.start(user.id, now);
      if (reservation != null) outcome.grace = true;
      // From here the call stays spent, whatever the provider does.
      reservation = null;

      if (!clamped.isStream) {
        try {
          final completion = await upstream.complete(clamped.body);
          await record(completion.usage);
          outcome
            ..status = 200
            ..kind = 'ok';
          return Response.ok(
            completion.body,
            headers: const {'content-type': 'application/json'},
          );
        } on UpstreamUnavailable {
          await release();
          outcome
            ..status = 503
            ..kind = 'upstream_error';
          return upstreamUnavailable();
        }
      }

      final relay = upstream.relay(clamped.body);
      final accepted = await relay.established;
      if (!accepted) {
        await release();
        outcome
          ..status = 503
          ..kind = 'upstream_error';
        return upstreamUnavailable();
      }

      deferred = true;
      final controller = StreamController<List<int>>();
      late final StreamSubscription<String> subscription;
      var finishing = false;
      Future<void> finish() async {
        if (finishing) return;
        finishing = true;
        try {
          final usage = await relay.usage;
          if (usage.relayed) {
            await record(usage);
            outcome
              ..status = 200
              ..kind = usage.failed || usage.estimated
                  ? 'upstream_error'
                  : 'ok';
          } else {
            await release();
            outcome
              ..status = 200
              ..kind = 'upstream_error';
          }
        } catch (_) {
          await release();
          outcome
            ..status = 200
            ..kind = 'upstream_error';
        }
        _log(logger, outcome, started);
        if (!controller.isClosed) await controller.close();
      }

      subscription = relay.frames.listen(
        (frame) {
          if (!controller.isClosed) controller.add(utf8.encode(frame));
        },
        onError: (Object _, StackTrace _) {
          unawaited(finish());
        },
        onDone: () {
          unawaited(finish());
        },
        cancelOnError: true,
      );
      controller.onCancel = () async {
        await subscription.cancel();
        await finish();
      };

      outcome.status = 200;
      return Response.ok(
        controller.stream,
        headers: const {
          'content-type': 'text/event-stream',
          'cache-control': 'no-cache',
        },
        context: const {'shelf.io.buffer_output': false},
      );
    } catch (_) {
      // A failure before the request was accepted: the turn-grace call goes
      // back with the slot.
      reservation?.giveBack();
      if (admitted && !settled) {
        // An unexpected failure after admission: free the slot before the
        // answer, and never let a failing store change that answer.
        try {
          await release();
        } catch (_) {
          // The 503 below is the answer either way.
        }
      }
      outcome
        ..status = 503
        ..kind = 'upstream_error';
      return upstreamUnavailable();
    } finally {
      if (!deferred) _log(logger, outcome, started);
    }
  }

  Future<Response> handle(Request request) async {
    final started = Stopwatch()..start();
    final outcome = _Outcome(_newRequestId(random));
    Response response;
    try {
      response = await serve(request, outcome, started);
    } catch (_) {
      outcome
        ..status = 503
        ..kind = 'upstream_error';
      response = upstreamUnavailable();
      _log(logger, outcome, started);
    }
    final wired = _withWireHeaders(
      request,
      response,
      config,
      outcome.requestId,
    );
    if (outcome.bodyUnread && mayHaveBody(request) && request.canHijack) {
      // A refusal decided before the body was read: answer it, drop at most
      // the size limit of the rest of the body, close. hijackRefusal ends
      // with shelf's HijackException, which shelf_io handles; it must not
      // be caught here.
      await hijackRefusal(request, wired, drainLimit: config.maxRequestBytes);
    }
    return wired;
  }

  return handle;
}

/// Answers a report of activity events posted to `/events` (CR-0037).
///
/// Order: token (`401`), verifier (`503`), allow list (`503`), capped body
/// read (`413`), UTF-8 and shape (`400`), then `202` and one log line per
/// event taken. The kill switch, the usage store and the provider are never
/// asked: a report is the device's word, so it changes no limit and is
/// forwarded nowhere. The user is the one in the token; nothing in the body
/// names one.
///
/// Only the fields that passed their check reach [logger]. Content of a
/// report (`arguments`, `result`, `content_cut`) is dropped by the parser and
/// never logged.
///
/// A failure thrown here, for example by [logger], is answered by the
/// caller's catch-all.
Future<Response> _serveEvents(
  Request request,
  _Outcome outcome, {
  required TokenVerifier verifier,
  required Allowlist allowlist,
  required void Function(String line)? logger,
  required int bodyLimit,
}) async {
  final token = _bearer(request);
  if (token == null) {
    outcome
      ..status = 401
      ..kind = 'unauthenticated';
    return unauthenticated();
  }

  final VerifiedUser? user;
  try {
    user = await verifier.verify(token);
  } catch (_) {
    outcome
      ..status = 503
      ..kind = 'auth_unavailable'
      ..userId = null;
    return authUnavailable();
  }
  if (user == null) {
    outcome
      ..status = 401
      ..kind = 'unauthenticated';
    return unauthenticated();
  }
  outcome.userId = user.id;

  if (!allowlist.admits(user.id)) {
    outcome
      ..status = 503
      ..kind = 'disabled';
    return assistantDisabled();
  }

  final read = await readCapped(request.read(), bodyLimit);
  final List<int> bytes;
  switch (read) {
    case BodyTooLarge():
      // The source is left paused; the rest of the body stays unread, so
      // the answer closes the connection after a bounded drain.
      outcome
        ..status = 413
        ..kind = 'too_large';
      return requestTooLarge();
    case BodyRead():
      bytes = read.bytes;
  }
  outcome.bodyUnread = false;

  final String raw;
  try {
    raw = const Utf8Decoder().convert(bytes);
  } on FormatException {
    outcome
      ..status = 400
      ..kind = 'invalid_request';
    return invalidRequest();
  }

  final report = parseActivityReport(raw);
  if (report == null) {
    outcome
      ..status = 400
      ..kind = 'invalid_request';
    return invalidRequest();
  }

  for (final event in report.events) {
    logger?.call(
      jsonEncode({
        'record': 'activity',
        'userId': user.id,
        if (report.client.isNotEmpty) 'client': report.client,
        ...event,
      }),
    );
  }
  outcome
    ..status = 202
    ..kind = 'ok';
  return Response(202);
}

/// The limit passed to the store for a follow-up on a turn-grace
/// allowance. Larger than any recorded usage, and exact in 64-bit integers
/// and in doubles, so every store reads the same number.
const int _noLimit = 9007199254740991;

/// Role of the last entry of `messages`: `user` for a user message, `tool`
/// for a follow-up. Null when the list is empty or its last entry is not an
/// object; such a request neither starts nor uses an allowance.
String? _lastRole(Map<String, Object?> body) {
  final messages = body['messages'];
  if (messages is! List || messages.isEmpty) return null;
  final last = messages.last;
  if (last is! Map) return null;
  final role = last['role'];
  return role is String ? role : null;
}

/// 12 random bytes as 24 lower-case hex characters. Distinct across
/// requests and restarts; derived from nothing in the request.
String _newRequestId(Random random) {
  final bytes = List<int>.generate(12, (_) => random.nextInt(256));
  return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

/// Whether the request's `Origin` header equals an allowed entry exactly,
/// as received.
bool _originAllowed(Request request, BackendConfig config) {
  final origin = request.headers['origin'];
  return origin != null && config.corsAllowedOrigins.contains(origin);
}

/// Adds the per-request wire headers: the relay-made request id on every
/// response, and the browser permission headers for allowed origins. Never
/// a wildcard, never credentials, never an origin outside the configured
/// set. A preflight from an allowed origin allows the validated header
/// names the browser asked about, and says it varies on them. Streamed
/// bodies and the response context are untouched.
Response _withWireHeaders(
  Request request,
  Response response,
  BackendConfig config,
  String requestId,
) {
  final headers = <String, String>{
    'x-shikkit-request-id': requestId,
    if (config.corsAllowedOrigins.isNotEmpty) 'vary': 'Origin',
  };
  final origin = request.headers['origin'];
  final allowed = origin != null && config.corsAllowedOrigins.contains(origin);
  if (allowed) {
    headers['access-control-allow-origin'] = origin;
    headers['access-control-expose-headers'] =
        'X-ShikKit-Request-Id, Retry-After';
    if (request.method == 'OPTIONS' && response.statusCode == 204) {
      final path = request.requestedUri.path;
      final allowancesPath = '${config.basePath}/allowances';
      final isAllowances = path == allowancesPath || path == '$allowancesPath/';
      headers['access-control-allow-methods'] = isAllowances ? 'GET' : 'POST';
      headers['access-control-allow-headers'] = _allowedRequestHeaders(
        request.headers['access-control-request-headers'],
      );
      headers['access-control-max-age'] = '600';
      // The answer depends on both, so a shared cache must key on both.
      headers['vary'] = 'Origin, Access-Control-Request-Headers';
    }
  }
  return response.change(headers: headers);
}

/// Entries considered from `Access-Control-Request-Headers`, counted on the
/// list as sent.
const int _maxRequestedHeaders = 50;

/// Longest header name the relay allows back.
const int _maxHeaderNameLength = 100;

/// Allowed when the browser's list yields no header name.
const String _defaultAllowedHeaders = 'Authorization, Content-Type';

/// A header name: a non-empty run of token characters (RFC 9110).
final RegExp _headerNameToken = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

/// The `Access-Control-Allow-Headers` value for a preflight from an allowed
/// origin (CR-0006): the header names the browser asked about, validated.
///
/// [requested] is the raw `Access-Control-Request-Headers` value. Of its
/// comma-separated list, only the first [_maxRequestedHeaders] entries are
/// considered. An entry is kept when, trimmed, it is non-empty, at most
/// [_maxHeaderNameLength] characters long and a header-name token, so the
/// answer never carries a byte that is not a token character. Repeats are
/// dropped case-insensitively; the first spelling and the order sent are
/// kept. When nothing is kept the answer is [_defaultAllowedHeaders]. The
/// raw value is never logged.
String _allowedRequestHeaders(String? requested) {
  if (requested == null) return _defaultAllowedHeaders;
  final entries = requested.split(',');
  final considered = entries.length < _maxRequestedHeaders
      ? entries.length
      : _maxRequestedHeaders;
  final kept = <String>[];
  final seen = <String>{};
  for (var i = 0; i < considered; i++) {
    final entry = entries[i].trim();
    if (entry.isEmpty ||
        entry.length > _maxHeaderNameLength ||
        !_headerNameToken.hasMatch(entry)) {
      continue;
    }
    if (seen.add(entry.toLowerCase())) kept.add(entry);
  }
  return kept.isEmpty ? _defaultAllowedHeaders : kept.join(', ');
}

String? _bearer(Request request) {
  final header = request.headers['authorization'];
  if (header == null || header.isEmpty) return null;
  final separator = header.indexOf(' ');
  if (separator <= 0) return null;
  final scheme = header.substring(0, separator);
  if (scheme.toLowerCase() != 'bearer') return null;
  final token = header.substring(separator + 1).trim();
  if (token.isEmpty) return null;
  return token;
}

void _log(
  void Function(String line)? logger,
  _Outcome outcome,
  Stopwatch started,
) {
  if (outcome.logged) return;
  outcome.logged = true;
  logger?.call(
    jsonEncode({
      'requestId': outcome.requestId,
      'userId': outcome.userId,
      'status': outcome.status,
      'kind': outcome.kind,
      'promptTokens': outcome.promptTokens,
      'completionTokens': outcome.completionTokens,
      'estimated': outcome.estimated,
      if (outcome.grace) 'grace': true,
      'conversationId': ?outcome.conversationId,
      'latencyMs': started.elapsedMilliseconds,
    }),
  );
}

final class _Outcome {
  _Outcome(this.requestId);

  final String requestId;
  String? userId;
  int status = 500;
  String kind = 'upstream_error';
  int? promptTokens;
  int? completionTokens;
  bool estimated = false;
  bool logged = false;

  /// True when the request was accepted on a turn-grace allowance. The log
  /// record carries `grace: true` only then.
  bool grace = false;

  /// The conversation id of a chat request whose header is well formed. The
  /// log record carries `conversationId` only then.
  String? conversationId;

  /// Whether the request may still carry a body the relay has not read.
  ///
  /// True from the start of the POST path until the capped read finishes;
  /// a refusal answered while it is true closes the connection after a
  /// bounded drain instead of letting the server read the rest.
  bool bodyUnread = false;
}
