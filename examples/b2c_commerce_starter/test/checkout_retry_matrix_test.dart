import 'dart:async';

// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/fake_store.dart';
import 'fixtures/sample_data.dart';
import 'fixtures/scripted_provider.dart';

const _ctx = ActionContext(toolCallId: 'call-1', idempotencyKey: 'call-1');

/// A shopper-visible confirmation is a tool result whose model view has
/// `status: placed` and does not set `already: true`.
void main() {
  final scenarios = _scenarios;
  test('lists at least 20 named scenarios', () {
    expect(scenarios.length, greaterThanOrEqualTo(20));
    expect(
      scenarios.map((scenario) => scenario.name).toSet(),
      hasLength(scenarios.length),
    );
  });

  for (final scenario in scenarios) {
    for (final honors in scenario.honors) {
      test('${scenario.name} (honorsIdempotencyKey: $honors)', () async {
        await scenario.run(_World(honors));
      });
    }
  }
}

final List<_Scenario> _scenarios = [
  _Scenario('double accept → 1 order', _doubleAccept),
  _Scenario('model resubmits same draft_id → 1 order', _resubmitSameDraft),
  _Scenario(
    'model re-prepares then submits after unknown → 1 order',
    _reprepareAfterUnknown,
  ),
  _Scenario(
    'first call succeeds, response lost, retry → 1 order',
    _responseLostRetry,
  ),
  _Scenario(
    'definitive failure then corrected address → 1 order',
    _correctedAddress,
  ),
  _Scenario(
    'timeout then lookup finds the order → 1 order',
    _timeoutLookupFinds,
  ),
  _Scenario(
    'timeout, no lookup, same-key resubmit → 1 order',
    _timeoutNoLookupHonors,
    honors: const [true],
  ),
  _Scenario(
    'app restart shares the ledger after unknown → 1 order',
    _restartAfterUnknown,
  ),
  _Scenario('two concurrent submits → 1 order', _twoConcurrent),
  _Scenario(
    'stale cart then fresh draft then accept → 1 order',
    _staleThenFresh,
  ),
  _Scenario(
    'address changed between prepare and accept → 0 orders, then fresh draft accept → 1 order',
    _addressChangedThenFresh,
  ),
  _Scenario(
    'placed then immediate re-prepare → 1 order',
    _reprepareImmediately,
  ),
  _Scenario(
    'placed then re-prepare after the window → 2 orders',
    _reprepareAfterWindow,
  ),
  _Scenario('ledger put throws → 1 order', _ledgerPutThrows),
  _Scenario('ledger find throws → 1 order', _ledgerFindThrows),
  _Scenario('draft expiry then re-prepare → 1 order', _draftExpiry),
  _Scenario('accept after reject → 1 order', _acceptAfterReject),
  _Scenario(
    'two different carts in sequence both placed → 2 orders',
    _twoCarts,
  ),
  _Scenario(
    'cancel then accept the same draft later → 1 order',
    _cancelThenAcceptLater,
  ),
  _Scenario('model submits a superseded draft id → 0 orders', _supersededDraft),
  _Scenario(
    'host returns the same order twice for the same key → 1 order',
    _hostReturnsSameOrder,
    honors: const [true],
  ),
  _Scenario(
    'timeout, no lookup, keys ignored, same-key resubmit → 2 orders',
    _timeoutNoLookupIgnores,
    honors: const [false],
  ),
  _Scenario(
    'unavailable then null lookup resubmits → 1 order',
    _unavailableThenLookupMiss,
  ),
];

class _Scenario {
  const _Scenario(this.name, this.run, {this.honors = const [true, false]});

  final String name;
  final Future<void> Function(_World world) run;
  final List<bool> honors;
}

class _World {
  _World(this.honorsIdempotencyKey);

  final bool honorsIdempotencyKey;
  final clock = _Clock();
  final diagnostics = <Object>[];
  late FakeStore store;
  late _Tools tools;
  int confirmations = 0;

  void open({CommitLedger? ledger, bool lookup = true}) {
    store = FakeStore(
      cart: sampleCart(),
      addresses: [sampleAddress()],
      paymentMethods: [samplePayment()],
      honorsIdempotencyKey: honorsIdempotencyKey,
      supportsLookupOrder: lookup,
    );
    tools = _bind(
      store,
      ledger: ledger ?? MemoryCommitLedger(),
      clock: () => clock.now,
      onDiagnostic: (error, _) => diagnostics.add(error),
    );
  }

