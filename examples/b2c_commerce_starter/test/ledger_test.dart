// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/fake_store.dart';
import 'fixtures/sample_data.dart';

const _ctx = ActionContext(toolCallId: 'call-1', idempotencyKey: 'call-1');

void main() {
  group('throwing ledger', () {
    test('find throws, the order still places, onDiagnostic runs', () async {
      final errors = <Object>[];
      final store = _store();
      final tools = _tools(
        store,
        ledger: _ThrowingLedger(throwOnFind: true),
        onDiagnostic: (error, _) => errors.add(error),
      );
      final draft =
          (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;

      final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

      expect(raw, isA<Order>());
      expect(store.orders, hasLength(1));
      expect(draft.state, CommitPhase.committed);
      expect(
        errors.map((error) => error.toString()).join('\n'),
        contains('find failed'),
      );
    });

    test('put throws, the order still places, onDiagnostic runs', () async {
      final errors = <Object>[];
      final store = _store();
      final tools = _tools(
        store,
        ledger: _ThrowingLedger(throwOnPut: true),
        onDiagnostic: (error, _) => errors.add(error),
      );
      final draft =
          (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;

      final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

      expect(raw, isA<Order>());
      expect(store.orders, hasLength(1));
      expect(draft.state, CommitPhase.committed);
      expect(
        errors.map((error) => error.toString()).join('\n'),
        contains('put failed'),
      );
    });
  });
}

class _ThrowingLedger implements CommitLedger {
  _ThrowingLedger({this.throwOnFind = false, this.throwOnPut = false});

  final bool throwOnFind;
  final bool throwOnPut;
  final Map<String, CommitRecord> _records = {};

  @override
  Future<CommitRecord?> find(String fingerprintHash) async {
    if (throwOnFind) throw StateError('find failed');
    return _records[fingerprintHash];
  }

  @override
  Future<void> put(CommitRecord record) async {
    if (throwOnPut) throw StateError('put failed');
    _records[record.fingerprintHash] = record;
  }
}

class _Tools {
  _Tools(this.prepare, this.submit);

  final AgentTool prepare;
  final AgentTool submit;
}

_Tools _tools(
  FakeStore store, {
  required CommitLedger ledger,
  required void Function(Object error, StackTrace stack) onDiagnostic,
}) {
  final preset = EcommercePreset(
    mapping: store.mapping,
    config: CommerceConfig(onDiagnostic: onDiagnostic),
    ledger: ledger,
  );
  return _Tools(
    preset.tools.singleWhere((tool) => tool.name == 'prepare_order'),
    preset.tools.singleWhere((tool) => tool.name == 'submit_order'),
  );
}

FakeStore _store() {
  return FakeStore(
    cart: sampleCart(),
    addresses: [sampleAddress()],
    paymentMethods: [samplePayment()],
  );
}
