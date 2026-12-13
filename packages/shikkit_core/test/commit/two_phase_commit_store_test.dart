import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

void main() {
  group('TwoPhaseCommitStore', () {
    test('prepare is ready and peek returns the draft', () async {
      final harness = _Harness();
      final draft = await harness.store.prepare();

      expect(harness.store.phaseOf(draft.id), CommitPhase.ready);
      expect(harness.store.peek(draft.id), same(draft));
      expect(harness.store.peek('missing'), isNull);
    });

    test('stale snapshot is refused until re-prepare', () async {
      final harness = _Harness();
      final draft = await harness.store.prepare();
      harness.snapshot = 'beta';

      await expectLater(harness.submit(draft.id), throwsA(isA<StateError>()));

      expect(harness.store.phaseOf(draft.id), CommitPhase.changesDetected);
      expect(harness.executions, 0);
      expect(await harness.ledger.find(harness.hashOf('alpha')), isNull);

      await expectLater(harness.submit(draft.id), throwsA(isA<StateError>()));
      expect(harness.executions, 0);

      final fresh = await harness.store.prepare();
      expect(fresh.id, isNot(draft.id));
      expect(harness.store.phaseOf(fresh.id), CommitPhase.ready);

      final outcome = await harness.submit(fresh.id);
      expect(outcome.status, CommitStatus.committed);
      expect(outcome.resultReference, 'ref-1');
      expect(harness.executions, 1);
      expect(harness.tokens, [fresh.id]);
    });

    test('single-flight shares one execution and one outcome', () async {
      final harness = _Harness();
      final draft = await harness.store.prepare();
      final gate = Completer<void>();
      harness.executeBody = (token) async {
        await gate.future;
        return _ok();
      };

      final first = harness.submit(draft.id);
      await _until(() => harness.executions == 1);
      final second = harness.submit(draft.id);
      await _yield();

      expect(harness.executions, 1);
      expect(harness.store.phaseOf(draft.id), CommitPhase.submitting);
      gate.complete();

      final results = await Future.wait([first, second]);
      expect(results[1].resultReference, results[0].resultReference);
      expect(results[0].status, CommitStatus.committed);
      expect(harness.executions, 1);
      expect(harness.tokens, [draft.id]);
    });

    test('one idempotency token is reused across retries', () async {
      final harness = _Harness();
      final draft = await harness.store.prepare();
      harness.executeBody = (_) async => throw StateError('timeout');

      final lost = await harness.submit(draft.id);
      expect(lost.status, CommitStatus.unknown);
      expect(harness.store.phaseOf(draft.id), CommitPhase.outcomeUnknown);

      final again = await harness.store.prepare();
      expect(again.id, draft.id);
      expect(harness.store.phaseOf(again.id), CommitPhase.outcomeUnknown);

      harness.executeBody = null;
      final placed = await harness.submit(draft.id);
      expect(placed.status, CommitStatus.committed);
      expect(harness.tokens, [draft.id, draft.id]);
      expect(harness.store.phaseOf(draft.id), CommitPhase.committed);
    });

    test('a committed ledger record short-circuits execution', () async {
      final harness = _Harness();
      final hash = harness.hashOf('alpha');
      await harness.ledger.put(
        CommitRecord(
          fingerprintHash: hash,
          idempotencyKey: 'tok-existing',
          draftId: 'tok-existing',
          status: CommitStatus.committed,
          resultReference: 'ref-existing',
          updatedAt: harness.clock.now,
        ),
      );

      final draft = await harness.store.prepare();
      expect(draft.id, 'tok-existing');
      expect(harness.store.phaseOf(draft.id), CommitPhase.committed);

      final outcome = await harness.submit(draft.id);
      expect(harness.executions, 0);
      expect(outcome.status, CommitStatus.committed);
      expect(outcome.resultReference, 'ref-existing');
    });

    test('a thrown execute is outcomeUnknown and never failed', () async {
      final harness = _Harness();
      final draft = await harness.store.prepare();
      harness.executeBody = (_) async => throw Exception('timeout');

      final outcome = await harness.submit(draft.id);

      expect(outcome.status, CommitStatus.unknown);
      expect(outcome.status, isNot(CommitStatus.failed));
      expect(harness.store.phaseOf(draft.id), CommitPhase.outcomeUnknown);
      final record = await harness.ledger.find(harness.hashOf('alpha'));
      expect(record!.status, CommitStatus.unknown);
      expect(record.idempotencyKey, draft.id);
      expect(record.draftId, draft.id);
    });

    test('an unknown status from execute is outcomeUnknown', () async {
      final harness = _Harness();
      final draft = await harness.store.prepare();
      harness.executeBody = (_) async =>
          const CommitOutcome(status: CommitStatus.unknown);

      final outcome = await harness.submit(draft.id);

      expect(outcome.status, CommitStatus.unknown);
      expect(harness.store.phaseOf(draft.id), CommitPhase.outcomeUnknown);
      expect(
        (await harness.ledger.find(harness.hashOf('alpha')))!.status,
        CommitStatus.unknown,
      );
    });

    test(
      'a definitive failure stays failed and a new prepare mints a new token',
      () async {
        final harness = _Harness();
        final draft = await harness.store.prepare();
        harness.executeBody = (_) async =>
            const CommitOutcome(status: CommitStatus.failed);

        final failed = await harness.submit(draft.id);
        expect(failed.status, CommitStatus.failed);
        expect(harness.store.phaseOf(draft.id), CommitPhase.failed);
        expect(
          (await harness.ledger.find(harness.hashOf('alpha')))!.status,
          CommitStatus.failed,
        );

        harness.executeBody = null;
        final retry = await harness.submit(draft.id);
        expect(retry.status, CommitStatus.failed);
        expect(harness.executions, 1);

        final fresh = await harness.store.prepare();
        expect(fresh.id, isNot(draft.id));
        final placed = await harness.submit(fresh.id);
        expect(placed.status, CommitStatus.committed);
        expect(harness.executions, 2);
        expect(harness.tokens, [draft.id, fresh.id]);
      },
    );

    test(
      'submit writes submitting before execute, then the final status',
      () async {
        final harness = _Harness();
        final draft = await harness.store.prepare();
        CommitStatus? during;
        harness.executeBody = (_) async {
          during = (await harness.ledger.find(harness.hashOf('alpha')))!.status;
          expect(harness.store.phaseOf(draft.id), CommitPhase.submitting);
          return _ok();
        };

        await harness.submit(draft.id);

        expect(during, CommitStatus.submitting);
        expect(
          (await harness.ledger.find(harness.hashOf('alpha')))!.status,
          CommitStatus.committed,
        );
      },
    );

    test('ttl expiry hides the draft and refuses submit', () async {
      final harness = _Harness(ttl: const Duration(minutes: 30));
      final draft = await harness.store.prepare();
      harness.clock.now = harness.clock.now.add(const Duration(minutes: 30));

      expect(harness.store.peek(draft.id), isNull);
      expect(() => harness.store.phaseOf(draft.id), throwsA(isA<StateError>()));
      await expectLater(harness.submit(draft.id), throwsA(isA<StateError>()));
      expect(harness.executions, 0);

      final fresh = await harness.store.prepare();
      expect(fresh.id, isNot(draft.id));
      expect(await harness.submit(fresh.id), isA<CommitOutcome>());
      expect(harness.executions, 1);
    });

    test('fingerprintOf throwing propagates and is diagnosed', () async {
      final harness = _Harness();
      harness.fingerprint = (_) => throw FormatException('fingerprint failed');

      await expectLater(
        harness.store.prepare(),
        throwsA(isA<FormatException>()),
      );
      expect(harness.diagnostics.whereType<FingerprintFailed>(), isNotEmpty);
      expect(harness.executions, 0);

      harness.fingerprint = (snapshot) => snapshot;
      final draft = await harness.store.prepare();
      harness.diagnostics.clear();
      harness.fingerprint = (_) => throw FormatException('fingerprint failed');

      await expectLater(
        harness.submit(draft.id),
        throwsA(isA<FormatException>()),
      );
      expect(harness.store.phaseOf(draft.id), CommitPhase.ready);
      expect(harness.executions, 0);
      expect(harness.diagnostics.whereType<FingerprintFailed>(), isNotEmpty);
      expect(
        await harness.ledger.find(canonicalFingerprintHash('alpha')),
        isNull,
      );
    });

    test(
      'ledger find and put failures are diagnosed and execution continues',
      () async {
        final harness = _Harness(ledger: _ThrowingLedger(throwOnFind: true));
        final draft = await harness.store.prepare();
        expect(
          harness.diagnostics.whereType<CommitLedgerFailed>().map(
            (d) => d.error.toString(),
          ),
          contains(contains('find failed')),
        );

        harness.diagnostics.clear();
        final outcome = await harness.submit(draft.id);
        expect(outcome.status, CommitStatus.committed);
        expect(harness.executions, 1);

        final putting = _Harness(ledger: _ThrowingLedger(throwOnPut: true));
        final next = await putting.store.prepare();
        final placed = await putting.submit(next.id);
        expect(placed.status, CommitStatus.committed);
        expect(putting.executions, 1);
        expect(
          putting.diagnostics.whereType<CommitLedgerFailed>().map(
            (d) => d.error.toString(),
          ),
          contains(contains('put failed')),
        );
      },
    );

    test('duplicate window blocks a new attempt, then allows one', () async {
      final harness = _Harness(duplicateWindow: const Duration(minutes: 30));
      final draft = await harness.store.prepare();
      await harness.submit(draft.id);
      expect(harness.executions, 1);

      final inside = await harness.store.prepare();
      expect(inside.id, draft.id);
      await harness.submit(inside.id);
      expect(harness.executions, 1);

      harness.clock.now = harness.clock.now.add(
        const Duration(minutes: 30, seconds: 1),
      );
      final outside = await harness.store.prepare();
      expect(outside.id, isNot(draft.id));
      final second = await harness.submit(outside.id);
      expect(second.status, CommitStatus.committed);
      expect(harness.executions, 2);
      expect(harness.tokens.last, outside.id);
    });

    test('restart reuses an unknown ledger row and its token', () async {
      final harness = _Harness();
      final draft = await harness.store.prepare();
      harness.executeBody = (_) async => throw StateError('lost');
      await harness.submit(draft.id);

      final restarted = _Harness(
        ledger: harness.ledger,
        clock: harness.clock,
        snapshot: harness.snapshot,
      );
      final again = await restarted.store.prepare();
      expect(again.id, draft.id);
      expect(restarted.store.phaseOf(again.id), CommitPhase.outcomeUnknown);

      final placed = await restarted.submit(again.id);
      expect(placed.status, CommitStatus.committed);
      expect(restarted.executions, 1);
      expect(restarted.tokens, [draft.id]);
    });
  });
}

