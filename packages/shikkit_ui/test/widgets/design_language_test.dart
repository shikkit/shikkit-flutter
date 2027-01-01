import 'dart:async';
import 'dart:collection';

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/action_card.dart';
import 'package:shikkit_ui/src/view/composer.dart';
import 'package:shikkit_ui/src/view/confirmation_card.dart';
import 'package:shikkit_ui/src/view/status_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/contrast.dart';
import '../support/seed_schemes.dart';

/// The design language observable end-to-end with default theming (US1).
///
/// The 8 phase scenes from the design artifact are pumped with the default
/// theme and must obey the system's three structural rules:
///
/// 1. Solid primary appears only on the person's own decisive surfaces —
///    their bubble, Send, and Approve (FR-005). The interim full-width status
///    slab is out of this rule's scope until US5 replaces it with tonal
///    strips; those strips' colors are pinned by `status_strip_test.dart`.
/// 2. Status renderings pair a glyph with a label, never color alone. Today
///    that covers the action rows; terminal markers, inline notices, the
///    confirmation status chip, and the status strip join as their restyle
///    tasks land, each pinned by its own suite.
/// 3. The tonal hierarchy is ordered card < assistant-bubble/composer < pill.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('phase scenes', () {
    testWidgets('empty scene shows the scheme-derived graphic', (tester) async {
      final chat = await pumpChat(tester);
      addTearDown(chat.controller!.dispose);
      await tester.pump();

      expect(find.text(ShikKitStrings.en.emptyStateTitle), findsOneWidget);
      expect(find.text(ShikKitStrings.en.emptyStateBody), findsOneWidget);
      // The geometric graphic is present and purely scheme-derived.
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.painter != null &&
              widget.size == const Size.square(148),
        ),
        findsOneWidget,
      );
      expectSolidPrimaryOnlyOnPerson(tester);
    });

    testWidgets('thinking scene keeps primary off every surface', (
      tester,
    ) async {
      final hold = Completer<void>();
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['Hi'],
              gates: [hold],
              response: const ModelResponse(
                content: 'Hi',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Hello');
      await untilPhase(chat.controller!, ChatPhase.thinking);
      await tester.pump();

      expectSolidPrimaryOnlyOnPerson(tester, userText: 'Hello');
      expectUserBubbleIsPrimary(tester, 'Hello');
    });

    testWidgets('streaming scene keeps primary off every surface', (
      tester,
    ) async {
      final hold = Completer<void>();
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['Hello ', 'there'],
              gates: [null, hold],
              response: const ModelResponse(
                content: 'Hello there',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Hello');
      await untilPhase(chat.controller!, ChatPhase.responding);
      await tester.pump();

      expect(find.text('Hello '), findsOneWidget);
      expectSolidPrimaryOnlyOnPerson(tester, userText: 'Hello');
      expectUserBubbleIsPrimary(tester, 'Hello');
    });

    testWidgets('awaiting-confirmation scene keeps primary off surfaces', (
      tester,
    ) async {
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(responses: [_submitResponse()]),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Submit it');
      await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
      await tester.pump();

      expectSolidPrimaryOnlyOnPerson(tester, userText: 'Submit it');
      expectUserBubbleIsPrimary(tester, 'Submit it');
    });

    testWidgets('resolved-confirmation scene keeps primary off surfaces', (
      tester,
    ) async {
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(responses: [_submitResponse(), _reply('Done')]),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Submit it');
      await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
      chat.controller!.resolveConfirmation(
        _pending(chat.controller!).id,
        approve: true,
      );
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      expect(find.text(ShikKitStrings.en.statusApproved), findsOneWidget);
      expectSolidPrimaryOnlyOnPerson(tester, userText: 'Submit it');
      expectUserBubbleIsPrimary(tester, 'Submit it');
    });

    testWidgets('action-chain scene pairs every status glyph with a label', (
      tester,
    ) async {
      final conversation = _chainConversation();
      final controller = AgentChatController(conversation: conversation);
      addTearDown(controller.dispose);
      await pumpChat(tester, controller: controller);

      await typeAndSend(tester, 'Run both');
      await untilPhase(controller, ChatPhase.error);
      await tester.pump();

      final cards = find.byType(ActionCard).evaluate();
      expect(cards, hasLength(2));
      for (final card in cards) {
        expectGlyphPairedWithLabel(card);
      }
      expectSolidPrimaryOnlyOnPerson(tester, userText: 'Run both');
      expectUserBubbleIsPrimary(tester, 'Run both');
    });

    testWidgets('error scene keeps primary off every surface', (tester) async {
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: const [
            ScriptedStreamResponse(
              chunks: _ChunksThatFailAfterFirst('Partial'),
              response: ModelResponse(content: 'Partial', finishReason: 'stop'),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Break');
      await untilPhase(chat.controller!, ChatPhase.error);
      await tester.pump();

      expectSolidPrimaryOnlyOnPerson(tester, userText: 'Break');
      expectUserBubbleIsPrimary(tester, 'Break');
    });

    testWidgets('budget and signed-out scenes keep primary off surfaces', (
      tester,
    ) async {
      final budget = await pumpChat(
        tester,
        fixture: ChatFixture(
          budget: ConversationBudgetGuard(
            0,
            const Pricing(inputPerMillionTokens: 1, outputPerMillionTokens: 1),
          ),
        ),
      );
      addTearDown(budget.controller!.dispose);
      await typeAndSend(tester, 'Spend');
      await untilPhase(budget.controller!, ChatPhase.budgetExceeded);
      await tester.pump();
      expectSolidPrimaryOnlyOnPerson(tester, userText: 'Spend');
      expectUserBubbleIsPrimary(tester, 'Spend');

      final signedOut = await pumpChat(
        tester,
        fixture: ChatFixture(signedIn: false),
      );
      addTearDown(signedOut.controller!.dispose);
      await typeAndSend(tester, 'Hello?');
      await untilPhase(signedOut.controller!, ChatPhase.signedOut);
      await tester.pump();
      // The sign-in gate blocks before any entry is added, so there is no
      // user bubble here — the scan simply allows primary nowhere.
      expectSolidPrimaryOnlyOnPerson(tester);
    });
  });

  group('tonal hierarchy', () {
    testWidgets('card < assistant-bubble/composer < pill by scheme tone', (
      tester,
    ) async {
      for (final seed in SeedScheme.values) {
        for (final brightness in Brightness.values) {
          final scheme = seedColorScheme(seed, brightness);
          final theme = await _resolveTheme(tester, scheme);
          final label = '${seed.name}/${brightness.name}';

          final card = relativeLuminance(scheme.surfaceContainerLow);
          final bubble = relativeLuminance(theme.assistantBubbleColor!);
          final composer = relativeLuminance(
            theme.composerDecoration!.fillColor!,
          );
          final pill = relativeLuminance(theme.jumpSurface!);

          // The assistant bubble and the composer field are the same tone.
          expect(bubble, composer, reason: '$label bubble/composer tone');
          if (brightness == Brightness.light) {
            expect(
              card,
              greaterThan(bubble),
              reason: '$label cards must be quieter than bubbles in light',
            );
            expect(
              bubble,
              greaterThan(pill),
              reason: '$label pills must outrank bubbles in light',
            );
          } else {
            expect(
              card,
              lessThan(bubble),
              reason: '$label cards must be quieter than bubbles in dark',
            );
            expect(
              bubble,
              lessThan(pill),
              reason: '$label pills must outrank bubbles in dark',
            );
          }
        }
      }
    });
  });
}

/// Walks the tree and fails when a solid [ColorScheme.primary] fill sits
/// outside the person's own surfaces: the user bubble (a bubble containing
/// [userText]), the composer (Send), and the confirmation card (Approve).
///
/// The interim status slab is skipped: US5 replaces it with tonal strips.
void expectSolidPrimaryOnlyOnPerson(WidgetTester tester, {String? userText}) {
  final primary = _primaryOf(tester);
  final offenders = <Element>[];
  void visit(Element element) {
    if (element.widget is StatusBanner) return;
    final fill = _solidFillOf(element.widget);
    if (fill != null &&
        fill == primary &&
        !_containsSelectableText(element, userText) &&
        !_hasAncestor<Composer>(element) &&
        !_hasAncestor<ConfirmationCard>(element)) {
      offenders.add(element);
    }
    element.visitChildElements(visit);
  }

  tester.element(find.byType(AgentChatView)).visitChildElements(visit);
  expect(
    offenders,
    isEmpty,
    reason:
        'Solid primary ${offenders.map((e) => e.widget)} may appear only on '
        'the user bubble, Send, and Approve.',
  );
}

/// The bubble holding [userText] must be the one surface filled with primary.
void expectUserBubbleIsPrimary(WidgetTester tester, String userText) {
  final primary = _primaryOf(tester);
  final bubbles = find
      .byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox && widget.decoration is ShapeDecoration,
      )
      .evaluate()
      .where((element) => _containsSelectableText(element, userText));
  expect(bubbles, isNotEmpty, reason: 'No bubble contains "$userText".');
  for (final bubble in bubbles) {
    final decoration =
        (bubble.widget as DecoratedBox).decoration as ShapeDecoration;
    expect(
      decoration.color,
      primary,
      reason: 'The user bubble must carry the solid primary fill.',
    );
  }
}

