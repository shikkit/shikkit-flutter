import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:test/test.dart';

import 'reading_decimal_actions.shikkit.dart';

void main() {
  test('whole numbers arrive as doubles', () async {
    final result = await _run(
      'readRequiredDecimals',
      '{"price": 2, "prices": [1, 2.5], "amount": 4}',
    );
    expect(result['price'], isA<double>());
    expect(result['price'], 2.0);
    final prices = result['prices'] as List<double>;
    expect(prices[0], isA<double>());
    expect(prices[0], 1.0);
    expect(prices[1], 2.5);
  });

  test('num keeps the sent value', () async {
    final whole = await _run(
      'readRequiredDecimals',
      '{"price": 1.5, "prices": [2.5], "amount": 4}',
    );
    expect(whole['amount'], isA<int>());
    expect(whole['amount'], 4);
    final fraction = await _run(
      'readRequiredDecimals',
      '{"price": 1.5, "prices": [2.5], "amount": 4.5}',
    );
    expect(fraction['amount'], isA<double>());
    expect(fraction['amount'], 4.5);
  });

  test('omitted optional decimals give the defaults', () async {
    final result = await _run('readOptionalDecimals', '{}');
    expect(result['rate'], isA<double>());
    expect(result['rate'], 1.5);
    expect(result['whole'], isA<double>());
    expect(result['whole'], 3.0);
  });

  test('a sent whole number beats the default as a double', () async {
    final result = await _run(
      'readOptionalDecimals',
      '{"rate": 2, "whole": 4}',
    );
    expect(result['rate'], isA<double>());
    expect(result['rate'], 2.0);
    expect(result['whole'], isA<double>());
    expect(result['whole'], 4.0);
  });

  test('nullable decimals keep null', () async {
    final result = await _run('readOptionalDecimals', '{}');
    expect(result['discount'], isNull);
    expect(result['extras'], isNull);
  });

  test('a sent nullable list of decimals converts whole numbers', () async {
    final result = await _run(
      'readOptionalDecimals',
      '{"extras": [3, 4.5], "discount": 2}',
    );
    expect(result['discount'], isA<double>());
    expect(result['discount'], 2.0);
    final extras = result['extras'] as List<double>;
    expect(extras[0], isA<double>());
    expect(extras[0], 3.0);
    expect(extras[1], 4.5);
  });

  test('null items in a nullable-item decimal list stay null', () async {
    final result = await _run('readDecimalGaps', '{"gaps": [1, null, 2.5]}');
    final gaps = result['gaps'] as List<double?>;
    expect(gaps[0], isA<double>());
    expect(gaps[0], 1.0);
    expect(gaps[1], isNull);
    expect(gaps[2], 2.5);
  });

  test(
    'record decimal fields accept whole numbers and keep null items',
    () async {
      final result = await _run(
        'readDecimalRecord',
        '{"reading": {"marks": [2, null], "sizes": [3, 4.5], "weight": 5}}',
      );
      final marks = result['marks'] as List<double?>;
      expect(marks[0], isA<double>());
      expect(marks[0], 2.0);
      expect(marks[1], isNull);
      final sizes = result['sizes'] as List<double>;
      expect(sizes[0], isA<double>());
      expect(sizes[0], 3.0);
      expect(sizes[1], 4.5);
      expect(result['weight'], isA<double>());
      expect(result['weight'], 5.0);
    },
  );
}

/// Calls the generated handler with decoded JSON arguments, as the loop does.
Future<Map<String, Object?>> _run(String name, String argumentsJson) async {
  final tool = readingDecimalActionsAgentTools.singleWhere(
    (tool) => tool.name == name,
  );
  final result = await tool.handler(
    (jsonDecode(argumentsJson) as Map).cast<String, Object?>(),
    const ActionContext(idempotencyKey: 'k', toolCallId: 'c'),
  );
  return result as Map<String, Object?>;
}