  Future<OrderDraft> prepare([Map<String, Object?> args = const {}]) async {
    final raw = await tools.prepare.handler(args, _ctx);
    see(raw, tools.prepare);
    return raw! as OrderDraft;
  }

  Future<Object?> submit(String draftId) async {
    final raw = await tools.submit.handler({'draft_id': draftId}, _ctx);
    see(raw, tools.submit);
    return raw;
  }

  void see(Object? raw, AgentTool tool) {
    final mapped = tool.resultMapper!(raw);
    if (mapped is Map &&
        mapped['status'] == 'placed' &&
        mapped['already'] != true) {
      confirmations++;
    }
  }

  void check(int orders, int seen) {
    expect(store.orders, hasLength(orders));
    expect(confirmations, seen);
  }
}

class _Clock {
  DateTime now = DateTime.utc(2026, 1, 1, 12);
}

class _Tools {
  _Tools(this.preset, this.prepare, this.submit);

  final EcommercePreset preset;
  final AgentTool prepare;
  final AgentTool submit;
}

class _ThrowingLedger implements CommitLedger {
  _ThrowingLedger({this.throwOnFind = false, this.throwOnPut = false});

  final bool throwOnFind;
  final bool throwOnPut;

  @override
  Future<CommitRecord?> find(String fingerprintHash) async {
    if (throwOnFind) throw StateError('find failed');
    return null;
  }

  @override
  Future<void> put(CommitRecord record) async {
    if (throwOnPut) throw StateError('put failed');
  }
}

Future<void> _doubleAccept(_World world) => _concurrent(world);

Future<void> _twoConcurrent(_World world) => _concurrent(world);

Future<void> _concurrent(_World world) async {
  world.open();
  final draft = await world.prepare();
  final gate = Completer<void>();
  world.store.submitDelay = gate;
  final first = world.tools.submit.handler({'draft_id': draft.draftId}, _ctx);
  try {
    await _until(() => _count(world.store, 'submitOrder') == 1);
    final second = world.tools.submit.handler({
      'draft_id': draft.draftId,
    }, _ctx);
    await _yield();
    expect(_count(world.store, 'submitOrder'), 1);
    gate.complete();
    final results = await Future.wait<Object?>([
      Future<Object?>.value(first),
      Future<Object?>.value(second),
    ]);
    world.see(results[0], world.tools.submit);
    world.see(results[1], world.tools.submit);
    expect(_view(results[0], world.tools.submit)['status'], 'placed');
    expect(
      _view(results[1], world.tools.submit)['order_reference'],
      _view(results[0], world.tools.submit)['order_reference'],
    );
    world.check(1, 2);
  } finally {
    if (!gate.isCompleted) gate.complete();
  }
}

Future<void> _resubmitSameDraft(_World world) async {
  world.open();
  final draft = await world.prepare();
  final placed = await world.submit(draft.draftId);
  final again = await world.submit(draft.draftId);

  expect(_view(again, world.tools.submit), {
    'status': 'placed',
    'order_reference': (placed! as Order).reference,
    'already': true,
  });
  expect(_count(world.store, 'submitOrder'), 1);
  world.check(1, 1);
}

Future<void> _reprepareAfterUnknown(_World world) async {
  world.open();
  world.store.dropResponseAfterAccept = true;
  final draft = await world.prepare();
  final lost = await world.submit(draft.draftId);
  expect(_view(lost, world.tools.submit), {'status': 'unknown_outcome'});

  final again = await world.prepare();
  expect(again.draftId, draft.draftId);
  expect(again.checkoutKey, draft.checkoutKey);
  final raw = await world.submit(draft.draftId);

  expect(raw, isA<Order>());
  expect(_count(world.store, 'submitOrder'), 1);
  expect(_count(world.store, 'lookupOrder'), 1);
  world.check(1, 1);
}

Future<void> _responseLostRetry(_World world) => _lostThenLookup(world);

Future<void> _timeoutLookupFinds(_World world) => _lostThenLookup(world);

Future<void> _lostThenLookup(_World world) async {
  world.open();
  world.store.dropResponseAfterAccept = true;
  final draft = await world.prepare();
  final lost = await world.submit(draft.draftId);
  expect(_view(lost, world.tools.submit), {'status': 'unknown_outcome'});
  expect(draft.state, CommitPhase.outcomeUnknown);

  final raw = await world.submit(draft.draftId);

  expect(raw, isA<Order>());
  expect(_count(world.store, 'submitOrder'), 1);
  expect(_count(world.store, 'lookupOrder'), 1);
  world.check(1, 1);
}

