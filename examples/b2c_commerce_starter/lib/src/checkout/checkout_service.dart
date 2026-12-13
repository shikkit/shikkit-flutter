import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';

import '../mapping/commerce_exception.dart';
import '../mapping/mapping_boundary.dart';
import '../mapping/store_mapping.dart';
import '../models/address.dart';
import '../models/cart.dart';
import '../models/checkout_options.dart';
import '../models/order.dart';
import '../models/order_draft.dart';
import '../models/payment_method.dart';
import '../preset/commerce_config.dart';
import '../tools/model_views.dart';
import '../tools/tool_results.dart';
import 'checkout_fingerprint.dart';

const _addressChars = 200;
const _lineChars = 80;
final Object _submitDraftKey = Object();

/// Cart, address, and payment read for one prepare or drift check.
class CheckoutInputs {
  /// Creates the snapshot [TwoPhaseCommitStore] fingerprints.
  CheckoutInputs({
    required this.cart,
    required this.address,
    required this.payment,
    required this.defaultAddressId,
    required this.defaultPaymentMethodId,
  });

  /// Cart at the time of the read.
  final Cart cart;

  /// Address the shopper is confirming.
  final Address address;

  /// Saved payment method, or null when the host applies its own payment.
  final PaymentMethod? payment;

  /// Saved address id the host treats as the default.
  final String? defaultAddressId;

  /// Saved payment id the host treats as the default.
  final String? defaultPaymentMethodId;
}

