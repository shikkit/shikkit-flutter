import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/proxy_fixtures.dart';

const _base = 'https://proxy.example.test/v1';
const _model = 'demo-model';

void main() {
  test('401 then 200 retries once with the refreshToken', () async {
    final client = _queue([
      _denied(),
      okCompletion(text: 'Hello', promptTokens: 3, completionTokens: 1),
    ]);
    var providerCalls = 0;
    final provider = _proxy(
      client,
      tokenProvider: () async {
        providerCalls += 1;
        return 'stale-token';
      },
      refreshToken: () async => 'fresh-token',
    );

    final response = await provider.complete(const ModelRequest(maxTokens: 8));

    expect(response.content, 'Hello');
    expect(client.requests, hasLength(2));
    expect(_authorization(client.requests[0]), 'Bearer stale-token');
    expect(_authorization(client.requests[1]), 'Bearer fresh-token');
    expect(providerCalls, 1);
  });

  test('without refreshToken the retry calls tokenProvider again', () async {
    final client = _queue([
      _denied(),
      okCompletion(text: 'Hello', promptTokens: 3, completionTokens: 1),
    ]);
    final tokens = ['first-token', 'second-token'];
    final provider = _proxy(
      client,
      tokenProvider: () async => tokens.removeAt(0),
    );

    final response = await provider.complete(const ModelRequest(maxTokens: 8));

    expect(response.content, 'Hello');
    expect(client.requests, hasLength(2));
    expect(_authorization(client.requests[0]), 'Bearer first-token');
    expect(_authorization(client.requests[1]), 'Bearer second-token');
  });

  test('two 401s end unauthenticated after exactly two requests', () async {
    final client = _queue([_denied(), _denied()]);
    final provider = _proxy(
      client,
      tokenProvider: () async => 'stale-token',
      refreshToken: () async => 'still-stale',
    );

    await expectLater(
      provider.complete(const ModelRequest(maxTokens: 8)),
      throwsA(
        isA<ProviderException>()
            .having((error) => error.statusCode, 'statusCode', 401)
            .having(
              (error) => error.failure.kind,
              'kind',
              ProviderFailureKind.unauthenticated,
            ),
      ),
    );
    expect(client.requests, hasLength(2));
    expect(_authorization(client.requests[1]), 'Bearer still-stale');
  });

  test(
    'a throwing tokenProvider is unauthenticated with zero requests',
    () async {
      final client = _queue([_denied()]);
      final provider = _proxy(
        client,
        tokenProvider: () async => throw StateError('session missing'),
      );

      await expectLater(
        provider.complete(const ModelRequest(maxTokens: 8)),
        throwsA(
          isA<ProviderException>().having(
            (error) => error.failure.kind,
            'kind',
            ProviderFailureKind.unauthenticated,
          ),
        ),
      );
      expect(client.requests, isEmpty);
    },
  );

  test('an empty token is unauthenticated with zero requests', () async {
    final client = _queue([_denied()]);
    final provider = _proxy(client, tokenProvider: () async => '');

    await expectLater(
      provider.complete(const ModelRequest(maxTokens: 8)),
      throwsA(
        isA<ProviderException>().having(
          (error) => error.failure.kind,
          'kind',
          ProviderFailureKind.unauthenticated,
        ),
      ),
    );
    expect(client.requests, isEmpty);
  });

  test('429 and 500 are not retried', () async {
    final limited = _queue([
      proxyError(
        status: 429,
        code: 'usage_limit_reached',
        message: 'Daily limit reached.',
        resetAt: DateTime.utc(2026, 10, 19),
      ),
      okCompletion(text: 'nope', promptTokens: 1, completionTokens: 1),
    ]);
    final limitProvider = _proxy(
      limited,
      tokenProvider: () async => 'token',
      refreshToken: () async => 'fresh',
    );
    await expectLater(
      limitProvider.complete(const ModelRequest(maxTokens: 8)),
      throwsA(
        isA<ProviderException>().having(
          (error) => error.failure.kind,
          'kind',
          ProviderFailureKind.limitReached,
        ),
      ),
    );
    expect(limited.requests, hasLength(1));

    final broken = _queue([
      http.Response('upstream failed', 500),
      okCompletion(text: 'nope', promptTokens: 1, completionTokens: 1),
    ]);
    final brokenProvider = _proxy(
      broken,
      tokenProvider: () async => 'token',
      refreshToken: () async => 'fresh',
    );
    await expectLater(
      brokenProvider.complete(const ModelRequest(maxTokens: 8)),
      throwsA(
        isA<ProviderException>().having(
          (error) => error.failure.kind,
          'kind',
          ProviderFailureKind.unavailable,
        ),
      ),
    );
    expect(broken.requests, hasLength(1));
  });

  test('direct mode does not retry a 401', () async {
    var refreshes = 0;
    final client = _queue([
      http.Response('bad key', 401),
      okCompletion(text: 'nope', promptTokens: 1, completionTokens: 1),
    ]);
    final provider = OpenAiCompatibleProvider(
      ProviderConfig(
        baseUrl: Uri.parse(_base),
        model: _model,
        apiKey: 'sk-test',
        refreshToken: () async {
          refreshes += 1;
          return 'should-not-be-used';
        },
      ),
      client: client,
      warningSink: (_) {},
    );

    await expectLater(
      provider.complete(const ModelRequest(maxTokens: 8)),
      throwsA(
        isA<ProviderException>().having(
          (error) => error.failure.kind,
          'kind',
          ProviderFailureKind.unavailable,
        ),
      ),
    );
    expect(client.requests, hasLength(1));
    expect(_authorization(client.requests.single), 'Bearer sk-test');
    expect(refreshes, 0);
  });
}

http.Response _denied() {
  return proxyError(
    status: 401,
    code: 'unauthenticated',
    message: 'Authentication required.',
  );
}

RecordingClient _queue(List<http.Response> responses) {
  return RecordingClient.handler((_) async => responses.removeAt(0));
}

OpenAiCompatibleProvider _proxy(
  RecordingClient client, {
  required Future<String> Function() tokenProvider,
  Future<String> Function()? refreshToken,
}) {
  return OpenAiCompatibleProvider(
    ProviderConfig.proxy(
      baseUrl: Uri.parse(_base),
      model: _model,
      tokenProvider: tokenProvider,
      refreshToken: refreshToken,
    ),
    client: client,
    warningSink: (_) {},
  );
}

String? _authorization(RecordedRequest request) {
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == 'authorization') return entry.value;
  }
  return null;
}