/// Fails unless [card]'s subtree pairs at least one glyph (an [Icon]) with at
/// least one label (a [Text]) — state is never color alone.
void expectGlyphPairedWithLabel(Element card) {
  var glyph = false;
  var label = false;
  void visit(Element element) {
    final widget = element.widget;
    if (widget is Icon) glyph = true;
    if (widget is Text) label = true;
    element.visitChildElements(visit);
  }

  card.visitChildElements(visit);
  final description = (card.widget as ActionCard).entry.actionName;
  expect(glyph, isTrue, reason: '"$description" status has no glyph.');
  expect(label, isTrue, reason: '"$description" status has no label.');
}

Color _primaryOf(WidgetTester tester) {
  return Theme.of(
    tester.element(find.byType(AgentChatView)),
  ).colorScheme.primary;
}

Color? _solidFillOf(Widget widget) {
  if (widget is ColoredBox) return widget.color;
  if (widget is DecoratedBox) {
    final decoration = widget.decoration;
    if (decoration is BoxDecoration) return decoration.color;
    if (decoration is ShapeDecoration) return decoration.color;
  }
  if (widget is Material) return widget.color;
  return null;
}

bool _hasAncestor<T extends Widget>(Element element) {
  return element.findAncestorWidgetOfExactType<T>() != null;
}

