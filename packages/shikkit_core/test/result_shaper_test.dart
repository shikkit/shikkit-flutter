import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_core/src/cost/result_shaper.dart';
import 'package:test/test.dart';

void main() {
  group('shapeResult', () {
    test(
      'a truncated top-level list keeps the first items and their fields',
      () {
        final result = [
          {'id': 'a', 'note': 'n1', 'name': 'alpha'},
          {'id': 'b', 'note': 'n2', 'name': 'beta'},
          {'id': 'c', 'note': 'n3', 'name': 'gamma'},
        ];
        final shaped = _shape(
          result: result,
          resultView: const ResultView(fields: ['name', 'id'], maxItems: 2),
        );
        _expectShaped(
          shaped,
          jsonEncode({
            'items': [
              {'name': 'alpha', 'id': 'a'},
              {'name': 'beta', 'id': 'b'},
            ],
            'omittedItems': 1,
          }),
          fullChars: jsonEncode(result).length,
        );
      },
    );

    test('an untruncated list keeps its list shape', () {
      final result = [
        {'id': 'a', 'note': 'n1'},
        {'id': 'b', 'note': 'n2'},
      ];
      final shaped = _shape(
        result: result,
        resultView: const ResultView(fields: ['id'], maxItems: 2),
      );
      _expectShaped(
        shaped,
        jsonEncode([
          {'id': 'a'},
          {'id': 'b'},
        ]),
        fullChars: jsonEncode(result).length,
      );
    });

    test('a map items list keeps sibling keys and adds omittedItems', () {
      final result = {
        'total': 3,
        'items': [
          {'id': 'a', 'note': 'n1'},
          {'id': 'b', 'note': 'n2'},
          {'id': 'c', 'note': 'n3'},
        ],
      };
      final shaped = _shape(
        result: result,
        resultView: const ResultView(
          fields: ['id'],
          maxItems: 2,
          itemsKey: 'items',
        ),
      );
      _expectShaped(
        shaped,
        jsonEncode({
          'total': 3,
          'items': [
            {'id': 'a'},
            {'id': 'b'},
          ],
          'omittedItems': 1,
        }),
        fullChars: jsonEncode(result).length,
      );
    });

    test('an untruncated map keeps its original shape', () {
      final result = {
        'total': 2,
        'items': [
          {'id': 'a', 'note': 'n1'},
          {'id': 'b', 'note': 'n2'},
        ],
      };
      final shaped = _shape(
        result: result,
        resultView: const ResultView(
          fields: ['id'],
          maxItems: 2,
          itemsKey: 'items',
        ),
      );
      _expectShaped(
        shaped,
        jsonEncode({
          'total': 2,
          'items': [
            {'id': 'a'},
            {'id': 'b'},
          ],
        }),
        fullChars: jsonEncode(result).length,
      );
    });

    test('a map without itemsKey projects to fields', () {
      final result = {'id': 'a', 'note': 'secret', 'name': 'alpha'};
      final shaped = _shape(
        result: result,
        resultView: const ResultView(fields: ['name', 'id']),
      );
      _expectShaped(
        shaped,
        jsonEncode({'name': 'alpha', 'id': 'a'}),
        fullChars: jsonEncode(result).length,
      );
    });

    test('scalars pass through, even when a view is declared', () {
      const view = ResultView(fields: ['id'], maxItems: 2, itemsKey: 'items');
      for (final value in <Object?>['open', 7, true]) {
        final shaped = _shape(result: value, resultView: view);
        _expectShaped(
          shaped,
          jsonEncode(value),
          fullChars: jsonEncode(value).length,
        );
      }
    });

    test('non-map items in a list pass through', () {
      final result = <Object?>[
        'keep',
        7,
        {'id': 'a', 'note': 'secret'},
      ];
      final shaped = _shape(
        result: result,
        resultView: const ResultView(fields: ['id']),
      );
      _expectShaped(
        shaped,
        jsonEncode([
          'keep',
          7,
          {'id': 'a'},
        ]),
        fullChars: jsonEncode(result).length,
      );
    });

    test('a key missing from a later item is not a mismatch', () {
      final result = <Object?>[
        {'id': 'a', 'name': 'alpha'},
        {'id': 'b'},
      ];
      final shaped = _shape(
        result: result,
        resultView: const ResultView(fields: ['id', 'name']),
      );
      _expectShaped(
        shaped,
        jsonEncode([
          {'id': 'a', 'name': 'alpha'},
          {'id': 'b'},
        ]),
        fullChars: jsonEncode(result).length,
      );
    });

    test('maxChars cuts the JSON and appends the truncation notice', () {
      final result = 'y' * 40;
      final full = jsonEncode(result);
      const maxChars = 15;
      final shaped = _shape(
        result: result,
        resultView: const ResultView(maxChars: maxChars),
      );
      _expectShaped(shaped, _bounded(full, maxChars), fullChars: full.length);
      expect(
        shaped.json,
        contains('…[truncated ${full.length - maxChars} characters]'),
      );

      final exact = jsonEncode({'id': 'a'});
      final fitting = _shape(
        result: {'id': 'a', 'note': 'secret'},
        resultView: ResultView(fields: ['id'], maxChars: exact.length),
      );
      _expectShaped(
        fitting,
        exact,
        fullChars: jsonEncode({'id': 'a', 'note': 'secret'}).length,
      );
    });

    test('a per-action maxChars overrides the default ceiling', () {
      final result = 'y' * 80;
      final full = jsonEncode(result);
      const actionCeiling = 36;
      final shaped = _shape(
        result: result,
        resultView: const ResultView(maxChars: actionCeiling),
        defaultMaxChars: 8,
      );
      _expectShaped(
        shaped,
        _bounded(full, actionCeiling),
        fullChars: full.length,
      );
      expect(shaped.json.indexOf('…[truncated'), actionCeiling);
    });

    test('the default ceiling applies when the view sets no maxChars', () {
      final result = 'z' * 30;
      final full = jsonEncode(result);
      final shaped = _shape(result: result, defaultMaxChars: 12);
      _expectShaped(shaped, _bounded(full, 12), fullChars: full.length);
    });

    test('no ceiling is applied when none is set', () {
      final result = 'z' * 30;
      final shaped = _shape(result: result);
      _expectShaped(
        shaped,
        jsonEncode(result),
        fullChars: jsonEncode(result).length,
      );
    });

    test('fields that miss the first map item are a fail-closed mismatch', () {
      final result = [
        {'secret': 'keep-secret', 'id': 'a'},
        {'id': 'b'},
      ];
      final full = jsonEncode(result);
      final shaped = _shape(
        result: result,
        resultView: const ResultView(
          fields: ['missing'],
          maxItems: 1,
          maxChars: 18,
        ),
        defaultMaxChars: 8000,
      );
      _expectMismatch(shaped, full, 18);
      expect(shaped.json, isNot(contains('secret')));
    });

    test('an absent itemsKey is a fail-closed mismatch', () {
      final result = {'total': 1, 'rows': <Object?>[]};
      final full = jsonEncode(result);
      final shaped = _shape(
        result: result,
        resultView: const ResultView(fields: ['id'], itemsKey: 'items'),
        defaultMaxChars: 16,
      );
      _expectMismatch(shaped, full, 16);
      expect(shaped.json, isNot(contains('rows')));
    });

    test('an itemsKey that is not a list is a fail-closed mismatch', () {
      final result = {'items': 'not-a-list', 'id': 'a'};
      final full = jsonEncode(result);
      final shaped = _shape(
        result: result,
        resultView: const ResultView(itemsKey: 'items', fields: ['id']),
      );
      _expectMismatch(shaped, full, null);
    });

    test('the input object is not mutated', () {
      final first = <String, Object?>{'id': 'a', 'note': 'x'};
      final input = <Object?>[
        first,
        <String, Object?>{'id': 'b', 'note': 'y'},
        <String, Object?>{'id': 'c', 'note': 'z'},
      ];
      final before = jsonEncode(input);
      _shape(
        result: input,
        resultView: const ResultView(fields: ['id'], maxItems: 1),
      );
      expect(jsonEncode(input), before);
      expect(first['note'], 'x');
      expect(input, hasLength(3));
      expect(identical(input.first, first), isTrue);
    });

    test(
      'a throwing resultMapper yields ShapingFailed and the fail-closed payload',
      () {
        const failClosed = '{"status":"error","code":"result_shaping_failed"}';
        final failure = StateError('mapper failed');
        final result = {'id': 'a', 'blob': 'q' * 40};
        final full = jsonEncode(result);
        final shaped = _shape(
          result: result,
          resultMapper: (value) => throw failure,
          defaultMaxChars: 16,
        );
        expect(shaped.diagnostics, hasLength(1));
        final diagnostic = shaped.diagnostics.single as ShapingFailed;
        expect(diagnostic.toolName, 'lookup');
        expect(diagnostic.error, same(failure));
        expect(shaped.json, failClosed);
        expect(shaped.fullChars, full.length);
        expect(shaped.shapedChars, failClosed.length);
        expect(shaped.json, isNot(contains('blob')));

        final small = {'id': 'a'};
        final smallFull = jsonEncode(small);
        final unbounded = _shape(
          result: small,
          resultMapper: (value) => throw failure,
          defaultMaxChars: 8000,
        );
        expect(unbounded.json, failClosed);
        expect(unbounded.fullChars, smallFull.length);
        expect(unbounded.diagnostics.single, isA<ShapingFailed>());
      },
    );

    test('resultMapper runs, then the view, then the ceiling', () {
      final original = {'secret': 'original-secret'};
      final mapped = {
        'items': [
          {'id': 'a', 'note': 'mapped-note'},
          {'id': 'b', 'note': 'mapped-note'},
        ],
      };
      final projected = {
        'items': [
          {'id': 'a'},
        ],
        'omittedItems': 1,
      };
      final mappedJson = jsonEncode(mapped);
      final projectedJson = jsonEncode(projected);
      final diverge = mappedJson.indexOf(',"note"');
      expect(diverge, greaterThan(0));
      final maxChars = diverge + 6;
      expect(mappedJson.substring(0, maxChars), contains('note'));
      expect(projectedJson.length, greaterThan(maxChars));
      expect(projectedJson.substring(0, maxChars), isNot(contains('note')));

      final shaped = _shape(
        result: original,
        resultMapper: (value) {
          expect(identical(value, original), isTrue);
          return mapped;
        },
        resultView: ResultView(
          fields: ['id'],
          maxItems: 1,
          itemsKey: 'items',
          maxChars: maxChars,
        ),
        defaultMaxChars: 4,
      );
      _expectShaped(
        shaped,
        _bounded(projectedJson, maxChars),
        fullChars: mappedJson.length,
      );
      expect(shaped.json, isNot(contains('note')));
      expect(shaped.json, isNot(contains('original-secret')));
    });
  });
}

