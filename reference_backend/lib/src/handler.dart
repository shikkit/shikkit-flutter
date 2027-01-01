import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException;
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
import 'wire/content_record.dart';
import 'wire/early_close.dart';
import 'wire/errors.dart';
import 'wire/request_record.dart';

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
/// Every request leaves one line on the logger when it ends, saying among
/// other things what was asked for and how it ended ([RequestEnd]):
/// completed, stopped by the client, refused by a rule, or failed. What the
/// reply said about itself is collected in a [ReplyFacts].
///
/// [clock] supplies the time of admission, recording and turn grace, and
/// the arrival time on the request line. It defaults to the system clock.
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
      // Only the chat POST is a chat request. Every other path and method
      // is marked `other`, so it can never be taken for one.
      if (!_isChatPost(request, chatPath)) outcome.request = otherRequest;
      if (path == healthPath || path == '/healthz') {
        if (request.method == 'GET') {
          return outcome.answered(Response(200));
        }
        return outcome.answered(Response(405));
      }
      final isChat = path == chatPath || path == '$chatPath/';
      final isEvents = path == eventsPath || path == '$eventsPath/';
      final isAllowances = path == allowancesPath || path == '$allowancesPath/';
      if (!isChat && !isEvents && !isAllowances) {
        return outcome.answered(Response(404));
      }
      if (request.method == 'OPTIONS') {
        if (_originAllowed(request, config)) {
          return outcome.answered(Response(204));
        }
        return outcome.answered(Response(405));
      }
      if (isAllowances) {
        if (request.method != 'GET') {
          return outcome.answered(Response(405));
        }
        if (killSwitch.isActive()) {
          return outcome.answered(assistantDisabled());
        }
        final token = _bearer(request);
        if (token == null) {
          return outcome.answered(unauthenticated());
        }
        final VerifiedUser? user;
        try {
          user = await verifier.verify(token);
        } catch (_) {
          return outcome.answered(authUnavailable());
        }
        if (user == null) {
          return outcome.answered(unauthenticated());
        }
        outcome.userId = user.id;
        if (!allowlist.admits(user.id)) {
          return outcome.answered(assistantDisabled());
        }
        Map<String, Object?>? usage;
        if (store case final UsageReader reader) {
          final now = (clock ?? DateTime.now)().toUtc();
          try {
            final used = await reader.usedTokens(
              user.id,
              now,
              window: config.window,
            );
            usage = {
              'used_percent': min(100, used * 100 ~/ config.limitTokens),
              'resets_at': windowStart(
                now,
                config.window,
              ).add(config.window).toIso8601String(),
            };
          } catch (_) {
            // A store that cannot read its usage answers without the field.
          }
        }
        return outcome.answered(
          Response(
            200,
            body: jsonEncode({
              'actions_off': [...config.actionsOff],
              'usage': ?usage,
            }),
            headers: const {
              'content-type': 'application/json',
              'cache-control': 'no-store',
            },
          ),
        );
      }
      if (request.method != 'POST') {
        return outcome.answered(Response(405));
      }

      // From here on the request may carry a body the relay has not read.
      outcome.bodyUnread = true;

      final bodyLimit = isEvents ? eventsLimit : config.maxRequestBytes;
      // The id is kept only when well formed, goes on the request line and
      // is forwarded nowhere: the upstream client builds its own headers.
      if (!isEvents) {
        outcome.conversationId = checkedConversationId(
          request.headers['x-shikkit-conversation-id'],
        );
      }
      final declaredSize = declaredBodySize(request.headers);
      if (declaredSize != null && declaredSize > bodyLimit) {
        return outcome.answered(requestTooLarge());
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
          logActionContent: config.logActionContent,
        );
      }

      if (killSwitch.isActive()) {
        return outcome.answered(assistantDisabled());
      }

      final token = _bearer(request);
      if (token == null) {
        return outcome.answered(unauthenticated());
      }

      final VerifiedUser? user;
      try {
        user = await verifier.verify(token);
      } catch (_) {
        // Not a rule's refusal: the token could not be checked.
        outcome.end = const RequestEnd.failed(FailureReason.authUnavailable);
        outcome.status = 503;
        return authUnavailable();
      }
      if (user == null) {
        return outcome.answered(unauthenticated());
      }
      outcome.userId = user.id;

      if (!allowlist.admits(user.id)) {
        return outcome.answered(assistantDisabled());
      }

      // The client may close the connection while its body is still
      // arriving. That is a stop, not a failure of the relay: the answer
      // below goes to nobody.
      final CappedBody read;
      try {
        read = await readCapped(request.read(), config.maxRequestBytes);
      } on IOException {
        outcome
          ..status = 503
          ..end = const RequestEnd.stopped();
        return upstreamUnavailable();
      }
      final List<int> bytes;
      switch (read) {
        case BodyTooLarge():
          // The source is left paused; the rest of the body stays unread, so
          // the answer closes the connection after a bounded drain.
          return outcome.answered(requestTooLarge());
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
        return outcome.answered(invalidRequest());
      }

      // The shape is checked before admission too: a body that is not a JSON
      // object with a message list is a client error that takes no slot and
      // no turn-grace call. Sizes and `max_tokens` are checked after.
      final parsed = parseChatRequest(raw);
      if (parsed == null) {
        return outcome.answered(invalidRequest());
      }
      // What was asked for, from the last message. It changes no limit, no
      // turn grace and no count: those read the role as they always did.
      outcome.request = requestKindOf(parsed);
      // Message text is kept only when the relay allows it, the app asked
      // for it with the exact header, and this is not a summary request.
      final keepMessageText =
          config.logMessages &&
          request.headers['x-shikkit-record-messages'] == 'true' &&
          outcome.request != 'summary';
      if (keepMessageText) outcome.keptBody = parsed;
      // Collects what the reply says about itself, timed from the arrival.
      // Only names the request offered can reach the log as an action's
      // name.
      outcome.facts = ReplyFacts(
        offeredNames: offeredNamesOf(parsed),
        sinceArrival: started,
        keepText: keepMessageText,
      );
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
          return outcome.answered(usageLimitReached(resetAt));
        case RefusedConcurrent():
          reservation?.giveBack();
          return outcome.answered(tooManyRequests());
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
        reasoningEffort: config.reasoningEffort,
        outputLimitField: config.outputLimitField,
      );
      switch (clamped) {
        case ClampRefusal(:final kind):
          // Never about to be forwarded: the call goes back and an
          // allowance starts nothing.
          reservation?.giveBack();
          await release();
          if (kind == ClampRefusalKind.tooLarge) {
            return outcome.answered(requestTooLarge());
          }
          return outcome.answered(invalidRequest());
        case ClampedRequest():
          break;
      }

      // Accepted. A user message that passed the limit starts a new
      // allowance, dated at its admission.
      if (isUserMessage) grace.start(user.id, now);
      if (reservation != null) outcome.grace = true;
      // From here the call stays spent, whatever the provider does.
      reservation = null;

      // The model the relay forwards with, from here on: the provider is
      // about to be called, whatever it then answers.
      outcome.model = config.model;

      if (!clamped.isStream) {
        try {
          final completion = await upstream.complete(
            clamped.body,
            facts: outcome.facts,
          );
          await record(completion.usage);
          return outcome.answered(
            Response.ok(
              completion.body,
              headers: const {'content-type': 'application/json'},
            ),
          );
        } on UpstreamUnavailable catch (error) {
          await release();
          outcome
            ..status = 503
            ..end = RequestEnd.failed(error.reason);
          return upstreamUnavailable();
        }
      }

      final relay = upstream.relay(clamped.body, facts: outcome.facts);
      final accepted = await relay.established;
      if (!accepted) {
        await release();
        // The client stopped with the reason it fixed from the provider's
        // status; it is complete by now.
        final usage = await relay.usage;
        outcome
          ..status = 503
          ..end = RequestEnd.failed(usage.failure ?? FailureReason.relayError);
        return upstreamUnavailable();
      }

      deferred = true;
      final controller = StreamController<List<int>>();
      late final StreamSubscription<String> subscription;
      var finishing = false;
      var sawDone = false;
      var clientGone = false;
      Future<void> finish() async {
        if (finishing) return;
        finishing = true;
        try {
          final usage = await relay.usage;
          if (usage.relayed) {
            await record(usage);
          } else {
            await release();
          }
          // How the relay's own client saw the stream end. An estimate
          // alone is not a failure.
          outcome
            ..status = 200
            ..end = _streamEnd(usage);
        } catch (_) {
          await release();
          outcome
            ..status = 200
            ..end = const RequestEnd.failed(FailureReason.relayError);
        }
        if (sawDone && !clientGone && !controller.isClosed) {
          controller.add(utf8.encode(_doneFrame));
        }
        _log(logger, outcome, started);
        if (!controller.isClosed) await controller.close();
      }

      subscription = relay.frames.listen(
        (frame) {
          final held = _holdDoneMarker(frame);
          if (held.sawDone) sawDone = true;
          final remaining = held.remaining;
          if (remaining != null && !controller.isClosed) {
            controller.add(utf8.encode(remaining));
          }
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
        clientGone = true;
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
      // Off the chat path a failure is refused like any other answer of
      // the same status; only the chat POST names it.
      final answer = upstreamUnavailable();
      if (_isChatPost(request, chatPath)) {
        outcome
          ..status = 503
          ..end = const RequestEnd.failed(FailureReason.relayError);
      } else {
        outcome.answered(answer);
      }
      return answer;
    } finally {
      if (!deferred) _log(logger, outcome, started);
    }
  }

  Future<Response> handle(Request request) async {
    final started = Stopwatch()..start();
    // The arrival time of the request. Admission keeps its own reading of
    // the clock, so limits and turn grace are unchanged.
    final arrivedAt = (clock ?? DateTime.now)().toUtc();
    final outcome = _Outcome(_newRequestId(random), arrivedAt);
    Response response;
    try {
      response = await serve(request, outcome, started);
    } catch (_) {
      // Off the chat path a failure is refused like any other answer of
      // the same status; only the chat POST names it.
      response = outcome.answered(upstreamUnavailable());
      if (_isChatPost(request, chatPath)) {
        outcome
          ..status = 503
          ..end = const RequestEnd.failed(FailureReason.relayError);
      }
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
/// Only the fields that passed their check reach [logger]. When
/// [logActionContent] is true, the content of an action (`arguments`,
/// `result`, `content_cut`) is kept and written on a content-safe line; a
/// line that [logger] fails to write is written once more without that
/// content. Otherwise the parser drops the content and it is never logged.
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
  required bool logActionContent,
}) async {
  final token = _bearer(request);
  if (token == null) {
    return outcome.answered(unauthenticated());
  }

  final VerifiedUser? user;
  try {
    user = await verifier.verify(token);
  } catch (_) {
    // Off the chat path a token that could not be checked is refused, like
    // the 503 it answers says.
    return outcome.answered(authUnavailable());
  }
  if (user == null) {
    return outcome.answered(unauthenticated());
  }
  outcome.userId = user.id;

  if (!allowlist.admits(user.id)) {
    return outcome.answered(assistantDisabled());
  }

  final read = await readCapped(request.read(), bodyLimit);
  final List<int> bytes;
  switch (read) {
    case BodyTooLarge():
      // The source is left paused; the rest of the body stays unread, so
      // the answer closes the connection after a bounded drain.
      return outcome.answered(requestTooLarge());
    case BodyRead():
      bytes = read.bytes;
  }
  outcome.bodyUnread = false;

  final String raw;
  try {
    raw = const Utf8Decoder().convert(bytes);
  } on FormatException {
    return outcome.answered(invalidRequest());
  }

  final report = parseActivityReport(raw, keepContent: logActionContent);
  if (report == null) {
    return outcome.answered(invalidRequest());
  }

  for (final event in report.events) {
    final line = <String, Object?>{
      'record': 'activity',
      'userId': user.id,
      if (report.client.isNotEmpty) 'client': report.client,
      ...event,
    };
    final hasContent =
        event.containsKey('arguments') ||
        event.containsKey('result') ||
        event.containsKey('content_cut');
    if (!hasContent) {
      logger?.call(jsonEncode(line));
      continue;
    }
    if (logger == null) continue;
    try {
      logger(encodeContentLine(line));
    } catch (_) {
      final withoutContent = Map<String, Object?>.of(line)
        ..remove('arguments')
        ..remove('result')
        ..remove('content_cut');
      logger(jsonEncode(withoutContent));
    }
  }
  return outcome.answered(Response(202));
}