/// Prepares and submits one checkout through [TwoPhaseCommitStore].
///
/// The clock is injected so tests can expire drafts and move the duplicate
/// window. A null [ledger] becomes a [MemoryCommitLedger].
class CheckoutService {
  /// Creates a service. [ledger] is shared with the commit store.
  CheckoutService({
    required this.mapping,
    required this.config,
    CommitLedger? ledger,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       _ledger = ledger ?? MemoryCommitLedger() {
    _store = TwoPhaseCommitStore<CheckoutInputs, OrderDraft>(
      readSnapshot: _readSnapshot,
      fingerprintOf: _fingerprintOf,
      buildDraft: _buildDraft,
      clock: _clock,
      ttl: config.draftTtl,
      duplicateWindow: config.duplicateWindow,
      ledger: _ledger,
      onDiagnostic: _onStoreDiagnostic,
    );
  }

  /// Host functions.
  final StoreMapping mapping;

  /// Caps and address rules.
  final CommerceConfig config;

  final CommitLedger _ledger;
  final DateTime Function() _clock;
  late final TwoPhaseCommitStore<CheckoutInputs, OrderDraft> _store;
  final Map<String, OrderDraft> _known = {};
  final Map<String, String> _references = {};
  final Map<String, String> _submitFingerprint = {};
  final Map<String, Cart> _submitCart = {};
  final Map<String, Future<Object>> _inFlight = {};
  final Set<String> _cleared = {};
  CheckoutInputs? _pendingInputs;

  /// The draft for [draftId], or null when it is missing, expired, or cleared.
  OrderDraft? peek(String draftId) {
    if (_cleared.contains(draftId)) return null;
    return _store.peek(draftId);
  }

  /// Hides every draft prepared so far. A later [prepare] still works.
  void clear() {
    _cleared.addAll(_known.keys);
  }

  /// Reads the cart and checkout options and returns a draft or a notice.
  Future<Object> prepare(Map<String, Object?> args) async {
    final cart = await _readCart();
    if (cart.lines.isEmpty) {
      return const ToolNotice(status: 'cart_empty');
    }
    final options = await _readOptions();
    final address = _resolveAddress(args, options);
    final payment = _resolvePayment(args, options);
    final missing = <String>[
      if (address == null) 'delivery_address',
      if (payment.missing) 'payment_method',
    ];
    if (missing.isNotEmpty) {
      return _needsDetails(missing, options);
    }
    _pendingInputs = CheckoutInputs(
      cart: cart,
      address: address!,
      payment: payment.method,
      defaultAddressId: options.defaultAddressId,
      defaultPaymentMethodId: options.defaultPaymentMethodId,
    );
    try {
      final draft = await _store.prepare();
      final phase = _store.phaseOf(draft.draftId);
      draft.state = phase;
      if (phase == CommitPhase.committed) {
        final reference = await _placedReference(draft);
        return ToolNotice(
          status: 'already_placed',
          data: {'order_reference': reference},
        );
      }
      return draft;
    } finally {
      _pendingInputs = null;
    }
  }

  /// Submits [draftId] after a fresh cart and options read.
  ///
  /// This method is the only place that calls [StoreMapping.submitOrder].
  /// Concurrent calls for one draft share a single in-flight future.
  Future<Object> submit(String draftId) {
    if (_cleared.contains(draftId)) {
      return Future<Object>.value(const ToolNotice(status: 'draft_not_found'));
    }
    final pending = _inFlight[draftId];
    if (pending != null) return pending;
    final future = runZoned(
      () => _submit(draftId),
      zoneValues: {_submitDraftKey: draftId},
    );
    _inFlight[draftId] = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_inFlight[draftId], future)) {
          _inFlight.remove(draftId);
        }
      }),
    );
    return future;
  }

  Future<Object> _submit(String draftId) async {
    final known = _known[draftId];
    if (known == null || _store.peek(draftId) == null) {
      if (known != null) known.state = CommitPhase.changesDetected;
      return const ToolNotice(status: 'draft_not_found');
    }

    ToolNotice? notice;
    Order? placed;
    try {
      final outcome = await _store.submit(draftId, (draft, token) async {
        if (draft.state == CommitPhase.outcomeUnknown) {
          final found = await _lookup(draft);
          if (found != null) {
            placed = found;
            _references[draft.draftId] = found.reference;
            draft.state = CommitPhase.committed;
            return CommitOutcome(
              status: CommitStatus.committed,
              resultReference: found.reference,
            );
          }
        }
        draft.state = CommitPhase.submitting;
        final submitOrder = mapping.submitOrder;
        if (submitOrder == null) {
          throw StateError(genericStoreFailure);
        }
        try {
          final order = await guardMapping(
            config,
            () => submitOrder(
              OrderRequest(
                cart: _submitCart[draft.draftId] ?? draft.cart,
                address: draft.address,
                paymentMethod: draft.paymentMethod,
                checkoutKey: token,
              ),
            ),
          );
          placed = order;
          _references[draft.draftId] = order.reference;
          draft.state = CommitPhase.committed;
          return CommitOutcome(
            status: CommitStatus.committed,
            resultReference: order.reference,
          );
        } on CommerceException catch (error) {
          if (error.isDefinitive) {
            draft.state = CommitPhase.failed;
            notice = ToolNotice(
              status: _status(error.kind),
              message: error.userMessage,
            );
            return const CommitOutcome(status: CommitStatus.failed);
          }
          draft.state = CommitPhase.outcomeUnknown;
          notice = const ToolNotice(status: 'unknown_outcome');
          return const CommitOutcome(status: CommitStatus.unknown);
        } catch (error, stack) {
          if (!isGenericStoreFailure(error)) {
            config.onDiagnostic?.call(error, stack);
          }
          draft.state = CommitPhase.outcomeUnknown;
          notice = const ToolNotice(status: 'unknown_outcome');
          return const CommitOutcome(status: CommitStatus.unknown);
        }
      });
      final draft = _known[draftId];
      switch (outcome.status) {
        case CommitStatus.committed:
          if (draft != null) draft.state = CommitPhase.committed;
          if (placed != null) return placed!;
          final reference = outcome.resultReference ?? _references[draftId];
          if (reference == null) {
            return const ToolNotice(status: 'unknown_outcome');
          }
          return ToolNotice(
            status: 'placed',
            data: {'order_reference': reference, 'already': true},
          );
        case CommitStatus.failed:
          if (draft != null) draft.state = CommitPhase.failed;
          return notice ?? const ToolNotice(status: 'rejected');
        case CommitStatus.unknown:
        case CommitStatus.submitting:
          if (draft != null) draft.state = CommitPhase.outcomeUnknown;
          return notice ?? const ToolNotice(status: 'unknown_outcome');
      }
    } on StateError catch (error) {
      if (error.message == 'draft not found') {
        known.state = CommitPhase.changesDetected;
        return const ToolNotice(status: 'draft_not_found');
      }
      if (error.message == 'changes detected') {
        known.state = CommitPhase.changesDetected;
        final changed = _changedSince(known);
        final view = staleView(changed);
        return ToolNotice(status: 'stale', data: {'changed': view['changed']});
      }
      rethrow;
    }
  }

  Future<Order?> _lookup(OrderDraft draft) async {
    final lookupOrder = mapping.lookupOrder;
    if (lookupOrder == null) return null;
    try {
      final found = await guardMapping(
        config,
        () => lookupOrder(draft.checkoutKey),
      );
      if (found == null) return null;
      _references[draft.draftId] = found.reference;
      draft.state = CommitPhase.committed;
      return found;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _placedReference(OrderDraft draft) async {
    final remembered = _references[draft.draftId];
    if (remembered != null) return remembered;
    final hash = draft.fingerprintHash;
    if (hash == null) return null;
    try {
      final record = await _ledger.find(hash);
      if (record != null && record.status == CommitStatus.committed) {
        return record.resultReference;
      }
    } catch (error, stack) {
      config.onDiagnostic?.call(error, stack);
    }
    return null;
  }

  List<String> _changedSince(OrderDraft draft) {
    final current = _submitFingerprint[draft.draftId];
    if (current == null) return const ['items', 'total', 'address', 'payment'];
    return fingerprintChanges(draft.fingerprint, current);
  }

  Future<CheckoutInputs> _readSnapshot() async {
    final draftId = Zone.current[_submitDraftKey] as String?;
    if (draftId == null) {
      final pending = _pendingInputs;
      if (pending == null) throw StateError(genericStoreFailure);
      return pending;
    }
    final draft = _known[draftId];
    if (draft == null) throw StateError('draft not found');
    final cart = await _readCart();
    final options = await _readOptions();
    return CheckoutInputs(
      cart: cart,
      address: _freshAddress(draft.address, options),
      payment: draft.paymentMethod,
      defaultAddressId: options.defaultAddressId,
      defaultPaymentMethodId: options.defaultPaymentMethodId,
    );
  }

  String _fingerprintOf(CheckoutInputs snapshot) {
    final fingerprint = buildFingerprint(
      cart: snapshot.cart,
      address: snapshot.address,
      payment: snapshot.payment,
      defaultAddressId: snapshot.defaultAddressId,
      defaultPaymentMethodId: snapshot.defaultPaymentMethodId,
    );
    final draftId = Zone.current[_submitDraftKey] as String?;
    if (draftId != null) {
      _submitFingerprint[draftId] = fingerprint;
      _submitCart[draftId] = snapshot.cart;
    }
    return fingerprint;
  }

  OrderDraft _buildDraft(
    CheckoutInputs snapshot,
    String fingerprint,
    String token,
  ) {
    final draft = OrderDraft(
      draftId: token,
      checkoutKey: token,
      cart: _screenCart(snapshot.cart),
      address: snapshot.address,
      paymentMethod: snapshot.payment,
      fingerprint: fingerprint,
      fingerprintHash: canonicalFingerprintHash(fingerprint),
      createdAt: _clock(),
    );
    _known[token] = draft;
    _cleared.remove(token);
    return draft;
  }

  void _onStoreDiagnostic(CostDiagnostic diagnostic) {
    final callback = config.onDiagnostic;
    if (callback == null) return;
    switch (diagnostic) {
      case CommitLedgerFailed(:final error):
        callback(error, StackTrace.current);
      case FingerprintFailed(:final error):
        callback(error, StackTrace.current);
      default:
        break;
    }
  }

  ToolNotice _needsDetails(List<String> missing, CheckoutOptions options) {
    final view = needsDetailsView(
      missing: missing,
      addresses: options.addresses,
      paymentMethods: options.paymentMethods,
    );
    return ToolNotice(
      status: 'needs_details',
      data: {
        'missing': view['missing'],
        'saved_addresses': view['saved_addresses'],
        'saved_payment_methods': view['saved_payment_methods'],
      },
    );
  }

  Address? _resolveAddress(Map<String, Object?> args, CheckoutOptions options) {
    final explicitId = _text(args['address_id']);
    if (explicitId != null) {
      return _findAddress(options.addresses, explicitId);
    }
    if (config.allowInlineAddress && _hasInline(args)) {
      final inline = _inlineAddress(args);
      if (inline.missingFields(config.requiredAddressFields).isNotEmpty) {
        return null;
      }
      return inline;
    }
    final defaultId = options.defaultAddressId;
    if (defaultId != null) {
      return _findAddress(options.addresses, defaultId);
    }
    if (options.addresses.length == 1) return options.addresses.single;
    return null;
  }

  _PaymentChoice _resolvePayment(
    Map<String, Object?> args,
    CheckoutOptions options,
  ) {
    final methods = options.paymentMethods;
    if (methods.isEmpty) return const _PaymentChoice();
    final explicitId = _text(args['payment_method_id']);
    if (explicitId != null) {
      final method = _findPayment(methods, explicitId);
      if (method == null) return const _PaymentChoice(missing: true);
      return _PaymentChoice(method: method);
    }
    final defaultId = options.defaultPaymentMethodId;
    if (defaultId != null) {
      final method = _findPayment(methods, defaultId);
      if (method != null) return _PaymentChoice(method: method);
    }
    if (methods.length == 1) return _PaymentChoice(method: methods.single);
    return const _PaymentChoice(missing: true);
  }

  Address _inlineAddress(Map<String, Object?> args) {
    return Address(
      recipient: _clean(args['recipient']),
      line1: _clean(args['line1']),
      line2: _clean(args['line2']),
      city: _clean(args['city']),
      region: _clean(args['region']),
      postalCode: _clean(args['postal_code']),
      country: _clean(args['country']),
      phone: _clean(args['phone']),
    );
  }

  Address _freshAddress(Address chosen, CheckoutOptions options) {
    final id = chosen.id;
    if (id == null) return chosen;
    return _findAddress(options.addresses, id) ??
        Address(
          id: id,
          recipient: 'missing',
          line1: 'missing',
          city: 'missing',
          country: 'missing',
        );
  }

  Future<Cart> _readCart() {
    final getCart = mapping.getCart;
    if (getCart == null) throw StateError(genericStoreFailure);
    return guardMapping(config, getCart);
  }

  Future<CheckoutOptions> _readOptions() {
    final load = mapping.loadCheckoutOptions;
    if (load == null) return Future<CheckoutOptions>.value(CheckoutOptions());
    return guardMapping(config, load);
  }
}

class _PaymentChoice {
  const _PaymentChoice({this.method, this.missing = false});

  final PaymentMethod? method;
  final bool missing;
}

bool _hasInline(Map<String, Object?> args) {
  const keys = [
    'recipient',
    'line1',
    'line2',
    'city',
    'region',
    'postal_code',
    'country',
    'phone',
  ];
  for (final key in keys) {
    final value = args[key];
    if (value is String && value.trim().isNotEmpty) return true;
  }
  return false;
}

String? _text(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  return trimmed;
}

String? _clean(Object? raw) {
  final text = _text(raw);
  if (text == null) return null;
  final cleaned = safeField(text, maxChars: _addressChars);
  if (cleaned.isEmpty) return null;
  return cleaned;
}

Cart _screenCart(Cart cart) {
  return Cart(
    lines: [
      for (final line in cart.lines)
        CartLine(
          lineId: line.lineId,
          productId: line.productId,
          variantId: line.variantId,
          name: safeField(line.name, maxChars: _lineChars),
          variantLabel: safeField(line.variantLabel, maxChars: _lineChars),
          quantity: line.quantity,
          unitPrice: line.unitPrice,
          lineTotal: line.lineTotal,
          imageUrl: line.imageUrl,
        ),
    ],
    subtotal: cart.subtotal,
    total: cart.total,
    currencyCode: cart.currencyCode,
  );
}

Address? _findAddress(List<Address> addresses, String id) {
  for (final address in addresses) {
    if (address.id == id) return address;
  }
  return null;
}

PaymentMethod? _findPayment(List<PaymentMethod> methods, String id) {
  for (final method in methods) {
    if (method.id == id) return method;
  }
  return null;
}

String _status(CommerceFailure kind) {
  return switch (kind) {
    CommerceFailure.outOfStock => 'out_of_stock',
    CommerceFailure.invalid => 'invalid',
    CommerceFailure.declined => 'declined',
    CommerceFailure.unavailable => 'unavailable',
    CommerceFailure.rejected => 'rejected',
    CommerceFailure.unknownOutcome => 'unknown_outcome',
  };
}