CommitOutcome _ok() {
  return const CommitOutcome(
    status: CommitStatus.committed,
    resultReference: 'ref-1',
  );
}

class _Draft {
  _Draft({required this.id, required this.fingerprint, required this.snapshot});

  final String id;
  final String fingerprint;
  final String snapshot;
}

class _Clock {
  DateTime now = DateTime.utc(2026, 1, 1, 12);
}

typedef _ExecuteBody = Future<CommitOutcome> Function(String token);

class _Harness {
  _Harness({
    CommitLedger? ledger,
    _Clock? clock,
    String? snapshot,
    Duration ttl = const Duration(hours: 1),
    Duration duplicateWindow = const Duration(minutes: 30),
  }) : ledger = ledger ?? MemoryCommitLedger(),
       clock = clock ?? _Clock(),
       snapshot = snapshot ?? 'alpha' {
    store = TwoPhaseCommitStore<String, _Draft>(
      readSnapshot: () async => this.snapshot,
      fingerprintOf: (value) => fingerprint(value),
      buildDraft: (value, fingerprint, token) {
        return _Draft(id: token, fingerprint: fingerprint, snapshot: value);
      },
      clock: () => this.clock.now,
      ttl: ttl,
      duplicateWindow: duplicateWindow,
      ledger: this.ledger,
      onDiagnostic: diagnostics.add,
    );
  }

