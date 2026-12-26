import 'dart:convert';

import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/relay_session.dart';
import 'support/request_end.dart';

/// A provider that fails inside its reply, or accepts it and cannot finish.
/// The app gets the relay's own error and nothing of the provider's, an
/// empty reply is never shown as a success, and usage is counted as for a
/// reply that could not finish.
void main() {
  _brokenReplies();

  const streamRequest = _streamRequest;
  const chat = _chat;

  // The provider's error, which must reach neither the app nor the log.
  test(
    'text then a provider error gives the text and one relay error',
    () async {
      final session = await RelaySession.start(
        script: [
          UpstreamBehavior.sse(
            frames: [
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'hi'},
                  },
                ],
              }),
              _providerError,
            ],
            done: false,
          ),
        ],
      );
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: streamRequest,
        token: 'good',
      );

      expect(response.statusCode, 200);
      expect(response.body, contains('hi'));
      expect(_count(response.body, 'upstream_unavailable'), 1);
      expect(response.body, isNot(contains('[DONE]')));
      _expectNoProviderText(response.body);

      final outcome = session.outcomeFor(response);
      expect(outcome['status'], 200);
      expect(outcome, endedAs('failed', reason: 'reply_broken'));
      expect(outcome['estimated'], isTrue);
      expect(session.spy.recordCalls, 1);
      expect(session.spy.releaseCalls, 0);
      _expectNoProviderTextInLog(session);
    },
  );

  test(
    'a provider error as the first event costs nothing and frees the slot',
    () async {
      final session = await RelaySession.start(
        maxConcurrent: 1,
        script: [
          UpstreamBehavior.sse(frames: [_providerError]),
          _ok,
        ],
      );
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: streamRequest,
        token: 'good',
      );

      expect(response.statusCode, 200);
      expect(_count(response.body, 'upstream_unavailable'), 1);
      expect(response.body, isNot(contains('[DONE]')));
      _expectNoProviderText(response.body);
      expect(
        session.outcomeFor(response),
        endedAs('failed', reason: 'reply_broken'),
      );
      expect(session.spy.recordCalls, 0);
      expect(session.spy.releaseCalls, 1);
      _expectNoProviderTextInLog(session);

      // The same user can send at once, and gets a normal reply.
      final next = await session.post(
        '/chat/completions',
        body: chat,
        token: 'good',
      );
      expect(next.statusCode, 200, reason: next.body);
      expect(_content(next.body), 'ok');
    },
  );

  test(
    'text then a drop gives the text, one relay error and estimated usage',
    () async {
      final session = await RelaySession.start(
        script: [
          const DropUpstream(
            frames: [
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'hi'},
                  },
                ],
              }),
            ],
          ),
        ],
      );
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: streamRequest,
        token: 'good',
      );

      expect(response.statusCode, 200, reason: response.body);
      expect(response.body, contains('hi'));
      expect(_count(response.body, 'upstream_unavailable'), 1);
      expect(response.body, isNot(contains('[DONE]')));

      // Usage is counted as for any reply that broke after its text.
      final outcome = session.outcomeFor(response);
      expect(outcome, endedAs('failed', reason: 'reply_broken'));
      expect(outcome['estimated'], isTrue);
      expect(session.spy.recordCalls, 1);
      expect(session.spy.releaseCalls, 0);
    },
  );

  test('the usage chunk then a provider error records that usage', () async {
    final session = await RelaySession.start(
      script: [
        UpstreamBehavior.sse(
          frames: [
            const UpstreamFrame({
              'id': 'chatcmpl-fake',
              'object': 'chat.completion.chunk',
              'choices': <Object?>[],
              'usage': {'prompt_tokens': 9, 'completion_tokens': 4},
            }),
            _providerError,
          ],
          done: false,
        ),
      ],
    );
    addTearDown(session.close);

    final response = await session.post(
      '/chat/completions',
      body: streamRequest,
      token: 'good',
    );

    expect(response.statusCode, 200);
    expect(_count(response.body, 'upstream_unavailable'), 1);
    expect(response.body, isNot(contains('[DONE]')));
    _expectNoProviderText(response.body);

    final outcome = session.outcomeFor(response);
    expect(outcome, endedAs('failed', reason: 'reply_broken'));
    expect(outcome['estimated'], isFalse);
    expect(outcome['promptTokens'], 9);
    expect(outcome['completionTokens'], 4);
    expect(session.spy.recordCalls, 1);
    expect(session.spy.releaseCalls, 0);
    _expectNoProviderTextInLog(session);
  });

  test(
    'a non-streamed reply that carries an error is 503 and costs nothing',
    () async {
      final session = await RelaySession.start(
        script: [
          ErrorUpstream(
            200,
            body:
                '{"error":{"message":"SECRET_PROVIDER_TEXT"},'
                '"usage":{"prompt_tokens":1,"completion_tokens":1}}',
          ),
        ],
      );
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: chat,
        token: 'good',
      );

      expect(response.statusCode, 503, reason: response.body);
      expect(_errorCode(response.body), 'upstream_unavailable');
      _expectNoProviderText(response.body);
      final outcome = session.outcomeFor(response);
      expect(outcome['status'], 503);
      expect(outcome, endedAs('failed', reason: 'reply_broken'));
      expect(session.spy.recordCalls, 0);
      expect(session.spy.releaseCalls, 1);
      _expectNoProviderTextInLog(session);
    },
  );
}

