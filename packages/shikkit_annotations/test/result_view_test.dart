import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:test/test.dart';

void main() {
  group('ResultView', () {
    test('allows every field to be omitted and is const', () {
      const view = ResultView();
      expect(view.fields, isNull);
      expect(view.maxItems, isNull);
      expect(view.itemsKey, isNull);
      expect(view.maxChars, isNull);
    });

    test('accepts every field in a const expression', () {
      const view = ResultView(
        fields: ['id', 'name'],
        maxItems: 5,
        itemsKey: 'items',
        maxChars: 100,
      );
      expect(view.fields, ['id', 'name']);
      expect(view.maxItems, 5);
      expect(view.itemsKey, 'items');
      expect(view.maxChars, 100);
    });

    test('rejects an empty fields list', () {
      expect(
        () => ResultView(fields: const []),
        throwsA(isA<AssertionError>()),
      );
    });

    test('requires maxItems and maxChars to be at least 1', () {
      expect(() => ResultView(maxItems: 0), throwsA(isA<AssertionError>()));
      expect(() => ResultView(maxItems: 1), returnsNormally);
      expect(() => ResultView(maxChars: 0), throwsA(isA<AssertionError>()));
      expect(() => ResultView(maxChars: 1), returnsNormally);
    });
  });

  group('AgentAction.resultView', () {
    test('defaults to null', () {
      const action = AgentAction(description: 'Search');
      expect(action.resultView, isNull);
    });

    test('accepts a ResultView', () {
      const action = AgentAction(
        description: 'Search',
        resultView: ResultView(fields: ['id'], maxItems: 5),
      );
      expect(action.resultView?.fields, ['id']);
      expect(action.resultView?.maxItems, 5);
    });
  });
}