  final CommitLedger ledger;
  final _Clock clock;
  String snapshot;
  String Function(String snapshot) fingerprint = (value) => value;
  final diagnostics = <CostDiagnostic>[];
  final tokens = <String>[];
  var executions = 0;
  _ExecuteBody? executeBody;
  late final TwoPhaseCommitStore<String, _Draft> store;

  String hashOf(String value) => canonicalFingerprintHash(fingerprint(value));

  Future<CommitOutcome> submit(String draftId) {
    return store.submit(draftId, (draft, token) async {
      executions++;
      tokens.add(token);
      final body = executeBody;
      if (body != null) return body(token);
      return _ok();
    });
  }
}

class _ThrowingLedger implements CommitLedger {
  _ThrowingLedger({this.throwOnFind = false, this.throwOnPut = false});

  final bool throwOnFind;
  final bool throwOnPut;
  final Map<String, CommitRecord> records = {};

  @override
  Future<CommitRecord?> find(String fingerprintHash) async {
    if (throwOnFind) throw StateError('find failed');
    return records[fingerprintHash];
  }

  @override
  Future<void> put(CommitRecord record) async {
    if (throwOnPut) throw StateError('put failed');
    records[record.fingerprintHash] = record;
  }
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 40; i++) {
    if (done()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('timed out waiting for submit');
}

Future<void> _yield() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}
