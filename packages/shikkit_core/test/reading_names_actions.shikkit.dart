// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';

import 'reading_names_actions.dart';
import 'reading_enums.dart' as record0 show ReadingTone;

final List<AgentTool> readingNamesActionsAgentTools = [
  AgentTool(
    name: 'readDollarNames',
    description: 'Read dollar names',
    params: [
      ParamSpec.string('a\$b', 'First name', required: true),
      ParamSpec.string('\$id', 'Identifier', required: true),
      ParamSpec.string('x\$\$y', 'Double dollar', required: true),
    ],
    risk: Risk.read,
    handler: (args, ctx) => readDollarNames(
      a$b: args['a\$b'] as String,
      $id: args['\$id'] as String,
      x$$y: args['x\$\$y'] as String,
    ),
  ),
  AgentTool(
    name: 'readOptionalDollarName',
    description: 'Read an optional dollar name',
    params: [ParamSpec.integer('d\$', 'Suffix', required: false)],
    risk: Risk.read,
    handler: (args, ctx) => readOptionalDollarName(
      d$: args.containsKey('d\$') ? (args['d\$'] as int) : (7),
    ),
  ),
  AgentTool(
    name: 'readDollarScores',
    description: 'Read dollar scores',
    params: [
      ParamSpec.list(
        'scores\$',
        'Scores',
        'number',
        required: true,
        nullable: true,
      ),
    ],
    risk: Risk.read,
    handler: (args, ctx) => readDollarScores(
      scores$: args['scores\$'] == null
          ? null
          : (args['scores\$'] as List<Object?>)
                .map((item) => (item as num).toDouble())
                .toList(),
    ),
  ),
  AgentTool(
    name: 'readDollarTones',
    description: 'Read dollar tones',
    params: [
      ParamSpec.list(
        'tones\$',
        'Tones',
        'enum',
        required: true,
        nullable: true,
        enumValues: ['calm', 'bright'],
      ),
    ],
    risk: Risk.read,
    handler: (args, ctx) => readDollarTones(
      tones$: args['tones\$'] == null
          ? null
          : (args['tones\$'] as List<Object?>)
                .map(
                  (item) => record0.ReadingTone.values.byName(item as String),
                )
                .toList(),
    ),
  ),
  AgentTool(
    name: 'readDollarBranch',
    description: 'Read a dollar branch',
    params: [
      ParamSpec.object('branch', 'Branch', [
        ParamSpec.object('leaf\$', 'Leaf', [
          ParamSpec.string('tag\$', 'Tag', required: true),
          ParamSpec.integer('level\$', 'Level', required: false),
        ], required: true),
      ], required: true),
    ],
    risk: Risk.read,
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