/// The limit passed to the store for a follow-up on a turn-grace
/// allowance. Larger than any recorded usage, and exact in 64-bit integers
/// and in doubles, so every store reads the same number.
const int _noLimit = 9007199254740991;

/// `request` on the log line of anything that is not the chat POST.
const otherRequest = 'other';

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
  if (logger == null) return;
  // Built and written in one guard: a logger that fails must not change
  // the answer, whatever path is logging.
  try {
    logger(
      jsonEncode({
        'requestId': outcome.requestId,
        'time': outcome.time.toIso8601String(),
        'userId': outcome.userId,
        // Absent until the body was parsed; `other` off the chat POST.
        'request': ?outcome.request,
        // The model the relay forwards with, only once the provider is
        // called.
        'model': ?outcome.model,
        'status': outcome.status,
        'outcome': outcome.end.outcome,
        // Absent for a completed or stopped request, and for a refusal
        // whose answer carries no code.
        'reason': ?outcome.end.reason,
        'promptTokens': outcome.promptTokens,
        // Only beside counts the provider reported. A cache count next to
        // an estimate would say more than the relay knows.
        'cachedTokens': ?outcome.cachedTokens,
        'completionTokens': outcome.completionTokens,
        'estimated': outcome.estimated,
        // Absent when the provider gave no known finish reason: never
        // guessed from what the reply contains.
        'ending': ?outcome.facts?.ending,
        // Absent when the reply asked for no action that has a usable id.
        'actions': ?outcome.actions,
        // Absent when no text and no call arrived.
        'firstMs': ?outcome.facts?.firstMs,
        if (outcome.grace) 'grace': true,
        'conversationId': ?outcome.conversationId,
        'latencyMs': started.elapsedMilliseconds,
      }),
    );
  } catch (_) {
    // The line is lost; the answer is not.
  }
  // The record of the message text, when the body was kept and the provider
  // was about to be called. Never for a refused request. Its own guard, so
  // a failure here changes neither the answer nor the request line.
  final keptBody = outcome.keptBody;
  if (keptBody != null && outcome.model != null) {
    try {
      final user = userTextOf(keptBody);
      final reply = outcome.facts?.replyText;
      final cut = user.cut || (outcome.facts?.replyCut ?? false);
      if (user.text != null || reply != null) {
        logger(
          encodeContentLine({
            'record': 'messages',
            'requestId': outcome.requestId,
            'time': outcome.time.toIso8601String(),
            'userId': outcome.userId,
            'conversationId': ?outcome.conversationId,
            'userText': ?user.text,
            'replyText': ?reply,
            if (cut) 'textCut': true,
          }),
        );
      }
    } catch (_) {
      // The line is lost; the answer and the request line are not.
    }
  }
}

