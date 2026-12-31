import 'package:shikkit_reference_backend/src/config.dart';
import 'package:test/test.dart';

void main() {
  test('defaults match the configuration table', () {
    final config = BackendConfig.fromEnvironment(_validEnv());

    expect(config.validate(), isEmpty);
    expect(config.maxRequestBytes, 262144);
    expect(config.maxOutputTokens, 4096);
    expect(config.maxInputTokens, 16000);
    expect(config.maxConcurrentPerUser, 2);
    expect(config.window, const Duration(hours: 24));
    expect(config.upstreamTimeout, const Duration(seconds: 45));
    expect(config.idleTimeout, const Duration(seconds: 30));
    expect(config.usageStore, 'memory');
    expect(config.environment, 'production');
    expect(config.port, 8080);
    expect(config.authMode, 'hs256');
    expect(config.upstreamBaseUrl, Uri.parse('https://api.openai.com/v1'));
    expect(config.providerApiKey, 'sk-secret-123');
    expect(config.model, 'gpt-test');
    expect(config.limitTokens, 1000);
  });

  test('explicit settings override defaults', () {
    final config = BackendConfig.fromEnvironment(
      _validEnv()
        ..['UPSTREAM_BASE_URL'] = 'http://127.0.0.1:9'
        ..['MAX_REQUEST_BYTES'] = '100'
        ..['MAX_OUTPUT_TOKENS'] = '32'
        ..['MAX_INPUT_TOKENS'] = '64'
        ..['MAX_CONCURRENT_PER_USER'] = '4'
        ..['LIMIT_WINDOW_HOURS'] = '1'
        ..['UPSTREAM_TIMEOUT_SECONDS'] = '12'
        ..['STREAM_IDLE_TIMEOUT_SECONDS'] = '7'
        ..['PORT'] = '9090'
        ..['ENVIRONMENT'] = 'development'
        ..['LIMIT_TOKENS'] = '50',
    );

    expect(config.validate(), isEmpty);
    expect(config.upstreamBaseUrl, Uri.parse('http://127.0.0.1:9'));
    expect(config.maxRequestBytes, 100);
    expect(config.maxOutputTokens, 32);
    expect(config.maxInputTokens, 64);
    expect(config.maxConcurrentPerUser, 4);
    expect(config.window, const Duration(hours: 1));
    expect(config.upstreamTimeout, const Duration(seconds: 12));
    expect(config.idleTimeout, const Duration(seconds: 7));
    expect(config.port, 9090);
    expect(config.environment, 'development');
    expect(config.limitTokens, 50);
  });

  test('jwks, custom, and development static auth are accepted', () {
    expect(BackendConfig.fromEnvironment(_jwksEnv()).validate(), isEmpty);
    expect(BackendConfig.fromEnvironment(_jwksEnv()).authMode, 'jwks');

    final custom = _validEnv()..['AUTH_MODE'] = 'custom';
    custom.remove('JWT_HS256_SECRET');
    expect(BackendConfig.fromEnvironment(custom).validate(), isEmpty);

    final devStatic = _validEnv()
      ..['AUTH_MODE'] = 'static'
      ..['ENVIRONMENT'] = 'development';
    devStatic.remove('JWT_HS256_SECRET');
    expect(BackendConfig.fromEnvironment(devStatic).validate(), isEmpty);
  });

  test('a file store with a path is accepted', () {
    final config = BackendConfig.fromEnvironment(
      _validEnv()
        ..['USAGE_STORE'] = 'file'
        ..['USAGE_STORE_PATH'] = '/tmp/usage.json',
    );

    expect(config.validate(), isEmpty);
    expect(config.usageStore, 'file');
    expect(config.usageStorePath, '/tmp/usage.json');
  });

  test('missing PROVIDER_API_KEY names that setting', () {
    final env = _validEnv()..remove('PROVIDER_API_KEY');
    expect(_errors(env), contains('PROVIDER_API_KEY'));
  });

  test('missing MODEL names that setting and does not echo the key', () {
    final env = _validEnv()..remove('MODEL');
    final text = _errors(env);
    expect(text, contains('MODEL'));
    expect(text.contains('sk-secret-123'), isFalse);
  });

  test('missing AUTH_MODE names that setting', () {
    final env = _validEnv()..remove('AUTH_MODE');
    expect(_errors(env), contains('AUTH_MODE'));
  });

  for (final setting in ['JWKS_URL', 'JWT_ISSUER', 'JWT_AUDIENCE']) {
    test('jwks mode missing $setting names that setting', () {
      final env = _jwksEnv()..remove(setting);
      expect(_errors(env), contains(setting));
    });
  }

  test('hs256 mode missing JWT_HS256_SECRET names that setting', () {
    final env = _validEnv()..remove('JWT_HS256_SECRET');
    expect(_errors(env), contains('JWT_HS256_SECRET'));
  });

  // CR-0015: the fixed library refuses short secrets at verification time,
  // so a short secret is refused at start-up with a message naming the
  // setting and the minimum (contracts/relay-token-verification.md).
  group('JWT_HS256_SECRET length (CR-0015)', () {
    test('a 31-byte secret is refused with the minimum-length message', () {
      final short = 'a' * 31;
      final text = _errors(_validEnv()..['JWT_HS256_SECRET'] = short);
      expect(text, contains('JWT_HS256_SECRET must be at least 32 bytes.'));
      expect(text.contains(short), isFalse);
    });

    test('a 32-byte secret is accepted', () {
      final config = BackendConfig.fromEnvironment(
        _validEnv()..['JWT_HS256_SECRET'] = 'a' * 32,
      );
      expect(config.validate(), isEmpty);
    });

    test('16 two-byte characters (32 UTF-8 bytes) are accepted', () {
      final config = BackendConfig.fromEnvironment(
        _validEnv()..['JWT_HS256_SECRET'] = 'é' * 16,
      );
      expect(config.validate(), isEmpty);
    });

    test('an empty secret keeps only the required message', () {
      final text = _errors(_validEnv()..['JWT_HS256_SECRET'] = '');
      expect(text, contains('JWT_HS256_SECRET is required.'));
      expect(text.contains('must be at least 32 bytes'), isFalse);
    });

    test('a short secret does not stop a jwks relay', () {
      final text = _errors(_jwksEnv()..['JWT_HS256_SECRET'] = 'a' * 31);
      expect(text, isEmpty);
    });
  });

  for (final value in ['0', '-2', '3.14', 'many', '']) {
    test('LIMIT_TOKENS=$value is not a positive integer', () {
      final env = _validEnv()..['LIMIT_TOKENS'] = value;
      final text = _errors(env);
      expect(text, contains('LIMIT_TOKENS'));
      expect(text.contains('sk-secret-123'), isFalse);
    });
  }

  test('missing LIMIT_TOKENS names that setting', () {
    final env = _validEnv()..remove('LIMIT_TOKENS');
    expect(_errors(env), contains('LIMIT_TOKENS'));
  });

  for (final setting in [
    'LIMIT_WINDOW_HOURS',
    'MAX_OUTPUT_TOKENS',
    'MAX_INPUT_TOKENS',
    'MAX_REQUEST_BYTES',
    'MAX_CONCURRENT_PER_USER',
    'UPSTREAM_TIMEOUT_SECONDS',
    'STREAM_IDLE_TIMEOUT_SECONDS',
  ]) {
    for (final value in ['0', '-1', '2.5', 'abc']) {
      test('$setting=$value is not a positive integer', () {
        final env = _validEnv()..[setting] = value;
        final text = _errors(env);
        expect(text, contains(setting));
        expect(text.contains('sk-secret-123'), isFalse);
      });
    }
  }

  test('static auth in production names AUTH_MODE', () {
    final env = _validEnv()
      ..['AUTH_MODE'] = 'static'
      ..['ENVIRONMENT'] = 'production';
    env.remove('JWT_HS256_SECRET');
    final text = _errors(env);
    expect(text, contains('AUTH_MODE'));
    expect(text, contains('static'));
    expect(text.contains('sk-secret-123'), isFalse);
  });

  test('file store without USAGE_STORE_PATH names that setting', () {
    final env = _validEnv()..['USAGE_STORE'] = 'file';
    expect(_errors(env), contains('USAGE_STORE_PATH'));
  });

  group('BASE_PATH (CR-0004)', () {
    test('unset, empty and "/" give no prefix', () {
      for (final value in [null, '', '/']) {
        final env = _validEnv();
        if (value != null) env['BASE_PATH'] = value;
        final config = BackendConfig.fromEnvironment(env);
        expect(config.validate(), isEmpty, reason: 'BASE_PATH=$value');
        expect(config.basePath, '', reason: 'BASE_PATH=$value');
      }
    });

    test('prefix is normalized to one leading slash, no trailing slash', () {
      for (final value in ['prefix/v1/', '/prefix/v1', ' /prefix/v1/ ']) {
        final config = BackendConfig.fromEnvironment(
          _validEnv()..['BASE_PATH'] = value,
        );
        expect(config.validate(), isEmpty, reason: 'BASE_PATH=$value');
        expect(config.basePath, '/prefix/v1', reason: 'BASE_PATH=$value');
      }
    });

    test('/v1 is kept as /v1', () {
      final config = BackendConfig.fromEnvironment(
        _validEnv()..['BASE_PATH'] = '/v1',
      );
      expect(config.validate(), isEmpty);
      expect(config.basePath, '/v1');
    });

    for (final value in [
      '/a//b',
      '/a/../b',
      '/a/./b',
      '/a b',
      '/a?x=1',
      '/a#f',
      '/a%2Fb',
      '/a*',
    ]) {
      test('BASE_PATH=$value is invalid and names the setting', () {
        final config = BackendConfig.fromEnvironment(
          _validEnv()..['BASE_PATH'] = value,
        );
        final text = config.validate().join('\n');
        expect(text, contains('BASE_PATH'), reason: value);
        expect(text.contains('sk-secret-123'), isFalse);
      });
    }

    test('banner contains the prefix only when set', () {
      final withPrefix = BackendConfig.fromEnvironment(
        _validEnv()..['BASE_PATH'] = '/prefix/v1',
      ).startupBanner();
      expect(withPrefix, contains('/prefix/v1'));

      final withoutPrefix = BackendConfig.fromEnvironment(
        _validEnv(),
      ).startupBanner();
      expect(withoutPrefix.contains('Base path'), isFalse);
    });
  });

  group('CORS_ALLOWED_ORIGINS (CR-0004)', () {
    test('unset and empty give no allowed origins', () {
      for (final value in [null, '', '  ']) {
        final env = _validEnv();
        if (value != null) env['CORS_ALLOWED_ORIGINS'] = value;
        final config = BackendConfig.fromEnvironment(env);
        expect(config.validate(), isEmpty, reason: 'value=$value');
        expect(config.corsAllowedOrigins, isEmpty, reason: 'value=$value');
      }
    });

    test('a single https origin is kept', () {
      final config = BackendConfig.fromEnvironment(
        _validEnv()..['CORS_ALLOWED_ORIGINS'] = 'https://app.example',
      );
      expect(config.validate(), isEmpty);
      expect(config.corsAllowedOrigins, {'https://app.example'});
    });

    test('entries are trimmed, normalized and empty ones ignored', () {
      final config = BackendConfig.fromEnvironment(
        _validEnv()
          ..['CORS_ALLOWED_ORIGINS'] =
              'HTTPS://App.Example:443, http://localhost:3000 ,',
      );
      expect(config.validate(), isEmpty);
      expect(config.corsAllowedOrigins, {
        'https://app.example',
        'http://localhost:3000',
      });
    });

    test('an explicit http default port is dropped', () {
      final config = BackendConfig.fromEnvironment(
        _validEnv()..['CORS_ALLOWED_ORIGINS'] = 'http://app.example:80',
      );
      expect(config.validate(), isEmpty);
      expect(config.corsAllowedOrigins, {'http://app.example'});
    });

    test('a non-default explicit port is kept, even :80 on https', () {
      final config = BackendConfig.fromEnvironment(
        _validEnv()..['CORS_ALLOWED_ORIGINS'] = 'https://app.example:80',
      );
      expect(config.validate(), isEmpty);
      expect(config.corsAllowedOrigins, {'https://app.example:80'});
    });

    test('one trailing slash is removed', () {
      final config = BackendConfig.fromEnvironment(
        _validEnv()..['CORS_ALLOWED_ORIGINS'] = 'https://app.example/',
      );
      expect(config.validate(), isEmpty);
      expect(config.corsAllowedOrigins, {'https://app.example'});
    });

    for (final value in [
      '*',
      'null',
      'app.example',
      'ftp://app.example',
      'https://app.example/path',
      'https://app.example//',
      'https://app.example?x=1',
      'https://user@app.example',
      'https://',
    ]) {
      test('CORS_ALLOWED_ORIGINS entry "$value" is invalid', () {
        final config = BackendConfig.fromEnvironment(
          _validEnv()..['CORS_ALLOWED_ORIGINS'] = value,
        );
        final text = config.validate().join('\n');
        expect(text, contains('CORS_ALLOWED_ORIGINS'), reason: value);
        expect(text.contains('sk-secret-123'), isFalse);
      });
    }

    test('banner names the origin count only when configured', () {
      final withOrigins = BackendConfig.fromEnvironment(
        _validEnv()..['CORS_ALLOWED_ORIGINS'] = 'https://app.example',
      ).startupBanner();
      expect(withOrigins, contains('Allowed origins: 1'));

      final without = BackendConfig.fromEnvironment(
        _validEnv(),
      ).startupBanner();
      expect(without.contains('Allowed origins'), isFalse);
    });
  });

  // CR-0006: an entry with a wildcard in its host is refused at startup
  // instead of starting and matching nothing, and an IPv6 origin is kept in
  // the bracketed form a browser sends (contracts/relay-preflight.md,
  // "Start-up").
  group('CORS_ALLOWED_ORIGINS wildcard and IPv6 (CR-0006)', () {
    for (final value in [
      'https://*.example.com',
      'http://*',
      'https://app.*.example',
      '*',
      'http://x/*',
    ]) {
      test('entry "$value" is refused and the message says no wildcard', () {
        final errors = BackendConfig.fromEnvironment(
          _validEnv()..['CORS_ALLOWED_ORIGINS'] = value,
        ).validate();
        expect(errors, isNotEmpty, reason: value);
        expect(
          errors.where(
            (message) =>
                message.contains('CORS_ALLOWED_ORIGINS') &&
                message.contains('no wildcard'),
          ),
          isNotEmpty,
          reason: value,
        );
      });
    }

    test('a long wildcard entry is echoed cut to at most 100 characters', () {
      final errors = BackendConfig.fromEnvironment(
        _validEnv()..['CORS_ALLOWED_ORIGINS'] = 'https://*.${'a' * 300}.com',
      ).validate();
      expect(errors, hasLength(1));
      const marker = 'Entry: ';
      final message = errors.single;
      expect(message, contains(marker));
      final echoed = message.substring(message.indexOf(marker) + marker.length);
      expect(echoed.length, lessThanOrEqualTo(100));
    });

    test('a valid list with one wildcard entry is still refused', () {
      final errors = BackendConfig.fromEnvironment(
        _validEnv()
          ..['CORS_ALLOWED_ORIGINS'] =
              'https://app.example, https://*.example.com',
      ).validate();
      expect(errors, hasLength(1));
      expect(errors.single, contains('CORS_ALLOWED_ORIGINS'));
      expect(errors.single, contains('no wildcard'));
    });

    for (final (value, expected) in [
      ('http://[::1]:3000', 'http://[::1]:3000'),
      ('HTTP://[::1]:3000', 'http://[::1]:3000'),
      ('http://[::1]:3000/', 'http://[::1]:3000'),
      ('http://[::1]:80', 'http://[::1]'),
      ('https://[2001:db8::1]:8443', 'https://[2001:db8::1]:8443'),
    ]) {
      test('entry "$value" is kept as $expected', () {
        final config = BackendConfig.fromEnvironment(
          _validEnv()..['CORS_ALLOWED_ORIGINS'] = value,
        );
        expect(config.validate(), isEmpty, reason: value);
        expect(config.corsAllowedOrigins, {expected}, reason: value);
      });
    }
  });

  test(
    'startup banner for memory stores states the caveat and hides the key',
    () {
      final config = BackendConfig.fromEnvironment(_validEnv());
      final banner = config.startupBanner();

      expect(banner.toLowerCase(), contains('memory'));
      expect(banner.toLowerCase(), contains('restart'));
      expect(banner.toLowerCase(), contains('per instance'));
      expect(banner.contains('sk-secret-123'), isFalse);
      expect(config.validate().join('\n').contains('sk-secret-123'), isFalse);
    },
  );

  group('turn grace (CR-0024)', () {
    test('without settings the defaults are 4 calls in 120 seconds', () {
      final config = BackendConfig.fromEnvironment(_validEnv());
      expect(config.validate(), isEmpty);
      expect(config.turnGraceCalls, 4);
      expect(config.turnGraceWindow, const Duration(seconds: 120));
    });

    test('TURN_GRACE_CALLS and TURN_GRACE_SECONDS are applied', () {
      final config = BackendConfig.fromEnvironment(
        _validEnv()
          ..['TURN_GRACE_CALLS'] = '7'
          ..['TURN_GRACE_SECONDS'] = '30',
      );
      expect(config.validate(), isEmpty);
      expect(config.turnGraceCalls, 7);
      expect(config.turnGraceWindow, const Duration(seconds: 30));
    });

    test('TURN_GRACE_CALLS=0 is valid and turns grace off', () {
      final config = BackendConfig.fromEnvironment(
        _validEnv()..['TURN_GRACE_CALLS'] = '0',
      );
      expect(config.validate(), isEmpty);
      expect(config.turnGraceCalls, 0);
    });

    for (final value in ['-1', 'abc']) {
      test('TURN_GRACE_CALLS=$value names the setting', () {
        final text = _errors(_validEnv()..['TURN_GRACE_CALLS'] = value);
        expect(
          text,
          contains('TURN_GRACE_CALLS must be a non-negative integer.'),
        );
      });
    }

    for (final value in ['0', '-1', 'abc']) {
      test('TURN_GRACE_SECONDS=$value names the setting', () {
        final text = _errors(_validEnv()..['TURN_GRACE_SECONDS'] = value);
        expect(
          text,
          contains('TURN_GRACE_SECONDS must be a positive integer.'),
        );
      });
    }
  });

  group('content logging settings', () {
    const settings = {
      'LOG_MESSAGES': 'logMessages',
      'LOG_ACTION_CONTENT': 'logActionContent',
    };

    for (final setting in settings.keys) {
      test('$setting is off when unset', () {
        final config = BackendConfig.fromEnvironment(_validEnv());
        expect(config.validate(), isEmpty);
        expect(_settingValue(config, setting), isFalse);
      });

      test('$setting=on is on', () {
        final config = BackendConfig.fromEnvironment(
          _validEnv()..[setting] = 'on',
        );
        expect(config.validate(), isEmpty);
        expect(_settingValue(config, setting), isTrue);
      });

      test('$setting=off is off', () {
        final config = BackendConfig.fromEnvironment(
          _validEnv()..[setting] = 'off',
        );
        expect(config.validate(), isEmpty);
        expect(_settingValue(config, setting), isFalse);
      });

      for (final value in ['yes', 'ON', 'true', ' on', '']) {
        test('$setting=$value is refused and names the setting', () {
          final config = BackendConfig.fromEnvironment(
            _validEnv()..[setting] = value,
          );
          expect(config.validate(), contains('$setting must be on or off.'));
          expect(_settingValue(config, setting), isFalse);
        });
      }
    }

    test('neither setting turns on the other', () {
      final messages = BackendConfig.fromEnvironment(
        _validEnv()..['LOG_MESSAGES'] = 'on',
      );
      expect(messages.validate(), isEmpty);
      expect(messages.logMessages, isTrue);
      expect(messages.logActionContent, isFalse);

      final actions = BackendConfig.fromEnvironment(
        _validEnv()..['LOG_ACTION_CONTENT'] = 'on',
      );
      expect(actions.validate(), isEmpty);
      expect(actions.logMessages, isFalse);
      expect(actions.logActionContent, isTrue);
    });

    test('banner names each setting only when it is on', () {
      const messageLine = 'Message text is logged (LOG_MESSAGES=on).';
      const actionLine = 'Action content is logged (LOG_ACTION_CONTENT=on).';

      final off = BackendConfig.fromEnvironment(_validEnv()).startupBanner();
      expect(off.contains(messageLine), isFalse);
      expect(off.contains(actionLine), isFalse);

      final messages = BackendConfig.fromEnvironment(
        _validEnv()..['LOG_MESSAGES'] = 'on',
      ).startupBanner();
      expect(messages.contains(messageLine), isTrue);
      expect(messages.contains(actionLine), isFalse);

      final actions = BackendConfig.fromEnvironment(
        _validEnv()..['LOG_ACTION_CONTENT'] = 'on',
      ).startupBanner();
      expect(actions.contains(messageLine), isFalse);
      expect(actions.contains(actionLine), isTrue);

      final both = BackendConfig.fromEnvironment(
        _validEnv()
          ..['LOG_MESSAGES'] = 'on'
          ..['LOG_ACTION_CONTENT'] = 'on',
      ).startupBanner();
      expect(both.contains(messageLine), isTrue);
      expect(both.contains(actionLine), isTrue);
    });
  });

  group('REASONING_EFFORT (CR-0046)', () {
    test('unset gives null, no errors and no banner line', () {
      final config = BackendConfig.fromEnvironment(_validEnv());
      expect(config.validate(), isEmpty);
      expect(config.reasoningEffort, isNull);
      expect(config.startupBanner().contains('Reasoning effort'), isFalse);
    });

    for (final value in [
      'none',
      'minimal',
      'low',
      'medium',
      'high',
      'xhigh',
      'max',
    ]) {
      test('$value is kept and named in the banner', () {
        final config = BackendConfig.fromEnvironment(
          _validEnv()..['REASONING_EFFORT'] = value,
        );
        expect(config.validate(), isEmpty);
        expect(config.reasoningEffort, value);
        expect(
          config.startupBanner(),
          contains('Reasoning effort $value (REASONING_EFFORT).'),
        );
      });
    }
  });

  group('OUTPUT_LIMIT_FIELD (CR-0046)', () {
    test('unset defaults to max_tokens with no errors', () {
      final config = BackendConfig.fromEnvironment(_validEnv());
      expect(config.validate(), isEmpty);
      expect(config.outputLimitField, 'max_tokens');
    });

    for (final value in ['max_tokens', 'max_completion_tokens']) {
      test('$value is kept with no errors', () {
        final config = BackendConfig.fromEnvironment(
          _validEnv()..['OUTPUT_LIMIT_FIELD'] = value,
        );
        expect(config.validate(), isEmpty);
        expect(config.outputLimitField, value);
      });
    }
  });

  for (final value in ['', 'Low', 'NONE', ' low', 'low ', 'off', 'ultra']) {
    test('REASONING_EFFORT="$value" is refused with the allowed list', () {
      final text = _errors(_validEnv()..['REASONING_EFFORT'] = value);
      expect(
        text,
        contains(
          'REASONING_EFFORT must be one of none, minimal, low, medium, '
          'high, xhigh, max.',
        ),
      );
      expect(text.contains('sk-secret-123'), isFalse);
    });
  }

  for (final value in ['', 'MAX_TOKENS', ' max_tokens', 'max_output_tokens']) {
    test('OUTPUT_LIMIT_FIELD="$value" is refused with the allowed list', () {
      final text = _errors(_validEnv()..['OUTPUT_LIMIT_FIELD'] = value);
      expect(
        text,
        contains(
          'OUTPUT_LIMIT_FIELD must be one of max_tokens, '
          'max_completion_tokens.',
        ),
      );
      expect(text.contains('sk-secret-123'), isFalse);
    });
  }
}

bool _settingValue(BackendConfig config, String setting) =>
    setting == 'LOG_MESSAGES' ? config.logMessages : config.logActionContent;

Map<String, String> _validEnv() {
  return {
    'PROVIDER_API_KEY': 'sk-secret-123',
    'MODEL': 'gpt-test',
    'AUTH_MODE': 'hs256',
    'JWT_HS256_SECRET': '0123456789abcdef0123456789abcdef',
    'LIMIT_TOKENS': '1000',
  };
}

Map<String, String> _jwksEnv() {
  return {
    'PROVIDER_API_KEY': 'sk-secret-123',
    'MODEL': 'gpt-test',
    'AUTH_MODE': 'jwks',
    'JWKS_URL': 'http://127.0.0.1:9/jwks.json',
    'JWT_ISSUER': 'https://issuer.test',
    'JWT_AUDIENCE': 'shikkit',
    'LIMIT_TOKENS': '1000',
  };
}

String _errors(Map<String, String> env) {
  return BackendConfig.fromEnvironment(env).validate().join('\n');
}
