import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/relay_session.dart';

/// CR-0004: `CORS_ALLOWED_ORIGINS` grants browser access to allowed origins
/// only: a preflight succeeds, real responses carry the permission headers,
/// and nothing is ever granted to any other origin.
///
/// CR-0006: the preflight answer to an allowed origin allows the validated
/// header names the browser asks about, and varies on them. A not-allowed
/// origin is still told nothing.
void main() {
  const chatBody = '{"model":"m","messages":[{"role":"user","content":"hi"}]}';
  const allowedOrigin = 'https://app.example';

  group('with CORS_ALLOWED_ORIGINS=https://app.example', () {
    late RelaySession session;

    setUp(() async {
      session = await RelaySession.start(
        extraEnv: {'CORS_ALLOWED_ORIGINS': allowedOrigin},
        script: List.filled(
          4,
          UpstreamBehavior.json(
            text: 'ok',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ),
      );
    });

    tearDown(() async {
      await session.close();
    });

    test(
      'preflight from the allowed origin is 204 with the exact headers',
      () async {
        final response = await session.options(
          '/chat/completions',
          origin: allowedOrigin,
          headers: {'access-control-request-method': 'POST'},
        );
        expect(response.statusCode, 204);
        expect(response.headers['access-control-allow-origin'], allowedOrigin);
        expect(response.headers['access-control-allow-methods'], 'POST');
        expect(
          response.headers['access-control-allow-headers'],
          'Authorization, Content-Type',
        );
        expect(response.headers['access-control-max-age'], '600');
        expect(response.headers['vary']?.toLowerCase(), contains('origin'));
        expect(
          response.headers.containsKey('access-control-allow-credentials'),
          isFalse,
        );
        // Nothing was spent on the preflight.
        expect(session.verifierCalls.calls, 0);
        expect(session.upstream.requests, isEmpty);
        expect(session.spy.admitCalls, 0);
        expect(session.spy.recordCalls, 0);
        expect(session.spy.releaseCalls, 0);
      },
    );

    for (final origin in [
      'https://evil.example',
      'http://app.example',
      'https://app.example:8443',
      'https://sub.app.example',
    ]) {
      test(
        'preflight from $origin keeps today 405 with no CORS headers',
        () async {
          final response = await session.options(
            '/chat/completions',
            origin: origin,
            headers: {'access-control-request-method': 'POST'},
          );
          expect(response.statusCode, 405);
          expect(
            response.headers.keys.where(
              (name) => name.startsWith('access-control-'),
            ),
            isEmpty,
          );
        },
      );
    }

    test('preflight with no Origin header keeps today 405', () async {
      final response = await session.options(
        '/chat/completions',
        headers: {'access-control-request-method': 'POST'},
      );
      expect(response.statusCode, 405);
      expect(
        response.headers.keys.where(
          (name) => name.startsWith('access-control-'),
        ),
        isEmpty,
      );
    });

    // CR-0006: the answer to an allowed origin allows the validated header
    // names the browser asks about, not a fixed pair.

    test(
      'preflight from the allowed origin allows the headers it asks for',
      () async {
        final response = await _preflight(
          session,
          origin: allowedOrigin,
          requestedHeaders: 'authorization, content-type, x-app-version',
        );
        expect(response.statusCode, 204);
        expect(
          _listed(response.headers['access-control-allow-headers']),
          containsAll(['authorization', 'content-type', 'x-app-version']),
        );
        expect(response.headers['access-control-allow-methods'], 'POST');
        expect(response.headers['access-control-max-age'], '600');
        _expectNothingSpent(session);
      },
    );

    test('preflight that asks for headers still exposes the request id and '
        'retry-after', () async {
      final response = await _preflight(
        session,
        origin: allowedOrigin,
        requestedHeaders: 'authorization, content-type, x-app-version',
      );
      expect(response.statusCode, 204);
      expect(
        response.headers['access-control-expose-headers'],
        'X-ShikKit-Request-Id, Retry-After',
      );
    });

    test('an allowed origin is offered the request id and retry-after '
        '(preflight and request)', () async {
      // CR-0012: the exposed list names the new header on both the
      // preflight answer and the real response.
      final preflight = await _preflight(session, origin: allowedOrigin);
      expect(
        preflight.headers['access-control-expose-headers'],
        contains('X-ShikKit-Request-Id'),
      );
      expect(
        preflight.headers['access-control-expose-headers'],
        contains('Retry-After'),
      );

      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: 'good',
        headers: {'origin': allowedOrigin},
      );
      expect(response.statusCode, 200);
      expect(
        response.headers['access-control-expose-headers'],
        contains('X-ShikKit-Request-Id'),
      );
      expect(
        response.headers['access-control-expose-headers'],
        contains('Retry-After'),
      );
    });

    for (final requested in ['', ' , ,']) {
      test('preflight asking for an empty list ($requested) keeps the default '
          'pair', () async {
        final response = await _preflight(
          session,
          origin: allowedOrigin,
          requestedHeaders: requested,
        );
        expect(response.statusCode, 204);
        expect(
          response.headers['access-control-allow-headers'],
          'Authorization, Content-Type',
        );
      });
    }

    // CR-0006: only well-formed names are allowed, nothing dropped is
    // echoed, and the list is capped.

    test('preflight with malformed entries allows the valid ones and echoes '
        'nothing else', () async {
      final response = await _preflight(
        session,
        origin: allowedOrigin,
        requestedHeaders: 'X-Good, bad header, x:y, a"b, (paren)',
      );
      expect(response.statusCode, 204);
      final answer =
          response.headers['access-control-allow-headers']?.toLowerCase() ?? '';
      expect(_listed(answer), {'x-good'});
      for (final dropped in ['bad', 'x:y', 'a"b', '(paren)']) {
        expect(answer, isNot(contains(dropped)), reason: answer);
      }
      _expectNothingSpent(session);
    });

    test(
      'preflight drops a name longer than 100 characters and keeps the rest',
      () async {
        final response = await _preflight(
          session,
          origin: allowedOrigin,
          requestedHeaders: '${'a' * 101}, X-Good',
        );
        expect(response.statusCode, 204);
        expect(response.headers['access-control-allow-headers'], 'X-Good');
      },
    );

    test('preflight allows a name of exactly 100 characters', () async {
      final longest = 'b' * 100;
      final response = await _preflight(
        session,
        origin: allowedOrigin,
        requestedHeaders: longest,
      );
      expect(response.statusCode, 204);
      expect(response.headers['access-control-allow-headers'], longest);
    });

    test(
      'preflight considers only the first 50 entries of a longer list',
      () async {
        final names = [for (var i = 0; i <= 50; i++) 'x-h$i'];
        final response = await _preflight(
          session,
          origin: allowedOrigin,
          requestedHeaders: names.join(', '),
        );
        expect(response.statusCode, 204);
        expect(
          response.headers['access-control-allow-headers'],
          names.take(50).join(', '),
        );
      },
    );

    test('preflight counts invalid entries towards the cap of 50', () async {
      final response = await _preflight(
        session,
        origin: allowedOrigin,
        requestedHeaders: [
          ...List.filled(50, 'bad header'),
          'x-late',
        ].join(', '),
      );
      expect(response.statusCode, 204);
      expect(
        response.headers['access-control-allow-headers'],
        'Authorization, Content-Type',
      );
    });

    for (final (label, requested) in [
      ('only malformed entries', 'bad header, x:y, a"b'),
      ('one name longer than 100 characters', 'a' * 101),
      ('51 malformed entries', List.filled(51, 'x:y').join(', ')),
    ]) {
      test('preflight with $label allows the default pair', () async {
        final response = await _preflight(
          session,
          origin: allowedOrigin,
          requestedHeaders: requested,
        );
        expect(response.statusCode, 204);
        expect(
          response.headers['access-control-allow-headers'],
          'Authorization, Content-Type',
        );
      });
    }

    test(
      'preflight lists a repeated header once, in its first spelling',
      () async {
        final response = await _preflight(
          session,
          origin: allowedOrigin,
          requestedHeaders: 'X-A, x-a, X-A',
        );
        expect(response.statusCode, 204);
        expect(response.headers['access-control-allow-headers'], 'X-A');
      },
    );

    test(
      'preflight keeps the order sent, trims spaces and skips empty entries',
      () async {
        final response = await _preflight(
          session,
          origin: allowedOrigin,
          requestedHeaders: ' X-B ,x-a, , x-b,',
        );
        expect(response.statusCode, 204);
        expect(response.headers['access-control-allow-headers'], 'X-B, x-a');
      },
    );

    // CR-0006: a cache keys the answer on both of its inputs, a not-allowed
    // origin is told nothing, and the asked-for list is never logged.

    test('preflight from the allowed origin varies on the origin and the '
        'requested headers', () async {
      final response = await _preflight(
        session,
        origin: allowedOrigin,
        requestedHeaders: 'authorization, content-type, x-app-version',
      );
      expect(response.statusCode, 204);
      expect(_listed(response.headers['vary']), {
        'origin',
        'access-control-request-headers',
      });
    });

    test(
      'real POST from the allowed origin still varies on the origin only',
      () async {
        final response = await session.post(
          '/chat/completions',
          body: chatBody,
          token: 'good',
          headers: {'origin': allowedOrigin},
        );
        expect(response.statusCode, 200);
        expect(response.headers['vary']?.toLowerCase(), 'origin');
        expect(response.headers['access-control-allow-methods'], isNull);
        expect(response.headers['access-control-allow-headers'], isNull);
      },
    );

    for (final (from, origin) in [
      ('a not-allowed origin', 'https://evil.example'),
      ('no origin', null),
    ]) {
      test('preflight from $from that asks for headers is 405 and reflects '
          'nothing', () async {
        final response = await _preflight(
          session,
          origin: origin,
          requestedHeaders: 'authorization, content-type, x-app-version',
        );
        expect(response.statusCode, 405);
        final reflected = response.headers.entries.where(
          (header) =>
              header.key.startsWith('access-control-') ||
              header.value.toLowerCase().contains('x-app-version'),
        );
        expect(reflected, isEmpty);
        expect(
          session.logs.where(
            (line) => line.toLowerCase().contains('x-app-version'),
          ),
          isEmpty,
        );
      });
    }

    test('the requested-header list never reaches the relay log', () async {
      // Every kind of preflight that carries a list: allowed, allowed with
      // malformed entries, not allowed, and with no Origin.
      final asked = [
        await _preflight(
          session,
          origin: allowedOrigin,
          requestedHeaders: 'authorization, content-type, x-app-version',
        ),
        await _preflight(
          session,
          origin: allowedOrigin,
          requestedHeaders: 'X-Good, bad header, x-app-version',
        ),
        await _preflight(
          session,
          origin: 'https://evil.example',
          requestedHeaders: 'x-app-version',
        ),
        await _preflight(
          session,
          origin: null,
          requestedHeaders: 'x-app-version',
        ),
      ];
      expect(session.outcomes.map((outcome) => outcome['status']), [
        204,
        204,
        405,
        405,
      ]);
      expect(session.logs, hasLength(asked.length));
      for (final line in session.logs) {
        expect(
          line.toLowerCase(),
          isNot(contains('x-app-version')),
          reason: line,
        );
      }
    });

    test('real POST from the allowed origin with an extra header succeeds (the '
        'step after its preflight)', () async {
      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: 'good',
        headers: {'origin': allowedOrigin, 'x-app-version': '1'},
      );
      expect(response.statusCode, 200);
      expect(response.headers['access-control-allow-origin'], allowedOrigin);
    });

    test(
      'real POST from the allowed origin carries the CORS headers',
      () async {
        final response = await session.post(
          '/chat/completions',
          body: chatBody,
          token: 'good',
          headers: {'origin': allowedOrigin},
        );
        expect(response.statusCode, 200);
        expect(response.headers['access-control-allow-origin'], allowedOrigin);
        expect(response.headers['vary']?.toLowerCase(), contains('origin'));
        expect(
          response.headers['access-control-expose-headers'],
          contains('X-ShikKit-Request-Id'),
        );
        expect(
          response.headers['access-control-expose-headers'],
          contains('Retry-After'),
        );
      },
    );

    test(
      'token-less POST from the allowed origin still carries them (401)',
      () async {
        final response = await session.post(
          '/chat/completions',
          body: chatBody,
          headers: {'origin': allowedOrigin},
        );
        expect(response.statusCode, 401);
        expect(response.headers['access-control-allow-origin'], allowedOrigin);
        expect(
          response.headers['access-control-expose-headers'],
          contains('Retry-After'),
        );
      },
    );

    test(
      'over-limit POST from the allowed origin still carries them (429)',
      () async {
        final limited = await RelaySession.start(
          extraEnv: {'CORS_ALLOWED_ORIGINS': allowedOrigin},
          limitTokens: 1,
        );
        addTearDown(limited.close);
        await limited.post(
          '/chat/completions',
          body: chatBody,
          token: 'good',
          headers: {'origin': allowedOrigin},
        );
        final response = await limited.post(
          '/chat/completions',
          body: chatBody,
          token: 'good',
          headers: {'origin': allowedOrigin},
        );
        expect(response.statusCode, 429);
        expect(response.headers['access-control-allow-origin'], allowedOrigin);
        expect(
          response.headers['access-control-expose-headers'],
          contains('Retry-After'),
        );
      },
    );

    test(
      'kill-switch POST from the allowed origin still carries them (503)',
      () async {
        session.killSwitch.active = true;
        final response = await session.post(
          '/chat/completions',
          body: chatBody,
          token: 'good',
          headers: {'origin': allowedOrigin},
        );
        expect(response.statusCode, 503);
        expect(response.headers['access-control-allow-origin'], allowedOrigin);
      },
    );

    test('real POST from another origin gets no CORS headers', () async {
      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: 'good',
        headers: {'origin': 'https://evil.example'},
      );
      expect(response.statusCode, 200);
      expect(
        response.headers.keys.where(
          (name) => name.startsWith('access-control-'),
        ),
        isEmpty,
      );
    });

    test('real POST with no Origin gets no CORS headers', () async {
      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: 'good',
      );
      expect(response.statusCode, 200);
      expect(
        response.headers.keys.where(
          (name) => name.startsWith('access-control-'),
        ),
        isEmpty,
      );
    });
  });

  group('with nothing configured', () {
    late RelaySession session;

    setUp(() async {
      session = await RelaySession.start();
    });

    tearDown(() async {
      await session.close();
    });

    test('preflight from any origin keeps today 405', () async {
      final response = await session.options(
        '/chat/completions',
        origin: allowedOrigin,
        headers: {'access-control-request-method': 'POST'},
      );
      expect(response.statusCode, 405);
      expect(
        response.headers.keys.where(
          (name) => name.startsWith('access-control-'),
        ),
        isEmpty,
      );
    });
  });

  test('preflight works under a base path prefix too', () async {
    final session = await RelaySession.start(
      extraEnv: {
        'CORS_ALLOWED_ORIGINS': allowedOrigin,
        'BASE_PATH': '/prefix/v1',
      },
    );
    addTearDown(session.close);
    final response = await session.options(
      '/prefix/v1/chat/completions',
      origin: allowedOrigin,
      headers: {'access-control-request-method': 'POST'},
    );
    expect(response.statusCode, 204);
    expect(response.headers['access-control-allow-origin'], allowedOrigin);
  });
}

/// `OPTIONS /chat/completions` from [origin] (none when null), asking to
/// `POST` and, when [requestedHeaders] is given, to send those headers
/// (`Access-Control-Request-Headers`).
Future<http.Response> _preflight(
  RelaySession session, {
  required String? origin,
  String? requestedHeaders,
}) {
  return session.options(
    '/chat/completions',
    origin: origin,
    headers: {
      'access-control-request-method': 'POST',
      if (requestedHeaders != null)
        'access-control-request-headers': requestedHeaders,
    },
  );
}

/// The header names a comma-separated header value lists, trimmed and
/// lower-cased. Empty entries are dropped.
Set<String> _listed(String? value) => {
  for (final entry in (value ?? '').split(','))
    if (entry.trim().isNotEmpty) entry.trim().toLowerCase(),
};

/// Nothing was spent on the request: no token verified, no upstream call,
/// nothing admitted, recorded or released.
void _expectNothingSpent(RelaySession session) {
  expect(session.verifierCalls.calls, 0);
  expect(session.upstream.requests, isEmpty);
  expect(session.spy.admitCalls, 0);
  expect(session.spy.recordCalls, 0);
  expect(session.spy.releaseCalls, 0);
}