/// The end marker of a stream, as a frame.
const String _doneFrame = 'data: [DONE]\n\n';

/// Removes the `data: [DONE]` line from [frame], keeping any other lines of
/// the same frame.
({String? remaining, bool sawDone}) _holdDoneMarker(String frame) {
  var sawDone = false;
  final buffer = StringBuffer();
  var start = 0;
  while (start < frame.length) {
    var end = start;
    while (end < frame.length && frame[end] != '\n' && frame[end] != '\r') {
      end++;
    }
    final line = frame.substring(start, end);
    var next = end;
    if (next < frame.length) {
      if (frame[next] == '\r' &&
          next + 1 < frame.length &&
          frame[next + 1] == '\n') {
        next += 2;
      } else {
        next += 1;
      }
    }
    final terminator = frame.substring(end, next);
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    final isDone =
        !line.startsWith(':') && field == 'data' && value == '[DONE]';
    if (isDone) {
      sawDone = true;
    } else {
      buffer
        ..write(line)
        ..write(terminator);
    }
    start = next;
  }
  if (!sawDone) return (remaining: frame, sawDone: false);
  final remaining = buffer.toString();
  if (remaining.trim().isEmpty) return (remaining: null, sawDone: true);
  return (remaining: remaining, sawDone: true);
}

