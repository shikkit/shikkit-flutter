import 'package:test/test.dart';

import 'support/relay_session.dart';

/// CR-0006: an allowed origin written as an IPv6 address
/// (`CORS_ALLOWED_ORIGINS=http://[::1]:3000`) is matched by the `Origin` a
/// browser sends, in the same bracketed form. Nothing is granted to any
/// other address.
void main() {
  const ipv6Origin = 'http://[::1]:3000';

  group('with CORS_ALLOWED_ORIGINS=http://[::1]:3000', () {
    late RelaySession session;

    setUp(() async {
      session = await RelaySession.start(
        extraEnv: {'CORS_ALLOWED_ORIGINS': ipv6Origin},
      );
    });

    tearDown(() async {
      await session.close();
    });

    test('preflight from the IPv6 origin is 204 and is allowed back', () async {
      final response = await session.options(
        '/chat/completions',
        origin: ipv6Origin,
        headers: {'access-control-request-method': 'POST'},
      );
      expect(response.statusCode, 204);
      expect(response.headers['access-control-allow-origin'], ipv6Origin);
      expect(response.headers['access-control-allow-methods'], 'POST');
      expect(response.headers['access-control-max-age'], '600');
      // Nothing was spent on the preflight.
      expect(session.verifierCalls.calls, 0);
      expect(session.upstream.requests, isEmpty);
    });

    test(
      'preflight from another IPv6 address keeps 405 with no CORS headers',
      () async {
        final response = await session.options(
          '/chat/completions',
          origin: 'http://[::2]:3000',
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
  });
}
