import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/relay_session.dart';

/// CR-0005 pins the relay's order of checks on `POST /chat/completions`:
/// declared body size first (an over-limit `content-length` is `413` before
/// anything else), then the kill switch (`503`), then the token (`401`), then
/// the allow-list, then the capped body read (an over-limit chunked body is
/// `413` for a verified user but `401` for a caller without a token, because
/// the token check comes before any read), then the usage and concurrency
/// limits. A preflight is answered without a body read.
void main() {
  test('an oversized token-less body gets 413 before 401', () async {
    final session = await RelaySession.start(maxRequestBytes: 32);
    try {
      final response = await session.post('/chat/completions', body: 'a' * 80);

      expect(response.statusCode, 413);
      expect(
        (jsonDecode(response.body) as Map<String, Object?>)['error']
            as Map<String, Object?>,
        containsPair('code', 'request_too_large'),
      );
      expect(session.verifierCalls.calls, 0);
      expect(session.upstream.requests, isEmpty);
      expect(session.spy.admitCalls, 0);
    } finally {
      await session.close();
    }
  });

  test('a small token-less body gets 401', () async {
    final session = await RelaySession.start(maxRequestBytes: 32);
    try {
      final response = await session.post('/chat/completions', body: '{}');

      expect(response.statusCode, 401);
      expect(session.verifierCalls.calls, 0);
    } finally {
      await session.close();
    }
  });

  test(
    'with the kill switch active a token-less post gets 503 first',
    () async {
      final session = await RelaySession.start(
        maxRequestBytes: 8192,
        killActive: true,
      );
      try {
        final response = await session.post(
          '/chat/completions',
          body: jsonEncode({
            'model': 'client-model',
            'stream': false,
            'messages': [
              {'role': 'user', 'content': 'hi'},
            ],
          }),
        );

        expect(response.statusCode, 503);
        expect(
          (jsonDecode(response.body) as Map<String, Object?>)['error']
              as Map<String, Object?>,
          containsPair('code', 'assistant_disabled'),
        );
        expect(session.verifierCalls.calls, 0);
      } finally {
        await session.close();
      }
    },
  );

  test('a chunked over-limit token-less body gets 401, not 413', () async {
    final session = await RelaySession.start(maxRequestBytes: 32);
    try {
      final client = HttpClient();
      final request = await client.postUrl(
        session.server.baseUrl.replace(path: '/chat/completions'),
      );
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      // No contentLength set, so the client sends Transfer-Encoding: chunked.
      request.add(utf8.encode('a' * 80));
      final response = await request.close();
      final body = await utf8.decoder.bind(response).join();
      client.close();

      expect(response.statusCode, 401);
      expect(
        (jsonDecode(body) as Map<String, Object?>)['error']
            as Map<String, Object?>,
        containsPair('code', 'unauthenticated'),
      );
      expect(session.verifierCalls.calls, 0);
      expect(session.spy.admitCalls, 0);
    } finally {
      await session.close();
    }
  });

  test('preflight is answered without a body read', () async {
    final session = await RelaySession.start(
      extraEnv: const {'CORS_ALLOWED_ORIGINS': 'https://app.example'},
    );
    try {
      final request =
          http.Request(
              'OPTIONS',
              session.server.baseUrl.replace(path: '/chat/completions'),
            )
            ..headers['origin'] = 'https://app.example'
            ..headers['access-control-request-method'] = 'POST'
            ..headers['content-type'] = 'application/json'
            ..body = 'a' * 4096;
      final client = http.Client();
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 3))
          .whenComplete(client.close);

      expect(response.statusCode, 204);
      expect(
        response.headers['access-control-allow-origin'],
        'https://app.example',
      );
      expect(session.verifierCalls.calls, 0);
      expect(session.upstream.requests, isEmpty);
      expect(session.spy.admitCalls, 0);
    } finally {
      await session.close();
    }
  });
}
