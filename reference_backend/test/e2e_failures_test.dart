import 'dart:io';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/auth/jwt_verifier.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/jwt_fixtures.dart';

const _apiKey = 'sk-e2e-failures';

void main() {
  test(
    'limit refusals are per user and clear when the window rolls over',
    () async {
      final upstream = await FakeUpstream.start(
        every: UpstreamBehavior.json(
          text: 'ok',
          promptTokens: 8,
          completionTokens: 2,
        ),
      );
      final port = await _freePort();
      var now = DateTime.utc(2026, 10, 18, 12, 30);
      final window = const Duration(hours: 1);
      final store = _ClockedStore(MemoryUsageStore(), () => now);
      final server = await _start(
        port: port,
        upstream: upstream,
        store: store,
        limitTokens: 20,
        windowHours: 1,
        verifier: _users(),
      );
      final httpClient = http.Client();
      try {
        final userA = _conversation(
          baseUrl: server.baseUrl,
          client: httpClient,
          tokenProvider: () async => 'token-a',
        );
        expect((await userA.send('one')).stopReason, TurnStopReason.completed);
        expect((await userA.send('two')).stopReason, TurnStopReason.completed);
        expect(upstream.requests, hasLength(2));

        final limited = await userA.send('three');
        expect(limited.stopReason, TurnStopReason.limitReached);
        expect(limited.failure, isNotNull);
        expect(limited.failure!.kind, ProviderFailureKind.limitReached);
        expect(limited.failure!.resetAt, windowStart(now, window).add(window));
        expect(upstream.requests, hasLength(2));

        final secondClient = _conversation(
          baseUrl: server.baseUrl,
          client: httpClient,
          tokenProvider: () async => 'token-a',
        );
        final stillLimited = await secondClient.send('from another device');
        expect(stillLimited.stopReason, TurnStopReason.limitReached);
        expect(upstream.requests, hasLength(2));

        final userB = _conversation(
          baseUrl: server.baseUrl,
          client: httpClient,
          tokenProvider: () async => 'token-b',
        );
        final allowed = await userB.send('hello');
        expect(allowed.stopReason, TurnStopReason.completed);
        expect(allowed.finalText, 'ok');
        expect(upstream.requests, hasLength(3));

        now = DateTime.utc(2026, 10, 18, 13);
        final recovered = await userA.send('after the window');
        expect(recovered.stopReason, TurnStopReason.completed);
        expect(recovered.finalText, 'ok');
        expect(recovered.failure, isNull);
        expect(upstream.requests, hasLength(4));
      } finally {
        httpClient.close();
        await server.close();
        await upstream.close();
      }
    },
  );

  test(
    'missing and expired tokens retry once and never call upstream',
    () async {
      final upstream = await FakeUpstream.start();
      final port = await _freePort();
      final tokens = Hs256Tokens();
      var hits = 0;
      final server = await _start(
        port: port,
        upstream: upstream,
        verifier: JwtVerifier.hs256(
          tokens.secret,
          issuer: tokens.issuer,
          audience: tokens.audience,
        ),
        logger: (_) => hits++,
      );
      final httpClient = http.Client();
      try {
        Future<void> expectRejected(String token) async {
          final beforeHits = hits;
          final beforeUpstream = upstream.requests.length;
          final conversation = _conversation(
            baseUrl: server.baseUrl,
            client: httpClient,
            tokenProvider: () async => token,
            refreshToken: () async => token,
          );
          final result = await conversation.send('Hello');
          expect(result.stopReason, TurnStopReason.unauthenticated);
          expect(result.failure!.kind, ProviderFailureKind.unauthenticated);
          expect(hits - beforeHits, 2);
          expect(upstream.requests.length, beforeUpstream);
        }

        await expectRejected('not-a-jwt');
        await expectRejected(tokens.expired);
        expect(upstream.requests, isEmpty);
      } finally {
        httpClient.close();
        await server.close();
        await upstream.close();
      }
    },
  );

  test('a kill switch is unavailable until it is cleared', () async {
    final upstream = await FakeUpstream.start(
      every: UpstreamBehavior.json(
        text: 'back',
        promptTokens: 1,
        completionTokens: 1,
      ),
    );
    final port = await _freePort();
    final kill = _Switch(true);
    final server = await _start(
      port: port,
      upstream: upstream,
      verifier: _users(),
      killSwitch: kill,
    );
    final httpClient = http.Client();
    try {
      final conversation = _conversation(
        baseUrl: server.baseUrl,
        client: httpClient,
        tokenProvider: () async => 'token-a',
      );
      final blocked = await conversation.send('Hello');
      expect(blocked.stopReason, TurnStopReason.providerError);
      expect(blocked.failure!.kind, ProviderFailureKind.unavailable);
      expect(upstream.requests, isEmpty);

      kill.active = false;
      final recovered = await conversation.send('Hello again');
      expect(recovered.stopReason, TurnStopReason.completed);
      expect(recovered.finalText, 'back');
    } finally {
      httpClient.close();
      await server.close();
      await upstream.close();
    }
  });

  test('upstream 500 is providerError unavailable', () async {
    await _expectUpstreamFailure(UpstreamBehavior.error(500));
  });

  test('upstream 429 is providerError unavailable, not limitReached', () async {
    await _expectUpstreamFailure(UpstreamBehavior.error(429));
  });

  test(
    'a stalled upstream is providerError unavailable',
    () async {
      await _expectUpstreamFailure(
        UpstreamBehavior.stall(const Duration(seconds: 30)),
        upstreamTimeoutSeconds: 1,
      );
    },
    timeout: const Timeout(Duration(seconds: 15)),
  );

  test('a stopped backend is unavailable until it restarts', () async {
    final upstream = await FakeUpstream.start(
      every: UpstreamBehavior.json(
        text: 'back',
        promptTokens: 1,
        completionTokens: 1,
      ),
    );
    final port = await _freePort();
    var server = await _start(
      port: port,
      upstream: upstream,
      verifier: _users(),
    );
    final httpClient = http.Client();
    try {
      final conversation = _conversation(
        baseUrl: server.baseUrl,
        client: httpClient,
        tokenProvider: () async => 'token-a',
      );
      await server.close();
      final down = await conversation.send('Hello');
      expect(down.stopReason, TurnStopReason.providerError);
      expect(down.failure!.kind, ProviderFailureKind.unavailable);

      server = await _start(port: port, upstream: upstream, verifier: _users());
      final recovered = await conversation.send('Hello again');
      expect(recovered.stopReason, TurnStopReason.completed);
      expect(recovered.finalText, 'back');
    } finally {
      httpClient.close();
      await server.close();
      await upstream.close();
    }
  });
}

