// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart' as _annotations;
import 'package:shikkit_core/shikkit_core.dart' as _core;

import 'name_clash_actions.dart';

final List<_core.AgentTool> nameClashActionsAgentTools = [
  _core.AgentTool(
    name: 'readRole',
    description: 'Read a message role',
    params: [
      _core.ParamSpec.enumeration('role', 'Role', [
        'buyer',
        'seller',
      ], required: true),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) =>
        readRole(role: MessageRole.values.byName(args['role'] as String)),
  ),
  _core.AgentTool(
    name: 'readRoles',
    description: 'Read message roles',
    params: [
      _core.ParamSpec.list(
        'roles',
        'Roles',
        'enum',
        required: true,
        enumValues: ['buyer', 'seller'],
      ),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readRoles(
      roles: (args['roles'] as List<Object?>)
          .map((item) => MessageRole.values.byName(item as String))
          .toList(),
    ),
  ),
  _core.AgentTool(
    name: 'readMessage',
    description: 'Read a chat message',
    params: [
      _core.ParamSpec.object('message', 'Message', [
        _core.ParamSpec.enumeration('role', 'Author role', [
          'buyer',
          'seller',
        ], required: true),
        _core.ParamSpec.string('body', 'Body', required: true),
      ], required: true),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) =>
        readMessage(message: _decodeMessage(args['message'])),
  ),
  _core.AgentTool(
    name: 'readMessages',
    description: 'Read chat messages',
    params: [
      _core.ParamSpec.list(
        'messages',
        'Messages',
        'object',
        properties: [
          _core.ParamSpec.enumeration('role', 'Author role', [
            'buyer',
            'seller',
          ], required: true),
          _core.ParamSpec.string('body', 'Body', required: true),
        ],
        required: true,
      ),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readMessages(
      messages: (args['messages'] as List<Object?>)
          .map((item) => _decodeMessage(item))
          .toList(),
    ),
  ),
];

Message _decodeMessage(Object? value) {
  final map = (value as Map).cast<String, Object?>();
  return Message(
    role: MessageRole.values.byName(map['role'] as String),
    body: map['body'] as String,
  );
}
