import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_core/src/loop/history_summary.dart';
import 'package:test/test.dart';

import 'support/proxy_fixtures.dart';

const _directBase = 'https://api.example.test/v1';
const _proxyBase = 'https://proxy.example.test/v1';
const _defaultLimit = 4096;

class _Rig {
  _Rig(this.client, this.provider);

  final RecordingClient client;
  final OpenAiCompatibleProvider provider;

  List<Map<String, Object?>> get bodies => [
    for (final request in client.requests)
      jsonDecode(request.body) as Map<String, Object?>,
  ];
}

http.StreamedResponse _okResponse({
  required bool streamed,
  String text = 'ok',
}) {
  if (streamed) {
    return http.StreamedResponse(
      Stream<List<int>>.value(
        utf8.encode(
          'data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': text},
                'finish_reason': 'stop',
              },
            ],
          })}\n\ndata: [DONE]\n\n',
        ),
      ),
      200,
      headers: const {'content-type': 'text/event-stream'},
    );
  }
  return http.StreamedResponse(
    Stream<List<int>>.value(
      utf8.encode(
        jsonEncode({
          'choices': [
            {
              'finish_reason': 'stop',
              'message': {'content': text},
            },
          ],
        }),
      ),
    ),
    200,
    headers: const {'content-type': 'application/json'},
  );
}

http.StreamedResponse _refusedResponse() {
  return http.StreamedResponse(
    Stream<List<int>>.value(
      utf8.encode(
        jsonEncode({
          'error': {
            'code': 'request_too_large',
            'type': 'invalid_request',
            'message': 'too large',
          },
        }),
      ),
    ),
    413,
    headers: const {'content-type': 'application/json'},
  );
}

_Rig _rig({
  required bool proxy,
  required bool streamed,
  required List<http.StreamedResponse Function()> responses,
}) {
  var index = 0;
  final client = RecordingClient.streaming((request, bodyStream) async {
    await bodyStream.drain<void>();
    if (index >= responses.length) {
      throw StateError('unexpected request ${index + 1}');
    }
    return responses[index++]();
  });
  final provider = OpenAiCompatibleProvider(
    proxy
        ? ProviderConfig.proxy(
            baseUrl: Uri.parse(_proxyBase),
            model: 'demo-model',
            tokenProvider: () async => 'test-token',
          )
        : ProviderConfig.direct(
            baseUrl: Uri.parse(_directBase),
            model: 'demo-model',
            apiKey: 'test-key',
          ),
    client: client,
    warningSink: (_) {},
  );
  return _Rig(client, provider);
}

AgentConversation _conversation(
  AgentProvider provider, {
  AgentLimits limits = const AgentLimits(),
  BudgetGuard? budget,
  CostControls? costControls,
}) {
  return AgentConversation(
    provider: provider,
    tools: AgentToolRegistry(),
    isAuthenticated: () => true,
    limits: limits,
    budget: budget,
    costControls: costControls,
  );
}

Future<TurnResult> _send(
  AgentConversation conversation, {
  required bool streamed,
  String text = 'hello',
}) async {
  if (!streamed) return conversation.send(text);
  final events = await conversation.sendStream(text).toList();
  return events.whereType<TurnFinished>().single.result;
}

/// A class of an app that only implements the interface.
class _AppLimits implements AgentLimits {
  const _AppLimits(this.maxResponseTokens);

  @override
  final int maxResponseTokens;

  @override
  int get maxSteps => 5;
}