/// How a stream ended for the client, from what the relay's client stopped
/// with. The provider's failure comes first, so it survives a client that
/// closes after it; then a client that closed before the end; then a reply
/// that reached its end, estimated or not. A stream that carried nothing
/// of the provider and is neither is a failure of the relay itself.
RequestEnd _streamEnd(UpstreamUsage usage) => switch (usage.failure) {
  final failure? => RequestEnd.failed(failure),
  _ when usage.stopped => const RequestEnd.stopped(),
  _ when usage.relayed => const RequestEnd.completed(),
  _ => const RequestEnd.failed(FailureReason.relayError),
};

/// Whether [request] is the chat POST. Only it is a chat request: every
/// other path and method leaves `request: other`, and a failure there is
/// refused like the 503 it answers.
bool _isChatPost(Request request, String chatPath) {
  if (request.method != 'POST') return false;
  final path = request.requestedUri.path;
  return path == chatPath || path == '$chatPath/';
}

/// What one request puts on its log line, filled in as the request goes.
final class _Outcome {
  _Outcome(this.requestId, this.time);

  final String requestId;

  /// When the request arrived: the handler's clock, in UTC.
  final DateTime time;
  String? userId;
  int status = 500;

  /// How the request ended. Until a path decides, a failure of the relay
  /// itself: that is what an unexpected throw is.
  RequestEnd end = const RequestEnd.failed(FailureReason.relayError);
  int? promptTokens;
  int? completionTokens;
  bool estimated = false;
  bool logged = false;

