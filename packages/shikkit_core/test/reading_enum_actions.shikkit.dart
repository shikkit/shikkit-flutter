// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart' as _annotations;
import 'package:shikkit_core/shikkit_core.dart' as _core;

import 'reading_enum_actions.dart';
import 'reading_enums.dart' as _record0 show ReadingTone;
import 'reading_enums.dart' as _record1 show ReadingPalette;
import 'reading_enums.dart' as _record2 show ToneNote;

final List<_core.AgentTool> readingEnumActionsAgentTools = [
  _core.AgentTool(
    name: 'readTones',
    description: 'Read tones',
    params: [
      _core.ParamSpec.enumeration('tone', 'Tone', [
        'calm',
        'bright',
      ], required: true),
      _core.ParamSpec.enumeration(
        'nextTone',
        'Next tone',
        ['calm', 'bright'],
        required: false,
        nullable: true,
      ),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readTones(
      tone: _record0.ReadingTone.values.byName(args['tone'] as String),
      nextTone: args['nextTone'] == null
          ? null
          : _record0.ReadingTone.values.byName(args['nextTone'] as String),
    ),
  ),
  _core.AgentTool(
    name: 'readEnumLists',
    description: 'Read enum lists',
    params: [
      _core.ParamSpec.list(
        'tones',
        'Tones',
        'enum',
        required: true,
        enumValues: ['calm', 'bright'],
      ),
      _core.ParamSpec.list(
        'maybeTones',
        'Maybe tones',
        'enum',
        required: false,
        nullable: true,
        enumValues: ['calm', 'bright'],
      ),
      _core.ParamSpec.list(
        'gaps',
        'Gaps',
        'enum',
        required: true,
        enumValues: ['calm', 'bright'],
      ),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readEnumLists(
      tones: (args['tones'] as List<Object?>)
          .map((item) => _record0.ReadingTone.values.byName(item as String))
          .toList(),
      maybeTones: args['maybeTones'] == null
          ? null
          : (args['maybeTones'] as List<Object?>)
                .map(
                  (item) => _record0.ReadingTone.values.byName(item as String),
                )
                .toList(),
      gaps: (args['gaps'] as List<Object?>)
          .map(
            (item) => item == null
                ? null
                : _record0.ReadingTone.values.byName(item as String),
          )
          .toList(),
    ),
  ),
  _core.AgentTool(
    name: 'readPalette',
    description: 'Read a palette',
    params: [
      _core.ParamSpec.enumeration('palette', 'Palette', [
        'warm',
        'cool',
        'muted',
      ], required: true),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readPalette(
      palette: _record1.ReadingPalette.values.byName(args['palette'] as String),
    ),
  ),
  _core.AgentTool(
    name: 'readToneNote',
    description: 'Read a tone note',
    params: [
      _core.ParamSpec.object('note', 'Note', [
        _core.ParamSpec.enumeration('tone', 'Tone', [
          'calm',
          'bright',
        ], required: true),
        _core.ParamSpec.string('label', 'Label', required: true),
      ], required: true),
      _core.ParamSpec.enumeration('tone', 'Tone', [
        'calm',
        'bright',
      ], required: true),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readToneNote(
      note: _decodeToneNote(args['note']),
      tone: _record0.ReadingTone.values.byName(args['tone'] as String),
    ),
  ),
  _core.AgentTool(
    name: 'readLocalMode',
    description: 'Read a local mode',
    params: [
      _core.ParamSpec.enumeration('mode', 'Mode', [
        'auto',
        'manual',
      ], required: false),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readLocalMode(
      mode: args.containsKey('mode')
          ? (LocalMode.values.byName(args['mode'] as String))
          : (LocalMode.auto),
    ),
  ),
];

_record2.ToneNote _decodeToneNote(Object? value) {
  final map = (value as Map).cast<String, Object?>();
  return _record2.ToneNote(
    tone: _record0.ReadingTone.values.byName(map['tone'] as String),
    label: map['label'] as String,
  );
}
