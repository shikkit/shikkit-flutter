import 'dart:convert';
import 'dart:io';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:shikkit_reference_backend/src/upstream/upstream_client.dart';
import 'package:shikkit_reference_backend/src/wire/errors.dart' as errors;
import 'package:http/http.dart' as http;
import 'package:shelf/shelf.dart' show Response;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/request_end.dart';
// The relay here uses the package's own `StaticTokenVerifier`, as
// `startServer` would build it, not the harness's probe of the same name.
import 'support/relay_session.dart' hide StaticTokenVerifier;

/// CR-0005 story 3, over a real relay with a concurrency limit of 1.
///
/// (a) A body that is not valid UTF-8 is a client error, `400
/// invalid_request`, decided before any slot is taken: no provider call, no
/// usage recorded, and the user's next request is admitted.
///
/// (b) An unexpected failure after admission (the provider client throws an
/// error that is not the relay's own `UpstreamUnavailable`) is answered `503
/// upstream_unavailable` with no error text, and the user's slot is released,
/// so the next request from the same user is not refused `429`.
void main() {
  group('(a) a body that is not valid UTF-8', () {
    test('is refused 400 invalid_request before any slot is taken', () async {
      final session = await RelaySession.start(maxConcurrent: 1);
      final client = http.Client();
      try {
        final response = await _postBytes(
          client,
          session.server.baseUrl,
          [0xC3, 0x28], // a lead byte followed by a non-continuation byte
        );

        expect(response.statusCode, 400, reason: response.body);
        expect(_errorCode(response.body), 'invalid_request');
        expect(
          session.outcomeFor(response),
          endedAs('refused', reason: 'invalid_request'),
        );
        expect(session.upstream.requests, isEmpty);
        expect(session.spy.admitCalls, 0);
        expect(session.spy.recordCalls, 0);
      } finally {
        client.close();
        await session.close();
      }
    });

    test('leaves the concurrency slot free', () async {
      final session = await RelaySession.start(
        maxConcurrent: 1,
        script: [_ok, _ok],
      );
      final client = http.Client();
      try {
        final refused = await _postBytes(client, session.server.baseUrl, [
          0xC3,
          0x28,
        ]);

        final second = await session.post(
          '/chat/completions',
          body: _chat,
          token: 'good',
        );

        expect(
          second.statusCode,
          200,
          reason:
              'first request ${refused.statusCode} ${refused.body}; '
              '${session.spy.admitCalls} admission(s), '
              '${session.spy.releaseCalls} release(s); second request '
              '${second.statusCode} ${second.body}',
        );
        expect(refused.statusCode, 400);
      } finally {
        client.close();
        await session.close();
      }
    });
  });

  group('(b) an unexpected failure after admission', () {
    test('is answered 503 upstream_unavailable with no error text', () async {
      final relay = await _FailingUpstreamRelay.start();
      final client = http.Client();
      try {
        final response = await _postBytes(
          client,
          relay.server.baseUrl,
          utf8.encode(_chat),
        );

        expect(response.statusCode, 503, reason: response.body);
        expect(_errorCode(response.body), 'upstream_unavailable');
        // The whole body is the fixed error object, so nothing from the
        // error or the stack can be in it.
        expect(response.body, await _bodyOf(errors.upstreamUnavailable()));
        expect(response.body, isNot(contains('secret-detail-xyz')));
        expect(relay.logs, hasLength(1));
        final outcome = jsonDecode(relay.logs.single) as Map<String, Object?>;
        expect(outcome['status'], 503);
        expect(outcome, endedAs('failed', reason: 'relay_error'));
        expect(relay.transport.sends, 1);
      } finally {
        client.close();
        await relay.close();
      }
    });

    test('releases the slot: the next request is 503, never 429', () async {
      final relay = await _FailingUpstreamRelay.start();
      final client = http.Client();
      try {
        final first = await _postBytes(
          client,
          relay.server.baseUrl,
          utf8.encode(_chat),
        );
        final second = await _postBytes(
          client,
          relay.server.baseUrl,
          utf8.encode(_chat),
        );

        expect(
          second.statusCode,
          503,
          reason:
              'first ${first.statusCode}, second ${second.statusCode} '
              '${second.body}; ${relay.spy.releaseCalls} release(s) for '
              '${relay.spy.admitted} admission(s)',
        );
        expect(_errorCode(second.body), 'upstream_unavailable');
        expect(relay.spy.releaseCalls, relay.spy.admitted);
        expect(relay.spy.recordCalls, 0);
        // Both requests reached the failing transport, so the second one
        // was admitted.
        expect(relay.transport.sends, 2);
      } finally {
        client.close();
        await relay.close();
      }
    });
  });
}

