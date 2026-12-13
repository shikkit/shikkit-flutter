// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/fake_store.dart';
import 'fixtures/sample_data.dart';

const _ctx = ActionContext(toolCallId: 'call-1', idempotencyKey: 'call-1');

void main() {
  for (final failure in [
    ('timeout', Exception('timeout')),
    (
      'unavailable',
      const CommerceException(CommerceFailure.unavailable, 'Down'),
    ),
    (
      'unknownOutcome',
      const CommerceException(CommerceFailure.unknownOutcome, 'Unsure'),
    ),
  ]) {
    test(
      '${failure.$1} from submitOrder is unknown and not a success',
      () async {
        final store = _store();
        final armed = _Armed()..error = failure.$2;
        final tools = _tools(store, mapping: armed.mapping(store));
        final draft =
            (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;

        final raw = await tools.submit.handler({
          'draft_id': draft.draftId,
        }, _ctx);

        expect(raw, isNot(isA<Order>()));
        expect(_view(raw, tools.submit), {'status': 'unknown_outcome'});
        expect(draft.state, CommitPhase.outcomeUnknown);
        expect(store.orders, isEmpty);
        expect(_count(store, 'submitOrder'), 1);
      },
    );
  }

  test('lookup finds the order and does not submit again', () async {
    final store = _store();
    store.dropResponseAfterAccept = true;
    final tools = _tools(store);
    final draft = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;

    final lost = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);
    expect(_view(lost, tools.submit), {'status': 'unknown_outcome'});
    expect(draft.state, CommitPhase.outcomeUnknown);
    expect(store.orders, hasLength(1));

    final mark = store.calls.length;
    final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);
    final added = store.calls.skip(mark).map((call) => call.name).toList();

    expect(_reconciliation(added).first, 'lookupOrder');
    expect(added.where((name) => name == 'submitOrder'), isEmpty);
    expect(
      store.calls
          .skip(mark)
          .firstWhere((call) => call.name == 'lookupOrder')
          .arguments['checkoutKey'],
      draft.checkoutKey,
    );
    expect(raw, isA<Order>());
    expect(_view(raw, tools.submit)['status'], 'placed');
    expect(
      _view(raw, tools.submit)['order_reference'],
      store.orders.single.reference,
    );
    expect(store.orders, hasLength(1));
    expect(draft.state, CommitPhase.committed);
  });

  test('a null lookup resubmits with the same key', () async {
    final store = _store();
    final tools = _tools(store);
    final draft = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
    store.failNextSubmitWith(
      const CommerceException(CommerceFailure.unavailable, 'Down'),
    );
    await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

    final mark = store.calls.length;
    final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);
    final added = store.calls.skip(mark).map((call) => call.name).toList();

    expect(_reconciliation(added).toList(), ['lookupOrder', 'submitOrder']);
    expect(_submitKeys(store), [draft.checkoutKey, draft.checkoutKey]);
    expect(raw, isA<Order>());
    expect(store.orders, hasLength(1));
  });

  test('a throwing lookup resubmits with the same key', () async {
    final store = _store();
    final tools = _tools(
      store,
      mapping: StoreMapping(
        getCart: store.getCart,
        loadCheckoutOptions: store.loadCheckoutOptions,
        submitOrder: store.submitOrder,
        lookupOrder: (key) async {
          await store.lookupOrder(key);
          throw Exception('lookup failed');
        },
      ),
    );
    final draft = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
    store.failNextSubmitWith(
      const CommerceException(CommerceFailure.unknownOutcome, 'Unsure'),
    );
    await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

    final mark = store.calls.length;
    final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);
    final added = store.calls.skip(mark).map((call) => call.name).toList();

    expect(added, contains('lookupOrder'));
    expect(_reconciliation(added).first, 'lookupOrder');
    expect(added.where((name) => name == 'submitOrder'), ['submitOrder']);
    expect(_submitKeys(store), [draft.checkoutKey, draft.checkoutKey]);
    expect(raw, isA<Order>());
    expect(_view(raw, tools.submit)['status'], 'placed');
    expect(store.orders, hasLength(1));
  });

  test('without lookupOrder a later submit reuses the key', () async {
    final store = _store(lookup: false);
    final tools = _tools(store);
    final draft = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
    store.failNextSubmitWith(
      const CommerceException(CommerceFailure.unavailable, 'Down'),
    );

    await tools.submit.handler({'draft_id': draft.draftId}, _ctx);
    final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

    expect(store.calls.where((call) => call.name == 'lookupOrder'), isEmpty);
    expect(_submitKeys(store), [draft.checkoutKey, draft.checkoutKey]);
    expect(raw, isA<Order>());
    expect(store.orders, hasLength(1));
  });

  test('honored keys keep a dropped accept to one order after retry', () async {
    final store = _store(lookup: false);
    store.dropResponseAfterAccept = true;
    final tools = _tools(store);
    final draft = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;

    final lost = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);
    expect(_view(lost, tools.submit), {'status': 'unknown_outcome'});
    final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

    expect(_submitKeys(store), [draft.checkoutKey, draft.checkoutKey]);
    expect(raw, isA<Order>());
    expect(store.orders, hasLength(1));
    expect((raw! as Order).reference, store.orders.single.reference);
  });

  test(
    'ignored keys allow one extra call only while the outcome is unknown',
    () async {
      final store = _store(lookup: false, honorsIdempotencyKey: false);
      store.dropResponseAfterAccept = true;
      final tools = _tools(store);
      final draft =
          (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;

      await tools.submit.handler({'draft_id': draft.draftId}, _ctx);
      expect(_count(store, 'submitOrder'), 1);
      expect(draft.state, CommitPhase.outcomeUnknown);

      final retried = await tools.submit.handler({
        'draft_id': draft.draftId,
      }, _ctx);
      expect(_count(store, 'submitOrder'), 2);
      expect(_submitKeys(store), [draft.checkoutKey, draft.checkoutKey]);
      expect(_view(retried, tools.submit)['status'], 'placed');
      expect(store.orders, hasLength(2));

      final again = await tools.submit.handler({
        'draft_id': draft.draftId,
      }, _ctx);
      expect(_view(again, tools.submit), {
        'status': 'placed',
        'order_reference': (retried! as Order).reference,
        'already': true,
      });
      expect(_count(store, 'submitOrder'), 2);
      expect(draft.state, CommitPhase.committed);
    },
  );
}

