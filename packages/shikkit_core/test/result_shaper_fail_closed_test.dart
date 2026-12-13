import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_core/src/cost/result_shaper.dart';
import 'package:test/test.dart';

void main() {
  const failClosed = '{"status":"error","code":"result_shaping_failed"}';
  const sensitive = {
    'token': 'secret-token-123',
    'ssn': '123-45-6789',
    'balance': 987654.32,
  };

  group('fail-closed shaping', () {
    test('mapper throw returns the constant error payload', () {
      final shaped = shapeResult(
        result: sensitive,
        toolName: 'get_account',
        resultMapper: (result) => throw StateError('boom: $result'),
      );

      expect(shaped.json, failClosed);
      expect(shaped.json, isNot(contains('secret-token-123')));
      expect(shaped.json, isNot(contains('123-45-6789')));
      expect(shaped.json, isNot(contains('balance')));
      // Raw length is still accounted for the host.
      expect(shaped.fullChars, jsonEncode(sensitive).length);
      expect(shaped.shapedChars, failClosed.length);
      expect(shaped.diagnostics, hasLength(1));
      expect(shaped.diagnostics.single, isA<ShapingFailed>());
      expect(
        (shaped.diagnostics.single as ShapingFailed).toolName,
        'get_account',
      );
    });

    test('ViewMismatch returns the constant error payload, not full JSON', () {
      final shaped = shapeResult(
        result: sensitive,
        toolName: 'get_account',
        resultView: const ResultView(fields: ['status']),
      );

      expect(shaped.json, failClosed);
      expect(shaped.json, isNot(contains('secret-token-123')));
      expect(shaped.json, isNot(contains('123-45-6789')));
      // Raw length is still accounted for the host.
      expect(shaped.fullChars, jsonEncode(sensitive).length);
      expect(shaped.shapedChars, failClosed.length);
      expect(shaped.diagnostics, hasLength(1));
      expect(shaped.diagnostics.single, isA<ViewMismatch>());
    });

    test('mapper returning a non-encodable object stays fail-closed', () {
      final shaped = shapeResult(
        result: {'ok': true},
        toolName: 'get_account',
        resultMapper: (result) => Object(),
      );

      expect(shaped.json, failClosed);
      expect(shaped.diagnostics, hasLength(1));
      expect(shaped.diagnostics.single, isA<ShapingFailed>());
    });

    test('failure payload is never truncated by the ceiling', () {
      final shaped = shapeResult(
        result: sensitive,
        toolName: 'get_account',
        resultMapper: (result) => throw StateError('boom'),
        defaultMaxChars: 5,
      );

      expect(shaped.json, failClosed);
    });
  });

  group('success path unchanged', () {
    test('projected JSON and character accounting', () {
      final result = [
        {'name': 'Widget', 'secretField': 'hide-me'},
      ];
      final shaped = shapeResult(
        result: result,
        toolName: 'list_items',
        resultView: const ResultView(fields: ['name']),
      );

      expect(
        shaped.json,
        jsonEncode([
          {'name': 'Widget'},
        ]),
      );
      expect(shaped.fullChars, jsonEncode(result).length);
      expect(shaped.shapedChars, shaped.json.length);
      expect(shaped.diagnostics, isEmpty);
    });

    test('itemsKey projection and ceiling still apply', () {
      final result = {
        'items': [
          {'name': 'a'},
          {'name': 'b'},
          {'name': 'c'},
        ],
      };
      final shaped = shapeResult(
        result: result,
        toolName: 'search',
        resultView: const ResultView(itemsKey: 'items', maxItems: 2),
        defaultMaxChars: 8000,
      );

      final decoded = jsonDecode(shaped.json) as Map<String, Object?>;
      expect((decoded['items'] as List).length, 2);
      expect(decoded['omittedItems'], 1);
      expect(shaped.fullChars, jsonEncode(result).length);
      expect(shaped.diagnostics, isEmpty);
    });
  });
}