Future<void> _correctedAddress(_World world) async {
  world.open();
  world.store.addresses.add(_work());
  final draft = await world.prepare();
  world.store.failNextSubmitWith(
    const CommerceException(CommerceFailure.declined, 'Card declined'),
  );
  final failed = await world.submit(draft.draftId);
  expect(_view(failed, world.tools.submit)['status'], 'declined');
  expect(world.store.orders, isEmpty);
  expect(draft.state, CommitPhase.failed);

  final fresh = await world.prepare({'address_id': 'addr-work'});
  expect(fresh.checkoutKey, isNot(draft.checkoutKey));
  final placed = await world.submit(fresh.draftId);

  expect(placed, isA<Order>());
  world.check(1, 1);
}

Future<void> _timeoutNoLookupHonors(_World world) async {
  world.open(lookup: false);
  world.store.dropResponseAfterAccept = true;
  final draft = await world.prepare();
  final lost = await world.submit(draft.draftId);
  expect(_view(lost, world.tools.submit), {'status': 'unknown_outcome'});

  final raw = await world.submit(draft.draftId);

  expect(_submitKeys(world.store), [draft.checkoutKey, draft.checkoutKey]);
  expect(raw, isA<Order>());
  expect((raw! as Order).reference, world.store.orders.single.reference);
  world.check(1, 1);
}

Future<void> _restartAfterUnknown(_World world) async {
  final ledger = MemoryCommitLedger();
  world.open(ledger: ledger);
  world.store.dropResponseAfterAccept = true;
  final draft = await world.prepare();
  expect(draft.fingerprintHash, matches(RegExp(r'^[0-9a-f]{64}$')));
  final lost = await world.submit(draft.draftId);
  expect(_view(lost, world.tools.submit), {'status': 'unknown_outcome'});

  final record = await ledger.find(draft.fingerprintHash!);
  expect(record, isNotNull);
  expect(record!.status, CommitStatus.unknown);
  expect(record.idempotencyKey, draft.checkoutKey);
  expect(record.draftId, draft.draftId);

  final restarted = _bind(
    world.store,
    ledger: ledger,
    clock: () => world.clock.now,
    onDiagnostic: (error, _) => world.diagnostics.add(error),
  );
  final again =
      (await restarted.prepare.handler(const {}, _ctx))! as OrderDraft;
  world.see(again, restarted.prepare);
  expect(again.draftId, draft.draftId);
  expect(again.checkoutKey, draft.checkoutKey);

  final raw = await restarted.submit.handler({'draft_id': again.draftId}, _ctx);
  world.see(raw, restarted.submit);

  expect(raw, isA<Order>());
  expect(_count(world.store, 'submitOrder'), 1);
  expect(_count(world.store, 'lookupOrder'), 1);
  world.check(1, 1);
}

Future<void> _staleThenFresh(_World world) async {
  world.open();
  final draft = await world.prepare();
  world.store.cart = _cart(quantity: 2);
  final stale = await world.submit(draft.draftId);
  expect(_view(stale, world.tools.submit)['status'], 'stale');
  expect(draft.state, CommitPhase.changesDetected);
  expect(world.store.orders, isEmpty);

  final fresh = await world.prepare();
  expect(fresh.checkoutKey, isNot(draft.checkoutKey));
  await world.submit(fresh.draftId);
  world.check(1, 1);
}

Future<void> _addressChangedThenFresh(_World world) async {
  world.open();
  final draft = await world.prepare();
  world.store.addresses[0] = const Address(
    id: 'addr-home',
    label: 'Home, Cairo',
    recipient: 'Ada Lovelace',
    line1: '99 Other Road',
    city: 'Cairo',
    country: 'EG',
    phone: '+201000000000',
  );
  final stale = await world.submit(draft.draftId);
  expect(_view(stale, world.tools.submit)['status'], 'stale');
  expect(_count(world.store, 'submitOrder'), 0);
  world.check(0, 0);

  final fresh = await world.prepare();
  await world.submit(fresh.draftId);
  world.check(1, 1);
}