class _Armed {
  Object? error;

  StoreMapping mapping(FakeStore store) {
    return StoreMapping(
      getCart: store.getCart,
      loadCheckoutOptions: store.loadCheckoutOptions,
      submitOrder: (request) {
        final pending = error;
        error = null;
        if (pending is CommerceException) {
          store.failNextSubmitWith(pending);
        } else if (pending != null) {
          store.failNextWith(pending);
        }
        return store.submitOrder(request);
      },
      lookupOrder: store.supportsLookupOrder ? store.lookupOrder : null,
    );
  }
}

class _Tools {
  _Tools(this.prepare, this.submit);

  final AgentTool prepare;
  final AgentTool submit;
}

_Tools _tools(FakeStore store, {StoreMapping? mapping}) {
  final preset = EcommercePreset(
    mapping: mapping ?? store.mapping,
    ledger: MemoryCommitLedger(),
  );
  return _Tools(
    preset.tools.singleWhere((tool) => tool.name == 'prepare_order'),
    preset.tools.singleWhere((tool) => tool.name == 'submit_order'),
  );
}

FakeStore _store({bool lookup = true, bool honorsIdempotencyKey = true}) {
  return FakeStore(
    cart: sampleCart(),
    addresses: [sampleAddress()],
    paymentMethods: [samplePayment()],
    honorsIdempotencyKey: honorsIdempotencyKey,
    supportsLookupOrder: lookup,
  );
}

Iterable<String> _reconciliation(List<String> names) {
  return names.where((name) => name == 'lookupOrder' || name == 'submitOrder');
}

int _count(FakeStore store, String name) {
  return store.calls.where((call) => call.name == name).length;
}

List<String> _submitKeys(FakeStore store) {
  return [
    for (final call in store.calls)
      if (call.name == 'submitOrder')
        (call.arguments['request']! as OrderRequest).checkoutKey,
  ];
}

Map<String, Object?> _view(Object? raw, AgentTool tool) {
  return tool.resultMapper!(raw) as Map<String, Object?>;
}
