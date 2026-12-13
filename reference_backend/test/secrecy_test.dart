import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';

const _apiKey = 'sk-test-SECRET-1234';
const _userToken = 'user-bearer-TOKEN-9f3e';

void main() {
  test('startup validation and the banner omit the provider key', () {
    final valid = BackendConfig.fromEnvironment(
      _env(upstream: 'http://127.0.0.1:9'),
    );
    final invalid = BackendConfig.fromEnvironment(
      _env(upstream: 'http://127.0.0.1:9')..remove('MODEL'),
    );

    expect(valid.startupBanner().contains(_apiKey), isFalse);
    expect(invalid.startupBanner().contains(_apiKey), isFalse);
    expect(invalid.validate().join('\n').contains(_apiKey), isFalse);
    expect(
      () => StaticTokenVerifier(
        tokens: const {_userToken: 'user-a'},
        environment: 'production',
      ),
      throwsA(
        predicate<StateError>((error) => !error.toString().contains(_apiKey)),
      ),
    );
  });

  test(
    'a successful response hides the key and does not forward the token',
    () async {
      await _run(
        script: [
          UpstreamBehavior.json(
            text: 'ok',
            promptTokens: 2,
            completionTokens: 2,
          ),
        ],
        body: (session) => session.post(_chat(), token: _userToken),
        checkUpstream: true,
      );
    },
  );

  test('a missing token refusal hides the key', () async {
    await _run(script: const [], body: (session) => session.post(_chat()));
  });

  test('a malformed token refusal hides the key', () async {
    await _run(
      script: const [],
      body: (session) => session.post(_chat(), token: 'not-a-jwt'),
    );
  });

  test('a usage-limit refusal hides the key', () async {
    await _run(
      limitTokens: 1,
      script: [
        UpstreamBehavior.json(text: 'ok', promptTokens: 2, completionTokens: 2),
      ],
      body: (session) async {
        await session.post(_chat(), token: _userToken);
        return session.post(_chat(), token: _userToken);
      },
      checkUpstream: true,
    );
  });

  test('a concurrency refusal hides the key', () async {
    await _run(
      maxConcurrent: 1,
      script: [
        UpstreamBehavior.sse(
          frames: [
            UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'wait'},
                },
              ],
            }, delayBefore: const Duration(milliseconds: 400)),
          ],
          promptTokens: 1,
          completionTokens: 1,
        ),
      ],
      body: (session) async {
        final first = session.post(_chat(stream: true), token: _userToken);
        await _until(() => session.upstream.requests.isNotEmpty);
        final second = await session.post(_chat(), token: _userToken);
        await first;
        return second;
      },
      checkUpstream: true,
    );
  });

  test('a kill-switch refusal hides the key', () async {
    await _run(
      script: const [],
      killSwitch: DefaultKillSwitch({'KILL_SWITCH': 'on'}),
      body: (session) => session.post(_chat(), token: _userToken),
    );
  });

  test('an oversize refusal hides the key', () async {
    await _run(
      maxRequestBytes: 32,
      script: const [],
      body: (session) =>
          session.post(_chat(content: 'x' * 80), token: _userToken),
    );
  });

  test('an invalid-body refusal hides the key', () async {
    await _run(
      script: const [],
      body: (session) => session.post('{', token: _userToken),
    );
  });

  test(
    'a verifier failure hides the key and does not blame the token',
    () async {
      await _run(
        script: const [],
        verifier: _ThrowingVerifier(),
        body: (session) => session.post(_chat(), token: _userToken),
      );
    },
  );

  test('an upstream failure hides the key and the upstream body', () async {
    await _run(
      script: [
        UpstreamBehavior.error(
          500,
          body: '{"error":{"message":"$_apiKey leaked upstream"}}',
        ),
      ],
      body: (session) => session.post(_chat(), token: _userToken),
      checkUpstream: true,
    );
  });

  test(
    'a dropped stream hides the key and does not forward the token',
    () async {
      await _run(
        script: [
          const DropUpstream(
            frames: [
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'partial'},
                  },
                ],
              }),
            ],
          ),
        ],
        body: (session) => session.post(_chat(stream: true), token: _userToken),
        checkUpstream: true,
      );
    },
  );

  test('the request id header, preflight and CORS headers hide the key '
      '(success, CR-0004)', () async {
    await _run(
      script: [
        UpstreamBehavior.json(text: 'ok', promptTokens: 2, completionTokens: 2),
      ],
      extraEnv: _browserEnv,
      body: (session) async {
        await session.options(origin: _allowedOrigin, path: _chatPath);
        return session.post(
          _chat(),
          token: _userToken,
          origin: _allowedOrigin,
          path: _chatPath,
        );
      },
      checkUpstream: true,
    );
  });

  test('the request id header, preflight and CORS headers hide the key '
      '(refusals, upstream failure and a stream drop, CR-0004)', () async {
    await _run(
      script: [
        UpstreamBehavior.error(
          500,
          body: '{"error":{"message":"$_apiKey leaked upstream"}}',
        ),
        const DropUpstream(
          frames: [
            UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'partial'},
                },
              ],
            }),
          ],
        ),
      ],
      extraEnv: _browserEnv,
      body: (session) async {
        await session.options(origin: _allowedOrigin, path: _chatPath);
        await session.post(_chat(), path: _chatPath); // 401, token-less
        await session.post(
          _chat(),
          token: _userToken,
          origin: _allowedOrigin,
          path: _chatPath,
        );
        return session.post(
          _chat(stream: true),
          token: _userToken,
          origin: _allowedOrigin,
          path: _chatPath,
        );
      },
      checkUpstream: true,
    );
  });
}

