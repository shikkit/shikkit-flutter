import 'dart:async';
import 'dart:ui' show FrameTiming;

import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

void main() {
  testWidgets(
    '5000 deltas rebuild only the streaming bubble, and scrolling stays in a frame budget',
    (tester) async {
      final gates = List<Completer<void>?>.generate(
        5001,
        (_) => Completer<void>(),
      );
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            for (var i = 0; i < 99; i++)
              ScriptedStreamResponse(
                chunks: ['m$i'],
                response: ModelResponse(content: 'm$i', finishReason: 'stop'),
              ),
            ScriptedStreamResponse(
              chunks: List<String>.filled(5000, 'x'),
              gates: gates,
              response: ModelResponse(
                content: 'x' * 5000,
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      final controller = chat.controller!;
      addTearDown(controller.dispose);

      for (var i = 0; i < 99; i++) {
        await controller.send('q$i');
      }
      expect(controller.entries, hasLength(198));
      await tester.pump();

      final pending = controller.send('q99');
      // pumpEventQueue's timers do not fire under the widget-test clock.
      await tester.pump();
      expect(controller.entries, hasLength(199));

      final probe = _BuildProbe();
      addTearDown(probe.dispose);
      gates[0]!.complete();
      await tester.pump();
      expect(controller.entries, hasLength(200));
      final listAfterInsert = probe.listBuilds;
      final bubbleAfterInsert = probe.bubbleBuilds;

      for (var i = 1; i < 5000; i++) {
        gates[i]!.complete();
        await tester.pump();
      }

      expect(probe.listBuilds, listAfterInsert);
      expect(probe.bubbleBuilds - bubbleAfterInsert, 4999);

      gates[5000]!.complete();
      await pending.timeout(const Duration(seconds: 5));
      await tester.pump();

      final timings = <FrameTiming>[];
      void collect(List<FrameTiming> frames) => timings.addAll(frames);
      tester.binding.addTimingsCallback(collect);
      addTearDown(() => tester.binding.removeTimingsCallback(collect));

      final buildsPerFrame = <int>[];
      var buildsThisFrame = 0;
      var tracking = true;
      addTearDown(() => tracking = false);
      probe.onBubble = () => buildsThisFrame++;
      void afterFrame(Duration _) {
        if (!tracking) return;
        buildsPerFrame.add(buildsThisFrame);
        buildsThisFrame = 0;
        tester.binding.addPostFrameCallback(afterFrame);
      }

      tester.binding.addPostFrameCallback(afterFrame);
      await tester.fling(find.byType(ListView), const Offset(0, 2400), 4000);
      for (
        var frame = 0;
        frame < 120 && tester.binding.hasScheduledFrame;
        frame++
      ) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      tracking = false;

      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(buildsPerFrame, isNotEmpty);
      for (final builds in buildsPerFrame) {
        expect(builds, lessThan(40));
      }
      final sampledFrames = timings.isNotEmpty
          ? timings.length
          : buildsPerFrame.length;
      expect(sampledFrames, greaterThan(0));
      expect(buildsPerFrame.every((builds) => builds < 40), isTrue);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

/// Counts [MessageList] and [MessageBubble] builds. Deltas should dirty only
/// the streaming bubble.
class _BuildProbe {
  _BuildProbe() {
    debugOnRebuildDirtyWidget = _record;
  }

  int listBuilds = 0;
  int bubbleBuilds = 0;
  void Function()? onBubble;

  void _record(Element element, bool builtOnce) {
    switch (element.widget.runtimeType.toString()) {
      case 'MessageList':
        listBuilds++;
      case 'MessageBubble':
        bubbleBuilds++;
        onBubble?.call();
      default:
        break;
    }
  }

  void dispose() {
    if (debugOnRebuildDirtyWidget == _record) {
      debugOnRebuildDirtyWidget = null;
    }
  }
}
