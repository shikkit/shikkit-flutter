import 'dart:convert';

import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/fake_store.dart';
import 'fixtures/sample_data.dart';
import 'fixtures/scripted_provider.dart';

/// Saved-address values that must never reach a [ModelRequest].
const _savedLine1 = '17 Sentinel Harbor Lane';
const _savedPhone = '+20-555-019-8841';
const _savedPostalCode = 'QX-88421-ZZ';

/// The only payment label the model is allowed to see.
const _savedPaymentLabel = 'Visa ending 4242';

/// Inline values. They may appear in one `prepare_order` call only.
/// City is the documented model view for an inline address, so it is not
/// in this list.
const _inlineLine1 = '88 Inline Cedar Road';
const _inlinePhone = 'inline-phone-7721';
const _inlinePostalCode = 'INLINE-POST-3391';

final _cardNumber = RegExp(r'(?<!\d)\d{13,19}(?!\d)');
final _spacedCard = RegExp(r'(?:\d{4}[ -]){3}\d{4,7}');

/// Standalone 32-character hex tokens that contain at least one letter a-f
/// (random object ids such as a draft id). A long run of digits inside one is
/// not a card number, so they are removed before the card patterns run. An
/// all-digit 32-character string is not a hex id by this rule and stays in
/// the scanned text.
final _hexId = RegExp(
  r'(?<![0-9a-fA-F])(?=[0-9a-fA-F]*[a-fA-F])[0-9a-fA-F]{32}(?![0-9a-fA-F])',
);

