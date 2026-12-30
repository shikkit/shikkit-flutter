// ignore_for_file: deprecated_member_use

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// Internal resolver, hidden from the package export.
// ignore: implementation_imports
import 'package:shikkit_ui/src/theme/agent_chat_theme.dart'
    show ResolvedChatStyles, resolveChatStyles;

const Color _oldCard = Color(0xFF445566);
const Color _oldAccept = Color(0xFF303030);
const Color _oldReject = Color(0xFF404040);
const RoundedRectangleBorder _oldCardShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(4)),
  side: BorderSide(color: Color(0xFF606060), width: 3),
);
const StadiumBorder _oldConfirmShape = StadiumBorder(
  side: BorderSide(color: Color(0xFF515151), width: 2),
);
const EdgeInsetsDirectional _oldPadding = EdgeInsetsDirectional.fromSTEB(
  11,
  7,
  13,
  9,
);

const Color _newBlock = Color(0xFF132A3B);
const Color _newBlock2 = Color(0xFF203040);
const Color _newBorder = Color(0xFFAA5500);
const Color _newBorder2 = Color(0xFFB07030);
const BorderRadius _newRadius = BorderRadius.all(Radius.circular(9));
const BorderRadius _newRadius2 = BorderRadius.all(Radius.circular(13));
const EdgeInsetsDirectional _newPadding = EdgeInsetsDirectional.fromSTEB(
  2,
  4,
  6,
  8,
);
const EdgeInsetsDirectional _newPadding2 = EdgeInsetsDirectional.fromSTEB(
  3,
  5,
  7,
  9,
);
const Color _newAccept = Color(0xFF118844);
const Color _newReject = Color(0xFF884411);
const Color _newRunning = Color(0xFF123456);
const Color _newWaiting = Color(0xFFABCDEF);
const Color _newWaitingOn = Color(0xFF102030);
const BorderRadius _newRowRadius = BorderRadius.all(Radius.circular(14));

const AgentChatTheme _oldTheme = AgentChatTheme(
  cardColor: _oldCard,
  cardShape: _oldCardShape,
  cardPadding: _oldPadding,
  confirmationShape: _oldConfirmShape,
  acceptColor: _oldAccept,
  rejectColor: _oldReject,
);

const AgentChatTheme _oldCardShapeOnly = AgentChatTheme(
  cardColor: _oldCard,
  cardShape: _oldCardShape,
  cardPadding: _oldPadding,
  acceptColor: _oldAccept,
  rejectColor: _oldReject,
);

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

void _expectDefaultActionPaddings(ResolvedChatStyles styles) {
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
}

