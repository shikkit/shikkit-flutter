import 'dart:async';

// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/fake_store.dart';
import 'fixtures/sample_data.dart';

const _ctx = ActionContext(toolCallId: 'call-1', idempotencyKey: 'call-1');

void main() {
  test(
    'two concurrent submits share one host call and one placed result',
    () async {
      final store = _store();
      final gate = Completer<void>();
      store.submitDelay = gate;
      final tools = _tools(store);
      final draft =
          (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
      final first = tools.submit.handler({'draft_id': draft.draftId}, _ctx);

      try {
        await _until(() => _count(store, 'submitOrder') == 1);
        final second = tools.submit.handler({'draft_id': draft.draftId}, _ctx);
        await _yield();
        expect(_count(store, 'submitOrder'), 1);
        gate.complete();
        final results = await Future.wait<Object?>([
          Future<Object?>.value(first),
          Future<Object?>.value(second),
        ]);
        final left = _view(results[0], tools.submit);
        final right = _view(results[1], tools.submit);
        expect(left['status'], 'placed');
        expect(right, left);
        expect(store.orders, hasLength(1));
        expect(_submitKeys(store), [draft.checkoutKey]);
      } finally {
        if (!gate.isCompleted) gate.complete();
      }
    },
  );

  test(
    'a repeat submit after placed returns already and skips the host',
    () async {
      final store = _store();
      final tools = _tools(store);
      final draft =
          (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
      final placed = await tools.submit.handler({
        'draft_id': draft.draftId,
      }, _ctx);
      final reference = (placed! as Order).reference;
      final submits = _count(store, 'submitOrder');

      final again = await tools.submit.handler({
        'draft_id': draft.draftId,
      }, _ctx);

      expect(_view(again, tools.submit), {
        'status': 'placed',
        'order_reference': reference,
        'already': true,
      });
      expect(again, isNot(isA<Order>()));
      expect(_count(store, 'submitOrder'), submits);
      expect(store.orders, hasLength(1));
    },
  );

  test('prepare while submitting reuses the draft id and key', () async {
    final store = _store();
    final gate = Completer<void>();
    store.submitDelay = gate;
    final tools = _tools(store);
    final draft = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
    final pending = tools.submit.handler({'draft_id': draft.draftId}, _ctx);

    try {
      await _until(() => draft.state == CommitPhase.submitting);
      final again = await tools.prepare.handler(const {}, _ctx);
      final reused = again! as OrderDraft;
      expect(reused.draftId, draft.draftId);
      expect(reused.checkoutKey, draft.checkoutKey);
    } finally {
      if (!gate.isCompleted) gate.complete();
      await pending;
    }
  });

  test('prepare while unknown reuses the draft id and key', () async {
    final store = _store();
    final tools = _tools(store);
    final draft = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
    store.failNextSubmitWith(
      const CommerceException(CommerceFailure.unavailable, 'Down'),
    );

    final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

    expect(_view(raw, tools.submit), {'status': 'unknown_outcome'});
    expect(draft.state, CommitPhase.outcomeUnknown);
    final again = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
    expect(again.draftId, draft.draftId);
    expect(again.checkoutKey, draft.checkoutKey);
  });

  test(
    'prepare after placed within the window returns already_placed',
    () async {
      final store = _store();
      final tools = _tools(store);
      final draft =
          (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
      final placed = await tools.submit.handler({
        'draft_id': draft.draftId,
      }, _ctx);
      final reference = (placed! as Order).reference;

      final again = await tools.prepare.handler(const {}, _ctx);
      final later = await tools.prepare.handler(const {}, _ctx);

      expect(again, isNot(isA<OrderDraft>()));
      expect(later, isNot(isA<OrderDraft>()));
      expect(_view(again, tools.prepare), {
        'status': 'already_placed',
        'order_reference': reference,
      });
      expect(_view(later, tools.prepare), _view(again, tools.prepare));
      expect(store.orders, hasLength(1));
    },
  );

  test(
    'prepare after the duplicate window creates a new draft and key',
    () async {
      final clock = _Clock();
      final store = _store();
      final tools = _tools(store, clock: () => clock.now);
      final draft =
          (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
      await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

      clock.now = clock.now.add(const Duration(minutes: 10, seconds: 1));
      final again =
          (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;

      expect(again.draftId, isNot(draft.draftId));
      expect(again.checkoutKey, isNot(draft.checkoutKey));
      expect(again.state, CommitPhase.ready);
    },
  );

  test(
    'prepare after a definitive failure creates a new draft and key',
    () async {
      final store = _store();
      final tools = _tools(store);
      final draft =
          (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
      store.failNextSubmitWith(
        const CommerceException(CommerceFailure.declined, 'Card declined'),
      );

      final failed = await tools.submit.handler({
        'draft_id': draft.draftId,
      }, _ctx);

      expect(_view(failed, tools.submit)['status'], 'declined');
      expect(draft.state, CommitPhase.failed);
      final again =
          (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
      expect(again.draftId, isNot(draft.draftId));
      expect(again.checkoutKey, isNot(draft.checkoutKey));
      expect(store.orders, isEmpty);
    },
  );

  test(
    'every host attempt for one draft uses that draft checkoutKey',
    () async {
      final store = _store(lookup: false);
      final tools = _tools(store);
      final draft =
          (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
      store.failNextSubmitWith(
        const CommerceException(CommerceFailure.unknownOutcome, 'Unsure'),
      );

      await tools.submit.handler({'draft_id': draft.draftId}, _ctx);
      await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

      expect(_submitKeys(store), [draft.checkoutKey, draft.checkoutKey]);
      expect(store.orders, hasLength(1));
    },
  );

  test('drafts with different content get different keys', () async {
    final store = _store();
    final tools = _tools(store);
    final first = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
    store.cart = _cart(quantity: 2);

    final second = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;

    expect(second.draftId, isNot(first.draftId));
    expect(second.checkoutKey, isNot(first.checkoutKey));
  });

  test('a superseded draft never reaches the host', () async {
    final store = _store();
    final tools = _tools(store);
    final draft = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
    store.cart = _cart(quantity: 2);

    final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);
    final again = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

    expect(_view(raw, tools.submit)['status'], 'stale');
    expect(draft.state, CommitPhase.changesDetected);
    expect(_view(again, tools.submit)['status'], isNot('placed'));
    expect(_count(store, 'submitOrder'), 0);
    expect(store.orders, isEmpty);
  });
}

class _Clock {
  DateTime now = DateTime.utc(2026, 1, 1, 12);
}

class _Tools {
  _Tools(this.prepare, this.submit);

  final AgentTool prepare;
  final AgentTool submit;
}

_Tools _tools(FakeStore store, {DateTime Function()? clock}) {
  final preset = EcommercePreset(
    mapping: store.mapping,
    ledger: MemoryCommitLedger(),
    clock: clock,
  );
  return _Tools(
    preset.tools.singleWhere((tool) => tool.name == 'prepare_order'),
    preset.tools.singleWhere((tool) => tool.name == 'submit_order'),
  );
}

FakeStore _store({bool lookup = true}) {
  return FakeStore(
    cart: sampleCart(),
    addresses: [sampleAddress()],
    paymentMethods: [samplePayment()],
    supportsLookupOrder: lookup,
  );
}

Cart _cart({int quantity = 1}) {
  final unit = Money(amountMinor: 79900, currencyCode: 'EGP');
  final total = Money(
    amountMinor: unit.amountMinor * quantity,
    currencyCode: 'EGP',
  );
  return Cart(
    lines: [
      CartLine(
        lineId: 'line-1',
        productId: 'shoe-1',
        variantId: 'v40',
        name: 'Running Shoe',
        variantLabel: '40',
        quantity: quantity,
        unitPrice: unit,
        lineTotal: total,
        imageUrl: 'https://example.com/shoe.png',
      ),
    ],
    subtotal: total,
    total: total,
    currencyCode: 'EGP',
  );
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 40; i++) {
    if (done()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('timed out waiting for checkout');
}

Future<void> _yield() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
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