Future<void> _settle(int expectedRequests, _Rig rig) async {
  for (
    var i = 0;
    i < 1000 && rig.client.requests.length < expectedRequests;
    i++
  ) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('chat request max_tokens', () {
    for (final streamed in [false, true]) {
      for (final proxy in [false, true]) {
        for (final limit in [null, 777, _defaultLimit]) {
          final label = [
            proxy ? 'proxy' : 'direct',
            streamed ? 'streamed' : 'not streamed',
            limit == null ? 'no limit' : 'limit $limit',
          ].join(', ');
          test(label, () async {
            final rig = _rig(
              proxy: proxy,
              streamed: streamed,
              responses: [() => _okResponse(streamed: streamed)],
            );
            final conversation = _conversation(
              rig.provider,
              limits: limit == null
                  ? const AgentLimits()
                  : AgentLimits(maxResponseTokens: limit),
            );

            final result = await _send(conversation, streamed: streamed);

            expect(result.stopReason, TurnStopReason.completed);
            final body = rig.bodies.single;
            if (proxy && limit == null) {
              expect(body.containsKey('max_tokens'), isFalse);
            } else {
              expect(body['max_tokens'], limit ?? _defaultLimit);
            }
          });
        }
      }
    }
  });

  group('a ModelRequest built by the app keeps its maxTokens', () {
    for (final proxy in [false, true]) {
      for (final streamed in [false, true]) {
        test('${proxy ? 'proxy' : 'direct'}, '
            '${streamed ? 'streamed' : 'not streamed'}', () async {
          final rig = _rig(
            proxy: proxy,
            streamed: streamed,
            responses: [() => _okResponse(streamed: streamed)],
          );
          final request = ModelRequest(
            history: const [Message(role: MessageRole.user, content: 'hi')],
            maxTokens: 123,
          );

          if (streamed) {
            await rig.provider.completeStream(request).toList();
          } else {
            await rig.provider.complete(request);
          }

          expect(rig.bodies.single['max_tokens'], 123);
        });
      }
    }
  });

  group('summary request max_tokens', () {
    for (final proxy in [false, true]) {
      test('${proxy ? 'proxy' : 'direct'} mode sends 1024', () async {
        final rig = _rig(
          proxy: proxy,
          streamed: false,
          responses: [() => _okResponse(streamed: false, text: 'summary')],
        );

        await rig.provider.complete(
          summaryRequest(summarySoFar: '', folded: const []),
        );

        expect(rig.bodies.single['max_tokens'], summaryMaxTokens);
      });
    }

    test(
      'the conversation writes its summary with 1024 in proxy mode',
      () async {
        final responses = [
          for (var i = 0; i < 4; i++) () => _okResponse(streamed: false),
          () => _okResponse(streamed: false, text: 'summary'),
        ];
        final rig = _rig(proxy: true, streamed: false, responses: responses);
        final conversation = _conversation(
          rig.provider,
          costControls: const CostControls(
            history: HistoryPolicy(
              maxTokens: 400,
              olderTurns: OlderTurns.summarize,
            ),
          ),
        );

        for (var i = 0; i < 4; i++) {
          await conversation.send('U$i${'p' * 296}');
        }
        await _settle(5, rig);

        expect(rig.bodies, hasLength(5));
        for (final chat in rig.bodies.take(4)) {
          expect(chat.containsKey('max_tokens'), isFalse);
        }
        final summary = rig.bodies.last;
        final messages = summary['messages'] as List<Object?>;
        final system = messages.first as Map<String, Object?>;
        expect(system['content'], summaryInstructions);
        expect(summary['max_tokens'], summaryMaxTokens);
      },
    );
  });

  test(
    'a class that implements AgentLimits is treated as having set it',
    () async {
      final rig = _rig(
        proxy: true,
        streamed: false,
        responses: [() => _okResponse(streamed: false)],
      );
      final conversation = _conversation(
        rig.provider,
        limits: const _AppLimits(2048),
      );

      final result = await conversation.send('hello');

      expect(result.stopReason, TurnStopReason.completed);
      expect(rig.bodies.single['max_tokens'], 2048);
    },
  );

  group(
    'with a ConversationBudgetGuard and no limit the projection uses 4096',
    () {
      const pricing = Pricing(
        inputPerMillionTokens: 0,
        outputPerMillionTokens: 1000000,
      );

      for (final proxy in [false, true]) {
        final label = proxy ? 'proxy' : 'direct';

        test('$label: 4096 is projected and blocks a 2000 budget', () async {
          final rig = _rig(
            proxy: proxy,
            streamed: false,
            responses: [() => _okResponse(streamed: false)],
          );
          final conversation = _conversation(
            rig.provider,
            budget: ConversationBudgetGuard(2000, pricing),
          );

          final result = await conversation.send('hello');

          expect(result.stopReason, TurnStopReason.budgetExceeded);
          expect(rig.client.requests, isEmpty);
        });

        test('$label: an explicit 1024 limit fits the same budget', () async {
          final rig = _rig(
            proxy: proxy,
            streamed: false,
            responses: [() => _okResponse(streamed: false)],
          );
          final conversation = _conversation(
            rig.provider,
            limits: const AgentLimits(maxResponseTokens: 1024),
            budget: ConversationBudgetGuard(2000, pricing),
          );

          final result = await conversation.send('hello');

          expect(result.stopReason, TurnStopReason.completed);
          expect(rig.client.requests, hasLength(1));
        });
      }
    },
  );

  group('413 retry in proxy mode without a limit', () {
    for (final streamed in [false, true]) {
      test(streamed ? 'streamed' : 'not streamed', () async {
        final rig = _rig(
          proxy: true,
          streamed: streamed,
          responses: [
            for (var i = 0; i < 6; i++) () => _okResponse(streamed: streamed),
            _refusedResponse,
            () => _okResponse(streamed: streamed, text: 'recovered'),
          ],
        );
        final conversation = _conversation(rig.provider);

        for (var i = 0; i < 6; i++) {
          await _send(
            conversation,
            streamed: streamed,
            text: 'Question $i ${'q' * 2300}',
          );
        }
        final result = await _send(
          conversation,
          streamed: streamed,
          text: 'final',
        );

        expect(result.stopReason, TurnStopReason.completed);
        expect(rig.bodies, hasLength(8));
        for (final body in rig.bodies) {
          expect(body.containsKey('max_tokens'), isFalse);
        }
        final refusedChars = jsonEncode(rig.bodies[6]['messages']).length;
        final retryChars = jsonEncode(rig.bodies[7]['messages']).length;
        expect(retryChars, lessThan(refusedChars));
      });
    }
  });

  test('default limits still match the documented 4096', () {
    expect(const AgentLimits().maxResponseTokens, _defaultLimit);
  });
}