void main() {
  group('old settings alone', () {
    testWidgets('resolve to the pre-change values', (tester) async {
      final result = await _resolve(tester, view: _oldTheme);
      final styles = result.styles;
      expect(styles.actionBackground, _oldCard);
      expect(styles.confirmationBackground, _oldCard);
      expect(styles.actionShape, same(_oldCardShape));
      expect(styles.confirmationFrameShape, same(_oldConfirmShape));
      _expectDefaultActionPaddings(styles);
      expect(styles.confirmationPadding, _oldPadding);
      expect(styles.statusRunning, _oldAccept);
      expect(
        styles.statusWaiting,
        Color.alphaBlend(_oldReject.withValues(alpha: 0.22), _oldCard),
      );
      expect(styles.statusRowRadius, BorderRadius.zero);
      expect(
        styles.accept!.backgroundColor!.resolve(const <WidgetState>{}),
        _oldAccept,
      );
      expect(
        styles.accept!.foregroundColor!.resolve(const <WidgetState>{}),
        _oldAccept,
      );
      expect(styles.acceptLabelColor, result.scheme.onPrimary);
      expect(
        styles.reject!.foregroundColor!.resolve(const <WidgetState>{}),
        _oldReject,
      );
      expect(styles.rejectLabelColor, isNull);
      expect(styles.buttonsLayout, ConfirmationButtonsLayout.sideBySide);
    });
  });

  group('cardColor and its three replacements', () {
    testWidgets('actionBlock.backgroundColor wins for the action block only', (
      tester,
    ) async {
      final result = await _resolve(
        tester,
        view: _oldTheme.copyWith(
          actionBlock: const ChatBlockStyle(backgroundColor: _newBlock),
        ),
      );
      final styles = result.styles;
      expect(styles.actionBackground, _newBlock);
      expect(styles.confirmationBackground, _oldCard);
      expect(
        styles.statusWaiting,
        Color.alphaBlend(_oldReject.withValues(alpha: 0.22), _oldCard),
      );
      expect(styles.actionShape, same(_oldCardShape));
      expect(styles.confirmationFrameShape, same(_oldConfirmShape));
    });

    testWidgets(
      'confirmationBlock.backgroundColor wins for the confirmation block only',
      (tester) async {
        final result = await _resolve(
          tester,
          view: _oldTheme.copyWith(
            confirmationBlock: const ChatBlockStyle(backgroundColor: _newBlock),
          ),
        );
        final styles = result.styles;
        expect(styles.actionBackground, _oldCard);
        expect(styles.confirmationBackground, _newBlock);
        expect(
          styles.statusWaiting,
          Color.alphaBlend(_oldReject.withValues(alpha: 0.22), _oldCard),
        );
      },
    );

    testWidgets('statusWaitingSurface wins for the waiting row only', (
      tester,
    ) async {
      final result = await _resolve(
        tester,
        view: _oldTheme.copyWith(statusWaitingSurface: _newWaiting),
      );
      final styles = result.styles;
      expect(styles.actionBackground, _oldCard);
      expect(styles.confirmationBackground, _oldCard);
      expect(styles.statusWaiting, _newWaiting);
    });
  });

  group('cardShape and its replacements', () {
    testWidgets(
      'actionBlock.borderColor or borderRadius stops the old card shape for the action block only',
      (tester) async {
        for (final block in const [
          ChatBlockStyle(borderColor: _newBorder),
          ChatBlockStyle(borderRadius: _newRadius),
        ]) {
          final result = await _resolve(
            tester,
            view: _oldCardShapeOnly.copyWith(actionBlock: block),
          );
          final action = result.styles.actionShape! as RoundedRectangleBorder;
          final isColor = block.borderColor != null;
          expect(
            action.borderRadius.resolve(TextDirection.ltr),
            isColor ? const BorderRadius.all(Radius.circular(16)) : _newRadius,
          );
          expect(
            action.side,
            BorderSide(
              color: isColor ? _newBorder : result.scheme.outlineVariant,
              width: 1,
            ),
          );
          expect(
            result.styles.confirmationFrameShape,
            same(_oldCardShape),
            reason: 'the old card shape still applies to the confirmation',
          );
        }
      },
    );

    testWidgets(
      'confirmationBlock.borderColor or borderRadius stops the old shape for the confirmation only',
      (tester) async {
        for (final block in const [
          ChatBlockStyle(borderColor: _newBorder),
          ChatBlockStyle(borderRadius: _newRadius),
        ]) {
          final result = await _resolve(
            tester,
            view: _oldTheme.copyWith(confirmationBlock: block),
          );
          final confirm =
              result.styles.confirmationFrameShape! as RoundedRectangleBorder;
          final isColor = block.borderColor != null;
          expect(
            confirm.borderRadius.resolve(TextDirection.ltr),
            isColor ? const BorderRadius.all(Radius.circular(20)) : _newRadius,
          );
          expect(
            confirm.side,
            isColor
                ? const BorderSide(color: _newBorder, width: 1)
                : BorderSide.none,
          );
          expect(
            result.styles.actionShape,
            same(_oldCardShape),
            reason: 'the old card shape still applies to the action block',
          );
        }
      },
    );

    testWidgets(
      'confirmationBlock.borderColor stops the old confirmationShape',
      (tester) async {
        final result = await _resolve(
          tester,
          view: _oldTheme.copyWith(
            confirmationBlock: const ChatBlockStyle(borderColor: _newBorder),
          ),
        );
        expect(
          result.styles.confirmationFrameShape,
          isNot(same(_oldConfirmShape)),
        );
        final shape =
            result.styles.confirmationFrameShape! as RoundedRectangleBorder;
        expect(shape.side, const BorderSide(color: _newBorder, width: 1));
      },
    );

    testWidgets(
      'an old cardShape still shapes the confirmation when confirmationShape is unset',
      (tester) async {
        final result = await _resolve(tester, view: _oldCardShapeOnly);
        expect(result.styles.actionShape, same(_oldCardShape));
        expect(result.styles.confirmationFrameShape, same(_oldCardShape));
      },
    );
  });

  group('cardPadding and its replacement', () {
    testWidgets('confirmationBlock.padding wins; action keeps its defaults', (
      tester,
    ) async {
      final old = await _resolve(tester, view: _oldTheme);
      expect(old.styles.confirmationPadding, _oldPadding);
      _expectDefaultActionPaddings(old.styles);

      final updated = await _resolve(
        tester,
        view: _oldTheme.copyWith(
          confirmationBlock: const ChatBlockStyle(padding: _newPadding),
        ),
      );
      expect(updated.styles.confirmationPadding, _newPadding);
      _expectDefaultActionPaddings(updated.styles);
    });

    testWidgets('actionBlock.padding does not touch the confirmation', (
      tester,
    ) async {
      final result = await _resolve(
        tester,
        view: _oldTheme.copyWith(
          actionBlock: const ChatBlockStyle(padding: _newPadding),
        ),
      );
      expect(result.styles.actionLivePadding, _newPadding);
      expect(result.styles.actionRowPadding, _newPadding);
      expect(result.styles.actionCardPadding, _newPadding);
      expect(result.styles.confirmationPadding, _oldPadding);
    });
  });

  group('acceptColor and its two replacements', () {
    testWidgets(
      'confirmationButtons.accept wins for the button; old acceptColor keeps the running row',
      (tester) async {
        final result = await _resolve(
          tester,
          view: _oldTheme.copyWith(
            confirmationButtons: ConfirmationButtonsStyle(
              accept: ButtonStyle(
                backgroundColor: WidgetStatePropertyAll<Color>(_newAccept),
                foregroundColor: const WidgetStatePropertyAll<Color>(
                  Colors.white,
                ),
              ),
            ),
          ),
        );
        final styles = result.styles;
        expect(
          styles.accept!.backgroundColor!.resolve(const <WidgetState>{}),
          _newAccept,
        );
        expect(
          styles.accept!.foregroundColor!.resolve(const <WidgetState>{}),
          Colors.white,
        );
        expect(styles.acceptLabelColor, isNull);
        expect(styles.statusRunning, _oldAccept);
      },
    );

    testWidgets(
      'statusRunningSurface wins for the running row; old acceptColor keeps the button',
      (tester) async {
        final result = await _resolve(
          tester,
          view: _oldTheme.copyWith(statusRunningSurface: _newRunning),
        );
        final styles = result.styles;
        expect(styles.statusRunning, _newRunning);
        expect(
          styles.accept!.backgroundColor!.resolve(const <WidgetState>{}),
          _oldAccept,
        );
        expect(styles.acceptLabelColor, result.scheme.onPrimary);
      },
    );
  });

  group('rejectColor and its two replacements', () {
    testWidgets(
      'confirmationButtons.reject wins for the button; old rejectColor keeps the waiting row',
      (tester) async {
        final result = await _resolve(
          tester,
          view: _oldTheme.copyWith(
            confirmationButtons: ConfirmationButtonsStyle(
              reject: ButtonStyle(
                foregroundColor: WidgetStatePropertyAll<Color>(_newReject),
              ),
            ),
          ),
        );
        final styles = result.styles;
        expect(
          styles.reject!.foregroundColor!.resolve(const <WidgetState>{}),
          _newReject,
        );
        expect(
          styles.statusWaiting,
          Color.alphaBlend(_oldReject.withValues(alpha: 0.22), _oldCard),
        );
      },
    );

    testWidgets(
      'statusWaitingSurface wins for the waiting row; old rejectColor keeps the button',
      (tester) async {
        final result = await _resolve(
          tester,
          view: _oldTheme.copyWith(statusWaitingSurface: _newWaiting),
        );
        final styles = result.styles;
        expect(styles.statusWaiting, _newWaiting);
        expect(
          styles.reject!.foregroundColor!.resolve(const <WidgetState>{}),
          _oldReject,
        );
      },
    );
  });

  testWidgets(
    'new objects and values on ThemeData win over old values on the view',
    (tester) async {
      const extension = AgentChatTheme(
        actionBlock: ChatBlockStyle(
          backgroundColor: _newBlock,
          borderColor: _newBorder,
          borderRadius: _newRadius,
          padding: _newPadding,
        ),
        confirmationBlock: ChatBlockStyle(
          backgroundColor: _newBlock2,
          borderColor: _newBorder2,
          borderRadius: _newRadius2,
          padding: _newPadding2,
        ),
        confirmationButtons: ConfirmationButtonsStyle(
          accept: ButtonStyle(
            backgroundColor: WidgetStatePropertyAll<Color>(_newAccept),
          ),
          reject: ButtonStyle(
            foregroundColor: WidgetStatePropertyAll<Color>(_newReject),
          ),
          layout: ConfirmationButtonsLayout.fullWidth,
        ),
        statusRunningSurface: _newRunning,
        statusWaitingSurface: _newWaiting,
        statusWaitingOn: _newWaitingOn,
        statusRowBorderRadius: _newRowRadius,
      );
      final result = await _resolve(
        tester,
        view: _oldTheme,
        extension: extension,
      );
      final styles = result.styles;
      expect(styles.actionBackground, _newBlock);
      final action = styles.actionShape! as RoundedRectangleBorder;
      expect(action.borderRadius.resolve(TextDirection.ltr), _newRadius);
      expect(action.side, const BorderSide(color: _newBorder, width: 1));
      expect(styles.actionLivePadding, _newPadding);
      expect(styles.actionRowPadding, _newPadding);
      expect(styles.actionCardPadding, _newPadding);

      expect(styles.confirmationBackground, _newBlock2);
      final confirmation =
          styles.confirmationFrameShape! as RoundedRectangleBorder;
      expect(confirmation.borderRadius.resolve(TextDirection.ltr), _newRadius2);
      expect(confirmation.side, const BorderSide(color: _newBorder2, width: 1));
      expect(styles.confirmationPadding, _newPadding2);

      expect(
        styles.accept!.backgroundColor!.resolve(const <WidgetState>{}),
        _newAccept,
      );
      expect(
        styles.reject!.foregroundColor!.resolve(const <WidgetState>{}),
        _newReject,
      );
      expect(styles.acceptLabelColor, isNull);
      expect(styles.buttonsLayout, ConfirmationButtonsLayout.fullWidth);
      expect(styles.statusRunning, _newRunning);
      expect(styles.statusWaiting, _newWaiting);
      expect(styles.statusWaitingOn, _newWaitingOn);
      expect(styles.statusRowRadius, _newRowRadius);
    },
  );

  test('no view or presentation file reads an old theme field', () {
    const forbidden = [
      'cardColor',
      'cardShape',
      'cardPadding',
      'confirmationShape',
      'acceptColor',
      'rejectColor',
    ];
    final directories = [
      for (final base in ['', 'packages/shikkit_ui/']) ...[
        Directory('${base}lib/src/view'),
        Directory('${base}lib/src/presentation'),
      ],
    ].where((directory) => directory.existsSync()).toList();
    expect(directories, isNotEmpty);
    final files = [
      for (final directory in directories)
        ...directory
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart')),
    ];
    expect(files, isNotEmpty);
    for (final file in files) {
      final source = file.readAsStringSync();
      for (final name in forbidden) {
        expect(
          RegExp('\\b$name\\b').hasMatch(source),
          isFalse,
          reason: '${file.path} reads or names $name',
        );
      }
    }
  });
}
