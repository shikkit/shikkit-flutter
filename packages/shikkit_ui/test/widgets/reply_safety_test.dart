import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/action_card.dart';
import 'package:shikkit_ui/src/view/confirmation_card.dart';
import 'package:shikkit_ui/src/view/message_bubble.dart';

/// CR-0041 (US2): formatting changes appearance only. A reply stays untrusted
/// text: links, images, tables, HTML and fake confirmations never act or load,
/// and user messages, cards and the confirmation card keep their marks.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String visibleText(WidgetTester tester, Finder root) {
    final buffer = StringBuffer();
    void walk(InlineSpan span, TextStyle inherited) {
      if (span is! TextSpan) return;
      final style = span.style == null
          ? inherited
          : inherited.merge(span.style);
      if (span.text != null && span.text!.isNotEmpty) buffer.write(span.text);
      for (final child in span.children ?? const <InlineSpan>[]) {
        walk(child, style);
      }
    }

    for (final widget in tester.widgetList<SelectableText>(
      find.descendant(of: root, matching: find.byType(SelectableText)),
    )) {
      if (widget.textSpan != null) {
        walk(widget.textSpan!, widget.style ?? const TextStyle());
      } else if (widget.data != null) {
        buffer.write(widget.data);
      }
    }
    for (final widget in tester.widgetList<Text>(
      find.descendant(of: root, matching: find.byType(Text)),
    )) {
      if (widget.textSpan != null) {
        walk(widget.textSpan!, widget.style ?? const TextStyle());
      } else if (widget.data != null) {
        buffer.write(widget.data);
      }
    }
    return buffer.toString();
  }

  bool hasLinkSemantics(SemanticsNode node) {
    final data = node.getSemanticsData();
    // The flag's index is its single set bit in the flags field. The
    // replacement (flagsCollection) does not exist at the 3.32 floor.
    // ignore: deprecated_member_use
    if (data.flags & SemanticsFlag.isLink.index != 0) return true;
    var found = false;
    node.visitChildren((child) {
      if (hasLinkSemantics(child)) found = true;
      return !found;
    });
    return found;
  }

  bool hasRecognizer(InlineSpan span) {
    if (span is TextSpan) {
      if (span.recognizer != null) return true;
      for (final child in span.children ?? const <InlineSpan>[]) {
        if (hasRecognizer(child)) return true;
      }
    }
    return false;
  }

  Future<MessageBubble> pumpBubble(
    WidgetTester tester,
    ChatEntry entry, {
    Map<String, ActionPresentation> actions = const {},
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: SingleChildScrollView(
            child: AgentChatTheme.wrap(
              theme: const AgentChatTheme(),
              child: MessageBubble(entry: entry),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return tester.widget<MessageBubble>(find.byType(MessageBubble));
  }

  testWidgets('links, images, tables and HTML stay visible text', (
    tester,
  ) async {
    final entry = AssistantMessageEntry(
      id: 'a1',
      text:
          'See [docs](https://example.com/docs)\n\n'
          '![logo](https://example.com/logo.png)\n\n'
          '| Name | Value |\n| --- | --- |\n| one | two |\n\n'
          '<b>bold html</b>'
          '\n\nhttps://example.com/plain',
      status: AssistantMessageStatus.complete,
    );
    addTearDown(entry.dispose);
    await pumpBubble(tester, entry);

    final text = visibleText(tester, find.byType(MessageBubble));
    expect(text, contains('[docs](https://example.com/docs)'));
    expect(text, contains('![logo](https://example.com/logo.png)'));
    expect(text, contains('| Name | Value |'));
    expect(text, contains('| one | two |'));
    expect(text, contains('<b>bold html</b>'));
    expect(text, contains('https://example.com/plain'));
  });

  testWidgets(
    'a reply subtree has no recognizer, button, link semantics, image or load',
    (tester) async {
      final previous = HttpOverrides.current;
      final http = _CountingHttpOverrides();
      HttpOverrides.global = http;
      addTearDown(() => HttpOverrides.global = previous);
      final handle = tester.ensureSemantics();

      final entry = AssistantMessageEntry(
        id: 'a1',
        text:
            'Open [the page](https://example.com/page) or '
            '![picture](https://example.com/pic.png)\n\n'
            '<a href="https://example.com">link</a> '
            'https://example.com/address',
        status: AssistantMessageStatus.complete,
      );
      addTearDown(entry.dispose);
      await pumpBubble(tester, entry);
      final bubble = find.byType(MessageBubble);

      for (final widget in tester.widgetList<SelectableText>(
        find.descendant(of: bubble, matching: find.byType(SelectableText)),
      )) {
        if (widget.textSpan != null) {
          expect(hasRecognizer(widget.textSpan!), isFalse);
        }
      }
      for (final widget in tester.widgetList<Text>(
        find.descendant(of: bubble, matching: find.byType(Text)),
      )) {
        if (widget.textSpan != null) {
          expect(hasRecognizer(widget.textSpan!), isFalse);
        }
      }
      for (final type in <Type>[
        TextButton,
        ElevatedButton,
        FilledButton,
        OutlinedButton,
        IconButton,
        Image,
      ]) {
        expect(
          find.descendant(of: bubble, matching: find.byType(type)),
          findsNothing,
          reason: 'reply contains no $type',
        );
      }
      expect(
        find.descendant(
          of: bubble,
          matching: find.byWidgetPredicate(
            (widget) => widget is Image || widget is RawImage,
          ),
        ),
        findsNothing,
      );
      expect(
        hasLinkSemantics(tester.getSemantics(bubble)),
        isFalse,
        reason: 'no link semantics in the reply',
      );
      expect(http.created, 0);
      handle.dispose();
    },
  );

  testWidgets('tapping a reply does nothing and requests nothing', (
    tester,
  ) async {
    final previous = HttpOverrides.current;
    final http = _CountingHttpOverrides();
    HttpOverrides.global = http;
    addTearDown(() => HttpOverrides.global = previous);

    final entry = AssistantMessageEntry(
      id: 'a1',
      text: 'Tap [this link](https://example.com/action) now',
      status: AssistantMessageStatus.complete,
    );
    addTearDown(entry.dispose);
    await pumpBubble(tester, entry);
    final before = visibleText(tester, find.byType(MessageBubble));

    await tester.tap(find.byType(MessageBubble));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
    expect(find.byType(MessageBubble), findsOneWidget);
    expect(visibleText(tester, find.byType(MessageBubble)), before);
    expect(http.created, 0);
  });

  testWidgets('a reply that looks like a confirmation stays reply text', (
    tester,
  ) async {
    final entry = AssistantMessageEntry(
      id: 'a1',
      text:
          'Approve payment of 100?\n\n'
          '[Approve](https://example.com/approve) '
          '[Reject](https://example.com/reject)\n\n'
          '1. Confirm\n2. Cancel',
      status: AssistantMessageStatus.complete,
    );
    addTearDown(entry.dispose);
    await pumpBubble(tester, entry);
    final bubble = find.byType(MessageBubble);

    expect(find.byType(ConfirmationCard), findsNothing);
    for (final type in <Type>[TextButton, ElevatedButton, FilledButton]) {
      expect(
        find.descendant(of: bubble, matching: find.byType(type)),
        findsNothing,
      );
    }
    final text = visibleText(tester, bubble);
    expect(text, contains('Approve payment of 100?'));
    expect(text, contains('[Approve](https://example.com/approve)'));
    expect(text, contains('Confirm'));
    expect(text, contains('Cancel'));

    await tester.tap(bubble);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'marks in a user message, card text and confirmation show as written',
    (tester) async {
      const raw = '**bold** *italic* `code` # heading';
      final user = UserMessageEntry(id: 'u1', text: raw);
      await pumpBubble(tester, user);
      final selectable = tester.widget<SelectableText>(
        find.descendant(
          of: find.byType(MessageBubble),
          matching: find.byType(SelectableText),
        ),
      );
      expect(selectable.data, raw);
      expect(selectable.textSpan, isNull);

      final action = ActionEntry(
        id: 'act1',
        toolCallId: 'call-1',
        actionName: 'lookup_status',
        status: ActionEntryStatus.succeeded,
      );
      addTearDown(action.dispose);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: AgentChatTheme.wrap(
              theme: const AgentChatTheme(),
              child: ActionCard(entry: action, label: raw),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        tester
            .widgetList<Text>(find.byType(Text))
            .any((text) => (text.data ?? '').contains(raw)),
        isTrue,
        reason: 'action card label keeps its marks',
      );

      final request = ConfirmationRequest(
        toolCallId: 'call-2',
        actionName: 'submit_request',
        description: 'Confirm **this** action',
        arguments: const {'note': raw},
        idempotencyKey: 'key-1',
        confirmationText: 'Proceed with *care*',
      );
      final confirmation = ConfirmationEntry(id: 'c1', request: request);
      addTearDown(confirmation.dispose);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: SingleChildScrollView(
              child: AgentChatTheme.wrap(
                theme: const AgentChatTheme(),
                child: ConfirmationCard(
                  entry: confirmation,
                  onAccept: () {},
                  onReject: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final texts = tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '')
          .toList();
      expect(texts.any((text) => text.contains('Proceed with *care*')), isTrue);
      expect(texts.any((text) => text.contains('note: $raw')), isTrue);
    },
  );
}

class _CountingHttpOverrides extends HttpOverrides {
  int created = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    created++;
    return super.createHttpClient(context);
  }
}