/// Whether [element]'s subtree contains a [SelectableText] or [Text] holding
/// exactly [text]. A null [text] never matches.
bool _containsSelectableText(Element element, String? text) {
  if (text == null) return false;
  var found = false;
  void visit(Element child) {
    if (found) return;
    final widget = child.widget;
    if (widget is SelectableText && widget.data == text ||
        widget is Text && widget.data == text) {
      found = true;
      return;
    }
    child.visitChildElements(visit);
  }

  element.visitChildElements(visit);
  return found;
}

ScriptedStreamResponse _submitResponse() {
  return const ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-submit',
          name: 'submit_request',
          argumentsJson: '{"id":"abc123","note":"hello"}',
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

ScriptedStreamResponse _reply(String text) {
  return ScriptedStreamResponse(
    chunks: [text],
    response: ModelResponse(content: text, finishReason: 'stop'),
  );
}

ConfirmationEntry _pending(AgentChatController controller) {
  return controller.entries.whereType<ConfirmationEntry>().singleWhere(
    (entry) => entry.status == ConfirmationStatus.pending,
  );
}

/// Conversation whose two read-only tools chain in one turn: one succeeds and
/// one throws, so the transcript shows a succeeded and a failed action row.
AgentConversation _chainConversation() {
  return AgentConversation(
    provider: ScriptedStreamingProvider(const [
      ScriptedStreamResponse(
        response: ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call-ok',
              name: 'check_status',
              argumentsJson: '{"id":"1"}',
            ),
            ToolCall(
              id: 'call-bad',
              name: 'explode',
              argumentsJson: '{"id":"2"}',
            ),
          ],
          finishReason: 'tool_calls',
        ),
      ),
    ]),
    tools: AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'check_status',
          description: 'Check one item.',
          params: [ParamSpec.string('id', 'Item id.')],
          risk: Risk.read,
          handler: (args, _) => {'id': args['id'], 'status': 'ready'},
        ),
      )
      ..add(
        AgentTool(
          name: 'explode',
          description: 'Always fails.',
          params: [ParamSpec.string('id', 'Item id.')],
          risk: Risk.read,
          handler: (args, _) => throw StateError('boom'),
        ),
      ),
    isAuthenticated: () => true,
  );
}

/// Chunks whose second element throws mid-stream, forcing the error phase.
class _ChunksThatFailAfterFirst with ListMixin<String> {
  const _ChunksThatFailAfterFirst(this.opening);

  final String opening;

  @override
  int get length => 2;

  @override
  set length(int newLength) => throw UnsupportedError('fixed');

  @override
  String operator [](int index) =>
      index == 0 ? opening : throw StateError('stream broke');

  @override
  void operator []=(int index, String value) => throw UnsupportedError('fixed');
}

Future<void> typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 30 && controller.phase != phase; i++) {
    await (WidgetsBinding.instance as TestWidgetsFlutterBinding).pump(
      Duration.zero,
    );
  }
  expect(controller.phase, phase);
}

Future<AgentChatTheme> _resolveTheme(WidgetTester tester, ColorScheme scheme) {
  late AgentChatTheme resolved;
  return tester
      .pumpWidget(
        // A plain Theme, not MaterialApp: repumping MaterialApp with a new
        // theme does not propagate to dependents in widget tests.
        Theme(
          data: ThemeData(colorScheme: scheme),
          child: Builder(
            builder: (context) {
              resolved = AgentChatTheme.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      )
      .then((_) => resolved);
}
