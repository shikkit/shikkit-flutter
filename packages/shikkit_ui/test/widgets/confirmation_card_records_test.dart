import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/confirmation_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// CR-0019: records and lists of records on the confirmation card render
// one line per field — never a raw map or list literal — indent by nesting
// depth, and mirror correctly in RTL layouts.
void main() {
  final strings = ShikKitStrings.en;

  testWidgets(
    'a list of records shows a label line, numbered items, and one line per field',
    (tester) async {
      await _pumpCard(tester, arguments: _twoLines());

      expect(find.text(strings.argumentsHeading), findsOneWidget);
      expect(find.text('lines:'), findsOneWidget);
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('productId: P1'), findsOneWidget);
      expect(find.text('quantity: 2'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      expect(find.text('productId: P2'), findsOneWidget);
      expect(find.text('quantity: 3'), findsOneWidget);
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        expect(text.data, isNot(contains('{')));
        expect(text.data, isNot(contains('[')));
      }
    },
  );

  testWidgets('record lines indent one theme gap per nesting depth', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      arguments: {
        'line': {
          'productId': 'P1',
          'customer': {'name': 'Ada', 'city': 'Cairo'},
        },
      },
    );

    expect(find.text('line:'), findsOneWidget);
    expect(find.text('productId: P1'), findsOneWidget);
    expect(find.text('customer:'), findsOneWidget);
    expect(find.text('name: Ada'), findsOneWidget);
    expect(find.text('city: Cairo'), findsOneWidget);

    final gap = _gap(tester);
    final base = _left(tester, find.text('line:'));
    expect(_left(tester, find.text('productId: P1')), base + gap);
    expect(_left(tester, find.text('customer:')), base + gap);
    // The nested record indents further than its sibling fields.
    expect(_left(tester, find.text('name: Ada')), base + 2 * gap);
    expect(_left(tester, find.text('city: Cairo')), base + 2 * gap);
  });

  testWidgets('a numbered list of records indents items and fields', (
    tester,
  ) async {
    await _pumpCard(tester, arguments: _twoLines());

    final gap = _gap(tester);
    final base = _left(tester, find.text('lines:'));
    expect(_left(tester, find.text('1.')), base + gap);
    expect(_left(tester, find.text('productId: P1')), base + 2 * gap);
    expect(_left(tester, find.text('quantity: 2')), base + 2 * gap);
    expect(_left(tester, find.text('2.')), base + gap);
    expect(_left(tester, find.text('productId: P2')), base + 2 * gap);
  });

  testWidgets('RTL mirrors the indentation and keeps value direction', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      textDirection: TextDirection.rtl,
      arguments: {
        'lines': [
          {'productId': 'P1', 'note': 'مرحبا'},
        ],
      },
    );

    final gap = _gap(tester);
    final base = _right(tester, find.text('lines:'));
    expect(_right(tester, find.text('1.')), base - gap);
    expect(_right(tester, find.text('productId: P1')), base - 2 * gap);
    expect(_right(tester, find.text('note: مرحبا')), base - 2 * gap);

    // Direction comes from each field's value.
    expect(
      tester.widget<Text>(find.text('productId: P1')).textDirection,
      TextDirection.ltr,
    );
    expect(
      tester.widget<Text>(find.text('note: مرحبا')).textDirection,
      TextDirection.rtl,
    );
  });

  testWidgets(
    'in an RTL layout a left-to-right record value aligns to the indented side',
    (tester) async {
      await _pumpCard(
        tester,
        textDirection: TextDirection.rtl,
        arguments: _twoLines(),
      );

      // TextAlign.start resolved against the line's own direction would push
      // a left-to-right value to the far side, away from the indentation;
      // every record line must resolve to the layout's start side instead so
      // the nesting stays visible.
      for (final line in [
        'lines:',
        '1.',
        'productId: P1',
        'quantity: 2',
        '2.',
        'productId: P2',
        'quantity: 3',
      ]) {
        final text = tester.widget<Text>(find.text(line));
        expect(
          _resolvedAlign(text, TextDirection.rtl),
          TextAlign.right,
          reason: line,
        );
      }

      // The same lines in an LTR layout resolve to the left side.
      await _pumpCard(tester, arguments: _twoLines());
      for (final line in ['lines:', '1.', 'productId: P1', 'quantity: 2']) {
        final text = tester.widget<Text>(find.text(line));
        expect(
          _resolvedAlign(text, TextDirection.ltr),
          TextAlign.left,
          reason: line,
        );
      }
    },
  );

  testWidgets('a field holding a scalar list shows it as scalar lists do', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      arguments: {
        'line': {
          'productId': 'P1',
          'extras': ['gift', 'wrap'],
        },
      },
    );

    expect(find.text('line:'), findsOneWidget);
    expect(find.text('extras: [gift, wrap]'), findsOneWidget);
    expect(find.textContaining('['), findsOneWidget);
  });

  testWidgets('a long field value collapses and expands on its own line', (
    tester,
  ) async {
    final firstNote = 'a' * 100;
    final secondNote = 'b' * 100;
    await _pumpCard(
      tester,
      arguments: {
        'lines': [
          {'productId': 'P1', 'note': firstNote},
          {'productId': 'P2', 'note': secondNote},
        ],
      },
    );

    expect(find.text(strings.showMore), findsNWidgets(2));
    expect(find.text(strings.showLess), findsNothing);
    final collapsedFirst = tester.widget<Text>(find.text('note: $firstNote'));
    expect(collapsedFirst.maxLines, isNotNull);
    expect(collapsedFirst.overflow, TextOverflow.ellipsis);

    await tester.tap(find.text(strings.showMore).first);
    await tester.pump();

    expect(find.text(strings.showMore), findsOneWidget);
    expect(find.text(strings.showLess), findsOneWidget);
    expect(tester.widget<Text>(find.text('note: $firstNote')).maxLines, isNull);
    // The same field on the other item stays collapsed.
    expect(
      tester.widget<Text>(find.text('note: $secondNote')).maxLines,
      isNotNull,
    );

    await tester.tap(find.text(strings.showLess));
    await tester.pump();

    expect(find.text(strings.showMore), findsNWidgets(2));
    expect(
      tester.widget<Text>(find.text('note: $firstNote')).maxLines,
      isNotNull,
    );
  });

  testWidgets('absent fields are not shown and null shows empty', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      arguments: {
        'line': {'productId': 'P1'},
      },
    );
    expect(find.text('line:'), findsOneWidget);
    expect(find.text('productId: P1'), findsOneWidget);
    expect(find.textContaining('note'), findsNothing);

    await _pumpCard(
      tester,
      arguments: {
        'line': {'productId': 'P1', 'note': null},
      },
    );
    expect(find.text('note: '), findsOneWidget);
  });

  testWidgets(
    'scalar, scalar-list, and empty-list arguments render as before',
    (tester) async {
      await _pumpCard(
        tester,
        arguments: {
          'id': 'abc123',
          'tags': ['a', 'b'],
          'none': [],
        },
      );

      expect(find.text('id: abc123'), findsOneWidget);
      expect(find.text('tags: [a, b]'), findsOneWidget);
      expect(find.text('none: []'), findsOneWidget);
      final idLine = tester.widget<Text>(find.text('id: abc123'));
      expect(idLine.textAlign, TextAlign.start);
    },
  );

  testWidgets('host-built maps without string key types still render', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      arguments: {
        'line': <Object, Object>{'productId': 'P1'},
        'lines': [
          <dynamic, dynamic>{'productId': 'P2'},
        ],
      },
    );

    expect(tester.takeException(), isNull);
    expect(find.text('productId: P1'), findsOneWidget);
    expect(find.text('productId: P2'), findsOneWidget);
  });

  testWidgets('a host confirmationDetail still replaces the arguments block', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      arguments: _twoLines(),
      actions: {
        'create_order': ActionPresentation(
          confirmationDetail: (context, detail) => const Text('host-detail'),
        ),
      },
    );

    expect(find.text('host-detail'), findsOneWidget);
    expect(find.text('lines:'), findsNothing);
    expect(find.text('1.'), findsNothing);
    expect(find.text('productId: P1'), findsNothing);
    expect(find.text(strings.argumentsHeading), findsNothing);
    expect(
      find.text(strings.confirmationTitle('Create order')),
      findsOneWidget,
    );
  });
}