ShapedResult _shape({
  required Object? result,
  ResultView? resultView,
  Object? Function(Object? result)? resultMapper,
  int? defaultMaxChars,
}) {
  return shapeResult(
    result: result,
    toolName: 'lookup',
    resultView: resultView,
    resultMapper: resultMapper,
    defaultMaxChars: defaultMaxChars,
  );
}

void _expectShaped(ShapedResult shaped, String json, {required int fullChars}) {
  expect(shaped.json, json);
  expect(shaped.shapedChars, json.length);
  expect(shaped.fullChars, fullChars);
  expect(shaped.diagnostics, isEmpty);
}

void _expectMismatch(ShapedResult shaped, String full, int? maxChars) {
  const failClosed = '{"status":"error","code":"result_shaping_failed"}';
  expect(shaped.diagnostics, hasLength(1));
  final diagnostic = shaped.diagnostics.single as ViewMismatch;
  expect(diagnostic.toolName, 'lookup');
  expect(diagnostic.detail, isNotEmpty);
  expect(shaped.json, failClosed);
  expect(shaped.fullChars, full.length);
  expect(shaped.shapedChars, failClosed.length);
}

/// Cuts [json] at [maxChars] and appends the omission notice.
///
/// The notice is appended after the cut, so the result is longer than
/// [maxChars]. A null ceiling, or a JSON string that already fits, is unchanged.
String _bounded(String json, int? maxChars) {
  if (maxChars == null || json.length <= maxChars) return json;
  final omitted = json.length - maxChars;
  return '${json.substring(0, maxChars)}…[truncated $omitted characters]';
}