void main() {
  test(
    'a scripted checkout sends no saved address, image, or payment secret',
    () async {
      const imageUrl = 'https://example.com/shoe.png';
      final store = FakeStore(
        products: [sampleProduct()],
        cart: sampleCart(),
        addresses: [
          const Address(
            id: 'addr-home',
            label: 'Home, Cairo',
            recipient: 'Ada Lovelace',
            line1: _savedLine1,
            city: 'Cairo',
            postalCode: _savedPostalCode,
            country: 'EG',
            phone: _savedPhone,
          ),
        ],
        paymentMethods: [samplePayment()],
      );
      expect(samplePayment().label, _savedPaymentLabel);
      expect(sampleProduct().imageUrl, imageUrl);
      expect(sampleCart().lines.single.imageUrl, imageUrl);

      final preset = EcommercePreset(mapping: store.mapping);
      final registry = AgentToolRegistry();
      preset.registerInto(registry);
      final provider = ScriptedProvider([
        (request) async => toolCall('c1', 'search_products', {'query': 'shoe'}),
        (request) async => toolCall('c2', 'get_cart', const {}),
        (request) async => toolCall('c3', 'prepare_order', const {}),
        (request) async {
          final view = jsonDecode(_toolBody(request)) as Map<String, Object?>;
          expect(view['status'], 'ready');
          expect(view['address'], 'Home, Cairo');
          expect(view['payment'], _savedPaymentLabel);
          return toolCall('c4', 'submit_order', {'draft_id': view['draft_id']});
        },
        (request) async => say('Your order is placed.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: registry,
        isAuthenticated: () => true,
        systemPrompt: preset.systemPrompt,
        onConfirm: (request) async => true,
      );

      final result = await conversation.send('check out the shoes in my cart');

      expect(result.finalText, 'Your order is placed.');
      expect(store.orders, hasLength(1));
      final checkoutKey =
          (store.calls
                      .singleWhere((call) => call.name == 'submitOrder')
                      .arguments['request']!
                  as OrderRequest)
              .checkoutKey;
      expect(checkoutKey, isNotEmpty);

      expect(provider.requests, isNotEmpty);
      for (final request in provider.requests) {
        final text = _requestText(request);
        expect(text, isNot(contains(imageUrl)));
        expect(text, isNot(contains(_savedLine1)));
        expect(text, isNot(contains(_savedPhone)));
        expect(text, isNot(contains(_savedPostalCode)));
        _expectNoCardNumbers(text);
        expect(_paymentLabels(text), everyElement(_savedPaymentLabel));
      }

      _expectNoPaymentSecrets(preset);
    },
  );

  test(
    'inline address fields stay inside the prepare_order call that sent them',
    () async {
      final store = FakeStore(
        products: [sampleProduct()],
        cart: sampleCart(),
        paymentMethods: [samplePayment()],
      );
      final preset = EcommercePreset(mapping: store.mapping);
      final registry = AgentToolRegistry();
      preset.registerInto(registry);
      final provider = ScriptedProvider([
        (request) async => toolCall('p1', 'prepare_order', {
          'recipient': 'Sam Shopper',
          'line1': _inlineLine1,
          'city': 'Giza',
          'country': 'EG',
          'phone': _inlinePhone,
          'postal_code': _inlinePostalCode,
        }),
        (request) async {
          final view = jsonDecode(_toolBody(request)) as Map<String, Object?>;
          expect(view['status'], 'ready');
          expect(view['address'], 'Giza');
          return toolCall('s1', 'submit_order', {'draft_id': view['draft_id']});
        },
        (request) async => say('Your order is placed.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: registry,
        isAuthenticated: () => true,
        systemPrompt: preset.systemPrompt,
        onConfirm: (request) async => true,
      );

      await conversation.send('ship this cart');

      expect(store.orders, hasLength(1));
      for (final needle in [_inlineLine1, _inlinePhone, _inlinePostalCode]) {
        _expectOnlyInPrepareCall(provider.requests, needle);
      }
    },
  );

  test('a random hex id is not a card number', () {
    // A random 32-character hex id can contain a long run of digits between
    // letters; the card check must not read it as a card number.
    _expectNoCardNumbers('746b13ef362345228179019dcb78afde');
  });

  test('real card shapes are still caught, alone and beside a hex id', () {
    const hexId = '746b13ef362345228179019dcb78afde';
    for (final text in [
      '4242424242424242',
      '4242 4242 4242 4242',
      '$hexId 4242424242424242',
      '$hexId 4242 4242 4242 4242',
    ]) {
      final scanned = _withoutHexIds(text);
      expect(
        _cardNumber.hasMatch(scanned) || _spacedCard.hasMatch(scanned),
        isTrue,
        reason: text,
      );
    }
  });

  test('an all-digit 32-character string is still scanned', () {
    // It contains no letter a-f, so it is not a hex id and nothing is
    // removed before the card patterns run.
    const allDigits = '42424242424242424242424242424242';
    expect(allDigits, hasLength(32));
    expect(_withoutHexIds(allDigits), allDigits);
  });
}

/// [text] with standalone 32-character hex ids removed, ready for the card
/// patterns.
String _withoutHexIds(String text) => text.replaceAll(_hexId, '');

/// Both card-number patterns must find nothing in [text].
void _expectNoCardNumbers(String text) {
  final scanned = _withoutHexIds(text);
  expect(_cardNumber.hasMatch(scanned), isFalse, reason: text);
  expect(_spacedCard.hasMatch(scanned), isFalse, reason: text);
}

void _expectNoPaymentSecrets(EcommercePreset preset) {
  const banned = [
    'card number',
    'card_number',
    'cardnumber',
    'cvv',
    'cvc',
    'token',
  ];
  for (final name in ['prepare_order', 'submit_order']) {
    final tool = preset.tools.singleWhere(
      (candidate) => candidate.name == name,
    );
    final schema = jsonEncode(tool.toToolDefinition()).toLowerCase();
    for (final word in banned) {
      expect(schema, isNot(contains(word)), reason: '$name schema');
    }
    for (final param in tool.params) {
      final blob = '${param.name} ${param.description}'.toLowerCase();
      for (final word in banned) {
        expect(blob, isNot(contains(word)), reason: param.name);
      }
    }
  }
}

void _expectOnlyInPrepareCall(List<ModelRequest> requests, String needle) {
  final callIds = <String>{};
  for (final request in requests) {
    expect(request.system ?? '', isNot(contains(needle)));
    expect(
      jsonEncode([for (final tool in request.tools) tool.toToolDefinition()]),
      isNot(contains(needle)),
    );
    for (final message in request.history) {
      if (message.role != MessageRole.assistant || message.toolCalls == null) {
        expect(message.content ?? '', isNot(contains(needle)));
        continue;
      }
      expect(message.content ?? '', isNot(contains(needle)));
      for (final call in message.toolCalls!) {
        if (!call.argumentsJson.contains(needle)) continue;
        expect(call.name, 'prepare_order');
        callIds.add(call.id);
      }
    }
  }
  expect(callIds, ['p1']);
}

String _requestText(ModelRequest request) {
  final buffer = StringBuffer()..writeln(request.system ?? '');
  buffer.writeln(
    jsonEncode([for (final tool in request.tools) tool.toToolDefinition()]),
  );
  for (final message in request.history) {
    buffer
      ..writeln(message.role.name)
      ..writeln(message.content ?? '');
    final calls = message.toolCalls;
    if (calls == null) continue;
    for (final call in calls) {
      buffer
        ..writeln(call.name)
        ..writeln(call.argumentsJson);
    }
  }
  return buffer.toString();
}

/// Labels shaped like the saved payment label. The saved label is allowed.
List<String> _paymentLabels(String text) {
  return [
    for (final match in RegExp(r'[A-Z][A-Za-z]+ ending \d{4}').allMatches(text))
      match.group(0)!,
  ];
}

String _toolBody(ModelRequest request) {
  return request.history
      .lastWhere((message) => message.role == MessageRole.tool)
      .content!;
}
