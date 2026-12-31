import 'dart:convert';

import 'package:shikkit_reference_backend/src/wire/clamp.dart';
import 'package:test/test.dart';

void main() {
  const model = 'server-model';

  test('model is always replaced by the configured model', () {
    final result = _clamp({
      'model': 'client-model',
      'messages': [_user('hi')],
    }, maxOutputTokens: 1024);

    final clamped = _ok(result);
    expect(clamped.body['model'], model);
    expect(clamped.body.containsValue('client-model'), isFalse);
  });

  test('max_tokens is min(requested ?? cap, cap)', () {
    final omitted = _ok(
      _clamp({
        'model': 'client-model',
        'messages': [_user('hi')],
      }, maxOutputTokens: 64),
    );
    expect(omitted.body['max_tokens'], 64);

    final below = _ok(
      _clamp({
        'model': 'client-model',
        'messages': [_user('hi')],
        'max_tokens': 10,
      }, maxOutputTokens: 64),
    );
    expect(below.body['max_tokens'], 10);

    final above = _ok(
      _clamp({
        'model': 'client-model',
        'messages': [_user('hi')],
        'max_tokens': 5000,
      }, maxOutputTokens: 64),
    );
    expect(above.body['max_tokens'], 64);
  });

  test('with the 4096 default ceiling the client limit follows the table', () {
    final omitted = _ok(
      _clamp({
        'model': 'client-model',
        'messages': [_user('hi')],
      }, maxOutputTokens: 4096),
    );
    expect(omitted.body['max_tokens'], 4096);

    final below = _ok(
      _clamp({
        'model': 'client-model',
        'messages': [_user('hi')],
        'max_tokens': 1000,
      }, maxOutputTokens: 4096),
    );
    expect(below.body['max_tokens'], 1000);

    final above = _ok(
      _clamp({
        'model': 'client-model',
        'messages': [_user('hi')],
        'max_tokens': 5000,
      }, maxOutputTokens: 4096),
    );
    expect(above.body['max_tokens'], 4096);
  });

  test('only allow-listed chat fields are forwarded', () {
    final result = _ok(
      _clamp({
        'model': 'client-model',
        'messages': [_user('hi')],
        'tools': [
          {
            'type': 'function',
            'function': {'name': 'lookup'},
          },
        ],
        'tool_choice': 'auto',
        'max_tokens': 8,
        'stream': false,
        'temperature': 0.2,
        'user': 'end-user',
        'n': 3,
        'logit_bias': {'1': 2},
        'response_format': {'type': 'json_object'},
        'stream_options': {'include_usage': false},
      }, maxOutputTokens: 64),
    );

    expect(result.isStream, isFalse);
    expect(result.body.keys.toSet(), {
      'model',
      'messages',
      'tools',
      'tool_choice',
      'max_tokens',
      'stream',
      'temperature',
    });
    expect(result.body['tool_choice'], 'auto');
    expect(result.body['temperature'], 0.2);
    expect(result.body.containsKey('stream_options'), isFalse);
    expect(result.body.containsKey('user'), isFalse);
    expect(result.body.containsKey('n'), isFalse);
    expect(result.body.containsKey('logit_bias'), isFalse);
    expect(result.body.containsKey('response_format'), isFalse);
  });

  test('stream true forces include_usage and non-streaming omits it', () {
    final streaming = _ok(
      _clamp({
        'model': 'client-model',
        'messages': [_user('hi')],
        'stream': true,
        'stream_options': {'include_usage': false},
      }, maxOutputTokens: 32),
    );
    expect(streaming.isStream, isTrue);
    expect(streaming.body['stream'], isTrue);
    expect(streaming.body['stream_options'], {'include_usage': true});

    final plain = _ok(
      _clamp({
        'model': 'client-model',
        'messages': [_user('hi')],
      }, maxOutputTokens: 32),
    );
    expect(plain.isStream, isFalse);
    expect(plain.body.containsKey('stream_options'), isFalse);
  });

  test(
    'a body over maxRequestBytes is too_large, including multi-byte text',
    () {
      final raw = '{"messages":[{"role":"user","content":"é"}]}';
      final bytes = utf8.encode(raw).length;
      expect(bytes, raw.length + 1);

      expect(
        _clampRaw(raw, maxRequestBytes: bytes - 1).kind,
        ClampRefusalKind.tooLarge,
      );
      expect(
        clampChatRequest(
          raw,
          model: 'server-model',
          maxOutputTokens: 32,
          maxInputTokens: 1000,
          maxRequestBytes: bytes,
        ),
        isA<ClampedRequest>(),
      );

      final malformed = 'x' * 40;
      expect(
        _clampRaw(malformed, maxRequestBytes: 8).kind,
        ClampRefusalKind.tooLarge,
      );
    },
  );

  test(
    'estimated messages and tools characters ~/ 4 over the cap is too_large',
    () {
      final messages = [
        {'role': 'user', 'content': 'abcdefghijklmnopqrstuvwxyz012345'},
      ];
      final tools = [
        {
          'type': 'function',
          'function': {'name': 'lookup'},
        },
      ];
      // Estimate is jsonEncode(messages).length + jsonEncode(tools).length,
      // integer-divided by 4. Equal to the cap is allowed; one over is not.
      final chars = jsonEncode(messages).length + jsonEncode(tools).length;
      final estimate = chars ~/ 4;
      final raw = jsonEncode({
        'model': 'client-model',
        'messages': messages,
        'tools': tools,
      });

      expect(
        clampChatRequest(
          raw,
          model: 'server-model',
          maxOutputTokens: 32,
          maxInputTokens: estimate,
          maxRequestBytes: 262144,
        ),
        isA<ClampedRequest>(),
      );
      expect(
        _clampRaw(raw, maxInputTokens: estimate - 1).kind,
        ClampRefusalKind.tooLarge,
      );
    },
  );

  test(
    'malformed JSON, a non-object, and bad messages are invalid_request',
    () {
      expect(_clampRaw('{').kind, ClampRefusalKind.invalidRequest);
      expect(_clampRaw('[1, 2]').kind, ClampRefusalKind.invalidRequest);
      expect(_clampRaw('"hello"').kind, ClampRefusalKind.invalidRequest);
      expect(_clampRaw('null').kind, ClampRefusalKind.invalidRequest);
      expect(
        _clampRaw('{"temperature":0.2}').kind,
        ClampRefusalKind.invalidRequest,
      );
      expect(
        _clampRaw('{"messages":{"role":"user"}}').kind,
        ClampRefusalKind.invalidRequest,
      );
    },
  );

  group('reasoning_effort (CR-0046)', () {
    test('a relay effort is sent as the last key', () {
      for (final stream in [false, true]) {
        final result = _ok(
          clampChatRequest(
            jsonEncode({
              'model': 'client-model',
              'messages': [_user('hi')],
              if (stream) 'stream': true,
            }),
            model: model,
            maxOutputTokens: 64,
            maxInputTokens: 16000,
            maxRequestBytes: 262144,
            reasoningEffort: 'low',
          ),
        );

        expect(result.body['reasoning_effort'], 'low');
        final keys = result.body.keys.toList();
        expect(keys.last, 'reasoning_effort', reason: 'stream=$stream');
        if (stream) {
          expect(
            keys.indexOf('stream_options'),
            lessThan(keys.indexOf('reasoning_effort')),
          );
        }
      }
    });

    test('a client reasoning_effort is replaced by the relay setting', () {
      final result = _ok(
        clampChatRequest(
          jsonEncode({
            'model': 'client-model',
            'messages': [_user('hi')],
            'reasoning_effort': 'high',
          }),
          model: model,
          maxOutputTokens: 64,
          maxInputTokens: 16000,
          maxRequestBytes: 262144,
          reasoningEffort: 'low',
        ),
      );

      expect(result.body['reasoning_effort'], 'low');
    });

    test('without a relay setting no reasoning_effort is forwarded', () {
      for (final body in [
        {
          'model': 'client-model',
          'messages': [_user('hi')],
        },
        {
          'model': 'client-model',
          'messages': [_user('hi')],
          'reasoning_effort': 'high',
        },
      ]) {
        final result = _ok(
          clampChatRequest(
            jsonEncode(body),
            model: model,
            maxOutputTokens: 64,
            maxInputTokens: 16000,
            maxRequestBytes: 262144,
          ),
        );

        expect(result.body.containsKey('reasoning_effort'), isFalse);
      }
    });
  });

  group('output_limit_field (CR-0046)', () {
    test('max_completion_tokens carries the clamped limit only', () {
      for (final entry in <int?, int>{null: 64, 10: 10, 5000: 64}.entries) {
        final requested = entry.key;
        final result = _ok(
          clampChatRequest(
            jsonEncode({
              'model': 'client-model',
              'messages': [_user('hi')],
              if (requested != null) 'max_tokens': requested,
            }),
            model: model,
            maxOutputTokens: 64,
            maxInputTokens: 16000,
            maxRequestBytes: 262144,
            outputLimitField: 'max_completion_tokens',
          ),
        );

        expect(
          result.body['max_completion_tokens'],
          entry.value,
          reason: 'max_tokens=$requested',
        );
        expect(
          result.body.containsKey('max_tokens'),
          isFalse,
          reason: 'max_tokens=$requested',
        );
      }
    });

    test('a client max_completion_tokens is ignored under either choice', () {
      for (final field in ['max_tokens', 'max_completion_tokens']) {
        final result = _ok(
          clampChatRequest(
            jsonEncode({
              'model': 'client-model',
              'messages': [_user('hi')],
              'max_completion_tokens': 5000,
            }),
            model: model,
            maxOutputTokens: 64,
            maxInputTokens: 16000,
            maxRequestBytes: 262144,
            outputLimitField: field,
          ),
        );

        final other = field == 'max_tokens'
            ? 'max_completion_tokens'
            : 'max_tokens';
        expect(result.body[field], 64, reason: field);
        expect(result.body.containsKey(other), isFalse, reason: field);
        expect(
          result.body.containsKey('max_tokens') &&
              result.body.containsKey('max_completion_tokens'),
          isFalse,
          reason: field,
        );
      }
    });

    test('with neither setting, a streamed body keeps the same bytes', () {
      final result = _ok(
        clampChatRequest(
          jsonEncode({
            'model': 'client-model',
            'messages': [_user('hi')],
            'max_tokens': 5000,
            'tools': [
              {
                'type': 'function',
                'function': {'name': 'lookup'},
              },
            ],
            'tool_choice': 'auto',
            'stream': true,
            'temperature': 0.2,
          }),
          model: model,
          maxOutputTokens: 64,
          maxInputTokens: 16000,
          maxRequestBytes: 262144,
        ),
      );

      expect(
        jsonEncode(result.body),
        '{"model":"server-model","messages":[{"role":"user","content":"hi"}],'
        '"max_tokens":64,"tools":[{"type":"function","function":'
        '{"name":"lookup"}}],"tool_choice":"auto","stream":true,'
        '"temperature":0.2,"stream_options":{"include_usage":true}}',
      );
    });
  });
}

Map<String, Object?> _user(String content) => {
  'role': 'user',
  'content': content,
};

ClampResult _clamp(
  Map<String, Object?> body, {
  required int maxOutputTokens,
  int maxInputTokens = 16000,
  int maxRequestBytes = 262144,
}) {
  return clampChatRequest(
    jsonEncode(body),
    model: 'server-model',
    maxOutputTokens: maxOutputTokens,
    maxInputTokens: maxInputTokens,
    maxRequestBytes: maxRequestBytes,
  );
}

ClampRefusal _clampRaw(
  String raw, {
  int maxOutputTokens = 32,
  int maxInputTokens = 16000,
  int maxRequestBytes = 262144,
}) {
  final result = clampChatRequest(
    raw,
    model: 'server-model',
    maxOutputTokens: maxOutputTokens,
    maxInputTokens: maxInputTokens,
    maxRequestBytes: maxRequestBytes,
  );
  expect(result, isA<ClampRefusal>());
  return result as ClampRefusal;
}

ClampedRequest _ok(ClampResult result) {
  expect(result, isA<ClampedRequest>());
  return result as ClampedRequest;
}
