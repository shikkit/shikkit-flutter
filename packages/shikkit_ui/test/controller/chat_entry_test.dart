import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/src/controller/chat_entry.dart';
import 'package:shikkit_ui/src/controller/chat_phase.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final createdAt = DateTime.utc(2026, 10, 17, 12);

  group('AssistantMessageEntry', () {
    test('statuses are exactly streaming, complete, stopped, incomplete', () {
      expect(
        AssistantMessageStatus.values.map((status) => status.name).toList(),
        ['streaming', 'complete', 'stopped', 'incomplete'],
      );
    });

    test('notifies when text grows and when status changes', () {
      final entry = AssistantMessageEntry(id: 'a1', createdAt: createdAt);
      expect(entry.status, AssistantMessageStatus.streaming);
      expect(entry.text, isEmpty);
      expect(entry.truncated, isFalse);

      var notifications = 0;
      entry.addListener(() => notifications++);

      entry.appendText('Hello');
      expect(entry.text, 'Hello');
      expect(notifications, 1);

      entry.appendText(' there');
      expect(entry.text, 'Hello there');
      expect(notifications, 2);

      entry.status = AssistantMessageStatus.complete;
      expect(entry.status, AssistantMessageStatus.complete);
      expect(notifications, 3);
    });

    test('terminal statuses never change', () {
      final entry = AssistantMessageEntry(
        id: 'a2',
        createdAt: createdAt,
        text: 'partial',
      );
      var notifications = 0;
      entry.addListener(() => notifications++);

      entry.status = AssistantMessageStatus.stopped;
      expect(entry.status, AssistantMessageStatus.stopped);
      expect(notifications, 1);

      entry.status = AssistantMessageStatus.incomplete;
      entry.status = AssistantMessageStatus.complete;
      entry.status = AssistantMessageStatus.streaming;
      expect(entry.status, AssistantMessageStatus.stopped);
      expect(notifications, 1);

      entry.appendText(' more');
      expect(entry.text, 'partial');
      expect(notifications, 1);

      final completed = AssistantMessageEntry(id: 'a3', createdAt: createdAt);
      completed.status = AssistantMessageStatus.complete;
      completed.status = AssistantMessageStatus.stopped;
      expect(completed.status, AssistantMessageStatus.complete);

      final incomplete = AssistantMessageEntry(id: 'a4', createdAt: createdAt);
      incomplete.status = AssistantMessageStatus.incomplete;
      incomplete.status = AssistantMessageStatus.streaming;
      expect(incomplete.status, AssistantMessageStatus.incomplete);
    });
  });

  group('ConfirmationEntry', () {
    test('statuses are exactly pending, approved, rejected, notApproved', () {
      expect(ConfirmationStatus.values.map((status) => status.name).toList(), [
        'pending',
        'approved',
        'rejected',
        'notApproved',
      ]);
    });

    test('a terminal status never changes', () {
      final entry = ConfirmationEntry(
        id: 'c1',
        createdAt: createdAt,
        request: _request(),
      );
      expect(entry.status, ConfirmationStatus.pending);
      expect(entry.request.actionName, 'submit_request');

      var notifications = 0;
      entry.addListener(() => notifications++);

      entry.status = ConfirmationStatus.approved;
      expect(entry.status, ConfirmationStatus.approved);
      expect(notifications, 1);

      entry.status = ConfirmationStatus.rejected;
      entry.status = ConfirmationStatus.notApproved;
      entry.status = ConfirmationStatus.pending;
      expect(entry.status, ConfirmationStatus.approved);
      expect(notifications, 1);

      for (final terminal in [
        ConfirmationStatus.rejected,
        ConfirmationStatus.notApproved,
      ]) {
        final other = ConfirmationEntry(
          id: 'c-$terminal',
          createdAt: createdAt,
          request: _request(),
        );
        other.status = terminal;
        other.status = ConfirmationStatus.approved;
        expect(other.status, terminal);
      }
    });

    test('links the action created for an approval', () {
      final action = ActionEntry(
        id: 'act-1',
        createdAt: createdAt,
        toolCallId: 'call-1',
        actionName: 'submit_request',
        arguments: const {'id': '1', 'note': 'hello'},
      );
      final entry = ConfirmationEntry(
        id: 'c2',
        createdAt: createdAt,
        request: _request(),
      );
      expect(entry.action, isNull);

      var notifications = 0;
      entry.addListener(() => notifications++);
      entry.action = action;
      expect(entry.action, same(action));
      expect(notifications, 1);
    });
  });

  group('ActionEntry', () {
    test('statuses are exactly running, succeeded, failed, declined', () {
      expect(ActionEntryStatus.values.map((status) => status.name).toList(), [
        'running',
        'succeeded',
        'failed',
        'declined',
      ]);
    });

    test('notifies on status change and a terminal status never changes', () {
      final entry = ActionEntry(
        id: 'act',
        createdAt: createdAt,
        toolCallId: 'call-9',
        actionName: 'lookup_status',
        arguments: const {'id': '9'},
      );
      expect(entry.status, ActionEntryStatus.running);

      var notifications = 0;
      entry.addListener(() => notifications++);
      entry.status = ActionEntryStatus.succeeded;
      entry.result = 'ok';
      expect(entry.status, ActionEntryStatus.succeeded);
      expect(entry.result, 'ok');
      expect(notifications, 2);

      entry.status = ActionEntryStatus.failed;
      entry.status = ActionEntryStatus.declined;
      entry.status = ActionEntryStatus.running;
      expect(entry.status, ActionEntryStatus.succeeded);
      expect(notifications, 2);

      for (final terminal in [
        ActionEntryStatus.failed,
        ActionEntryStatus.declined,
      ]) {
        final other = ActionEntry(
          id: 'act-$terminal',
          createdAt: createdAt,
          toolCallId: 'call',
          actionName: 'lookup_status',
          arguments: const {},
        );
        other.status = terminal;
        other.status = ActionEntryStatus.succeeded;
        expect(other.status, terminal);
      }
    });
  });

  group('ChatEntry identity', () {
    test('every entry has a stable id and createdAt', () {
      final user = UserMessageEntry(
        id: 'u1',
        createdAt: createdAt,
        text: 'Hello',
      );
      final assistant = AssistantMessageEntry(id: 'a1', createdAt: createdAt);
      final action = ActionEntry(
        id: 'act',
        createdAt: createdAt,
        toolCallId: 'call',
        actionName: 'lookup_status',
        arguments: const {'id': '1'},
      );
      final confirmation = ConfirmationEntry(
        id: 'c1',
        createdAt: createdAt,
        request: _request(),
      );
      final notice = NoticeEntry(
        id: 'n1',
        createdAt: createdAt,
        kind: NoticeKind.error,
      );

      final entries = <ChatEntry>[
        user,
        assistant,
        action,
        confirmation,
        notice,
      ];
      expect(entries.map((entry) => entry.id), ['u1', 'a1', 'act', 'c1', 'n1']);
      for (final entry in entries) {
        expect(entry.createdAt, createdAt);
      }

      assistant.appendText('stream');
      assistant.status = AssistantMessageStatus.complete;
      action.status = ActionEntryStatus.failed;
      confirmation.status = ConfirmationStatus.rejected;

      expect(assistant.id, 'a1');
      expect(assistant.createdAt, createdAt);
      expect(action.id, 'act');
      expect(action.createdAt, createdAt);
      expect(confirmation.id, 'c1');
      expect(confirmation.createdAt, createdAt);
      expect(user.text, 'Hello');
      expect(notice.kind, NoticeKind.error);

      expect(user, isNot(isA<ChangeNotifier>()));
      expect(notice, isNot(isA<ChangeNotifier>()));
      expect(assistant, isA<ChangeNotifier>());
      expect(action, isA<ChangeNotifier>());
      expect(confirmation, isA<ChangeNotifier>());
    });

    test('phase and notice kinds match the data model', () {
      expect(ChatPhase.values.map((phase) => phase.name).toList(), [
        'signedOut',
        'idle',
        'thinking',
        'responding',
        'runningAction',
        'awaitingConfirmation',
        'error',
        'budgetExceeded',
      ]);
      expect(NoticeKind.values.map((kind) => kind.name).toList(), [
        'error',
        'budgetExceeded',
        'maxSteps',
        'signedOut',
        'stopped',
      ]);
    });
  });
}

ConfirmationRequest _request() {
  return const ConfirmationRequest(
    toolCallId: 'call-1',
    actionName: 'submit_request',
    description: 'Submit a request',
    arguments: {'id': '1', 'note': 'hello'},
    idempotencyKey: 'idem-1',
  );
}
