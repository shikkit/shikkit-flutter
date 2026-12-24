import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/widgets.dart';

import '../cart/live_cart.dart';
import '../cards/cart_summary_card.dart';
import '../cards/order_confirmation_detail.dart';
import '../cards/order_placed_card.dart';
import '../cards/product_results_card.dart';
import '../checkout/checkout_service.dart';
import '../l10n/commerce_localizations.dart';
import '../mapping/store_mapping.dart';
import '../models/cart.dart';
import '../models/order.dart';
import '../models/product.dart';
import '../prompt/shopping_prompt.dart';
import '../tools/commerce_tools.dart';
import '../tools/model_views.dart';
import '../tools/tool_results.dart';
import 'commerce_config.dart';

/// Shopping tools for one conversation.
///
/// [currentState] gives the assistant the cart as it is now. Give it to
/// `AgentConversation` as `currentState`. Cart cards follow [liveCart], and
/// offer plus and minus when `updateCartLine` is connected.
///
/// [dispose] clears products remembered during search, any prepared drafts and
/// the cart kept by [liveCart].
class EcommercePreset {
  /// Creates a preset for [mapping]. [config] defaults to [CommerceConfig].
  ///
  /// [ledger] stores checkout attempts so a later preset can reuse an
  /// in-flight or unknown checkout. Pass a durable [CommitLedger] to keep
  /// that protection across process restarts. When checkout is enabled and
  /// [ledger] is omitted, the preset uses a new [MemoryCommitLedger].
  ///
  /// [clock] is a test seam for draft expiry and the duplicate window. It
  /// defaults to [DateTime.now].
  ///
  /// Throws [ArgumentError] when [mapping] has no function, or when a cart
  /// function or [StoreMapping.submitOrder] is set without
  /// [StoreMapping.getCart].
  ///
  /// Throws [StateError] when [StoreMapping.submitOrder] is set,
  /// [StoreMapping.loadCheckoutOptions] is null, and
  /// [CommerceConfig.allowInlineAddress] is false.
  EcommercePreset({
    required this.mapping,
    this.config = const CommerceConfig(),
    CommitLedger? ledger,
    @visibleForTesting DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _requireMapping(mapping);
    if (mapping.submitOrder != null &&
        mapping.loadCheckoutOptions == null &&
        !config.allowInlineAddress) {
      throw StateError(
        'submitOrder needs loadCheckoutOptions or allowInlineAddress '
        'so a delivery address can be chosen.',
      );
    }
    if (mapping.submitOrder != null) {
      _checkout = CheckoutService(
        mapping: mapping,
        config: config,
        ledger: ledger ?? MemoryCommitLedger(),
        clock: _clock,
      );
    }
  }

  /// Host functions. A null closure turns its tool off.
  final StoreMapping mapping;

  /// Caps and safety switches for this preset.
  final CommerceConfig config;

  final DateTime Function() _clock;
  final OpaqueRefRegistry<Product> _products = OpaqueRefRegistry<Product>(
    'p',
    keyOf: (product) => product.id,
  );
  final OpaqueRefRegistry<CartLine> _cartLines = OpaqueRefRegistry<CartLine>(
    'c',
    keyOf: (line) => line.lineId,
  );
  CheckoutService? _checkout;
  List<AgentTool>? _tools;

  /// The newest cart seen in this conversation.
  ///
  /// Every cart card listens to it, so they all show the same cart. It holds
  /// the cart of each cart tool result, of each plus or minus tap, and of each
  /// [currentState] read. A cart changed elsewhere in the app can be passed to
  /// [LiveCart.show].
  late final LiveCart liveCart = LiveCart(mapping: mapping, config: config);

  /// Tools whose mapping is present, in a stable order.
  ///
  /// `prepare_order` and `submit_order` are both present only when
  /// [StoreMapping.submitOrder] is set. Repeated reads return the same list.
  List<AgentTool> get tools {
    return _tools ??= buildCommerceTools(
      mapping: mapping,
      config: config,
      products: _products,
      cartLines: _cartLines,
      checkout: _checkout,
      onCart: liveCart.show,
      onOrderPlaced: _readCartAfterOrder,
    );
  }

  /// The cart as the model should see it now, for `AgentConversation`'s
  /// `currentState`.
  ///
  /// Waits for a plus or minus tap still running, then reads the cart through
  /// `StoreMapping.getCart`. Returns the same shape as `get_cart` sends. It is
  /// null when `getCart` is not connected or no cart was read. A failing store
  /// read throws, so the assistant is told that the state is unknown.
  Future<Object?> currentState() async {
    final cart = await liveCart.refresh();
    if (cart == null) return null;
    return cartView(cart, config, _cartLines);
  }

  void _readCartAfterOrder() {
    // The store usually empties the cart when it accepts an order. A failure
    // was already reported through CommerceConfig.onDiagnostic.
    unawaited(
      liveCart.refresh().then((_) => null, onError: (Object _) => null),
    );
  }

  /// Adds [tools] to [registry].
  void registerInto(AgentToolRegistry registry) {
    registry.addAll(tools);
  }

  /// Names of the tools [tools] currently exposes.
  Set<String> get connectedCapabilities => {
    for (final tool in tools) tool.name,
  };

  /// Text a host passes to [AgentConversation] as `systemPrompt`.
  ///
  /// The fixed shopping block comes first. [CommerceConfig.storeName] and
  /// [CommerceConfig.extraGuidance] follow it and cannot remove it.
  String get systemPrompt => shoppingPrompt(
    storeName: config.storeName,
    extraGuidance: config.extraGuidance,
  );

  /// Card registry for the tools [tools] currently exposes.
  ///
  /// A resolver throws when the raw result is not the type that card draws.
  /// The chat widget catches that and shows the default action line. Known
  /// shopper notices from `submit_order` (`stale`, `unknown_outcome`,
  /// `needs_details`, `out_of_stock`, `variant_required`) are the exception:
  /// they show the matching [CommerceLocalizations] sentence. Other notices,
  /// including a declined payment, throw and use the default line.
  Map<String, ActionPresentation> get actions {
    final connected = connectedCapabilities;
    return {
      if (connected.contains('search_products'))
        'search_products': ActionPresentation(resultCard: _productsCard),
      if (connected.contains('get_cart'))
        'get_cart': ActionPresentation(resultCard: _cartCard),
      if (connected.contains('add_to_cart'))
        'add_to_cart': ActionPresentation(resultCard: _cartCard),
      if (connected.contains('update_cart_line'))
        'update_cart_line': ActionPresentation(resultCard: _cartCard),
      if (connected.contains('remove_cart_line'))
        'remove_cart_line': ActionPresentation(resultCard: _cartCard),
      if (connected.contains('prepare_order'))
        'prepare_order': const ActionPresentation(),
      if (connected.contains('submit_order'))
        'submit_order': ActionPresentation(
          confirmationText: (context) =>
              CommerceLocalizations.of(context).orderConfirmation,
          confirmationDetail: _confirmationDetail,
          resultCard: _orderCard,
        ),
    };
  }

  Widget _productsCard(BuildContext context, ActionResultView view) {
    final result = view.result;
    if (result is ProductSearchResult) {
      return ProductResultsCard(result: result);
    }
    throw StateError('search_products did not return products');
  }

  Widget _cartCard(BuildContext context, ActionResultView view) {
    final result = view.result;
    if (result is Cart) {
      return CartSummaryCard(cart: result, liveCart: liveCart);
    }
    throw StateError('cart tool did not return a cart');
  }

  Widget? _confirmationDetail(
    BuildContext context,
    ConfirmationDetailContext detail,
  ) {
    try {
      final rawId = detail.arguments['draft_id'];
      if (rawId is! String) return null;
      final draft = _checkout?.peek(rawId);
      if (draft == null) {
        return Text(CommerceLocalizations.of(context).orderDetailsUnavailable);
      }
      return OrderConfirmationDetail(draft: draft);
    } catch (_) {
      return null;
    }
  }

  Widget _orderCard(BuildContext context, ActionResultView view) {
    final result = view.result;
    if (result is Order) return OrderPlacedCard(order: result);
    if (result is ToolNotice) {
      final line = _noticeLine(context, result.status);
      if (line != null) return Text(line);
    }
    throw StateError('submit_order did not return an order');
  }

  String? _noticeLine(BuildContext context, String status) {
    final strings = CommerceLocalizations.of(context);
    return switch (status) {
      'out_of_stock' => strings.noticeOutOfStock,
      'variant_required' => strings.noticeChooseOption,
      'needs_details' => strings.noticeNeedsDetails,
      'stale' => strings.noticeStale,
      'unknown_outcome' => strings.noticeUnknownOutcome,
      _ => null,
    };
  }

  /// Forgets products seen in this conversation, drops prepared drafts and
  /// empties [liveCart].
  void dispose() {
    _products.clear();
    _cartLines.clear();
    _checkout?.clear();
    liveCart.clear();
  }
}

void _requireMapping(StoreMapping mapping) {
  final connected = [
    mapping.searchProducts,
    mapping.getCart,
    mapping.addToCart,
    mapping.updateCartLine,
    mapping.removeCartLine,
    mapping.loadCheckoutOptions,
    mapping.submitOrder,
    mapping.lookupOrder,
  ];
  if (connected.every((function) => function == null)) {
    throw ArgumentError('StoreMapping needs at least one function.');
  }
  final changesCart =
      mapping.addToCart != null ||
      mapping.updateCartLine != null ||
      mapping.removeCartLine != null;
  if ((changesCart || mapping.submitOrder != null) && mapping.getCart == null) {
    throw ArgumentError(
      'getCart is required when a cart or order function is connected.',
    );
  }
}
