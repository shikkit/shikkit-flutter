// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart' as _annotations;
import 'package:shikkit_core/shikkit_core.dart' as _core;

import 'reading_names_actions.dart';
import 'reading_enums.dart' as _record0 show ReadingTone;

final List<_core.AgentTool> readingNamesActionsAgentTools = [
  _core.AgentTool(
    name: 'readDollarNames',
    description: 'Read dollar names',
    params: [
      _core.ParamSpec.string('a\$b', 'First name', required: true),
      _core.ParamSpec.string('\$id', 'Identifier', required: true),
      _core.ParamSpec.string('x\$\$y', 'Double dollar', required: true),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readDollarNames(
      a$b: args['a\$b'] as String,
      $id: args['\$id'] as String,
      x$$y: args['x\$\$y'] as String,
    ),
  ),
  _core.AgentTool(
    name: 'readOptionalDollarName',
    description: 'Read an optional dollar name',
    params: [_core.ParamSpec.integer('d\$', 'Suffix', required: false)],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readOptionalDollarName(
      d$: args.containsKey('d\$') ? (args['d\$'] as int) : (7),
    ),
  ),
  _core.AgentTool(
    name: 'readDollarScores',
    description: 'Read dollar scores',
    params: [
      _core.ParamSpec.list(
        'scores\$',
        'Scores',
        'number',
        required: true,
        nullable: true,
      ),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readDollarScores(
      scores$: args['scores\$'] == null
          ? null
          : (args['scores\$'] as List<Object?>)
                .map((item) => (item as num).toDouble())
                .toList(),
    ),
  ),
  _core.AgentTool(
    name: 'readDollarTones',
    description: 'Read dollar tones',
    params: [
      _core.ParamSpec.list(
        'tones\$',
        'Tones',
        'enum',
        required: true,
        nullable: true,
        enumValues: ['calm', 'bright'],
      ),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readDollarTones(
      tones$: args['tones\$'] == null
          ? null
          : (args['tones\$'] as List<Object?>)
                .map(
                  (item) => _record0.ReadingTone.values.byName(item as String),
                )
                .toList(),
    ),
  ),
  _core.AgentTool(
    name: 'readDollarBranch',
    description: 'Read a dollar branch',
    params: [
      _core.ParamSpec.object('branch', 'Branch', [
        _core.ParamSpec.object('leaf\$', 'Leaf', [
          _core.ParamSpec.string('tag\$', 'Tag', required: true),
          _core.ParamSpec.integer('level\$', 'Level', required: false),
        ], required: true),
      ], required: true),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) =>
        readDollarBranch(branch: _decodeNameBranch(args['branch'])),
  ),
];

NameBranch _decodeNameBranch(Object? value) {
  final map = (value as Map).cast<String, Object?>();
  return NameBranch(leaf$: _decodeNameLeaf(map['leaf\$']));
}

NameLeaf _decodeNameLeaf(Object? value) {
  final map = (value as Map).cast<String, Object?>();
  return NameLeaf(
    tag$: map['tag\$'] as String,
    level$: map.containsKey('level\$') ? (map['level\$'] as int) : (2),
  );
}