/// A reply the provider accepted but could not finish before any data: the
/// app gets one relay error instead of an empty reply, the attempt costs
/// nothing, and the same user can send at once.
void _brokenReplies() {
  // Each case with the reason its record names: silence is the provider
  // not answering in time, any other break is a broken reply.
  final cases =
      <String, (UpstreamBehavior, Map<String, String>, String?, String)>{
        'a drop': (
          const DropUpstream(frames: []),
          const {},
          null,
          'reply_broken',
        ),
        'a clean close': (
          UpstreamBehavior.sse(frames: [], done: false),
          {},
          null,
          'reply_broken',
        ),
        'silence past the idle limit': (
          const HoldUpstream(frames: []),
          const {'STREAM_IDLE_TIMEOUT_SECONDS': '1'},
          null,
          'provider_timeout',
        ),
        'a keep-alive line, then a drop': (
          DropUpstream(frames: [UpstreamFrame(RawEvent(': ping\n\n'))]),
          const {},
          ': ping',
          'reply_broken',
        ),
      };
  for (final entry in cases.entries) {
    final (behavior, extraEnv, textBefore, reason) = entry.value;
    test('${entry.key} gives one relay error and frees the slot', () async {
      final session = await RelaySession.start(
        maxConcurrent: 1,
        extraEnv: extraEnv,
        script: [behavior, _ok],
      );
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: _streamRequest,
        token: 'good',
      );

      expect(response.statusCode, 200, reason: response.body);
      expect(_count(response.body, 'upstream_unavailable'), 1);
      expect(response.body, isNot(contains('[DONE]')));
      expect(response.body.contains('hi'), isFalse);
      if (textBefore != null) expect(response.body, contains(textBefore));

      // Nothing was sent, so nothing is counted and the slot goes back.
      final outcome = session.outcomeFor(response);
      expect(outcome['status'], 200);
      expect(outcome, endedAs('failed', reason: reason));
      expect(session.spy.recordCalls, 0);
      expect(session.spy.releaseCalls, 1);

      // The same user can send at once.
      final next = await session.post(
        '/chat/completions',
        body: _chat,
        token: 'good',
      );
      expect(next.statusCode, 200, reason: next.body);
      expect(_content(next.body), 'ok');
    });
  }
}

const _streamRequest =
    '{"model":"client-model","stream":true,'
    '"messages":[{"role":"user","content":"hi"}]}';
const _chat =
    '{"model":"client-model","stream":false,'
    '"messages":[{"role":"user","content":"hello"}]}';

/// How many times [needle] occurs in [text].
int _count(String text, String needle) => needle.allMatches(text).length;

/// The provider's error text and code, as they must never appear.
const _secrets = ['SECRET_PROVIDER_TEXT', 'secret_code'];

void _expectNoProviderText(String text) {
  for (final secret in _secrets) {
    expect(text.contains(secret), isFalse, reason: 'leaked: $secret');
  }
}

void _expectNoProviderTextInLog(RelaySession session) {
  expect(session.logs, isNotEmpty);
  for (final line in session.logs) {
    _expectNoProviderText(line);
  }
}

/// `error.code` of a JSON error body.
String _errorCode(String body) {
  final decoded = jsonDecode(body) as Map<String, Object?>;
  return (decoded['error'] as Map<String, Object?>)['code']! as String;
}

/// `choices[0].message.content` of a chat completion body.
String _content(String body) {
  final decoded = jsonDecode(body) as Map<String, Object?>;
  final choices = decoded['choices'] as List<Object?>;
  final message =
      (choices.single as Map<String, Object?>)['message']
          as Map<String, Object?>;
  return message['content']! as String;
}

/// The provider's error on the wire, as one frame.
const _providerErrorWire =
    'data: {"error":{"message":"SECRET_PROVIDER_TEXT",'
    '"code":"secret_code"}}\n\n';

/// The provider's error, which must reach neither the app nor the log.
final _providerError = UpstreamFrame(RawEvent(_providerErrorWire));

/// One scripted successful non-streaming reply.
const _ok = UpstreamBehavior.json(
  text: 'ok',
  promptTokens: 5,
  completionTokens: 3,
);
