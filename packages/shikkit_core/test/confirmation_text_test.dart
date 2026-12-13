import 'dart:async';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_provider.dart';
import 'support/scripted_streaming_provider.dart' hide ScriptedProvider;

AgentTool submitOrder({String? confirmationText}) {
  return AgentTool(
    name: 'submit_order',
    description: 'Submit a request for one item.',
    params: [ParamSpec.string('id', 'Item id.')],
    risk: Risk.critical,
    confirmationText: confirmationText,
    handler: (args, _) async => {'submitted': true},
  );
}

void main() {
  test('a manual tool carries its buyer text onto the request', () async {
    ConfirmationRequest? seen;
    final provider = ScriptedProvider([
      ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call_1',
            name: 'submit_order',
            argumentsJson: '{"id":"a"}',
          ),
        ],
        finishReason: 'tool_calls',
      ),
      const ModelResponse(content: 'Done.', finishReason: 'stop'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(submitOrder(confirmationText: 'Place your order.')),
      isAuthenticated: () => true,
      onConfirm: (request) async {
        seen = request;
        return true;
      },
    );

    await conversation.send('Submit a');

    expect(seen, isNotNull);
    expect(seen!.confirmationText, 'Place your order.');
    expect(
      seen!.description,
      'Submit a request for one item.',
      reason: 'description stays the model-facing text',
    );
  });

  test(
    'a tool without buyer text gives a null request confirmationText',
    () async {
      ConfirmationRequest? seen;
      final provider = ScriptedProvider([
        ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'submit_order',
              argumentsJson: '{"id":"a"}',
            ),
          ],
          finishReason: 'tool_calls',
        ),
        const ModelResponse(content: 'Done.', finishReason: 'stop'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()..add(submitOrder()),
        isAuthenticated: () => true,
        onConfirm: (request) async {
          seen = request;
          return true;
        },
      );

      await conversation.send('Submit a');

      expect(seen, isNotNull);
      expect(seen!.confirmationText, isNull);
    },
  );

  test(
    'the stream path carries the buyer text on ConfirmationRequested',
    () async {
      final provider = ScriptedStreamingProvider([
        ScriptedStreamResponse(
          response: ModelResponse(
            toolCalls: [
              ToolCall(
                id: 'call_1',
                name: 'submit_order',
                argumentsJson: '{"id":"a"}',
              ),
            ],
            finishReason: 'tool_calls',
          ),
        ),
        const ScriptedStreamResponse(
          response: ModelResponse(content: 'Done.', finishReason: 'stop'),
        ),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(submitOrder(confirmationText: 'Place your order.')),
        isAuthenticated: () => true,
      );

      final requested = Completer<ConfirmationRequested>();
      final subscription = conversation.sendStream('Submit a').listen((event) {
        if (event is ConfirmationRequested && !requested.isCompleted) {
          requested.complete(event);
        }
      });
      final confirmation = await requested.future;
      expect(confirmation.request.confirmationText, 'Place your order.');
      expect(
        confirmation.request.description,
        'Submit a request for one item.',
      );
      confirmation.decision.approve();
      await subscription.asFuture<void>();
    },
  );

  test('copyWith keeps the buyer text', () {
    final tool = submitOrder(confirmationText: 'Place your order.');
    final copy = tool.copyWith(resultMapper: (result) => result);
    expect(copy.confirmationText, 'Place your order.');
  });

  test(
    'a read tool with buyer text runs with no confirmation and no error',
    () async {
      var runs = 0;
      var confirmCalls = 0;
      final provider = ScriptedProvider([
        ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'get_status',
              argumentsJson: '{"id":"a"}',
            ),
          ],
          finishReason: 'tool_calls',
        ),
        const ModelResponse(content: 'Done.', finishReason: 'stop'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            AgentTool(
              name: 'get_status',
              description: 'Look up the status of one item.',
              params: [ParamSpec.string('id', 'Item id.')],
              risk: Risk.read,
              confirmationText: 'Check your item status.',
              handler: (args, _) async {
                runs++;
                return {'status': 'ready'};
              },
            ),
          ),
        isAuthenticated: () => true,
        onConfirm: (request) async {
          confirmCalls++;
          return true;
        },
      );

      final result = await conversation.send('Check a');

      expect(confirmCalls, 0);
      expect(runs, 1);
      expect(result.stopReason, TurnStopReason.completed);
      expect(result.finalText, 'Done.');
    },
  );
}
