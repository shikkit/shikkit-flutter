import 'dart:convert';
import 'dart:math' show min;

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The input field is internal to the view layer.
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/composer.dart' show Composer;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// Enough later turns to push a card far off screen, past the area the list
/// keeps built.
const _laterTurns = 10;

/// Height of the card's value box when it shows [value].
double _valueHeight(int value) => 24.0 + 8 * value;

/// Where the card under test comes from.
enum _Origin { thisVisit, restored }

/// One way to run a scenario: a card of this visit or a restored one, in
/// left-to-right or right-to-left text.
class _Variant {
  const _Variant(this.origin, this.direction);

  final _Origin origin;
  final TextDirection direction;

  /// Item id the card is keyed by.
  String get tag => switch (origin) {
    _Origin.thisVisit => '1',
    _Origin.restored => 'a',
  };

  /// The message shown above the card.
  String get textAbove => switch (origin) {
    _Origin.thisVisit => 'Check one',
    _Origin.restored => 'Where is my order?',
  };

  /// The message shown below the card.
  String get textBelow => switch (origin) {
    _Origin.thisVisit => 'Checked.',
    _Origin.restored => 'It is on its way.',
  };

  String get name => '${origin.name}, ${direction.name}';
}

/// Every variant a scenario runs for.
final _variants = [
  for (final origin in _Origin.values)
    for (final direction in [TextDirection.ltr, TextDirection.rtl])
      _Variant(origin, direction),
];

/// The test's own data behind one card.
class _Probe {
  /// What the card shows; its height grows with the value.
  final value = ValueNotifier<int>(0);

  /// How many times the card's button was tapped.
  final taps = ValueNotifier<int>(0);

  void dispose() {
    value.dispose();
    taps.dispose();
  }
}

/// A chat with the probe cards under test.
class _Chat {
  _Chat(List<String> tags) : probes = {for (final tag in tags) tag: _Probe()};

  late final AgentChatController controller;

  /// Probe data by item id.
  final Map<String, _Probe> probes;

  _Probe probe(String tag) => probes[tag]!;

  void dispose() {
    controller.dispose();
    for (final probe in probes.values) {
      probe.dispose();
    }
  }
}

/// The app's result card for `lookup_status`: a field of its own, with no
/// controller from outside, a button, the width it is given and a value from
/// the test. With [adaptive], the content is built inside a [LayoutBuilder].
class _ProbeCard extends StatefulWidget {
  const _ProbeCard({
    required this.tag,
    required this.value,
    required this.taps,
    required this.adaptive,
    this.adaptiveFrom,
  });

  /// Item id the action was run for, which names the card's parts.
  final String tag;

  /// The value the card shows.
  final ValueListenable<int> value;

  /// Counts the taps on the card's button.
  final ValueNotifier<int> taps;

  /// Whether the content is built inside a [LayoutBuilder].
  final bool adaptive;

  /// With [adaptive], the card has no [LayoutBuilder] until its value
  /// reaches this number.
  final int? adaptiveFrom;

  @override
  State<_ProbeCard> createState() => _ProbeCardState();
}

