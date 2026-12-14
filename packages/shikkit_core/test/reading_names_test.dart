import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'reading_enums.dart';
import 'reading_names_actions.shikkit.dart';

void main() {
  test('values arrive under names containing a dollar sign', () async {
    final result = await _run(
      'readDollarNames',
      r'{"a$b": "first", "$id": "root", "x$$y": "double"}',
    );
    expect(result['ab'], 'first');
    expect(result['id'], 'root');
    expect(result['xy'], 'double');
  });

  test('ParamSpec names equal the exact Dart names', () {
    final tool = _tool('readDollarNames');
    expect(tool.params.map((param) => param.name).toList(), const [
      r'a$b',
      r'$id',
      r'x$$y',
    ]);
  });

  test('an omitted optional dollar name gives the default', () async {
    final result = await _run('readOptionalDollarName', '{}');
    expect(result['d'], 7);
  });

  test('a sent optional dollar name wins over the default', () async {
    final result = await _run('readOptionalDollarName', r'{"d$": 9}');
    expect(result['d'], 9);
  });

  test('an omitted nullable dollar-named decimal list is null', () async {
    final result = await _run('readDollarScores', '{}');
    expect(result['scores'], isNull);
  });

  test('a sent dollar-named decimal list converts whole numbers', () async {
    final result = await _run('readDollarScores', r'{"scores$": [2, 3.5]}');
    final scores = result['scores'] as List<double>;
    expect(scores[0], isA<double>());
    expect(scores[0], 2.0);
    expect(scores[1], 3.5);
  });

  test('a dollar-named imported-only enum list arrives in order', () async {
    final result = await _run(
      'readDollarTones',
      r'{"tones$": ["bright", "calm"]}',
    );
    final tones = result['tones'] as List<ReadingTone>;
    expect(tones[0], isA<ReadingTone>());
    expect(tones[0], ReadingTone.bright);
    expect(tones[1], ReadingTone.calm);
  });

  test('an omitted dollar-named enum list is null', () async {
    final result = await _run('readDollarTones', '{}');
    expect(result['tones'], isNull);
  });

  test('record values arrive under exact names at both depths', () async {
    final result = await _run(
      'readDollarBranch',
      r'{"branch": {"leaf$": {"tag$": "t", "level$": 4}}}',
    );
    expect(result['tag'], 't');
    expect(result['level'], 4);
  });

  test('an omitted optional record field gives the default', () async {
    final result = await _run(
      'readDollarBranch',
      r'{"branch": {"leaf$": {"tag$": "t"}}}',
    );
    expect(result['level'], 2);
  });

  test('record ParamSpec names equal the exact Dart field names', () {
    final tool = _tool('readDollarBranch');
    final branch = tool.params.single;
    expect(branch.name, 'branch');
    final leaf = branch.properties!.single;
    expect(leaf.name, r'leaf$');
    expect(leaf.properties!.map((field) => field.name).toList(), const [
      r'tag$',
      r'level$',
    ]);
  });
}

/// Finds one tool of the generated list by name.
AgentTool _tool(String name) =>
    readingNamesActionsAgentTools.singleWhere((tool) => tool.name == name);

/// Calls the generated handler with decoded JSON arguments, as the loop does.
Future<Map<String, Object?>> _run(String name, String argumentsJson) async {
  final result = await _tool(name).handler(
    (jsonDecode(argumentsJson) as Map).cast<String, Object?>(),
    const ActionContext(idempotencyKey: 'k', toolCallId: 'c'),
  );
  return result as Map<String, Object?>;
}
