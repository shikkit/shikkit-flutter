import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:test/test.dart';

import 'reading_enum_actions.dart';
import 'reading_enum_actions.shikkit.dart';
import 'reading_enums.dart';

void main() {
  test('a named value arrives as the enum constant', () async {
    final result = await _run('readTones', '{"tone": "bright"}');
    expect(result['tone'], isA<ReadingTone>());
    expect(result['tone'], ReadingTone.bright);
  });

  test('an omitted nullable enum arrives as null', () async {
    final result = await _run('readTones', '{"tone": "calm"}');
    expect(result['nextTone'], isNull);
  });

  test('a sent nullable enum arrives as the enum constant', () async {
    final result = await _run(
      'readTones',
      '{"tone": "calm", "nextTone": "bright"}',
    );
    expect(result['nextTone'], isA<ReadingTone>());
    expect(result['nextTone'], ReadingTone.bright);
  });

  test('enum list order is kept', () async {
    final result = await _run(
      'readEnumLists',
      '{"tones": ["bright", "calm"], "gaps": []}',
    );
    expect(result['tones'], const [ReadingTone.bright, ReadingTone.calm]);
  });

  test('an omitted nullable enum list arrives as null', () async {
    final result = await _run(
      'readEnumLists',
      '{"tones": ["calm"], "gaps": []}',
    );
    expect(result['maybeTones'], isNull);
  });

  test('a sent nullable enum list arrives in order', () async {
    final result = await _run(
      'readEnumLists',
      '{"tones": ["calm"], "maybeTones": ["bright", "calm"], "gaps": []}',
    );
    expect(result['maybeTones'], const [ReadingTone.bright, ReadingTone.calm]);
  });

  test('a null list item stays null between enum items', () async {
    final result = await _run(
      'readEnumLists',
      '{"tones": ["calm"], "gaps": ["bright", null]}',
    );
    final gaps = result['gaps'] as List<ReadingTone?>;
    expect(gaps[0], isA<ReadingTone>());
    expect(gaps[0], ReadingTone.bright);
    expect(gaps[1], isNull);
  });

  test('a second enum from the same file arrives', () async {
    final result = await _run('readPalette', '{"palette": "cool"}');
    expect(result['palette'], isA<ReadingPalette>());
    expect(result['palette'], ReadingPalette.cool);
  });

  test('the record field and top-level parameter both arrive', () async {
    final result = await _run(
      'readToneNote',
      '{"note": {"tone": "bright", "label": "note"}, "tone": "calm"}',
    );
    expect(result['noteTone'], isA<ReadingTone>());
    expect(result['noteTone'], ReadingTone.bright);
    expect(result['noteLabel'], 'note');
    expect(result['tone'], isA<ReadingTone>());
    expect(result['tone'], ReadingTone.calm);
  });

  test('a local enum default applies and a sent value wins', () async {
    final omitted = await _run('readLocalMode', '{}');
    expect(omitted['mode'], isA<LocalMode>());
    expect(omitted['mode'], LocalMode.auto);
    final sent = await _run('readLocalMode', '{"mode": "manual"}');
    expect(sent['mode'], LocalMode.manual);
  });
}

/// Calls the generated handler with decoded JSON arguments, as the loop does.
Future<Map<String, Object?>> _run(String name, String argumentsJson) async {
  final tool = readingEnumActionsAgentTools.singleWhere(
    (tool) => tool.name == name,
  );
  final result = await tool.handler(
    (jsonDecode(argumentsJson) as Map).cast<String, Object?>(),
    const ActionContext(idempotencyKey: 'k', toolCallId: 'c'),
  );
  return result as Map<String, Object?>;
}