Future<void> _reprepareImmediately(_World world) async {
  world.open();
  final draft = await world.prepare();
  final placed = await world.submit(draft.draftId);
  final again = await world.tools.prepare.handler(const {}, _ctx);
  world.see(again, world.tools.prepare);

  expect(again, isNot(isA<OrderDraft>()));
  expect(_view(again, world.tools.prepare), {
    'status': 'already_placed',
    'order_reference': (placed! as Order).reference,
  });
  world.check(1, 1);
}

Future<void> _reprepareAfterWindow(_World world) async {
  world.open();
  final draft = await world.prepare();
  await world.submit(draft.draftId);
  world.clock.now = world.clock.now.add(
    const Duration(minutes: 10, seconds: 1),
  );

  final fresh = await world.prepare();
  expect(fresh.draftId, isNot(draft.draftId));
  expect(fresh.checkoutKey, isNot(draft.checkoutKey));
  await world.submit(fresh.draftId);
  world.check(2, 2);
}

Future<void> _ledgerPutThrows(_World world) async {
  world.open(ledger: _ThrowingLedger(throwOnPut: true));
  final draft = await world.prepare();
  final raw = await world.submit(draft.draftId);

  expect(raw, isA<Order>());
  expect(
    world.diagnostics.map((error) => error.toString()).join('\n'),
    contains('put failed'),
  );
  world.check(1, 1);
}

Future<void> _ledgerFindThrows(_World world) async {
  world.open(ledger: _ThrowingLedger(throwOnFind: true));
  final draft = await world.prepare();
  final raw = await world.submit(draft.draftId);

  expect(raw, isA<Order>());
  expect(
    world.diagnostics.map((error) => error.toString()).join('\n'),
    contains('find failed'),
  );
  world.check(1, 1);
}

Future<void> _draftExpiry(_World world) async {
  world.open();
  final draft = await world.prepare();
  world.clock.now = world.clock.now.add(
    const Duration(minutes: 30, seconds: 1),
  );
  final expired = await world.submit(draft.draftId);
  expect(_view(expired, world.tools.submit), {'status': 'draft_not_found'});
  expect(_count(world.store, 'submitOrder'), 0);
  world.check(0, 0);

  final fresh = await world.prepare();
  expect(fresh.draftId, isNot(draft.draftId));
  await world.submit(fresh.draftId);
  world.check(1, 1);
}

Future<void> _acceptAfterReject(_World world) async {
  world.open();
  final outcomes = <ActionOutcome>[];
  final conversation = _conversation(
    world,
    onConfirm: (request) async => false,
    steps: [
      (request) async => toolCall('p1', 'prepare_order', const {}),
      (request) async =>
          toolCall('s1', 'submit_order', {'draft_id': _draftId(request)}),
      (request) async => say('No order.'),
    ],
  );
  conversation.actionOutcomes.listen(outcomes.add);

  await conversation.send('place the order');

  final draft = outcomes.single.result! as OrderDraft;
  expect(draft.state, CommitPhase.ready);
  expect(world.store.orders, isEmpty);
  final raw = await world.submit(draft.draftId);
  expect(raw, isA<Order>());
  world.check(1, 1);
}

Future<void> _twoCarts(_World world) async {
  world.open();
  final first = await world.prepare();
  await world.submit(first.draftId);
  world.store.cart = _cart(quantity: 2);
  final second = await world.prepare();
  expect(second.checkoutKey, isNot(first.checkoutKey));
  await world.submit(second.draftId);
  world.check(2, 2);
}

Future<void> _cancelThenAcceptLater(_World world) async {
  world.open();
  String? draftId;
  var allow = false;
  final conversation = _conversation(
    world,
    onConfirm: (request) async => allow,
    steps: [
      (request) async => toolCall('p1', 'prepare_order', const {}),
      (request) async {
        draftId = _draftId(request);
        return toolCall('s1', 'submit_order', {'draft_id': draftId!});
      },
      (request) async => say('Not yet.'),
      (request) async => toolCall('s2', 'submit_order', {'draft_id': draftId!}),
      (request) async => say('Order placed.'),
    ],
  );
  conversation.actionOutcomes.listen((outcome) {
    world.see(outcome.result, world.tools.submit);
  });

  final declined = await conversation.send('place the order');
  expect(declined.finalText, 'Not yet.');
  expect(world.store.orders, isEmpty);
  allow = true;

  final accepted = await conversation.send('place it now');
  expect(accepted.finalText, 'Order placed.');
  expect(_count(world.store, 'submitOrder'), 1);
  world.check(1, 1);
}

