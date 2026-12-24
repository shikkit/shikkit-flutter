import 'package:flutter/foundation.dart';

import '../mapping/commerce_exception.dart';
import '../mapping/mapping_boundary.dart';
import '../mapping/store_mapping.dart';
import '../models/cart.dart';
import '../preset/commerce_config.dart';

/// Why a plus or minus tap on a cart line failed.
enum CartChangeFailure {
  /// The item or that quantity is not available.
  outOfStock,

  /// Any other failure. The store's reason is not shown.
  other,
}

/// The newest cart known in one conversation, shared by every cart card.
///
/// A preset owns one [LiveCart]. Cart cards listen to it, so they all show the
/// same cart. It is fed by [show] (a cart a tool returned), by [setQuantity]
/// (a plus or minus tap) and by [refresh] (a read before a reply).
///
/// The cart is kept until [clear]. One plus or minus change runs at a time;
/// [refresh] waits for it, so a message sent right after a tap carries the new
/// cart.
class LiveCart extends ChangeNotifier {
  /// Creates a holder for [mapping] carts, with the limits of [config].
  LiveCart({required this.mapping, required this.config});

  /// Host functions. Only `updateCartLine` and `getCart` are called here.
  final StoreMapping mapping;

  /// Caps and safety switches. [CommerceConfig.maxQuantityPerAdd] caps plus.
  final CommerceConfig config;

  Cart? _cart;
  String? _pendingLineId;
  ({String lineId, CartChangeFailure kind})? _failure;

  /// Raised by every cart adopted here, so an older read cannot overwrite it.
  int _version = 0;

  /// Raised by [clear], so answers still on the way are dropped.
  int _epoch = 0;

  /// The plus or minus change still running, if any.
  Future<void>? _pending;

  /// The newest cart known, or null until one is seen.
  Cart? get cart => _cart;

  /// The line a plus or minus is changing, or null when none is.
  String? get pendingLineId => _pendingLineId;

  /// The last tap that failed and why. Cleared by any newer cart or read.
  ({String lineId, CartChangeFailure kind})? get failure => _failure;

  /// True when plus and minus can run: `updateCartLine` is connected.
  bool get canChange => mapping.updateCartLine != null;

  /// Largest quantity plus reaches. [CommerceConfig.maxQuantityPerAdd].
  int get maxQuantity => config.maxQuantityPerAdd;

  /// Sets the quantity of [lineId] through the store, as a plus or minus tap.
  ///
  /// Nothing happens when a change is already running, when `updateCartLine`
  /// is not connected, when [quantity] is below 1, or when [quantity] is above
  /// [maxQuantity] and not lower than the line's current quantity. A decrease
  /// from above [maxQuantity] is accepted: several adds can raise a line there.
  ///
  /// The store's cart replaces [cart] on success. On failure [cart] stays and
  /// [failure] names the line.
  void setQuantity(String lineId, int quantity) {
    final update = mapping.updateCartLine;
    if (_pendingLineId != null || update == null || quantity < 1) return;
    final current = _quantityOf(lineId);
    if (quantity > maxQuantity && (current == null || quantity >= current)) {
      return;
    }
    final epoch = _epoch;
    _pendingLineId = lineId;
    notifyListeners();
    _pending = _change(epoch, lineId, () => update(lineId, quantity));
  }

  /// Adopts [cart] as the newest, for a cart a tool returned.
  void show(Cart cart) => _adopt(cart);

  /// Reads the cart from the store and adopts it, unless a newer cart arrived
  /// after the read started (from [show] or [setQuantity]).
  ///
  /// Waits for a running plus or minus change first. Returns the newest cart,
  /// or null after [clear]. A failing store read throws, after
  /// [CommerceConfig.onDiagnostic] heard about it; nothing changes here.
  Future<Cart?> refresh() async {
    while (_pendingLineId != null) {
      await _pending;
    }
    final getCart = mapping.getCart;
    if (getCart == null) return null;
    final epoch = _epoch;
    final version = _version;
    final cart = await guardMapping(config, getCart);
    if (epoch == _epoch && version == _version) _adopt(cart);
    return _cart;
  }

  /// Forgets the cart, the running change and the failure.
  ///
  /// Answers still on the way are ignored. Listeners are not told: this may
  /// run while the widget tree is being torn down.
  void clear() {
    _epoch++;
    _cart = null;
    _pendingLineId = null;
    _failure = null;
    _pending = null;
  }

  Future<void> _change(
    int epoch,
    String lineId,
    Future<Cart> Function() call,
  ) async {
    var outOfStock = false;
    try {
      final cart = await guardMapping(config, call);
      if (epoch != _epoch) return;
      _pendingLineId = null;
      _pending = null;
      _adopt(cart);
      return;
    } on CommerceException catch (error) {
      outOfStock = error.kind == CommerceFailure.outOfStock;
    } catch (_) {
      // The store failed in a way the shopper should not see. The mapping
      // boundary already reported it.
    }
    if (epoch != _epoch) return;
    _pendingLineId = null;
    _pending = null;
    _failure = (
      lineId: lineId,
      kind: outOfStock ? CartChangeFailure.outOfStock : CartChangeFailure.other,
    );
    notifyListeners();
  }

  void _adopt(Cart cart) {
    _version++;
    _cart = cart;
    _failure = null;
    notifyListeners();
  }

  int? _quantityOf(String lineId) {
    for (final line in _cart?.lines ?? const <CartLine>[]) {
      if (line.lineId == lineId) return line.quantity;
    }
    return null;
  }
}
