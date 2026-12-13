import 'dart:convert';

import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:b2c_commerce_starter/src/prompt/shopping_prompt.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/sample_data.dart';

void main() {
  test('tool definitions and the fixed prompt stay inside the cost budget', () {
    final store = sampleStore();
    final full = EcommercePreset(mapping: store.mapping);
    final withoutInline = EcommercePreset(
      mapping: store.mapping,
      config: const CommerceConfig(allowInlineAddress: false),
    );
    final searchAndCart = EcommercePreset(
      mapping: StoreMapping(
        searchProducts: store.searchProducts,
        getCart: store.getCart,
        addToCart: store.addToCart,
        updateCartLine: store.updateCartLine,
        removeCartLine: store.removeCartLine,
      ),
    );

    final fullJson = _definitionsJson(full);
    final withoutInlineJson = _definitionsJson(withoutInline);
    final searchAndCartJson = _definitionsJson(searchAndCart);

    expect(full.tools, hasLength(7));
    expect(fullJson.length, lessThanOrEqualTo(6000));
    expect(withoutInlineJson.length, lessThan(fullJson.length));
    expect(
      searchAndCart.connectedCapabilities,
      isNot(contains('prepare_order')),
    );
    expect(searchAndCartJson.length, lessThan(fullJson.length));
    expect(shoppingGuidanceFixed.length, lessThanOrEqualTo(1400));

    // ignore: avoid_print
    print(
      'tool definitions ${fullJson.length} chars; '
      'without inline address ${withoutInlineJson.length} chars; '
      'search and cart ${searchAndCartJson.length} chars; '
      'fixed prompt ${shoppingGuidanceFixed.length} chars',
    );
  });
}

String _definitionsJson(EcommercePreset preset) {
  return jsonEncode([for (final tool in preset.tools) tool.toToolDefinition()]);
}