Future<void> _expectUpstreamFailure(
  UpstreamBehavior behavior, {
  int upstreamTimeoutSeconds = 5,
}) async {
  final upstream = await FakeUpstream.start(every: behavior);
  final port = await _freePort();
  final server = await _start(
    port: port,
    upstream: upstream,
    verifier: _users(),
    upstreamTimeoutSeconds: upstreamTimeoutSeconds,
  );
  final httpClient = http.Client();
  try {
    final conversation = _conversation(
      baseUrl: server.baseUrl,
      client: httpClient,
      tokenProvider: () async => 'token-a',
    );
    final result = await conversation.send('Hello');
    expect(result.stopReason, TurnStopReason.providerError);
    expect(result.failure!.kind, ProviderFailureKind.unavailable);
    expect(result.stopReason, isNot(TurnStopReason.limitReached));
  } finally {
    httpClient.close();
    await server.close();
    await upstream.close();
  }
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

TokenVerifier _users() {
  return _StaticUsers({'token-a': 'user-a', 'token-b': 'user-b'});
}

Future<BackendServer> _start({
  required int port,
  required FakeUpstream upstream,
  required TokenVerifier verifier,
  UsageStore? store,
  KillSwitch? killSwitch,
  void Function(String line)? logger,
  int limitTokens = 100000,
  int windowHours = 24,
  int upstreamTimeoutSeconds = 5,
}) {
  final config = BackendConfig.fromEnvironment({
    'PROVIDER_API_KEY': _apiKey,
    'UPSTREAM_BASE_URL': upstream.baseUrl,
    'MODEL': 'server-model',
    'AUTH_MODE': 'static',
    'ENVIRONMENT': 'development',
    'LIMIT_TOKENS': '$limitTokens',
    'LIMIT_WINDOW_HOURS': '$windowHours',
    'UPSTREAM_TIMEOUT_SECONDS': '$upstreamTimeoutSeconds',
    'STREAM_IDLE_TIMEOUT_SECONDS': '5',
    'PORT': '$port',
  });
  return startServer(
    config,
    verifier: verifier,
    store: store,
    killSwitch: killSwitch,
    logger: logger,
  );
}

AgentConversation _conversation({
  required Uri baseUrl,
  required http.Client client,
  required Future<String> Function() tokenProvider,
  Future<String> Function()? refreshToken,
}) {
  return AgentConversation(
    provider: OpenAiCompatibleProvider(
      ProviderConfig.proxy(
        baseUrl: baseUrl,
        model: 'client-model',
        tokenProvider: tokenProvider,
        refreshToken: refreshToken,
      ),
      client: client,
      warningSink: (_) {},
      timeout: const Duration(seconds: 8),
    ),
    tools: AgentToolRegistry(),
    isAuthenticated: () => true,
  );
}

final class _StaticUsers implements TokenVerifier {
  _StaticUsers(this._ids);

  final Map<String, String> _ids;

  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    final id = _ids[bearerToken];
    if (id == null) return null;
    return VerifiedUser(id);
  }
}

final class _Switch implements KillSwitch {
  _Switch(this.active);

  bool active;

  @override
  bool isActive() => active;
}

final class _ClockedStore implements UsageStore {
  _ClockedStore(this._inner, this.clock);

  final UsageStore _inner;
  final DateTime Function() clock;

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) {
    return _inner.admit(
      userId,
      clock(),
      limitTokens: limitTokens,
      window: window,
      maxConcurrent: maxConcurrent,
    );
  }

  @override
  Future<void> record(
    String userId,
    int tokens,
    DateTime now, {
    required Duration window,
  }) {
    return _inner.record(userId, tokens, clock(), window: window);
  }

  @override
  Future<void> release(String userId) => _inner.release(userId);
}
