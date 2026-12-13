import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

void main() {
  Future<String> token() async => 'user-token';

  // CR-0004: the plain constructor applies the same proxy address rule as
  // ProviderConfig.proxy (contracts/client-api.md, "Proxy configuration").
  group('plain constructor applies the proxy address rule', () {
    test('rejects http on a non-local host without the opt-in', () {
      expect(
        () => ProviderConfig(
          baseUrl: Uri.parse('http://api.example.test'),
          model: 'demo-model',
        ),
        throwsArgumentError,
      );
      expect(
        () => ProviderConfig(
          baseUrl: Uri.parse('http://203.0.113.5'),
          model: 'demo-model',
        ),
        throwsArgumentError,
      );
    });

    test('accepts https', () {
      final config = ProviderConfig(
        baseUrl: Uri.parse('https://api.example.test'),
        model: 'demo-model',
      );
      expect(config.mode, ProviderMode.proxy);
    });

    test('accepts http on the local cleartext hosts', () {
      const urls = [
        'http://localhost',
        'http://127.0.0.1:8080',
        'http://[::1]:8080',
        'http://10.0.2.2:3000',
      ];
      for (final raw in urls) {
        expect(
          () => ProviderConfig(baseUrl: Uri.parse(raw), model: 'demo-model'),
          returnsNormally,
          reason: raw,
        );
      }
    });

    test('accepts a non-local http host with allowInsecureHttp', () {
      final config = ProviderConfig(
        baseUrl: Uri.parse('http://api.example.test'),
        model: 'demo-model',
        allowInsecureHttp: true,
      );
      expect(config.allowInsecureHttp, isTrue);
      expect(config.mode, ProviderMode.proxy);
    });

    test('rejects a base URL with no host', () {
      expect(
        () => ProviderConfig(baseUrl: Uri.parse('/v1'), model: 'demo-model'),
        throwsA(
          isA<ArgumentError>().having(
            (error) => error.message,
            'message',
            contains('must include a host'),
          ),
        ),
      );
    });

    test('accepts a configuration with no token provider and no key', () {
      // Open relay, accepted at the operator's own risk (D4).
      final https = ProviderConfig(
        baseUrl: Uri.parse('https://api.example.test'),
        model: 'demo-model',
      );
      final local = ProviderConfig(
        baseUrl: Uri.parse('http://localhost'),
        model: 'demo-model',
      );
      expect(https.mode, ProviderMode.proxy);
      expect(https.tokenProvider, isNull);
      expect(https.apiKey, isNull);
      expect(local.mode, ProviderMode.proxy);
    });

    test(
      'the rejection message names the opt-in and gives a migration hint',
      () {
        expect(
          () => ProviderConfig(
            baseUrl: Uri.parse('http://api.example.test'),
            model: 'demo-model',
          ),
          throwsA(
            isA<ArgumentError>().having(
              (error) => error.message.toString(),
              'message',
              allOf(
                contains(
                  'must use https, or http on a local host, unless '
                  'allowInsecureHttp is true',
                ),
                contains('allowInsecureHttp: true'),
                contains('To keep an http address on a trusted network'),
              ),
            ),
          ),
        );
      },
    );

    test('direct mode with http on a non-local host is still accepted', () {
      final config = ProviderConfig(
        baseUrl: Uri.parse('http://api.example.test'),
        model: 'demo-model',
        apiKey: 'sk-test',
      );
      expect(config.mode, ProviderMode.direct);
    });

    test('ProviderConfig.proxy keeps the same accept/reject results', () {
      const accepted = [
        'https://api.example.test',
        'http://localhost:8080',
        'http://127.0.0.1:8080',
        'http://[::1]:8080',
        'http://10.0.2.2:8080',
      ];
      for (final raw in accepted) {
        expect(
          () => ProviderConfig.proxy(
            baseUrl: Uri.parse(raw),
            model: 'demo-model',
            tokenProvider: token,
          ),
          returnsNormally,
          reason: raw,
        );
      }
      expect(
        () => ProviderConfig.proxy(
          baseUrl: Uri.parse('http://api.example.test'),
          model: 'demo-model',
          tokenProvider: token,
        ),
        throwsArgumentError,
      );
      expect(
        () => ProviderConfig.proxy(
          baseUrl: Uri.parse('https:///'),
          model: 'demo-model',
          tokenProvider: token,
        ),
        throwsArgumentError,
      );
    });
  });

  // CR-0006: a proxy address whose scheme is neither http nor https is
  // refused at construction, however the configuration is built, whatever
  // the host and whatever the opt-in (contracts/client-api.md).
  group('proxy address with a scheme other than http or https (CR-0006)', () {
    // Every public way to build a proxy configuration, each taking the
    // address and `allowInsecureHttp`.
    final builders = <(String, ProviderConfig Function(Uri, bool))>[
      (
        'ProviderConfig.proxy',
        (Uri baseUrl, bool allowInsecureHttp) => ProviderConfig.proxy(
          baseUrl: baseUrl,
          model: 'demo-model',
          tokenProvider: token,
          allowInsecureHttp: allowInsecureHttp,
        ),
      ),
      (
        'the plain constructor with a token provider',
        (Uri baseUrl, bool allowInsecureHttp) => ProviderConfig(
          baseUrl: baseUrl,
          model: 'demo-model',
          tokenProvider: token,
          allowInsecureHttp: allowInsecureHttp,
        ),
      ),
      (
        'the plain constructor with no token provider',
        (Uri baseUrl, bool allowInsecureHttp) => ProviderConfig(
          baseUrl: baseUrl,
          model: 'demo-model',
          allowInsecureHttp: allowInsecureHttp,
        ),
      ),
    ];

    for (final raw in [
      'ftp://localhost',
      'ws://localhost',
      'ftp://10.0.2.2',
      'ftp://example.com',
    ]) {
      test('refuses $raw however the configuration is built', () async {
        final refusal = _refusalSaying('http or https', await token());
        for (final (builtBy, build) in builders) {
          for (final optIn in [false, true]) {
            expect(
              () => build(Uri.parse(raw), optIn),
              refusal,
              reason: '$raw built by $builtBy, allowInsecureHttp: $optIn',
            );
          }
        }
      });
    }

    test('still refuses file:///x, by the empty-host rule', () async {
      // The host check runs before the scheme check, so an address with no
      // host keeps its own message.
      final refusal = _refusalSaying('must include a host', await token());
      for (final (builtBy, build) in builders) {
        for (final optIn in [false, true]) {
          expect(
            () => build(Uri.parse('file:///x'), optIn),
            refusal,
            reason: 'file:///x built by $builtBy, allowInsecureHttp: $optIn',
          );
        }
      }
    });

    for (final raw in [
      'http://localhost:8080',
      'http://[::1]:8080',
      'https://relay.example/v1',
      'HTTP://LOCALHOST',
    ]) {
      test('still accepts $raw however the configuration is built', () {
        for (final (builtBy, build) in builders) {
          expect(
            build(Uri.parse(raw), false).mode,
            ProviderMode.proxy,
            reason: '$raw built by $builtBy',
          );
        }
      });
    }

    test('still accepts a non-local http host with allowInsecureHttp', () {
      for (final (builtBy, build) in builders) {
        expect(
          build(Uri.parse('http://192.168.1.20'), true).mode,
          ProviderMode.proxy,
          reason: 'http://192.168.1.20 built by $builtBy',
        );
      }
    });

    test(
      'still refuses a non-local http host without allowInsecureHttp, by the '
      'HTTPS rule',
      () async {
        final refusal = _refusalSaying(
          'must use https, or http on a local host, unless allowInsecureHttp '
          'is true',
          await token(),
        );
        for (final (builtBy, build) in builders) {
          expect(
            () => build(Uri.parse('http://192.168.1.20'), false),
            refusal,
            reason: 'http://192.168.1.20 built by $builtBy',
          );
        }
      },
    );

    test('direct mode is not checked: ftp://x is still accepted', () {
      // Pinned, not new: the address rule applies to proxy mode only.
      final config = ProviderConfig.direct(
        baseUrl: Uri.parse('ftp://x'),
        model: 'demo-model',
        apiKey: 'sk-test',
      );
      expect(config.mode, ProviderMode.direct);
      expect(config.baseUrl, Uri.parse('ftp://x'));
    });
  });

  test('proxy takes no key, is proxy mode, and requires a token provider', () {
    final config = ProviderConfig.proxy(
      baseUrl: Uri.parse('https://api.example.test'),
      model: 'demo-model',
      tokenProvider: token,
    );

    expect(config.mode, ProviderMode.proxy);
    expect(config.apiKey, isNull);
    expect(config.isDirectMode, isFalse);
    expect(config.tokenProvider, same(token));
    expect(config.allowInsecureHttp, isFalse);

    expect(
      () => ProviderConfig.proxy(
        baseUrl: Uri.parse('https://api.example.test'),
        model: 'demo-model',
      ),
      throwsArgumentError,
    );
  });

  test('proxy accepts https and the local cleartext hosts', () {
    const urls = [
      'https://api.example.test',
      'http://localhost:8080',
      'http://127.0.0.1:8080',
      'http://[::1]:8080',
      'http://10.0.2.2:8080',
    ];

    for (final raw in urls) {
      final baseUrl = Uri.parse(raw);
      final config = ProviderConfig.proxy(
        baseUrl: baseUrl,
        model: 'demo-model',
        tokenProvider: token,
      );
      expect(config.mode, ProviderMode.proxy, reason: raw);
      expect(config.baseUrl, baseUrl, reason: raw);
      expect(config.allowInsecureHttp, isFalse, reason: raw);
    }
  });

  test(
    'proxy refuses cleartext public hosts unless allowInsecureHttp is set',
    () {
      final baseUrl = Uri.parse('http://api.example.test');

      expect(
        () => ProviderConfig.proxy(
          baseUrl: baseUrl,
          model: 'demo-model',
          tokenProvider: token,
        ),
        throwsArgumentError,
      );

      final allowed = ProviderConfig.proxy(
        baseUrl: baseUrl,
        model: 'demo-model',
        tokenProvider: token,
        allowInsecureHttp: true,
      );
      expect(allowed.mode, ProviderMode.proxy);
      expect(allowed.baseUrl, baseUrl);
      expect(allowed.allowInsecureHttp, isTrue);
    },
  );

  test('proxy refuses a base URL with no host', () {
    expect(
      () => ProviderConfig.proxy(
        baseUrl: Uri.parse('https:///'),
        model: 'demo-model',
        tokenProvider: token,
      ),
      throwsArgumentError,
    );
  });

  test('direct mode requires a non-empty key', () {
    final config = ProviderConfig.direct(
      baseUrl: Uri.parse('https://api.example.test'),
      model: 'demo-model',
      apiKey: 'sk-test',
    );

    expect(config.mode, ProviderMode.direct);
    expect(config.isDirectMode, isTrue);
    expect(config.apiKey, 'sk-test');
    expect(config.tokenProvider, isNull);

    expect(
      () => ProviderConfig.direct(
        baseUrl: Uri.parse('https://api.example.test'),
        model: 'demo-model',
        apiKey: '',
      ),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message,
          'message',
          contains('must not be empty in direct mode'),
        ),
      ),
    );
  });

  test('the generative constructor keeps the 001 checks', () {
    final baseUrl = Uri.parse('https://api.example.test');

    expect(
      () => ProviderConfig(baseUrl: baseUrl, model: 'demo-model', apiKey: ''),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message,
          'message',
          contains('must not be empty in direct mode'),
        ),
      ),
    );
    expect(
      () => ProviderConfig(
        baseUrl: baseUrl,
        model: 'demo-model',
        apiKey: 'sk-test',
        tokenProvider: token,
      ),
      throwsArgumentError,
    );
  });

  test('mode follows whether an api key is set', () {
    final baseUrl = Uri.parse('https://api.example.test');

    final direct = ProviderConfig(
      baseUrl: baseUrl,
      model: 'demo-model',
      apiKey: 'sk-test',
    );
    final proxy = ProviderConfig(
      baseUrl: baseUrl,
      model: 'demo-model',
      tokenProvider: token,
    );
    final neither = ProviderConfig(baseUrl: baseUrl, model: 'demo-model');

    expect(direct.mode, ProviderMode.direct);
    expect(proxy.mode, ProviderMode.proxy);
    expect(neither.mode, ProviderMode.proxy);
  });

  test('both-set error names the direct and proxy factories', () {
    final baseUrl = Uri.parse('https://api.example.test');

    expect(
      () => ProviderConfig(
        baseUrl: baseUrl,
        model: 'demo-model',
        apiKey: 'sk-test',
        tokenProvider: token,
      ),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message.toString(),
          'message',
          allOf(
            contains('ProviderConfig.proxy'),
            contains('ProviderConfig.direct'),
          ),
        ),
      ),
    );
  });

  test('each factory accepts only its own credential', () {
    // Compile-time shape. Kept commented so this file still analyzes.
    // Correct usage:
    // ProviderConfig.direct(
    //   baseUrl: Uri.parse('https://api.example.test'),
    //   model: 'demo-model',
    //   apiKey: 'sk-test',
    // );
    // ProviderConfig.proxy(
    //   baseUrl: Uri.parse('https://api.example.test'),
    //   model: 'demo-model',
    //   tokenProvider: token,
    // );
    // These do not compile: direct has no token callback, proxy has no key.
    // ProviderConfig.direct(
    //   baseUrl: Uri.parse('https://api.example.test'),
    //   model: 'demo-model',
    //   apiKey: 'sk-test',
    //   tokenProvider: token,
    // );
    // ProviderConfig.proxy(
    //   baseUrl: Uri.parse('https://api.example.test'),
    //   model: 'demo-model',
    //   apiKey: 'sk-test',
    //   tokenProvider: token,
    // );

    final direct = ProviderConfig.direct(
      baseUrl: Uri.parse('https://api.example.test'),
      model: 'demo-model',
      apiKey: 'sk-test',
    );
    final proxy = ProviderConfig.proxy(
      baseUrl: Uri.parse('https://api.example.test'),
      model: 'demo-model',
      tokenProvider: token,
    );

    expect(direct.apiKey, 'sk-test');
    expect(direct.tokenProvider, isNull);
    expect(direct.refreshToken, isNull);
    expect(proxy.apiKey, isNull);
    expect(proxy.tokenProvider, isNotNull);
  });
}

/// An [ArgumentError] whose message contains [text] and whose whole text
/// does not show [tokenText], the value the token provider hands out.
Matcher _refusalSaying(String text, String tokenText) {
  return throwsA(
    isA<ArgumentError>()
        .having((error) => error.message.toString(), 'message', contains(text))
        .having(
          (error) => error.toString(),
          'text',
          isNot(contains(tokenText)),
        ),
  );
}