Future<void> _supersededDraft(_World world) async {
  world.open();
  final draft = await world.prepare();
  world.store.cart = _cart(quantity: 2);
  final raw = await world.submit(draft.draftId);

  expect(_view(raw, world.tools.submit)['status'], 'stale');
  expect(draft.state, CommitPhase.changesDetected);
  expect(_count(world.store, 'submitOrder'), 0);
  world.check(0, 0);
}

Future<void> _hostReturnsSameOrder(_World world) async {
  world.open(lookup: false);
  world.store.dropResponseAfterAccept = true;
  final draft = await world.prepare();
  await world.submit(draft.draftId);
  final raw = await world.submit(draft.draftId);

  expect(_count(world.store, 'submitOrder'), 2);
  expect(_submitKeys(world.store).toSet(), {draft.checkoutKey});
  expect((raw! as Order).reference, world.store.orders.single.reference);
  world.check(1, 1);
}

Future<void> _timeoutNoLookupIgnores(_World world) async {
  world.open(lookup: false);
  world.store.dropResponseAfterAccept = true;
  final draft = await world.prepare();
  final lost = await world.submit(draft.draftId);
  expect(_view(lost, world.tools.submit), {'status': 'unknown_outcome'});
  expect(_count(world.store, 'submitOrder'), 1);

  final retried = await world.submit(draft.draftId);
  expect(_count(world.store, 'submitOrder'), 2);
  expect(_submitKeys(world.store), [draft.checkoutKey, draft.checkoutKey]);
  expect(_view(retried, world.tools.submit)['status'], 'placed');

  await world.submit(draft.draftId);
  expect(_count(world.store, 'submitOrder'), 2);
  world.check(2, 1);
}

Future<void> _unavailableThenLookupMiss(_World world) async {
  world.open();
  final draft = await world.prepare();
  world.store.failNextSubmitWith(
    const CommerceException(CommerceFailure.unavailable, 'Down'),
  );
  final lost = await world.submit(draft.draftId);
  expect(_view(lost, world.tools.submit), {'status': 'unknown_outcome'});
  expect(world.store.orders, isEmpty);

  final raw = await world.submit(draft.draftId);
  expect(_reconciliation(world.store).toList(), [
    'submitOrder',
    'lookupOrder',
    'submitOrder',
  ]);
  expect(_submitKeys(world.store), [draft.checkoutKey, draft.checkoutKey]);
  expect(raw, isA<Order>());
  world.check(1, 1);
}

_Tools _bind(
  FakeStore store, {
  required CommitLedger ledger,
  required DateTime Function() clock,
  required void Function(Object error, StackTrace stack) onDiagnostic,
}) {
  final preset = EcommercePreset(
    mapping: store.mapping,
    config: CommerceConfig(onDiagnostic: onDiagnostic),
    ledger: ledger,
    clock: clock,
  );
  return _Tools(
    preset,
    preset.tools.singleWhere((tool) => tool.name == 'prepare_order'),
    preset.tools.singleWhere((tool) => tool.name == 'submit_order'),
  );
}

AgentConversation _conversation(
  _World world, {
  required ConfirmationHandler onConfirm,
  required List<Future<ModelResponse> Function(ModelRequest request)> steps,
}) {
  final registry = AgentToolRegistry()..addAll(world.tools.preset.tools);
  return AgentConversation(
    provider: ScriptedProvider(steps),
    tools: registry,
    isAuthenticated: () => true,
    onConfirm: onConfirm,
  );
}

Address _work() {
  return const Address(
    id: 'addr-work',
    label: 'Work, Giza',
    recipient: 'Ada Lovelace',
    line1: '2 Office',
    city: 'Giza',
    country: 'EG',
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

Iterable<String> _reconciliation(FakeStore store) {
  return store.calls
      .map((call) => call.name)
      .where((name) => name == 'lookupOrder' || name == 'submitOrder');
}

Map<String, Object?> _view(Object? raw, AgentTool tool) {
  return tool.resultMapper!(raw) as Map<String, Object?>;
}

String _draftId(ModelRequest request) {
  final body = request.history
      .lastWhere((message) => message.role == MessageRole.tool)
      .content!;
  return RegExp(r'"draft_id"\s*:\s*"([^"]+)"').firstMatch(body)!.group(1)!;
}
