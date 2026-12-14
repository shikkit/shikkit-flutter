// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';

import 'reading_enum_actions.dart';
import 'reading_enums.dart' as record0 show ReadingTone;
import 'reading_enums.dart' as record1 show ReadingPalette;
import 'reading_enums.dart' as record2 show ToneNote;

final List<AgentTool> readingEnumActionsAgentTools = [
  AgentTool(
    name: 'readTones',
    description: 'Read tones',
    params: [
      ParamSpec.enumeration('tone', 'Tone', ['calm', 'bright'], required: true),
      ParamSpec.enumeration(
        'nextTone',
        'Next tone',
        ['calm', 'bright'],
        required: false,
        nullable: true,
      ),
    ],
    risk: Risk.read,
    handler: (args, ctx) => readTones(
      tone: record0.ReadingTone.values.byName(args['tone'] as String),
      nextTone: args['nextTone'] == null
          ? null
          : record0.ReadingTone.values.byName(args['nextTone'] as String),
    ),
  ),
  AgentTool(
    name: 'readEnumLists',
    description: 'Read enum lists',
    params: [
      ParamSpec.list(
        'tones',
        'Tones',
        'enum',
        required: true,
        enumValues: ['calm', 'bright'],
      ),
      ParamSpec.list(
        'maybeTones',
        'Maybe tones',
        'enum',
        required: false,
        nullable: true,
        enumValues: ['calm', 'bright'],
      ),
      ParamSpec.list(
        'gaps',
        'Gaps',
        'enum',
        required: true,
        enumValues: ['calm', 'bright'],
      ),
    ],
    risk: Risk.read,
    handler: (args, ctx) => readEnumLists(
      tones: (args['tones'] as List<Object?>)
          .map((item) => record0.ReadingTone.values.byName(item as String))
          .toList(),
      maybeTones: args['maybeTones'] == null
          ? null
          : (args['maybeTones'] as List<Object?>)
                .map(
                  (item) => record0.ReadingTone.values.byName(item as String),
                )
                .toList(),
      gaps: (args['gaps'] as List<Object?>)
          .map(
            (item) => item == null
                ? null
                : record0.ReadingTone.values.byName(item as String),
          )
          .toList(),
    ),
  ),
  AgentTool(
    name: 'readPalette',
    description: 'Read a palette',
    params: [
      ParamSpec.enumeration('palette', 'Palette', [
        'warm',
        'cool',
        'muted',
      ], required: true),
    ],
    risk: Risk.read,
    handler: (args, ctx) => readPalette(
      palette: record1.ReadingPalette.values.byName(args['palette'] as String),
    ),
  ),
  AgentTool(
    name: 'readToneNote',
    description: 'Read a tone note',
    params: [
      ParamSpec.object('note', 'Note', [
        ParamSpec.enumeration('tone', 'Tone', [
          'calm',
          'bright',
        ], required: true),
        ParamSpec.string('label', 'Label', required: true),
      ], required: true),
      ParamSpec.enumeration('tone', 'Tone', ['calm', 'bright'], required: true),
    ],
    risk: Risk.read,
    handler: (args, ctx) => readToneNote(
      note: _decodeToneNote(args['note']),
      tone: record0.ReadingTone.values.byName(args['tone'] as String),
    ),
  ),
  AgentTool(
    name: 'readLocalMode',
    description: 'Read a local mode',
    params: [
      ParamSpec.enumeration('mode', 'Mode', [
        'auto',
        'manual',
      ], required: false),
    ],
    risk: Risk.read,
    handler: (args, ctx) => readLocalMode(
      mode: args.containsKey('mode')
          ? (LocalMode.values.byName(args['mode'] as String))
          : (LocalMode.auto),
    ),
  ),
];

record2.ToneNote _decodeToneNote(Object? value) {
  final map = (value as Map).cast<String, Object?>();
  return record2.ToneNote(
    tone: record0.ReadingTone.values.byName(map['tone'] as String),
    label: map['label'] as String,
  );
}
