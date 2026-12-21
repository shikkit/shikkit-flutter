import 'dart:async';
import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_provider.dart';

/// The 8000-character result ceiling applies with or without cost controls,
/// for assistant-started and screen-started actions alike.
void main() {
  test('an oversized result is cut with the notice, model-started', () async {
    final value = 'x' * 8500;
    final provider = ScriptedProvider([
      ModelResponse(
        toolCalls: [
          const ToolCall(
            id: 'call_1',
            name: 'lookup_record',
            argumentsJson: '{}',
          ),
        ],
      ),
      const ModelResponse(content: 'Done.'),
    ]);
    final outcomes = <ActionOutcome>[];
    final conversation = _conversation(provider, handler: (args, ctx) => value);
    final subscription = conversation.actionOutcomes.listen(outcomes.add);
    addTearDown(subscription.cancel);

    await conversation.send('Go');

    final toolMessage = provider.requests[1].history[2];
    expect(toolMessage.role, MessageRole.tool);
    expect(toolMessage.content, _bounded(jsonEncode(value), 8000));
    expect(toolMessage.content, contains('…[truncated'));
    // The handler result itself stays whole.
    expect(outcomes.single.result, value);
  });

  test('an oversized result is cut with the notice, screen-started', () async {
    final value = 'y' * 9000;
    final provider = ScriptedProvider([const ModelResponse(content: 'ok')]);
    final conversation = _conversation(provider, handler: (args, ctx) => value);

    final events = await conversation
        .runActionStream('lookup_record', const {})
        .toList();
    final outcome = events.whereType<ActionFinished>().single.outcome;
    expect(outcome.status, ActionStatus.succeeded);
    expect(outcome.result, value);

    await conversation.send('next');
    final toolMessage = provider.requests.single.history
        .where((message) => message.role == MessageRole.tool)
        .single;
    expect(toolMessage.content, _bounded(jsonEncode(value), 8000));
    expect(toolMessage.content, contains('…[truncated'));
  });

  test('a larger or smaller ResultView.maxChars wins', () async {
    Future<String?> sentWith(ResultView? view) async {
      final value = 'z' * 8500;
      final provider = ScriptedProvider([
        ModelResponse(
          toolCalls: [
            const ToolCall(
              id: 'call_1',
              name: 'lookup_record',
              argumentsJson: '{}',
            ),
          ],
        ),
        const ModelResponse(content: 'Done.'),
      ]);
      final conversation = _conversation(
        provider,
        resultView: view,
        handler: (args, ctx) => value,
      );
      await conversation.send('Go');
      return provider.requests[1].history[2].content;
    }

    final full = jsonEncode('z' * 8500);
    expect(await sentWith(const ResultView(maxChars: 12000)), full);
    expect(
      await sentWith(const ResultView(maxChars: 500)),
      _bounded(full, 500),
    );
  });

  test('a custom error payload over the ceiling is cut (regression)', () async {
    final provider = ScriptedProvider([
      ModelResponse(
        toolCalls: [
          const ToolCall(
            id: 'call_1',
            name: 'lookup_record',
            argumentsJson: '{}',
          ),
        ],
      ),
      const ModelResponse(content: 'Done.'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'lookup_record',
            description: 'Look up a record',
            params: const [],
            handler: (args, ctx) => throw StateError('boom'),
          ),
        ),
      isAuthenticated: () => true,
      costControls: CostControls(
        errorSerializer: (error) => {'detail': 'd' * 9000},
      ),
    );

    await conversation.send('Go');

    final toolMessage = provider.requests[1].history[2];
    final payload = jsonEncode({'detail': 'd' * 9000});
    expect(toolMessage.content, _bounded(payload, 8000));
  });
}

AgentConversation _conversation(
  ScriptedProvider provider, {
  ResultView? resultView,
  required Object? Function(Map<String, Object?> args, Object ctx) handler,
}) {
  return AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'lookup_record',
          description: 'Look up a record',
          params: const [],
          resultView: resultView,
          handler: (args, ctx) => handler(args, ctx),
        ),
      ),
    isAuthenticated: () => true,
  );
}

String _bounded(String json, int maxChars) {
  if (json.length <= maxChars) return json;
  final omitted = json.length - maxChars;
  return '${json.substring(0, maxChars)}…[truncated $omitted characters]';
}
