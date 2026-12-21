import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

class _ScriptedProvider implements AgentProvider {
  _ScriptedProvider(this._steps);

  final List<Future<ModelResponse> Function()> _steps;

  final List<ModelRequest> requests = [];

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    requests.add(request);
    return _steps.removeAt(0)();
  }
}

AgentTool _tool(Object? Function() body) {
  return AgentTool(
    name: 'get_status',
    description: 'Look up a status',
    params: [ParamSpec.string('id', 'Identifier')],
    handler: (args, _) async => body(),
  );
}

AgentConversation _conversation(
  _ScriptedProvider provider, {
  CostControls? costControls,
}) {
  return AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()
      ..add(_tool(() => throw StateError('token=abc123 /var/secrets/db'))),
    isAuthenticated: () => true,
    costControls: costControls,
  );
}

const _defaultPayload = '{"error":"tool_execution_failed"}';

void main() {
  group('turn path', () {
    final errors = {
      'Exception': Exception('token=abc123 connect refused'),
      'Error': StateError('stack frame /var/host/secret.dart:42'),
      'String': 'raw host failure text token=abc123',
    };
    errors.forEach((label, thrown) {
      test('$label becomes the safe payload on the turn path', () async {
        final provider = _ScriptedProvider([
          () async => const ModelResponse(
            toolCalls: [
              ToolCall(
                id: 'call_1',
                name: 'get_status',
                argumentsJson: '{"id":"abc"}',
              ),
            ],
          ),
          () async => const ModelResponse(content: 'Done.'),
        ]);
        final conversation = _conversation(provider);

        final result = await conversation.send('Check abc');

        expect(result.finalText, 'Done.');
        // The tool message the model sees.
        final toolMessage = provider.requests[1].history
            .where((m) => m.role == MessageRole.tool)
            .single;
        expect(toolMessage.content, _defaultPayload);
        expect(toolMessage.content, isNot(contains('token=abc123')));
        expect(toolMessage.content, isNot(contains('StateError')));
        expect(toolMessage.content, isNot(contains('var/host')));
      });
    });

    test(
      'ActionOutcome.error still carries error.toString() for the host',
      () async {
        final provider = _ScriptedProvider([
          () async => const ModelResponse(
            toolCalls: [
              ToolCall(
                id: 'call_1',
                name: 'get_status',
                argumentsJson: '{"id":"abc"}',
              ),
            ],
          ),
          () async => const ModelResponse(content: 'Done.'),
        ]);
        final conversation = _conversation(provider);

        // Broadcast stream: subscribe before the turn starts.
        final failed = conversation.actionOutcomes.firstWhere(
          (outcome) => outcome.status == ActionStatus.failed,
        );
        await conversation.send('Check abc');

        final outcome = await failed;
        expect(outcome.status, ActionStatus.failed);
        expect(outcome.error, 'Bad state: token=abc123 /var/secrets/db');
      },
    );

    test('ToolExecutionFailed diagnostic reaches onDiagnostic', () async {
      final provider = _ScriptedProvider([
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
        ),
        () async => const ModelResponse(content: 'Done.'),
      ]);
      final diagnostics = <CostDiagnostic>[];
      final conversation = _conversation(
        provider,
        costControls: CostControls(onDiagnostic: diagnostics.add),
      );

      await conversation.send('Check abc');

      final tool = diagnostics.whereType<ToolExecutionFailed>().single;
      expect(tool.toolName, 'get_status');
      expect(tool.error, isA<StateError>());
    });

    test('custom errorSerializer output is sent instead', () async {
      final provider = _ScriptedProvider([
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
        ),
        () async => const ModelResponse(content: 'Done.'),
      ]);
      final conversation = _conversation(
        provider,
        costControls: CostControls(
          errorSerializer: (error) => {'hint': 'transient'},
        ),
      );

      await conversation.send('Check abc');

      final toolMessage = provider.requests[1].history
          .where((m) => m.role == MessageRole.tool)
          .single;
      expect(toolMessage.content, jsonEncode({'hint': 'transient'}));
    });

    test('throwing serializer falls back to the default payload', () async {
      final provider = _ScriptedProvider([
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
        ),
        () async => const ModelResponse(content: 'Done.'),
      ]);
      final conversation = _conversation(
        provider,
        costControls: CostControls(
          errorSerializer: (error) => throw StateError('serializer down'),
        ),
      );

      await conversation.send('Check abc');

      final toolMessage = provider.requests[1].history
          .where((m) => m.role == MessageRole.tool)
          .single;
      expect(toolMessage.content, _defaultPayload);
    });

    test(
      'non-encodable serializer output falls back to the default payload',
      () async {
        final provider = _ScriptedProvider([
          () async => const ModelResponse(
            toolCalls: [
              ToolCall(
                id: 'call_1',
                name: 'get_status',
                argumentsJson: '{"id":"abc"}',
              ),
            ],
          ),
          () async => const ModelResponse(content: 'Done.'),
        ]);
        final conversation = _conversation(
          provider,
          costControls: CostControls(errorSerializer: (error) => Object()),
        );

        await conversation.send('Check abc');

        final toolMessage = provider.requests[1].history
            .where((m) => m.role == MessageRole.tool)
            .single;
        expect(toolMessage.content, _defaultPayload);
      },
    );
  });

  group('direct (quick reply) path', () {
    final errors = {
      'Exception': Exception('token=abc123 connect refused'),
      'Error': StateError('stack frame /var/host/secret.dart:42'),
      'String': 'raw host failure text token=abc123',
    };
    errors.forEach((label, thrown) {
      test('$label becomes the safe payload on the direct path', () async {
        final provider = _ScriptedProvider([
          () async => const ModelResponse(content: 'Hi.'),
        ]);
        final diagnostics = <CostDiagnostic>[];
        final conversation = AgentConversation(
          provider: provider,
          tools: AgentToolRegistry()..add(_tool(() => throw thrown)),
          isAuthenticated: () => true,
          costControls: CostControls(onDiagnostic: diagnostics.add),
        );

        final events = await conversation.runActionStream('get_status', {
          'id': 'abc',
        }).toList();
        final outcome = events
            .whereType<ActionFinished>()
            .map((e) => e.outcome)
            .single;
        expect(outcome.status, ActionStatus.failed);
        // Host-facing text is unchanged.
        expect(outcome.error, thrown.toString());

        // The remembered tool content is what a later model turn would see.
        await conversation.send('Thanks');
        final toolMessage = provider.requests[0].history
            .where((m) => m.role == MessageRole.tool)
            .single;
        expect(toolMessage.content, _defaultPayload);
        expect(toolMessage.content, isNot(contains('token=abc123')));

        expect(
          diagnostics.whereType<ToolExecutionFailed>().single.toolName,
          'get_status',
        );
      });
    });

    test('custom errorSerializer output is sent on the direct path', () async {
      final provider = _ScriptedProvider([
        () async => const ModelResponse(content: 'Hi.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()..add(_tool(() => throw Exception('nope'))),
        isAuthenticated: () => true,
        costControls: CostControls(
          errorSerializer: (error) => {'hint': 'transient'},
        ),
      );

      await conversation.runActionStream('get_status', {'id': 'abc'}).toList();

      await conversation.send('Thanks');
      final toolMessage = provider.requests[0].history
          .where((m) => m.role == MessageRole.tool)
          .single;
      expect(toolMessage.content, jsonEncode({'hint': 'transient'}));
    });

    test('garbage serializer output falls back on the direct path', () async {
      final provider = _ScriptedProvider([
        () async => const ModelResponse(content: 'Hi.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()..add(_tool(() => throw Exception('nope'))),
        isAuthenticated: () => true,
        costControls: CostControls(errorSerializer: (error) => Object()),
      );

      await conversation.runActionStream('get_status', {'id': 'abc'}).toList();

      await conversation.send('Thanks');
      final toolMessage = provider.requests[0].history
          .where((m) => m.role == MessageRole.tool)
          .single;
      expect(toolMessage.content, _defaultPayload);
    });
  });

  group('result ceiling', () {
    // A host serializer payload far above any ceiling.
    final payload = {'message': 'x' * 20000};
    final encoded = jsonEncode(payload);

    String cutAt(int ceiling) =>
        '${encoded.substring(0, ceiling)}'
        '…[truncated ${encoded.length - ceiling} characters]';

    test('a long serializer payload is cut on the turn path', () async {
      const ceiling = 100;
      final provider = _ScriptedProvider([
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
        ),
        () async => const ModelResponse(content: 'Done.'),
      ]);
      final conversation = _conversation(
        provider,
        costControls: CostControls(
          defaultResultMaxChars: ceiling,
          errorSerializer: (error) => payload,
        ),
      );

      await conversation.send('Check abc');

      final toolMessage = provider.requests[1].history
          .where((m) => m.role == MessageRole.tool)
          .single;
      expect(toolMessage.content, cutAt(ceiling));
    });

    test('a long serializer payload is cut on the direct path', () async {
      const ceiling = 100;
      final provider = _ScriptedProvider([
        () async => const ModelResponse(content: 'Hi.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()..add(_tool(() => throw StateError('boom'))),
        isAuthenticated: () => true,
        costControls: CostControls(
          defaultResultMaxChars: ceiling,
          errorSerializer: (error) => payload,
        ),
      );

      await conversation.runActionStream('get_status', {'id': 'abc'}).toList();

      await conversation.send('Thanks');
      final toolMessage = provider.requests[0].history
          .where((m) => m.role == MessageRole.tool)
          .single;
      expect(toolMessage.content, cutAt(ceiling));
    });

    test('resultView.maxChars overrides the default ceiling', () async {
      const viewCeiling = 60;
      final provider = _ScriptedProvider([
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
        ),
        () async => const ModelResponse(content: 'Done.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            AgentTool(
              name: 'get_status',
              description: 'Look up a status',
              params: [ParamSpec.string('id', 'Identifier')],
              resultView: const ResultView(maxChars: viewCeiling),
              handler: (args, _) => throw StateError('boom'),
            ),
          ),
        isAuthenticated: () => true,
        costControls: CostControls(errorSerializer: (error) => payload),
      );

      await conversation.send('Check abc');

      final toolMessage = provider.requests[1].history
          .where((m) => m.role == MessageRole.tool)
          .single;
      expect(toolMessage.content, cutAt(viewCeiling));
    });

    test('resultView.maxChars applies over a different default', () async {
      const viewCeiling = 120;
      final provider = _ScriptedProvider([
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
        ),
        () async => const ModelResponse(content: 'Done.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            AgentTool(
              name: 'get_status',
              description: 'Look up a status',
              params: [ParamSpec.string('id', 'Identifier')],
              resultView: const ResultView(maxChars: viewCeiling),
              handler: (args, _) => throw StateError('boom'),
            ),
          ),
        isAuthenticated: () => true,
        costControls: CostControls(
          defaultResultMaxChars: 50,
          errorSerializer: (error) => payload,
        ),
      );

      await conversation.send('Check abc');

      final toolMessage = provider.requests[1].history
          .where((m) => m.role == MessageRole.tool)
          .single;
      expect(toolMessage.content, cutAt(viewCeiling));
    });

    test('a serializer payload that fits the ceiling is unchanged', () async {
      final small = {'hint': 'transient'};
      final provider = _ScriptedProvider([
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
        ),
        () async => const ModelResponse(content: 'Done.'),
      ]);
      final conversation = _conversation(
        provider,
        costControls: CostControls(
          defaultResultMaxChars: 20000,
          errorSerializer: (error) => small,
        ),
      );

      await conversation.send('Check abc');

      final toolMessage = provider.requests[1].history
          .where((m) => m.role == MessageRole.tool)
          .single;
      expect(toolMessage.content, jsonEncode(small));
    });

    test('ActionOutcome.error still carries the full error text', () async {
      const ceiling = 100;
      final provider = _ScriptedProvider([
        () async => const ModelResponse(content: 'Hi.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()..add(_tool(() => throw StateError('boom'))),
        isAuthenticated: () => true,
        costControls: CostControls(
          defaultResultMaxChars: ceiling,
          errorSerializer: (error) => payload,
        ),
      );
      final failed = conversation.actionOutcomes.firstWhere(
        (outcome) => outcome.status == ActionStatus.failed,
      );

      await conversation.runActionStream('get_status', {'id': 'abc'}).toList();

      final outcome = await failed;
      expect(outcome.error, StateError('boom').toString());
    });

    test('the default payload is never cut (turn path)', () async {
      final provider = _ScriptedProvider([
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
        ),
        () async => const ModelResponse(content: 'Done.'),
      ]);
      final conversation = _conversation(
        provider,
        costControls: CostControls(defaultResultMaxChars: 10),
      );

      await conversation.send('Check abc');

      final toolMessage = provider.requests[1].history
          .where((m) => m.role == MessageRole.tool)
          .single;
      expect(toolMessage.content, _defaultPayload);
    });

    test('the default payload is never cut (direct path)', () async {
      final provider = _ScriptedProvider([
        () async => const ModelResponse(content: 'Hi.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()..add(_tool(() => throw StateError('boom'))),
        isAuthenticated: () => true,
        costControls: CostControls(
          defaultResultMaxChars: 10,
          errorSerializer: (error) => throw StateError('serializer down'),
        ),
      );

      await conversation.runActionStream('get_status', {'id': 'abc'}).toList();

      await conversation.send('Thanks');
      final toolMessage = provider.requests[0].history
          .where((m) => m.role == MessageRole.tool)
          .single;
      expect(toolMessage.content, _defaultPayload);
    });
  });
}
