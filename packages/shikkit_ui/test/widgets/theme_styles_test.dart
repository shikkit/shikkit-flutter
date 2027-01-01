import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// Internal resolver, hidden from the package export.
// ignore: implementation_imports
import 'package:shikkit_ui/src/theme/agent_chat_theme.dart'
    show ResolvedChatStyles, resolveChatStyles;

void main() {
  group('ChatBlockStyle', () {
    const red = Color(0xFFAA0000);
    const blue = Color(0xFF0000AA);
    const radiusA = BorderRadius.all(Radius.circular(4));
    const radiusB = BorderRadius.all(Radius.circular(12));
    const paddingA = EdgeInsetsDirectional.fromSTEB(1, 2, 3, 4);
    const paddingB = EdgeInsetsDirectional.fromSTEB(5, 6, 7, 8);

    test('default constructor is not plain', () {
      const style = ChatBlockStyle(
        backgroundColor: red,
        borderColor: blue,
        borderRadius: radiusA,
        padding: paddingA,
      );
      expect(style.isPlain, isFalse);
      expect(style.backgroundColor, red);
      expect(style.borderColor, blue);
      expect(style.borderRadius, radiusA);
      expect(style.padding, paddingA);
    });

    test('plain constructor sets isPlain and clears block decoration', () {
      const style = ChatBlockStyle.plain(padding: paddingA);
      expect(style.isPlain, isTrue);
      expect(style.backgroundColor, isNull);
      expect(style.borderColor, isNull);
      expect(style.borderRadius, isNull);
      expect(style.padding, paddingA);
    });

    test('copyWith replaces only the given fields and keeps isPlain', () {
      const original = ChatBlockStyle(
        backgroundColor: red,
        borderColor: blue,
        borderRadius: radiusA,
        padding: paddingA,
      );
      final copied = original.copyWith(
        backgroundColor: blue,
        padding: paddingB,
      );
      expect(copied.backgroundColor, blue);
      expect(copied.borderColor, original.borderColor);
      expect(copied.borderRadius, original.borderRadius);
      expect(copied.padding, paddingB);
      expect(copied.isPlain, isFalse);

      const plain = ChatBlockStyle.plain(padding: paddingA);
      final stillPlain = plain.copyWith(
        backgroundColor: red,
        borderColor: blue,
        borderRadius: radiusA,
        padding: paddingB,
      );
      expect(stillPlain.isPlain, isTrue);
      expect(stillPlain.padding, paddingB);
    });

    test(
      'lerpTo interpolates both-set fields and switches the rest at 0.5',
      () {
        const start = ChatBlockStyle(
          backgroundColor: red,
          borderColor: red,
          borderRadius: radiusA,
          padding: paddingA,
        );
        const end = ChatBlockStyle(
          backgroundColor: blue,
          borderColor: blue,
          borderRadius: radiusB,
          padding: paddingB,
        );
        final mid = start.lerpTo(end, 0.5);
        expect(mid.backgroundColor, Color.lerp(red, blue, 0.5));
        expect(mid.borderColor, Color.lerp(red, blue, 0.5));
        expect(
          mid.borderRadius,
          BorderRadiusGeometry.lerp(radiusA, radiusB, 0.5),
        );
        expect(mid.padding, EdgeInsetsGeometry.lerp(paddingA, paddingB, 0.5));

        // A field set on one side only switches at the midpoint.
        const partialStart = ChatBlockStyle(backgroundColor: red);
        const partialEnd = ChatBlockStyle(borderColor: blue);
        final before = partialStart.lerpTo(partialEnd, 0.4);
        expect(before.backgroundColor, red);
        expect(before.borderColor, isNull);
        final after = partialStart.lerpTo(partialEnd, 0.6);
        expect(after.backgroundColor, isNull);
        expect(after.borderColor, blue);

        // Both sides null stays null.
        final empty = const ChatBlockStyle().lerpTo(
          const ChatBlockStyle(),
          0.5,
        );
        expect(empty.backgroundColor, isNull);
        expect(empty.borderColor, isNull);
        expect(empty.borderRadius, isNull);
        expect(empty.padding, isNull);

        // Identity ends and null other follow AgentChatMotion.
        expect(identical(start.lerpTo(end, 0), start), isTrue);
        expect(identical(start.lerpTo(end, 1), end), isTrue);
        expect(identical(start.lerpTo(null, 0.5), start), isTrue);
      },
    );

    test('lerpTo switches isPlain at 0.5', () {
      const open = ChatBlockStyle(backgroundColor: red);
      const plain = ChatBlockStyle.plain(padding: paddingA);
      expect(open.lerpTo(plain, 0.4).isPlain, isFalse);
      expect(open.lerpTo(plain, 0.6).isPlain, isTrue);
      expect(plain.lerpTo(open, 0.4).isPlain, isTrue);
      expect(plain.lerpTo(open, 0.6).isPlain, isFalse);
    });

    test('equality and hashCode cover every field, including isPlain', () {
      const base = ChatBlockStyle(
        backgroundColor: red,
        borderColor: blue,
        borderRadius: radiusA,
        padding: paddingA,
      );
      const same = ChatBlockStyle(
        backgroundColor: red,
        borderColor: blue,
        borderRadius: radiusA,
        padding: paddingA,
      );
      expect(base, same);
      expect(base.hashCode, same.hashCode);

      expect(base == base.copyWith(backgroundColor: blue), isFalse);
      expect(base == base.copyWith(borderColor: red), isFalse);
      expect(base == base.copyWith(borderRadius: radiusB), isFalse);
      expect(base == base.copyWith(padding: paddingB), isFalse);
      expect(base == const ChatBlockStyle.plain(padding: paddingA), isFalse);
      expect(
        const ChatBlockStyle.plain(padding: paddingA) ==
            const ChatBlockStyle.plain(padding: paddingB),
        isFalse,
      );
      expect(
        const ChatBlockStyle.plain(padding: paddingA) ==
            const ChatBlockStyle.plain(padding: paddingA),
        isTrue,
      );
    });
  });

  group('ConfirmationButtonsStyle', () {
    const acceptA = ButtonStyle(
      backgroundColor: WidgetStatePropertyAll(Color(0xFF111111)),
    );
    const acceptB = ButtonStyle(
      backgroundColor: WidgetStatePropertyAll(Color(0xFF222222)),
    );
    const rejectA = ButtonStyle(
      foregroundColor: WidgetStatePropertyAll(Color(0xFF333333)),
    );
    const rejectB = ButtonStyle(
      foregroundColor: WidgetStatePropertyAll(Color(0xFF444444)),
    );

    test('ConfirmationButtonsLayout has the three expected values', () {
      expect(ConfirmationButtonsLayout.values, const [
        ConfirmationButtonsLayout.sideBySide,
        ConfirmationButtonsLayout.stacked,
        ConfirmationButtonsLayout.fullWidth,
      ]);
    });

    test('copyWith replaces only the given fields', () {
      const original = ConfirmationButtonsStyle(
        accept: acceptA,
        reject: rejectA,
        layout: ConfirmationButtonsLayout.stacked,
      );
      final copied = original.copyWith(
        accept: acceptB,
        layout: ConfirmationButtonsLayout.fullWidth,
      );
      expect(copied.accept, acceptB);
      expect(copied.reject, rejectA);
      expect(copied.layout, ConfirmationButtonsLayout.fullWidth);
      expect(original.accept, acceptA);
      expect(original.reject, rejectA);
      expect(original.layout, ConfirmationButtonsLayout.stacked);
    });

    test('lerpTo uses ButtonStyle.lerp when both set, switch at 0.5', () {
      const start = ConfirmationButtonsStyle(
        accept: acceptA,
        reject: rejectA,
        layout: ConfirmationButtonsLayout.sideBySide,
      );
      const end = ConfirmationButtonsStyle(
        accept: acceptB,
        reject: rejectB,
        layout: ConfirmationButtonsLayout.stacked,
      );
      final mid = start.lerpTo(end, 0.5);
      expect(mid.accept, isNot(acceptA));
      expect(mid.accept, isNot(acceptB));
      expect(
        mid.accept?.backgroundColor?.resolve(const <WidgetState>{}),
        Color.lerp(
          acceptA.backgroundColor!.resolve(const <WidgetState>{}),
          acceptB.backgroundColor!.resolve(const <WidgetState>{}),
          0.5,
        ),
      );
      expect(mid.reject, isNot(rejectA));
      expect(mid.reject, isNot(rejectB));
      expect(
        mid.reject?.foregroundColor?.resolve(const <WidgetState>{}),
        Color.lerp(
          rejectA.foregroundColor!.resolve(const <WidgetState>{}),
          rejectB.foregroundColor!.resolve(const <WidgetState>{}),
          0.5,
        ),
      );
      expect(mid.layout, ConfirmationButtonsLayout.stacked);
      expect(
        start.lerpTo(end, 0.4).layout,
        ConfirmationButtonsLayout.sideBySide,
      );

      const onlyAccept = ConfirmationButtonsStyle(accept: acceptA);
      const onlyReject = ConfirmationButtonsStyle(reject: rejectB);
      final before = onlyAccept.lerpTo(onlyReject, 0.4);
      expect(before.accept, acceptA);
      expect(before.reject, isNull);
      final after = onlyAccept.lerpTo(onlyReject, 0.6);
      expect(after.accept, isNull);
      expect(after.reject, rejectB);

      expect(identical(start.lerpTo(end, 0), start), isTrue);
      expect(identical(start.lerpTo(end, 1), end), isTrue);
      expect(identical(start.lerpTo(null, 0.5), start), isTrue);
    });

    test('equality and hashCode cover every field', () {
      const base = ConfirmationButtonsStyle(
        accept: acceptA,
        reject: rejectA,
        layout: ConfirmationButtonsLayout.stacked,
      );
      const same = ConfirmationButtonsStyle(
        accept: acceptA,
        reject: rejectA,
        layout: ConfirmationButtonsLayout.stacked,
      );
      expect(base, same);
      expect(base.hashCode, same.hashCode);

      expect(base == base.copyWith(accept: acceptB), isFalse);
      expect(base == base.copyWith(reject: rejectB), isFalse);
      expect(
        base == base.copyWith(layout: ConfirmationButtonsLayout.fullWidth),
        isFalse,
      );
    });
  });

  group('AgentChatTheme new style fields', () {
    const actionBlock = ChatBlockStyle(
      backgroundColor: Color(0xFF111111),
      padding: EdgeInsetsDirectional.fromSTEB(1, 2, 3, 4),
    );
    const confirmationBlock = ChatBlockStyle(
      borderColor: Color(0xFF222222),
      borderRadius: BorderRadius.all(Radius.circular(8)),
    );
    const confirmationButtons = ConfirmationButtonsStyle(
      accept: ButtonStyle(
        backgroundColor: WidgetStatePropertyAll(Color(0xFF333333)),
      ),
      layout: ConfirmationButtonsLayout.stacked,
    );
    const running = Color(0xFF444444);
    const waiting = Color(0xFF555555);
    const waitingOn = Color(0xFF666666);
    const radius = BorderRadius.all(Radius.circular(10));

    const all = AgentChatTheme(
      actionBlock: actionBlock,
      confirmationBlock: confirmationBlock,
      confirmationButtons: confirmationButtons,
      statusRunningSurface: running,
      statusWaitingSurface: waiting,
      statusWaitingOn: waitingOn,
      statusRowBorderRadius: radius,
    );

    test('copyWith carries and replaces all seven fields', () {
      final filled = const AgentChatTheme().copyWith(
        actionBlock: actionBlock,
        confirmationBlock: confirmationBlock,
        confirmationButtons: confirmationButtons,
        statusRunningSurface: running,
        statusWaitingSurface: waiting,
        statusWaitingOn: waitingOn,
        statusRowBorderRadius: radius,
      );
      expect(filled.actionBlock, actionBlock);
      expect(filled.confirmationBlock, confirmationBlock);
      expect(filled.confirmationButtons, confirmationButtons);
      expect(filled.statusRunningSurface, running);
      expect(filled.statusWaitingSurface, waiting);
      expect(filled.statusWaitingOn, waitingOn);
      expect(filled.statusRowBorderRadius, radius);

      final replaced = filled.copyWith(
        actionBlock: const ChatBlockStyle.plain(),
        statusWaitingOn: const Color(0xFF777777),
      );
      expect(replaced.actionBlock, const ChatBlockStyle.plain());
      expect(replaced.confirmationBlock, confirmationBlock);
      expect(replaced.confirmationButtons, confirmationButtons);
      expect(replaced.statusRunningSurface, running);
      expect(replaced.statusWaitingSurface, waiting);
      expect(replaced.statusWaitingOn, const Color(0xFF777777));
      expect(replaced.statusRowBorderRadius, radius);
    });

    test(
      'lerp interpolates colors and radius, and style objects via lerpTo',
      () {
        const start = AgentChatTheme(
          actionBlock: ChatBlockStyle(backgroundColor: Color(0xFF000000)),
          confirmationBlock: ChatBlockStyle(backgroundColor: Color(0xFF101010)),
          confirmationButtons: ConfirmationButtonsStyle(
            layout: ConfirmationButtonsLayout.sideBySide,
          ),
          statusRunningSurface: Color(0xFF000000),
          statusWaitingSurface: Color(0xFF000000),
          statusWaitingOn: Color(0xFF000000),
          statusRowBorderRadius: BorderRadius.all(Radius.circular(0)),
        );
        const end = AgentChatTheme(
          actionBlock: ChatBlockStyle(backgroundColor: Color(0xFFFFFFFF)),
          confirmationBlock: ChatBlockStyle(backgroundColor: Color(0xFFF0F0F0)),
          confirmationButtons: ConfirmationButtonsStyle(
            layout: ConfirmationButtonsLayout.fullWidth,
          ),
          statusRunningSurface: Color(0xFFFFFFFF),
          statusWaitingSurface: Color(0xFFFFFFFF),
          statusWaitingOn: Color(0xFFFFFFFF),
          statusRowBorderRadius: BorderRadius.all(Radius.circular(20)),
        );
        final mid = start.lerp(end, 0.5);
        expect(
          mid.actionBlock,
          start.actionBlock!.lerpTo(end.actionBlock, 0.5),
        );
        expect(
          mid.confirmationBlock,
          start.confirmationBlock!.lerpTo(end.confirmationBlock, 0.5),
        );
        expect(
          mid.confirmationButtons,
          start.confirmationButtons!.lerpTo(end.confirmationButtons, 0.5),
        );
        expect(
          mid.statusRunningSurface,
          Color.lerp(start.statusRunningSurface, end.statusRunningSurface, 0.5),
        );
        expect(
          mid.statusWaitingSurface,
          Color.lerp(start.statusWaitingSurface, end.statusWaitingSurface, 0.5),
        );
        expect(
          mid.statusWaitingOn,
          Color.lerp(start.statusWaitingOn, end.statusWaitingOn, 0.5),
        );
        expect(
          mid.statusRowBorderRadius,
          BorderRadiusGeometry.lerp(
            start.statusRowBorderRadius,
            end.statusRowBorderRadius,
            0.5,
          ),
        );

        // One side unset switches the object/color at the midpoint.
        const bare = AgentChatTheme();
        expect(bare.lerp(end, 0.4).actionBlock, isNull);
        expect(bare.lerp(end, 0.6).actionBlock, end.actionBlock);
        expect(end.lerp(bare, 0.4).actionBlock, end.actionBlock);
        expect(end.lerp(bare, 0.6).actionBlock, isNull);
      },
    );

    test('equality and hashCode follow all seven fields', () {
      const same = AgentChatTheme(
        actionBlock: actionBlock,
        confirmationBlock: confirmationBlock,
        confirmationButtons: confirmationButtons,
        statusRunningSurface: running,
        statusWaitingSurface: waiting,
        statusWaitingOn: waitingOn,
        statusRowBorderRadius: radius,
      );
      expect(all, same);
      expect(all.hashCode, same.hashCode);

      expect(all == all.copyWith(actionBlock: const ChatBlockStyle()), isFalse);
      expect(
        all == all.copyWith(confirmationBlock: const ChatBlockStyle()),
        isFalse,
      );
      expect(
        all ==
            all.copyWith(confirmationButtons: const ConfirmationButtonsStyle()),
        isFalse,
      );
      expect(
        all == all.copyWith(statusRunningSurface: const Color(0xFF999999)),
        isFalse,
      );
      expect(
        all == all.copyWith(statusWaitingSurface: const Color(0xFF999999)),
        isFalse,
      );
      expect(
        all == all.copyWith(statusWaitingOn: const Color(0xFF999999)),
        isFalse,
      );
      expect(
        all ==
            all.copyWith(
              statusRowBorderRadius: const BorderRadius.all(Radius.circular(1)),
            ),
        isFalse,
      );
    });

    testWidgets('of leaves all seven fields null when unset', (tester) async {
      late AgentChatTheme resolved;
      late ResolvedChatStyles styles;
      late ColorScheme scheme;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF00695C),
            ),
          ),
          home: Builder(
            builder: (context) {
              resolved = AgentChatTheme.of(context);
              styles = resolveChatStyles(context);
              scheme = Theme.of(context).colorScheme;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(resolved.actionBlock, isNull);
      expect(resolved.confirmationBlock, isNull);
      expect(resolved.confirmationButtons, isNull);
      expect(resolved.statusRunningSurface, isNull);
      expect(resolved.statusWaitingSurface, isNull);
      expect(resolved.statusWaitingOn, isNull);
      expect(resolved.statusRowBorderRadius, isNull);
      expect(styles.actionBackground, scheme.surfaceContainerLow);
      expect(styles.confirmationBackground, scheme.surfaceContainerLow);
      final actionShape = styles.actionShape! as RoundedRectangleBorder;
      expect(
        actionShape.borderRadius.resolve(TextDirection.ltr),
        BorderRadius.circular(16),
      );
      expect(actionShape.side, BorderSide(color: scheme.outlineVariant));
    });

    testWidgets('of prefers the view value over the extension value', (
      tester,
    ) async {
      const viewTheme = AgentChatTheme(
        actionBlock: ChatBlockStyle(backgroundColor: Color(0xFF101010)),
        confirmationBlock: ChatBlockStyle(backgroundColor: Color(0xFF202020)),
        confirmationButtons: ConfirmationButtonsStyle(
          layout: ConfirmationButtonsLayout.stacked,
        ),
        statusRunningSurface: Color(0xFF303030),
        statusWaitingSurface: Color(0xFF404040),
        statusWaitingOn: Color(0xFF505050),
        statusRowBorderRadius: BorderRadius.all(Radius.circular(12)),
      );
      const extensionTheme = AgentChatTheme(
        actionBlock: ChatBlockStyle(backgroundColor: Color(0xFFA0A0A0)),
        confirmationBlock: ChatBlockStyle(backgroundColor: Color(0xFFB0B0B0)),
        confirmationButtons: ConfirmationButtonsStyle(
          layout: ConfirmationButtonsLayout.fullWidth,
        ),
        statusRunningSurface: Color(0xFFC0C0C0),
        statusWaitingSurface: Color(0xFFD0D0D0),
        statusWaitingOn: Color(0xFFE0E0E0),
        statusRowBorderRadius: BorderRadius.all(Radius.circular(20)),
      );
      late AgentChatTheme resolved;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF00695C),
            ),
            extensions: const [extensionTheme],
          ),
          home: AgentChatTheme.wrap(
            theme: viewTheme,
            child: Builder(
              builder: (context) {
                resolved = AgentChatTheme.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(resolved.actionBlock, viewTheme.actionBlock);
      expect(resolved.confirmationBlock, viewTheme.confirmationBlock);
      expect(resolved.confirmationButtons, viewTheme.confirmationButtons);
      expect(resolved.statusRunningSurface, viewTheme.statusRunningSurface);
      expect(resolved.statusWaitingSurface, viewTheme.statusWaitingSurface);
      expect(resolved.statusWaitingOn, viewTheme.statusWaitingOn);
      expect(resolved.statusRowBorderRadius, viewTheme.statusRowBorderRadius);
    });

    testWidgets(
      'of replaces a view block or buttons object as a whole, without merging',
      (tester) async {
        const extensionTheme = AgentChatTheme(
          actionBlock: ChatBlockStyle(
            backgroundColor: Color(0xFFA0A0A0),
            padding: EdgeInsetsDirectional.fromSTEB(9, 9, 9, 9),
          ),
          confirmationBlock: ChatBlockStyle(
            borderRadius: BorderRadius.all(Radius.circular(4)),
          ),
          confirmationButtons: ConfirmationButtonsStyle(
            accept: ButtonStyle(
              backgroundColor: WidgetStatePropertyAll(Color(0xFF999999)),
            ),
            layout: ConfirmationButtonsLayout.stacked,
          ),
        );
        const viewTheme = AgentChatTheme(
          actionBlock: ChatBlockStyle(borderColor: Color(0xFF111111)),
          confirmationButtons: ConfirmationButtonsStyle(
            reject: ButtonStyle(
              foregroundColor: WidgetStatePropertyAll(Color(0xFF222222)),
            ),
          ),
        );
        late AgentChatTheme resolved;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xFF00695C),
              ),
              extensions: const [extensionTheme],
            ),
            home: AgentChatTheme.wrap(
              theme: viewTheme,
              child: Builder(
                builder: (context) {
                  resolved = AgentChatTheme.of(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        expect(resolved.actionBlock, same(viewTheme.actionBlock));
        expect(resolved.actionBlock!.backgroundColor, isNull);
        expect(resolved.actionBlock!.padding, isNull);
        expect(
          resolved.confirmationButtons,
          same(viewTheme.confirmationButtons),
        );
        expect(resolved.confirmationButtons!.accept, isNull);
        expect(resolved.confirmationButtons!.layout, isNull);
        // A block only in the extension is used whole.
        expect(
          resolved.confirmationBlock,
          same(extensionTheme.confirmationBlock),
        );
      },
    );
  });

  group('resolved styles from new settings', () {
    const newBlock = Color(0xFF132A3B);
    const newBlock2 = Color(0xFF203040);
    const newBorder = Color(0xFFAA5500);
    const newBorder2 = Color(0xFFB07030);
    const newRadius = BorderRadius.all(Radius.circular(9));
    const newRadius2 = BorderRadius.all(Radius.circular(13));
    const newPadding = EdgeInsetsDirectional.fromSTEB(2, 4, 6, 8);
    const newPadding2 = EdgeInsetsDirectional.fromSTEB(3, 5, 7, 9);
    const newAccept = Color(0xFF118844);
    const newReject = Color(0xFF884411);
    const newRunning = Color(0xFF123456);
    const newWaiting = Color(0xFFABCDEF);
    const newWaitingOn = Color(0xFF102030);
    const newRowRadius = BorderRadius.all(Radius.circular(14));

    testWidgets('statusWaitingSurface changes only the waiting row', (
      tester,
    ) async {
      final result = await _resolve(
        tester,
        view: const AgentChatTheme(statusWaitingSurface: newWaiting),
      );
      expect(result.styles.statusWaiting, newWaiting);
      _expectDefaultStyles(
        result.styles,
        result.scheme,
        skipStatusWaiting: true,
      );
    });

    testWidgets('statusRunningSurface changes only the running row', (
      tester,
    ) async {
      final result = await _resolve(
        tester,
        view: const AgentChatTheme(statusRunningSurface: newRunning),
      );
      expect(result.styles.statusRunning, newRunning);
      _expectDefaultStyles(
        result.styles,
        result.scheme,
        skipStatusRunning: true,
      );
    });

    testWidgets('confirmationButtons.accept changes only the accept button', (
      tester,
    ) async {
      final result = await _resolve(
        tester,
        view: const AgentChatTheme(
          confirmationButtons: ConfirmationButtonsStyle(
            accept: ButtonStyle(
              backgroundColor: WidgetStatePropertyAll<Color>(newAccept),
            ),
          ),
        ),
      );
      expect(
        result.styles.accept!.backgroundColor!.resolve(const <WidgetState>{}),
        newAccept,
      );
      expect(result.styles.acceptLabelColor, isNull);
      _expectDefaultStyles(result.styles, result.scheme, skipAccept: true);
    });

    testWidgets('confirmationButtons.reject changes only the reject button', (
      tester,
    ) async {
      final result = await _resolve(
        tester,
        view: const AgentChatTheme(
          confirmationButtons: ConfirmationButtonsStyle(
            reject: ButtonStyle(
              foregroundColor: WidgetStatePropertyAll<Color>(newReject),
            ),
          ),
        ),
      );
      expect(
        result.styles.reject!.foregroundColor!.resolve(const <WidgetState>{}),
        newReject,
      );
      _expectDefaultStyles(result.styles, result.scheme, skipReject: true);
    });

    testWidgets('all new settings on the app theme apply', (tester) async {
      const extension = AgentChatTheme(
        actionBlock: ChatBlockStyle(
          backgroundColor: newBlock,
          borderColor: newBorder,
          borderRadius: newRadius,
          padding: newPadding,
        ),
        confirmationBlock: ChatBlockStyle(
          backgroundColor: newBlock2,
          borderColor: newBorder2,
          borderRadius: newRadius2,
          padding: newPadding2,
        ),
        confirmationButtons: ConfirmationButtonsStyle(
          accept: ButtonStyle(
            backgroundColor: WidgetStatePropertyAll<Color>(newAccept),
          ),
          reject: ButtonStyle(
            foregroundColor: WidgetStatePropertyAll<Color>(newReject),
          ),
          layout: ConfirmationButtonsLayout.fullWidth,
        ),
        statusRunningSurface: newRunning,
        statusWaitingSurface: newWaiting,
        statusWaitingOn: newWaitingOn,
        statusRowBorderRadius: newRowRadius,
      );
      final result = await _resolve(tester, extension: extension);
      final styles = result.styles;
      expect(styles.actionBackground, newBlock);
      final action = styles.actionShape! as RoundedRectangleBorder;
      expect(action.borderRadius.resolve(TextDirection.ltr), newRadius);
      expect(action.side, const BorderSide(color: newBorder, width: 1));
      expect(styles.actionLivePadding, newPadding);
      expect(styles.actionRowPadding, newPadding);
      expect(styles.actionCardPadding, newPadding);

      expect(styles.confirmationBackground, newBlock2);
      final confirmation =
          styles.confirmationFrameShape! as RoundedRectangleBorder;
      expect(confirmation.borderRadius.resolve(TextDirection.ltr), newRadius2);
      expect(confirmation.side, const BorderSide(color: newBorder2, width: 1));
      expect(styles.confirmationPadding, newPadding2);

      expect(
        styles.accept!.backgroundColor!.resolve(const <WidgetState>{}),
        newAccept,
      );
      expect(
        styles.reject!.foregroundColor!.resolve(const <WidgetState>{}),
        newReject,
      );
      expect(styles.acceptLabelColor, isNull);
      expect(styles.buttonsLayout, ConfirmationButtonsLayout.fullWidth);
      expect(styles.statusRunning, newRunning);
      expect(styles.statusWaiting, newWaiting);
      expect(styles.statusWaitingOn, newWaitingOn);
      expect(styles.statusRowRadius, newRowRadius);
    });
  });
}

