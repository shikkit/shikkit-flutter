import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/relay_session.dart';
import 'support/request_end.dart';

/// CR-0006: a provider that sends the content of a stream, a finish reason
/// and its usage chunk, then closes the connection without `data: [DONE]`.
/// The client still gets a stream that ends with `[DONE]`, with no error
/// frame, and the usage is the provider's own.
void main() {
  const streamRequest =
      '{"model":"m","messages":[{"role":"user","content":"hi"}],"stream":true}';

  test(
    'a finished stream the provider closed without DONE ends with DONE',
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
              UpstreamFrame({
                'choices': [
                  {'delta': {}, 'finish_reason': 'stop'},
                ],
              }),
            ],
            promptTokens: 7,
            completionTokens: 3,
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
      final frames = response.body
          .split('\n\n')
          .where((frame) => frame.trim().isNotEmpty)
          .toList();
      expect(frames, isNotEmpty);
      expect(frames.last, 'data: [DONE]');
      expect(frames.where((frame) => frame.contains('[DONE]')), hasLength(1));
      expect(response.body, isNot(contains('upstream_unavailable')));

      final outcome = session.outcomeFor(response);
      expect(outcome['status'], 200);
      expect(outcome, endedAs('completed'));
      expect(outcome['estimated'], isFalse);
      expect(outcome['promptTokens'], 7);
      expect(outcome['completionTokens'], 3);
    },
  );
}