const _allowedOrigin = 'https://app.example';
const _chatPath = '/prefix/v1/chat/completions';
final _browserEnv = {
  'CORS_ALLOWED_ORIGINS': _allowedOrigin,
  'BASE_PATH': '/prefix/v1',
};

String _chat({String content = 'hello from the user', bool stream = false}) {
  return jsonEncode({
    'model': 'client-model',
    'messages': [
      {'role': 'user', 'content': content},
    ],
    if (stream) 'stream': true,
  });
}

Map<String, String> _env({
  required String upstream,
  int limitTokens = 100000,
  int maxConcurrent = 2,
  int maxRequestBytes = 262144,
}) {
  return {
    'PROVIDER_API_KEY': _apiKey,
    'UPSTREAM_BASE_URL': upstream,
    'MODEL': 'server-model',
    'AUTH_MODE': 'static',
    'ENVIRONMENT': 'development',
    'LIMIT_TOKENS': '$limitTokens',
    'MAX_CONCURRENT_PER_USER': '$maxConcurrent',
    'MAX_REQUEST_BYTES': '$maxRequestBytes',
    'UPSTREAM_TIMEOUT_SECONDS': '3',
    'STREAM_IDLE_TIMEOUT_SECONDS': '3',
  };
}

Future<void> _run({
  required List<UpstreamBehavior> script,
  required Future<http.Response> Function(_SecretSession session) body,
  TokenVerifier? verifier,
  KillSwitch? killSwitch,
  int limitTokens = 100000,
  int maxConcurrent = 2,
  int maxRequestBytes = 262144,
  bool checkUpstream = false,
  Map<String, String> extraEnv = const {},
}) async {
  final upstream = await FakeUpstream.start(script: script);
  final logs = <String>[];
  final errors = <Object>[];
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  final config = BackendConfig.fromEnvironment(
    _env(
        upstream: upstream.baseUrl,
        limitTokens: limitTokens,
        maxConcurrent: maxConcurrent,
        maxRequestBytes: maxRequestBytes,
      )
      ..['PORT'] = '$port'
      ..addAll(extraEnv),
  );
  BackendServer? server;
  final client = http.Client();
  final responses = <http.Response>[];
  try {
    server = await startServer(
      config,
      verifier: verifier ?? _StaticVerifier(),
      store: MemoryUsageStore(),
      killSwitch: killSwitch,
      logger: logs.add,
    );
    final session = _SecretSession(upstream, server, client, responses);
    await runZonedGuarded(() async {
      try {
        await body(session);
      } catch (error) {
        errors.add(error);
      }
    }, (Object error, StackTrace stack) => errors.add(error));
  } catch (error) {
    errors.add(error);
  } finally {
    client.close();
    await server?.close();
    await upstream.close();
  }

  final surfaces = <String>[
    config.startupBanner(),
    ...responses.map(_dump),
    ...logs,
  ];
  for (final surface in surfaces) {
    expect(surface.contains(_apiKey), isFalse, reason: surface);
  }
  for (final error in errors) {
    expect(error.toString().contains(_apiKey), isFalse, reason: '$error');
  }
  for (final line in logs) {
    expect(line.contains(_userToken), isFalse, reason: line);
  }
  for (final request in upstream.requests) {
    final haystack = '${request.headers} ${request.body}';
    expect(haystack.contains(_userToken), isFalse, reason: haystack);
    if (checkUpstream) {
      expect(request.headers['authorization'], 'Bearer $_apiKey');
    }
  }
}

String _dump(http.Response response) {
  return '${response.statusCode} ${response.headers} ${response.body}';
}

Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for the upstream request');
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

final class _SecretSession {
  _SecretSession(this.upstream, this.server, this.client, this.responses);

  final FakeUpstream upstream;
  final BackendServer server;
  final http.Client client;
  final List<http.Response> responses;

  Future<http.Response> post(
    String body, {
    String? token,
    String? origin,
    String path = '/chat/completions',
  }) async {
    final response = await client
        .post(
          server.baseUrl.replace(path: path),
          headers: {
            'content-type': 'application/json',
            if (token != null) 'authorization': 'Bearer $token',
            if (origin != null) 'origin': origin,
          },
          body: body,
        )
        .timeout(const Duration(seconds: 3));
    responses.add(response);
    return response;
  }

  Future<http.Response> options({
    required String origin,
    String path = '/chat/completions',
  }) async {
    final response = await client
        .send(
          http.Request('OPTIONS', server.baseUrl.replace(path: path))
            ..headers['origin'] = origin
            ..headers['access-control-request-method'] = 'POST',
        )
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 3));
    responses.add(response);
    return response;
  }
}

final class _StaticVerifier implements TokenVerifier {
  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    if (bearerToken == _userToken) return const VerifiedUser('user-a');
    return null;
  }
}

final class _ThrowingVerifier implements TokenVerifier {
  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    throw StateError('verifier unavailable');
  }
}