/// A small valid non-streaming chat body.
const _chat =
    '{"model":"client-model","stream":false,'
    '"messages":[{"role":"user","content":"hello"}]}';

/// One scripted successful upstream round trip.
UpstreamBehavior get _ok =>
    UpstreamBehavior.json(text: 'ok', promptTokens: 5, completionTokens: 3);

/// `RelaySession.post` takes a `String` body and its client is private, so
/// the bytes go through a client of this file's own.
Future<http.Response> _postBytes(
  http.Client client,
  Uri baseUrl,
  List<int> body,
) {
  return client
      .post(
        baseUrl.replace(path: '/chat/completions'),
        headers: const {
          'content-type': 'application/json',
          'authorization': 'Bearer good',
        },
        body: body,
      )
      .timeout(const Duration(seconds: 3));
}

/// `error.code` of a JSON error body.
String _errorCode(String body) {
  final decoded = jsonDecode(body) as Map<String, Object?>;
  return (decoded['error'] as Map<String, Object?>)['code']! as String;
}

Future<String> _bodyOf(Response response) async {
  final bytes = <int>[];
  await for (final chunk in response.read()) {
    bytes.addAll(chunk);
  }
  return utf8.decode(bytes);
}

/// A relay whose provider transport fails with an error that is not the
/// relay's own.
///
/// Wired like `RelaySession._open` (static auth, the valid token is `good`,
/// `MAX_CONCURRENT_PER_USER` 1), but started through `startServer` with an
/// injected [UpstreamClient]: `UpstreamClient` is `final`, so the failing
/// [http.Client] is injected under it (research D8).
final class _FailingUpstreamRelay {
  _FailingUpstreamRelay._(this.server, this.spy, this.transport, this.logs);

  /// The started relay.
  final BackendServer server;

  /// Spy usage store counting `admit`, `record` and `release`.
  final SpyUsageStore spy;

  /// The injected provider transport; [sends] counts the requests that
  /// reached it.
  final _ThrowingClient transport;

  /// Captured `logger` lines (one JSON object per request).
  final List<String> logs;

  static Future<_FailingUpstreamRelay> start() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final config = BackendConfig.fromEnvironment({
      'PROVIDER_API_KEY': 'sk-relay-session-test',
      // Never contacted: the injected transport throws first.
      'UPSTREAM_BASE_URL': 'http://127.0.0.1:9',
      'MODEL': 'server-model',
      'AUTH_MODE': 'static',
      'ENVIRONMENT': 'development',
      'LIMIT_TOKENS': '100000',
      'MAX_CONCURRENT_PER_USER': '1',
      'MAX_REQUEST_BYTES': '262144',
      'MAX_OUTPUT_TOKENS': '64',
      'UPSTREAM_TIMEOUT_SECONDS': '3',
      'STREAM_IDLE_TIMEOUT_SECONDS': '3',
      'PORT': '$port',
    });
    final transport = _ThrowingClient();
    final spy = SpyUsageStore(MemoryUsageStore());
    final logs = <String>[];
    final server = await startServer(
      config,
      verifier: StaticTokenVerifier(
        tokens: const {'good': 'user-a'},
        environment: 'development',
      ),
      store: spy,
      killSwitch: KillSwitchProbe(),
      logger: logs.add,
      upstream: UpstreamClient(
        apiKey: config.providerApiKey,
        baseUrl: config.upstreamBaseUrl,
        timeout: config.upstreamTimeout,
        idleTimeout: config.idleTimeout,
        httpClient: transport,
      ),
    );
    return _FailingUpstreamRelay._(server, spy, transport, logs);
  }

  /// Stops the relay.
  Future<void> close() => server.close();
}

/// `http.Client` whose every `send` fails like a broken dependency.
///
/// The error is neither `UpstreamUnavailable`, `TimeoutException` nor
/// `ClientException`, so `UpstreamClient.complete` rethrows it as is.
final class _ThrowingClient extends http.BaseClient {
  /// Requests that reached this transport.
  int sends = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    sends += 1;
    throw StateError('secret-detail-xyz');
  }
}