class _Resolved {
  const _Resolved(this.styles, this.scheme);

  final ResolvedChatStyles styles;
  final ColorScheme scheme;
}

Future<_Resolved> _resolve(
  WidgetTester tester, {
  AgentChatTheme? view,
  AgentChatTheme? extension,
}) async {
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF00695C));
  late _Resolved result;
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(colorScheme: scheme, extensions: [?extension]),
      home: Builder(
        builder: (outer) {
          Widget capture = Builder(
            builder: (context) {
              result = _Resolved(resolveChatStyles(context), scheme);
              return const SizedBox.shrink();
            },
          );
          if (view != null) {
            capture = AgentChatTheme.wrap(theme: view, child: capture);
          }
          return capture;
        },
      ),
    ),
  );
  return result;
}

void _expectDefaultStyles(
  ResolvedChatStyles styles,
  ColorScheme scheme, {
  bool skipStatusWaiting = false,
  bool skipStatusRunning = false,
  bool skipAccept = false,
  bool skipReject = false,
}) {
  expect(styles.actionBackground, scheme.surfaceContainerLow);
  final action = styles.actionShape! as RoundedRectangleBorder;
  expect(
    action.borderRadius.resolve(TextDirection.ltr),
    BorderRadius.circular(16),
  );
  expect(action.side, BorderSide(color: scheme.outlineVariant));
  expect(
    styles.actionLivePadding,
    const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 12),
  );
  expect(
    styles.actionRowPadding,
    const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
  );
  expect(
    styles.actionCardPadding,
    const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 12),
  );
  expect(styles.confirmationBackground, scheme.surfaceContainerLow);
  final confirmation = styles.confirmationFrameShape! as RoundedRectangleBorder;
  expect(
    confirmation.borderRadius.resolve(TextDirection.ltr),
    BorderRadius.circular(20),
  );
  expect(confirmation.side, BorderSide.none);
  expect(
    styles.confirmationPadding,
    const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 12),
  );
  if (!skipAccept) {
    expect(
      styles.accept!.backgroundColor!.resolve(const <WidgetState>{}),
      scheme.primary,
    );
    expect(
      styles.accept!.foregroundColor!.resolve(const <WidgetState>{}),
      scheme.primary,
    );
    expect(styles.acceptLabelColor, scheme.onPrimary);
  }
  if (!skipReject) {
    expect(styles.reject!.backgroundColor, isNull);
    expect(
      styles.reject!.foregroundColor!.resolve(const <WidgetState>{}),
      scheme.onSurface,
    );
    expect(
      styles.reject!.side!.resolve(const <WidgetState>{}),
      BorderSide(color: scheme.outline),
    );
  }
  expect(styles.rejectLabelColor, isNull);
  expect(styles.buttonsLayout, ConfirmationButtonsLayout.sideBySide);
  if (!skipStatusRunning) {
    expect(styles.statusRunning, scheme.primary);
  }
  if (!skipStatusWaiting) {
    expect(
      styles.statusWaiting,
      Color.alphaBlend(
        scheme.onSurface.withValues(alpha: 0.22),
        scheme.surfaceContainerLow,
      ),
    );
  }
  expect(styles.statusRowRadius, BorderRadius.zero);
}
