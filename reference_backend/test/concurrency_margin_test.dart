import 'dart:convert';
import 'dart:io';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';

void main() {
  const limit = 100;
  const maxConcurrent = 2;
  const maxInput = 100;
  const maxOutput = 50;
  const promptTokens = 20;
  const completionTokens = 10;

  test(
    'concurrent requests stay within the documented overshoot margin',
    () async {
      final upstream = await FakeUpstream.start(
        every: UpstreamBehavior.sse(
          frames: [
            UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'ok'},
                },
              ],
            }, delayBefore: const Duration(milliseconds: 800)),
          ],
          promptTokens: promptTokens,
          completionTokens: completionTokens,
        ),
      );
      final store = _CountingStore(MemoryUsageStore());
      final now = DateTime.now().toUtc();
      const window = Duration(hours: 24);
      await store.admit(
        'user-a',
        now,
        limitTokens: limit,
        window: window,
        maxConcurrent: maxConcurrent,
      );
      await store.record('user-a', limit - 1, now, window: window);

      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      final config = BackendConfig.fromEnvironment({
        'PROVIDER_API_KEY': 'sk-margin-test',
        'UPSTREAM_BASE_URL': upstream.baseUrl,
        'MODEL': 'server-model',
        'AUTH_MODE': 'static',
        'ENVIRONMENT': 'development',
        'LIMIT_TOKENS': '$limit',
        'LIMIT_WINDOW_HOURS': '24',
        'MAX_CONCURRENT_PER_USER': '$maxConcurrent',
        'MAX_INPUT_TOKENS': '$maxInput',
        'MAX_OUTPUT_TOKENS': '$maxOutput',
        'UPSTREAM_TIMEOUT_SECONDS': '5',
        'STREAM_IDLE_TIMEOUT_SECONDS': '5',
        'PORT': '$port',
      });
      final server = await startServer(
        config,
        verifier: _UserVerifier(),
        store: store,
        logger: (_) {},
      );
      final client = http.Client();
      try {
        final burst = await Future.wait([
          for (var i = 0; i < 20; i++)
            client
                .post(
                  server.baseUrl.replace(path: '/chat/completions'),
                  headers: const {
                    'content-type': 'application/json',
                    'authorization': 'Bearer token-a',
                  },
                  body: jsonEncode({
                    'model': 'client-model',
                    'messages': [
                      {'role': 'user', 'content': 'hello'},
                    ],
                    'stream': true,
                  }),
                )
                .timeout(const Duration(seconds: 5)),
        ]);

        final successes = burst.where((response) => response.statusCode == 200);
        final concurrent = burst.where((response) {
          return response.statusCode == 429 &&
              _code(response) == 'too_many_requests';
        });
        expect(successes, hasLength(2));
        expect(concurrent, hasLength(18));
        expect(upstream.requests, hasLength(2));
        expect(
          store.recorded,
          lessThanOrEqualTo(limit + maxConcurrent * (maxInput + maxOutput)),
        );
        expect(store.recorded, greaterThan(limit));

        final before = upstream.requests.length;
        final next = await client
            .post(
              server.baseUrl.replace(path: '/chat/completions'),
              headers: const {
                'content-type': 'application/json',
                'authorization': 'Bearer token-a',
              },
              body: jsonEncode({
                'model': 'client-model',
                'messages': [
                  {'role': 'user', 'content': 'again'},
                ],
              }),
            )
            .timeout(const Duration(seconds: 3));
        expect(next.statusCode, 429);
        expect(_code(next), 'usage_limit_reached');
        expect(upstream.requests, hasLength(before));
      } finally {
        client.close();
        await server.close();
        await upstream.close();
      }
    },
  );
}

String? _code(http.Response response) {
  final decoded = jsonDecode(response.body);
  if (decoded is! Map) return null;
  final error = decoded['error'];
  if (error is! Map) return null;
  final code = error['code'];
  if (code is! String) return null;
  return code;
}

final class _UserVerifier implements TokenVerifier {
  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    if (bearerToken == 'token-a') return const VerifiedUser('user-a');
    return null;
  }
}

final class _CountingStore implements UsageStore {
  _CountingStore(this._inner);

  final MemoryUsageStore _inner;
  int recorded = 0;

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
      now,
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
  }) async {
    recorded += tokens;
    await _inner.record(userId, tokens, now, window: window);
  }

  @override
  Future<void> release(String userId) => _inner.release(userId);
}