Map<String, Object?> _twoLines() {
  return {
    'lines': [
      {'productId': 'P1', 'quantity': 2},
      {'productId': 'P2', 'quantity': 3},
    ],
  };
}

/// Pumps one pending [ConfirmationCard] with plain map and list arguments.
Future<ConfirmationEntry> _pumpCard(
  WidgetTester tester, {
  Map<String, Object?> arguments = const {},
  TextDirection textDirection = TextDirection.ltr,
  Map<String, ActionPresentation> actions = const {},
}) async {
  final entry = ConfirmationEntry(
    id: 'conf-1',
    request: ConfirmationRequest(
      toolCallId: 'call-1',
      actionName: 'create_order',
      description: 'Create an order.',
      arguments: arguments,
      idempotencyKey: 'idem-1',
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Directionality(
          textDirection: textDirection,
          child: ConfirmationCard(
            entry: entry,
            onAccept: () {},
            onReject: () {},
            actions: actions,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return entry;
}

/// The alignment a [Text] renders with, resolving `start` and `end` against
/// the line's own direction (or the layout's, when the line has none).
TextAlign _resolvedAlign(Text text, TextDirection layout) {
  final direction = text.textDirection ?? layout;
  return switch (text.textAlign ?? TextAlign.start) {
    TextAlign.start =>
      direction == TextDirection.rtl ? TextAlign.right : TextAlign.left,
    TextAlign.end =>
      direction == TextDirection.rtl ? TextAlign.left : TextAlign.right,
    final other => other,
  };
}

double _gap(WidgetTester tester) {
  return AgentChatTheme.of(tester.element(find.byType(ConfirmationCard))).gap!;
}

double _left(WidgetTester tester, Finder finder) {
  return tester.getTopLeft(finder).dx;
}

double _right(WidgetTester tester, Finder finder) {
  return tester.getTopRight(finder).dx;
}
