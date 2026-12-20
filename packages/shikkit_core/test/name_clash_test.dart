import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart' as kit;
import 'package:shikkit_core/shikkit_core.dart' as core;
import 'package:test/test.dart';

import 'name_clash_actions.dart';
import 'name_clash_actions.shikkit.dart';
import 'name_clash_agent_tool_actions.shikkit.dart';
import 'name_clash_kit_risk_actions.shikkit.dart';
import 'name_clash_param_spec_actions.shikkit.dart';
import 'name_clash_risk_actions.shikkit.dart';

void main() {
  test('a value named like the kit enum arrives as the app enum', () async {
    final result = await _run('readRole', '{"role": "buyer"}');
    expect(result['role'], isA<MessageRole>());
    expect(result['role'], MessageRole.buyer);
  });

  test('a list of clashing names arrives in order as the app enum', () async {
    final result = await _run('readRoles', '{"roles": ["seller", "buyer"]}');
    expect(result['roles'], const [MessageRole.seller, MessageRole.buyer]);
  });

  test('tools beside a class named AgentTool register with the kit', () {
    final registry = core.AgentToolRegistry()
      ..addAll(nameClashAgentToolActionsAgentTools);
    expect(registry['pingAgentTool'], isNotNull);
    expect(registry.tools, hasLength(1));
  });

  test('tools beside a class named ParamSpec register with the kit', () {
    final registry = core.AgentToolRegistry()
      ..addAll(nameClashParamSpecActionsAgentTools);
    expect(registry['pingParamSpec'], isNotNull);
    expect(registry.tools, hasLength(1));
  });

  test('tools beside a class named Risk register with the kit', () {
    final registry = core.AgentToolRegistry()
      ..addAll(nameClashRiskActionsAgentTools);
    expect(registry['pingRisk'], isNotNull);
    expect(registry.tools, hasLength(1));
  });

  test('a re-exported kit risk arrives as the kit enum', () async {
    final result = await _run(
      'readRiskLevel',
      '{"risk": "write"}',
      nameClashKitRiskActionsAgentTools,
    );
    expect(result['risk'], kit.Risk.write);
  });

  test('a record named like the kit type arrives as the app record', () async {
    final result = await _run(
      'readMessage',
      '{"message": {"role": "buyer", "body": "Hello"}}',
    );
    final message = result['message'];
    expect(message, isA<Message>());
    expect((message as Message).body, 'Hello');
  });

  test(
    'a list of clashing records arrives in order as the app record',
    () async {
      final result = await _run(
        'readMessages',
        '{"messages": ['
            '{"role": "seller", "body": "One"},'
            '{"role": "buyer", "body": "Two"}]}',
      );
      final messages = result['messages'] as List<Message>;
      expect(messages, hasLength(2));
      expect(messages.map((message) => message.body), const ['One', 'Two']);
    },
  );

  test('a clashing enum works as a parameter and as a record field', () async {
    final parameter = await _run('readRole', '{"role": "buyer"}');
    expect(parameter['role'], MessageRole.buyer);

    final field = await _run(
      'readMessage',
      '{"message": {"role": "seller", "body": "Hi"}}',
    );
    expect((field['message'] as Message).role, MessageRole.seller);
  });
}

/// Calls a generated handler with decoded JSON arguments, as the loop does.
Future<Map<String, Object?>> _run(
  String name,
  String argumentsJson, [
  List<core.AgentTool>? tools,
]) async {
  final tool = (tools ?? nameClashActionsAgentTools).singleWhere(
    (tool) => tool.name == name,
  );
  final result = await tool.handler(
    (jsonDecode(argumentsJson) as Map).cast<String, Object?>(),
    kit.ActionContext(idempotencyKey: 'k', toolCallId: 'c'),
  );
  return result as Map<String, Object?>;
}
