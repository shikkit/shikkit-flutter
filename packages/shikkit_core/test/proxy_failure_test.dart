import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
// The fallback helper is intentionally unexported; the test imports the
// library's src file directly to pin its contract.
import 'package:shikkit_core/src/provider/provider_failure.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/proxy_fixtures.dart';

const _proxyBase = 'https://proxy.example.test/v1';
const _model = 'demo-model';
const _requestMarker = 'prompt-secret-do-not-log';
const _token = 'super-secret-token-xyz';

void main() {
  group('classifyHttpFailure', () {
    test('401 in proxy mode is unauthenticated', () {
      final failure = classifyHttpFailure(
        statusCode: 401,
        body: '{"error":{"code":"unauthenticated","message":"no"}}',
        headers: const {},
        mode: ProviderMode.proxy,
      );

      expect(failure.kind, ProviderFailureKind.unauthenticated);
      expect(failure.statusCode, 401);
    });

    test(
      '429 usage_limit_reached reads reset_at, then Retry-After, else null',
      () {
        final fromBody = classifyHttpFailure(
          statusCode: 429,
          body:
              '{"error":{"code":"usage_limit_reached","message":"Daily limit reached.","reset_at":"2026-10-19T00:00:00Z"}}',
          headers: const {'retry-after': '30'},
          mode: ProviderMode.proxy,
          now: () => DateTime.utc(2026, 10, 18),
        );
        expect(fromBody.kind, ProviderFailureKind.limitReached);
        expect(fromBody.resetAt, DateTime.utc(2026, 10, 19));
        expect(fromBody.resetAt!.isUtc, isTrue);
        expect(fromBody.statusCode, 429);

        final clock = DateTime.utc(2026, 10, 18, 3, 4, 5);
        final fromHeader = classifyHttpFailure(
          statusCode: 429,
          body: '{"error":{"code":"usage_limit_reached","message":"limit"}}',
          headers: const {'Retry-After': '90'},
          mode: ProviderMode.proxy,
          now: () => clock,
        );
        expect(fromHeader.kind, ProviderFailureKind.limitReached);
        expect(fromHeader.resetAt, clock.add(const Duration(seconds: 90)));

        final missing = classifyHttpFailure(
          statusCode: 429,
          body: '{"error":{"code":"usage_limit_reached","message":"limit"}}',
          headers: const {},
          mode: ProviderMode.proxy,
          now: () => clock,
        );
        expect(missing.kind, ProviderFailureKind.limitReached);
        expect(missing.resetAt, isNull);
      },
    );

    test(
      '429 without the limit code, other statuses, and non-JSON are unavailable',
      () {
        final cases = <({int status, String body})>[
          (
            status: 429,
            body: '{"error":{"code":"too_many_requests","message":"busy"}}',
          ),
          (status: 429, body: 'not json'),
          (status: 500, body: '{"error":{"code":"upstream_unavailable"}}'),
          (status: 503, body: '{"error":{"code":"assistant_disabled"}}'),
          (status: 400, body: '{"error":{"code":"invalid_request"}}'),
          (status: 413, body: '{"error":{"code":"request_too_large"}}'),
          (status: 404, body: 'missing'),
          (status: 403, body: 'forbidden'),
        ];

        for (final item in cases) {
          final failure = classifyHttpFailure(
            statusCode: item.status,
            body: item.body,
            headers: const {},
            mode: ProviderMode.proxy,
          );
          expect(
            failure.kind,
            ProviderFailureKind.unavailable,
            reason: 'status ${item.status}',
          );
          expect(failure.statusCode, item.status);
        }
      },
    );

    test('direct mode 401 and 403 are unavailable', () {
      for (final status in [401, 403]) {
        final failure = classifyHttpFailure(
          statusCode: status,
          body:
              '{"error":{"code":"usage_limit_reached","reset_at":"2026-10-19T00:00:00Z"}}',
          headers: const {},
          mode: ProviderMode.direct,
        );
        expect(failure.kind, ProviderFailureKind.unavailable);
        expect(failure.resetAt, isNull);
      }
    });

    test('detail is a truncated excerpt of at most 200 characters', () {
      final body = 'E' * 250;
      final failure = classifyHttpFailure(
        statusCode: 500,
        body: body,
        headers: const {},
        mode: ProviderMode.proxy,
      );

      expect(failure.detail.length, 200);
      expect(failure.detail, body.substring(0, 200));

      final short = classifyHttpFailure(
        statusCode: 500,
        body: 'upstream failed',
        headers: const {},
        mode: ProviderMode.proxy,
      );
      expect(short.detail, 'upstream failed');
    });

    test('an unrecognized outcome is never limitReached', () {
      final cases = [
        classifyHttpFailure(
          statusCode: 429,
          body:
              '{"error":{"code":"usage_limit","message":"usage_limit_reached"}}',
          headers: const {},
          mode: ProviderMode.proxy,
        ),
        classifyHttpFailure(
          statusCode: 418,
          body: '{"error":{"code":"usage_limit_reached"}}',
          headers: const {},
          mode: ProviderMode.proxy,
        ),
        classifyHttpFailure(
          statusCode: 429,
          body: '{"code":"usage_limit_reached"}',
          headers: const {},
          mode: ProviderMode.proxy,
        ),
        classifyHttpFailure(
          statusCode: 401,
          body: '{"error":{"code":"usage_limit_reached"}}',
          headers: const {},
          mode: ProviderMode.proxy,
        ),
      ];

      for (final failure in cases) {
        expect(failure.kind, isNot(ProviderFailureKind.limitReached));
      }
    });
  });

  group('classifyErrorFrame', () {
    test(
      'usage_limit_reached is limitReached and any other frame is unavailable',
      () {
        final limit = classifyErrorFrame({
          'error': {
            'code': 'usage_limit_reached',
            'message': 'Daily limit reached.',
            'reset_at': '2026-10-19T00:00:00Z',
          },
        });
        expect(limit.kind, ProviderFailureKind.limitReached);
        expect(limit.resetAt, DateTime.utc(2026, 10, 19));

        final other = classifyErrorFrame({
          'error': {'code': 'upstream_unavailable', 'message': 'down'},
        });
        expect(other.kind, ProviderFailureKind.unavailable);

        expect(
          classifyErrorFrame({
            'error': {'code': 'usage_limit'},
          }).kind,
          ProviderFailureKind.unavailable,
        );
        expect(classifyErrorFrame(null).kind, ProviderFailureKind.unavailable);
        expect(
          classifyErrorFrame('{"error":{"code":"usage_limit_reached"}}').kind,
          ProviderFailureKind.unavailable,
        );
      },
    );

    test('signature unchanged and kinds unchanged', () {
      // Single positional argument: the public signature is frozen.
      final limit = classifyErrorFrame({
        'error': {
          'code': 'usage_limit_reached',
          'reset_at': '2026-10-19T00:00:00Z',
        },
      });
      expect(limit.kind, ProviderFailureKind.limitReached);
      expect(limit.resetAt, DateTime.utc(2026, 10, 19));

      final unknownCode = classifyErrorFrame({
        'error': {'code': 'upstream_unavailable'},
      });
      expect(unknownCode.kind, ProviderFailureKind.unavailable);
      expect(unknownCode.resetAt, isNull);

      final unauthenticated = classifyErrorFrame({
        'error': {'code': 'unauthenticated'},
      });
      expect(unauthenticated.kind, ProviderFailureKind.unavailable);

      final noError = classifyErrorFrame({'choices': <Object?>[]});
      expect(noError.kind, ProviderFailureKind.unavailable);

      expect(classifyErrorFrame(null).kind, ProviderFailureKind.unavailable);
    });
  });

  group('classifyErrorFrameWithFallback', () {
    test('Retry-After fallback helper: precedence reset_at → header, '
        'clock = header-received time', () {
      final receivedAt = DateTime.utc(2026, 10, 18, 12, 0, 0);

      // reset_at wins over the header.
      final fromResetAt = classifyErrorFrameWithFallback(
        {
          'error': {
            'code': 'usage_limit_reached',
            'reset_at': '2026-10-19T00:00:00Z',
          },
        },
        headers: const {'Retry-After': '30'},
        receivedAt: receivedAt,
      );
      expect(fromResetAt.kind, ProviderFailureKind.limitReached);
      expect(fromResetAt.resetAt, DateTime.utc(2026, 10, 19));

      // No reset_at: the header is added to the header-received time.
      final fromHeader = classifyErrorFrameWithFallback(
        {
          'error': {'code': 'usage_limit_reached'},
        },
        headers: const {'Retry-After': '90'},
        receivedAt: receivedAt,
      );
      expect(fromHeader.kind, ProviderFailureKind.limitReached);
      expect(fromHeader.resetAt, receivedAt.add(const Duration(seconds: 90)));

      // Invalid and negative headers leave resetAt null.
      for (final headers in [
        const {'Retry-After': 'soon'},
        const {'Retry-After': '-5'},
      ]) {
        final failure = classifyErrorFrameWithFallback(
          {
            'error': {'code': 'usage_limit_reached'},
          },
          headers: headers,
          receivedAt: receivedAt,
        );
        expect(failure.resetAt, isNull, reason: '$headers');
      }
    });
  });

  group('provider mapping', () {
    test('proxy HTTP statuses are classified', () async {
      final limit = await _complete(
        mode: ProviderMode.proxy,
        response: proxyError(
          status: 429,
          code: 'usage_limit_reached',
          message: 'Daily limit reached.',
          resetAt: DateTime.utc(2026, 10, 19),
        ),
      );
      expect(limit.failure.kind, ProviderFailureKind.limitReached);
      expect(limit.failure.resetAt, DateTime.utc(2026, 10, 19));
      expect(limit.statusCode, 429);

      final denied = await _complete(
        mode: ProviderMode.proxy,
        response: proxyError(
          status: 401,
          code: 'unauthenticated',
          message: 'Authentication required.',
        ),
      );
      expect(denied.failure.kind, ProviderFailureKind.unauthenticated);

      final busy = await _complete(
        mode: ProviderMode.proxy,
        response: proxyError(
          status: 429,
          code: 'too_many_requests',
          message: 'Too many simultaneous requests.',
        ),
      );
      expect(busy.failure.kind, ProviderFailureKind.unavailable);
    });

    test(
      'timeout, ClientException, and a bad completion are unavailable',
      () async {
        final timeout = OpenAiCompatibleProvider(
          _config(ProviderMode.proxy),
          client: RecordingClient.handler(
            (_) async => throw TimeoutException('slow'),
          ),
          warningSink: (_) {},
        );
        await expectLater(
          timeout.complete(const ModelRequest(maxTokens: 8)),
          throwsA(
            isA<ProviderException>()
                .having(
                  (error) => error.failure.kind,
                  'kind',
                  ProviderFailureKind.unavailable,
                )
                .having(
                  (error) => error.cause,
                  'cause',
                  isA<TimeoutException>(),
                ),
          ),
        );

        final network = OpenAiCompatibleProvider(
          _config(ProviderMode.proxy),
          client: RecordingClient.handler(
            (_) async => throw http.ClientException('connection refused'),
          ),
          warningSink: (_) {},
        );
        await expectLater(
          network.complete(const ModelRequest(maxTokens: 8)),
          throwsA(
            isA<ProviderException>()
                .having(
                  (error) => error.failure.kind,
                  'kind',
                  ProviderFailureKind.unavailable,
                )
                .having(
                  (error) => error.cause,
                  'cause',
                  isA<http.ClientException>(),
                ),
          ),
        );

        final parsed = await _complete(
          mode: ProviderMode.proxy,
          response: http.Response('not-a-completion', 200),
        );
        expect(parsed.failure.kind, ProviderFailureKind.unavailable);
      },
    );

    test('direct mode 401 and 403 are unavailable', () async {
      for (final status in [401, 403]) {
        final error = await _complete(
          mode: ProviderMode.direct,
          response: http.Response('bad key', status),
        );
        expect(error.failure.kind, ProviderFailureKind.unavailable);
        expect(error.statusCode, status);
      }
    });

    test(
      'detail is at most 200 characters and omits the request and token',
      () async {
        final body = 'E' * 250;
        final client = RecordingClient.handler(
          (_) async => http.Response(body, 500),
        );
        final provider = OpenAiCompatibleProvider(
          ProviderConfig.proxy(
            baseUrl: Uri.parse(_proxyBase),
            model: _model,
            tokenProvider: () async => _token,
          ),
          client: client,
          warningSink: (_) {},
        );

        final error = await _throws(
          provider.complete(
            const ModelRequest(
              maxTokens: 8,
              history: [
                Message(role: MessageRole.user, content: _requestMarker),
              ],
            ),
          ),
        );

        expect(error.failure.detail.length, lessThanOrEqualTo(200));
        expect(error.failure.detail, 'E' * 200);
        expect(error.failure.detail, isNot(contains(_requestMarker)));
        expect(error.failure.detail, isNot(contains(_token)));
        expect(error.failure.detail, isNot(contains('Authorization')));
        expect(client.requests, isNotEmpty);
        expect(client.requests.single.body, contains(_requestMarker));
      },
    );
  });
}

ProviderConfig _config(ProviderMode mode) {
  if (mode == ProviderMode.direct) {
    return ProviderConfig.direct(
      baseUrl: Uri.parse(_proxyBase),
      model: _model,
      apiKey: 'sk-test',
    );
  }
  return ProviderConfig.proxy(
    baseUrl: Uri.parse(_proxyBase),
    model: _model,
    tokenProvider: () async => _token,
  );
}

Future<ProviderException> _complete({
  required ProviderMode mode,
  required http.Response response,
}) {
  final provider = OpenAiCompatibleProvider(
    _config(mode),
    client: RecordingClient.handler((_) async => response),
    warningSink: (_) {},
  );
  return _throws(provider.complete(const ModelRequest(maxTokens: 8)));
}

Future<ProviderException> _throws(Future<ModelResponse> call) async {
  try {
    await call;
  } on ProviderException catch (error) {
    return error;
  }
  fail('expected ProviderException');
}
