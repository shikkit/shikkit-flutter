import 'package:shikkit_annotations/shikkit_annotations.dart';

import 'reading_enums.dart';

/// Mode declared in this actions file; its default must stay bare.
enum LocalMode { auto, manual }

/// Reads a required enum parameter and a nullable one without a default.
@AgentAction(description: 'Read tones')
Future<Map<String, Object?>> readTones({
  @Param('Tone') required ReadingTone tone,
  @Param('Next tone') ReadingTone? nextTone,
}) async => <String, Object?>{'tone': tone, 'nextTone': nextTone};

/// Reads enum lists: required, nullable, and with nullable items.
@AgentAction(description: 'Read enum lists')
Future<Map<String, Object?>> readEnumLists({
  @Param('Tones') required List<ReadingTone> tones,
  @Param('Maybe tones') List<ReadingTone>? maybeTones,
  @Param('Gaps') required List<ReadingTone?> gaps,
}) async => <String, Object?>{
  'tones': tones,
  'maybeTones': maybeTones,
  'gaps': gaps,
};

/// Reads a second enum from the same imported file.
@AgentAction(description: 'Read a palette')
Future<Map<String, Object?>> readPalette({
  @Param('Palette') required ReadingPalette palette,
}) async => <String, Object?>{'palette': palette};

/// Reads a record whose field is an imported-only enum, next to a top-level
/// parameter of the same enum.
@AgentAction(description: 'Read a tone note')
Future<Map<String, Object?>> readToneNote({
  @Param('Note') required ToneNote note,
  @Param('Tone') required ReadingTone tone,
}) async => <String, Object?>{
  'noteTone': note.tone,
  'noteLabel': note.label,
  'tone': tone,
};

/// Reads an enum declared in this file with a non-null default.
@AgentAction(description: 'Read a local mode')
Future<Map<String, Object?>> readLocalMode({
  @Param('Mode') LocalMode mode = LocalMode.auto,
}) async => <String, Object?>{'mode': mode};