  /// [response] is the answer the client gets: keeps its status and how the
  /// request ended from the response alone. Below 400 the relay finished
  /// its work; otherwise a rule refused the request, with the answer's
  /// error code when it has one.
  Response answered(Response response) {
    status = response.statusCode;
    end = response.statusCode < 400
        ? const RequestEnd.completed()
        : RequestEnd.refused(errorCodeOf(response));
    return response;
  }

  /// True when the request was accepted on a turn-grace allowance. The log
  /// record carries `grace: true` only then.
  bool grace = false;

  /// The conversation id of a chat request whose header is well formed. The
  /// log record carries `conversationId` only then.
  String? conversationId;

  /// `message`, `continuation` or `summary` once the chat body was parsed,
  /// [otherRequest] off the chat POST, and null before that or for a body
  /// that says none of them.
  String? request;

  /// The model the relay forwards with. Set right before the provider is
  /// called, so the log record carries `model` only then.
  String? model;

  /// The parsed chat body, kept only when message text may be logged for
  /// this request. Null otherwise, and until the body is parsed.
  Map<String, Object?>? keptBody;

  /// What the reply said about itself, from the objects the upstream client
  /// decoded. Null until the chat body was parsed.
  ReplyFacts? facts;

  /// The actions the reply asked for, for the log record. Null when there
  /// are none: the key is left out, never written as an empty list.
  List<Map<String, Object?>>? get actions {
    final listed = facts?.actions;
    return listed == null || listed.isEmpty ? null : listed;
  }

  /// The cached part of the prompt tokens for the log record: only beside
  /// counts the provider reported, never beside an estimate.
  int? get cachedTokens =>
      estimated || promptTokens == null ? null : facts?.cachedTokens;

  /// Whether the request may still carry a body the relay has not read.
  ///
  /// True from the start of the POST path until the capped read finishes;
  /// a refusal answered while it is true closes the connection after a
  /// bounded drain instead of letting the server read the rest.
  bool bodyUnread = false;
}