class _ProbeCardState extends State<_ProbeCard> {
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Widget _content(BoxConstraints? constraints, int value) {
    final tag = widget.tag;
    return Column(
      key: Key('probe-$tag'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: Key('probe-field-$tag'),
          controller: _field,
          decoration: InputDecoration(labelText: 'Note on item $tag'),
        ),
        if (constraints != null)
          Text('${constraints.maxWidth}', key: Key('probe-width-$tag')),
        SizedBox(
          key: Key('probe-value-$tag'),
          height: _valueHeight(value),
          child: Text('value $value'),
        ),
        TextButton(
          key: Key('probe-tap-$tag'),
          onPressed: () => widget.taps.value++,
          child: const Text('tap'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: widget.value,
      builder: (context, value, _) {
        final usesLayoutBuilder =
            widget.adaptive &&
            (widget.adaptiveFrom == null || value >= widget.adaptiveFrom!);
        if (!usesLayoutBuilder) return _content(null, value);
        return LayoutBuilder(
          key: Key('probe-layout-${widget.tag}'),
          builder: (context, constraints) => _content(constraints, value),
        );
      },
    );
  }
}

/// Where the card sits between the messages above and below it.
class _Around {
  _Around(WidgetTester tester, _Variant variant)
    : above = tester.getRect(_text(variant.textAbove)),
      card = tester.getRect(_card(variant.tag)),
      below = tester.getRect(_text(variant.textBelow));

  /// Rect of the message above the card.
  final Rect above;

  /// Rect of the card's content.
  final Rect card;

  /// Rect of the message below the card.
  final Rect below;

  /// Space between the message above and the card.
  double get gapAbove => card.top - above.bottom;

  /// Space between the card and the message below.
  double get gapBelow => below.top - card.bottom;

  /// Space the card takes between the two messages, gaps included.
  double get span => below.top - above.bottom;
}

Finder _card(String tag, {bool skipOffstage = true}) {
  return find.byKey(Key('probe-$tag'), skipOffstage: skipOffstage);
}

/// The field of the card run for item [tag].
Finder _field(String tag, {bool skipOffstage = true}) {
  return find.byKey(Key('probe-field-$tag'), skipOffstage: skipOffstage);
}

/// The card's text of the width it was given.
Finder _width(String tag) =>
    find.byKey(Key('probe-width-$tag'), skipOffstage: false);

/// The card's value box.
Finder _valueBox(String tag) =>
    find.byKey(Key('probe-value-$tag'), skipOffstage: false);

Finder _button(String tag) => find.byKey(Key('probe-tap-$tag'));

/// The card's [LayoutBuilder], which it has only when it adapts.
Finder _layoutBuilder(String tag) {
  return find.byKey(Key('probe-layout-$tag'), skipOffstage: false);
}

Finder _text(String text) => find.text(text, skipOffstage: false);

/// The chat's own input field.
Finder _composerField() {
  return find.descendant(
    of: find.byType(Composer),
    matching: find.byType(TextField),
  );
}

/// The transcript's scroll controller.
ScrollController _scroll(WidgetTester tester) {
  return tester.widget<ListView>(find.byType(ListView)).controller!;
}

/// Reads the width the card was last given.
double _widthShown(WidgetTester tester, String tag) {
  return double.parse(tester.widget<Text>(_width(tag)).data!);
}

/// Waits until the chat reaches [phase], then draws one more frame.
Future<void> _settle(
  WidgetTester tester,
  AgentChatController controller, {
  ChatPhase phase = ChatPhase.idle,
}) async {
  for (var i = 0; i < 60 && controller.phase != phase; i++) {
    await tester.pump();
  }
  expect(controller.phase, phase);
  await tester.pump();
}

/// Types [text] in the composer and presses Send.
Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(_composerField(), text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

/// Types [text] into the field of the card run for item [tag].
Future<void> _type(WidgetTester tester, String tag, String text) async {
  await tester.enterText(_field(tag), text);
  await tester.pump();
  expect(_fieldText(tester, tag), text);
}

/// What the field of the card run for item [tag] holds.
String _fieldText(WidgetTester tester, String tag) {
  return tester
      .widget<TextField>(_field(tag, skipOffstage: false))
      .controller!
      .text;
}

/// Sets the value of one card to [value], draws a frame and checks that no
/// error was reported.
Future<void> _changeTo(
  WidgetTester tester,
  _Chat chat,
  String tag,
  int value,
) async {
  chat.probe(tag).value.value = value;
  await tester.pump();
  expect(
    tester.takeException(),
    isNull,
    reason: 'after setting item $tag to $value',
  );
}

/// Scrolls the transcript to its oldest row, then draws a frame.
Future<void> _showOldest(WidgetTester tester) async {
  final scroll = _scroll(tester);
  // The end of a lazily built list is an estimate until it has been seen:
  // a jump can land short of it or past it, where no row is shown.
  for (var i = 0; i < 5; i++) {
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    if ((scroll.offset - scroll.position.maxScrollExtent).abs() < 0.5) return;
  }
  fail('the transcript did not reach its oldest row');
}

/// Scrolls the transcript back to the newest row, then draws a frame.
Future<void> _showNewest(WidgetTester tester) async {
  final scroll = _scroll(tester);
  scroll.jumpTo(scroll.position.minScrollExtent);
  await tester.pump();
}

/// Checks that the card of item [tag] is away: not shown, but still kept.
void _expectAway(String tag) {
  expect(
    _field(tag),
    findsNothing,
    reason: 'the card of item $tag is on screen',
  );
  expect(
    _field(tag, skipOffstage: false),
    findsOneWidget,
    reason: 'the card of item $tag was dropped instead of kept',
  );
}

/// Space left above the card when it is returned to.
const _returnMargin = 80.0;

/// The unchanged card, as last laid out, and the scroll offset that shows it.
typedef _AwayCard = ({_Around before, double target});

/// Brings an away card back once, while it is still unchanged, to read its
/// place between its neighbours and the offset that shows it. Then scrolls
/// to the newest row, so the card is away again.
///
/// The offset makes a later return a single exact `jumpTo`: a jump to the
/// estimated end of the list can land beyond the card, and the frame to check
/// is the first one that shows the card after a change.
Future<_AwayCard> _readAwayCard(WidgetTester tester, _Variant variant) async {
  await _showOldest(tester);
  final scroll = _scroll(tester);
  final listTop = tester.getRect(find.byType(ListView)).top;
  // Never past the end of the list, when less than the margin sits above
  // the card.
  final target =
      scroll.offset +
      min(listTop + _returnMargin - tester.getRect(_card(variant.tag)).top, 0);
  final before = _Around(tester, variant);
  await _showNewest(tester);
  _expectAway(variant.tag);
  return (before: before, target: target);
}

/// Brings the card back to the offset read by [_readAwayCard] with a single
/// `jumpTo` and draws one frame.
Future<void> _jumpBack(WidgetTester tester, double target) async {
  _scroll(tester).jumpTo(target);
  await tester.pump();
}

/// Pumps a chat that restores an earlier lookup with a stored result, which
/// the codec turns back into the probe card, between two messages.
Future<AgentChatController> _pumpRestored(
  WidgetTester tester,
  _Variant variant,
  List<ScriptedStreamResponse> responses,
  Map<String, ActionPresentation> actions,
) async {
  final now = DateTime.now();
  final at = now.toUtc().toIso8601String();
  final stored = StoredConversation(
    savedAt: now,
    lastActivityAt: now,
    rows: [
      {'kind': 'user', 'text': 'Where is my order?', 'at': at},
      {
        'kind': 'action',
        'name': 'lookup_status',
        'label': 'Lookup status',
        'arguments': {'id': 'a'},
        'status': 'succeeded',
        'at': at,
        'result': {'id': 'a', 'status': 'ready'},
      },
      {'kind': 'assistant', 'text': 'It is on its way.', 'at': at},
    ],
  );
  final store = FakeConversationStore(initial: {'u1': stored});
  final chat = ChatFixture(responses: responses);
  final controller = AgentChatController(
    conversation: chat.conversation,
    persistence: ChatPersistence(
      store: store,
      key: 'u1',
      mode: ConversationRestore.show,
    ),
  );
  await pumpChat(
    tester,
    fixture: chat,
    controller: controller,
    actions: actions,
    textDirection: variant.direction,
  );
  for (var i = 0; i < 20 && controller.entries.length < 3; i++) {
    await tester.pump();
  }
  expect(controller.entries, hasLength(3));
  await tester.pump();
  return controller;
}

/// Shows the probe card for [variant] between two messages and waits until
/// the chat is idle. With [chained], one model response asks for two items,
/// so two cards render in one action chain (this visit only).
Future<_Chat> _showCard(
  WidgetTester tester,
  _Variant variant, {
  bool adaptive = true,
  int? adaptiveFrom,
  bool chained = false,
}) async {
  final tags = chained ? ['1', '2'] : [variant.tag];
  final chat = _Chat(tags);
  addTearDown(chat.dispose);
  final actions = {
    'lookup_status': ActionPresentation(
      resultCodec: ResultCodec(
        toJson: (result) => result,
        fromJson: (json) => json,
      ),
      resultCard: (context, view) {
        final tag = view.arguments['id']! as String;
        final probe = chat.probe(tag);
        return _ProbeCard(
          tag: tag,
          value: probe.value,
          taps: probe.taps,
          adaptive: adaptive,
          adaptiveFrom: adaptiveFrom,
        );
      },
    ),
  };
  final fillers = [
    for (var i = 0; i < _laterTurns; i++) _reply('filler $i $_longText'),
  ];
  switch (variant.origin) {
    case _Origin.thisVisit:
      final fixture = ChatFixture(
        responses: [
          if (chained)
            _chain(['call-1', 'call-2'], tags)
          else
            _call('call-1', variant.tag),
          _reply(chained ? 'Both checked.' : 'Checked.'),
          ...fillers,
        ],
      );
      await pumpChat(
        tester,
        fixture: fixture,
        actions: actions,
        textDirection: variant.direction,
      );
      chat.controller = fixture.controller!;
      await _send(tester, chained ? 'Check both' : 'Check one');
      await _settle(tester, chat.controller);
    case _Origin.restored:
      chat.controller = await _pumpRestored(tester, variant, fillers, actions);
  }
  for (final tag in tags) {
    expect(_field(tag), findsOneWidget);
  }
  return chat;
}

/// Sends [_laterTurns] long replies, the first through the composer so the
/// card's field loses focus, and checks that each card in [tags] is away:
/// not shown, but still kept.
Future<void> _sendAway(
  WidgetTester tester,
  _Chat chat,
  List<String> tags,
) async {
  final controller = chat.controller;
  await _send(tester, 'filler 0');
  await _settle(tester, controller);
  for (var i = 1; i < _laterTurns; i++) {
    await controller.send('filler $i');
  }
  await tester.pump();
  expect(tester.takeException(), isNull);
  for (final tag in tags) {
    _expectAway(tag);
  }
}

void main() {
  group('a card that adapts to its width reports no error while it is away', () {
    for (final variant in _variants) {
      final tag = variant.tag;
      final name = variant.name;

      testWidgets('after one change, then two more ($name)', (tester) async {
        final chat = await _showCard(tester, variant);
        await _sendAway(tester, chat, [tag]);

        await _changeTo(tester, chat, tag, 1);
        await _changeTo(tester, chat, tag, 2);
        await _changeTo(tester, chat, tag, 3);
      });

      testWidgets('when it first adapts while it is away ($name)', (
        tester,
      ) async {
        final chat = await _showCard(tester, variant, adaptiveFrom: 1);
        expect(_layoutBuilder(tag), findsNothing);
        await _sendAway(tester, chat, [tag]);

        await _changeTo(tester, chat, tag, 1);
        await _showOldest(tester);

        expect(tester.takeException(), isNull);
        expect(_layoutBuilder(tag), findsOneWidget);
        expect(find.text('value 1'), findsOneWidget);
        expect(
          _widthShown(tester, tag),
          tester.getSize(_card(tag, skipOffstage: false)).width,
        );
      });

      testWidgets('when a new chat removes it after a change ($name)', (
        tester,
      ) async {
        final chat = await _showCard(tester, variant);
        await _sendAway(tester, chat, [tag]);
        await _changeTo(tester, chat, tag, 1);

        await chat.controller.startNewChat();
        await tester.pump();

        expect(chat.controller.entries, isEmpty);
        expect(_card(tag, skipOffstage: false), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pump();
        expect(tester.takeException(), isNull);
      });

      testWidgets('when the chat is closed after a change ($name)', (
        tester,
      ) async {
        final chat = await _showCard(tester, variant);
        await _sendAway(tester, chat, [tag]);
        await _changeTo(tester, chat, tag, 1);

        await tester.pumpWidget(const MaterialApp(home: SizedBox()));

        expect(_card(tag, skipOffstage: false), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }

    for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
      // Restored actions never chain, so the chain is of this visit only.
      final variant = _Variant(_Origin.thisVisit, direction);

      testWidgets(
        'when every card of an action chain changes (this visit, ${direction.name})',
        (tester) async {
          final chat = await _showCard(tester, variant, chained: true);
          final actions = chat.controller.entries
              .whereType<ActionEntry>()
              .toList();
          expect(actions, hasLength(2));
          // Consecutive actions render as one chain.
          expect(
            chat.controller.entries.indexOf(actions[1]) -
                chat.controller.entries.indexOf(actions[0]),
            1,
          );
          await _sendAway(tester, chat, ['1', '2']);

          await _changeTo(tester, chat, '1', 2);
          await _changeTo(tester, chat, '2', 3);

          await _showOldest(tester);
          expect(tester.takeException(), isNull);
          expect(find.text('value 2'), findsOneWidget);
          expect(find.text('value 3'), findsOneWidget);
        },
      );
    }
  });

  group('a card that adapts to its width comes back complete', () {
    for (final variant in _variants) {
      final tag = variant.tag;
      final name = variant.name;

      for (final (change, start, end) in [('grows', 0, 3), ('shrinks', 4, 1)]) {
        testWidgets('when its height $change while it was away ($name)', (
          tester,
        ) async {
          final chat = await _showCard(tester, variant);
          await _type(tester, tag, 'typed note');
          await _changeTo(tester, chat, tag, start);
          await _sendAway(tester, chat, [tag]);
          final away = await _readAwayCard(tester, variant);
          expect(_fieldText(tester, tag), 'typed note');

          await _changeTo(tester, chat, tag, end);
          _expectAway(tag);
          await _jumpBack(tester, away.target);

          // The first frame that shows the card.
          final after = _Around(tester, variant);
          expect(
            tester.takeException(),
            isNull,
            reason: 'no error is reported on the first frame back',
          );
          expect(find.text('value $end'), findsOneWidget);
          expect(find.text('value $start'), findsNothing);
          expect(tester.getSize(_valueBox(tag)).height, _valueHeight(end));
          expect(
            after.card.height - away.before.card.height,
            _valueHeight(end) - _valueHeight(start),
            reason: 'the card takes the height of its newest data',
          );
          expect(
            after.span - away.before.span,
            _valueHeight(end) - _valueHeight(start),
            reason: 'the messages around it move with its height',
          );
          expect(
            after.gapAbove,
            away.before.gapAbove,
            reason: 'the gap above the card changed',
          );
          expect(
            after.gapBelow,
            away.before.gapBelow,
            reason: 'the gap below the card changed',
          );
          expect(_fieldText(tester, tag), 'typed note');

          await tester.tap(_button(tag));
          await tester.pump();
          expect(chat.probe(tag).taps.value, 1);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('at the width of a resized window ($name)', (tester) async {
        final chat = await _showCard(tester, variant);
        final widthBefore = _widthShown(tester, tag);
        final before = _Around(tester, variant);
        await _sendAway(tester, chat, [tag]);

        // A narrower window: 500 by 600 points, at 3 pixels a point.
        tester.view.physicalSize = const Size(1500, 1800);
        addTearDown(tester.view.reset);
        await tester.pump();
        expect(tester.takeException(), isNull);
        _expectAway(tag);

        await _showOldest(tester);
        expect(tester.takeException(), isNull);
        final width = _widthShown(tester, tag);
        final card = tester.getRect(_card(tag));
        final list = tester.getRect(find.byType(ListView));
        expect(width, isNot(widthBefore));
        expect(card.width, width);
        expect(card.left, greaterThanOrEqualTo(list.left));
        expect(card.right, lessThanOrEqualTo(list.right));
        // The card's height still fits between its neighbours.
        final after = _Around(tester, variant);
        expect(after.card.height, before.card.height);
        expect(after.gapAbove, before.gapAbove);
        expect(after.gapBelow, before.gapBelow);
      });
    }
  });

  group(
    'a card that adapts to its width moves the messages around it while it is visible',
    () {
      for (final variant in _variants) {
        final tag = variant.tag;
        final name = variant.name;

        testWidgets('when it grows and shrinks while visible ($name)', (
          tester,
        ) async {
          final chat = await _showCard(tester, variant);
          final before = _Around(tester, variant);

          await _changeTo(tester, chat, tag, 3);
          final grown = _Around(tester, variant);
          expect(
            grown.card.height - before.card.height,
            _valueHeight(3) - _valueHeight(0),
          );
          expect(
            grown.span - before.span,
            _valueHeight(3) - _valueHeight(0),
            reason: 'the messages around it move with its height',
          );

          await _changeTo(tester, chat, tag, 1);
          final shrunk = _Around(tester, variant);
          expect(
            shrunk.card.height - before.card.height,
            _valueHeight(1) - _valueHeight(0),
          );
          expect(
            shrunk.span - before.span,
            _valueHeight(1) - _valueHeight(0),
            reason: 'the messages around it move with its height',
          );
          expect(shrunk.gapAbove, before.gapAbove);
          expect(shrunk.gapBelow, before.gapBelow);
        });
      }
    },
  );

  group('a card that does not adapt to its width behaves as before', () {
    for (final variant in _variants) {
      final tag = variant.tag;
      final name = variant.name;

      testWidgets('after it was away and changed ($name)', (tester) async {
        final chat = await _showCard(tester, variant, adaptive: false);
        expect(_layoutBuilder(tag), findsNothing);
        await _type(tester, tag, 'typed note');
        await _sendAway(tester, chat, [tag]);
        final away = await _readAwayCard(tester, variant);

        await _changeTo(tester, chat, tag, 3);
        _expectAway(tag);
        await _jumpBack(tester, away.target);

        // The first frame that shows the card.
        final after = _Around(tester, variant);
        expect(tester.takeException(), isNull);
        expect(find.text('value 3'), findsOneWidget);
        expect(
          after.card.height - away.before.card.height,
          _valueHeight(3) - _valueHeight(0),
        );
        expect(after.gapAbove, away.before.gapAbove);
        expect(after.gapBelow, away.before.gapBelow);
        expect(_fieldText(tester, tag), 'typed note');

        await tester.tap(_button(tag));
        await tester.pump();
        expect(chat.probe(tag).taps.value, 1);
        expect(tester.takeException(), isNull);
      });
    }
  });
}

/// A reply of several lines, so a few turns fill more than a screen.
const _longText =
    'one two three four five six seven eight nine ten eleven twelve thirteen '
    'fourteen fifteen sixteen seventeen eighteen nineteen twenty twenty-one '
    'twenty-two twenty-three twenty-four twenty-five twenty-six twenty-seven '
    'twenty-eight twenty-nine thirty thirty-one thirty-two thirty-three';

/// One model call asking for [name] to run on item [itemId].
ScriptedStreamResponse _call(
  String callId,
  String itemId, {
  String name = 'lookup_status',
  Map<String, Object?> arguments = const {},
}) {
  return ScriptedStreamResponse(
    response: _toolCalls(callId, itemId, name: name, arguments: arguments),
  );
}

/// One model response that asks for [itemIds] in a row, so their cards
/// render in one action chain.
ScriptedStreamResponse _chain(List<String> callIds, List<String> itemIds) {
  return ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        for (var i = 0; i < callIds.length; i++)
          ToolCall(
            id: callIds[i],
            name: 'lookup_status',
            argumentsJson: jsonEncode({'id': itemIds[i]}),
          ),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

ModelResponse _toolCalls(
  String callId,
  String itemId, {
  String name = 'lookup_status',
  Map<String, Object?> arguments = const {},
}) {
  return ModelResponse(
    toolCalls: [
      ToolCall(
        id: callId,
        name: name,
        argumentsJson: jsonEncode({'id': itemId, ...arguments}),
      ),
    ],
    finishReason: 'tool_calls',
  );
}

/// One complete reply, [text].
ScriptedStreamResponse _reply(String text) {
  return ScriptedStreamResponse(
    chunks: [text],
    response: ModelResponse(content: text, finishReason: 'stop'),
  );
}
