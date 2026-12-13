import 'dart:convert';

import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/sample_data.dart';

/// The model-facing description of `submit_order`, pinned so this test fails
/// if the preset's tool definition changes.
const _submitOrderDescription =
    'Place the prepared order. The shopper must confirm. '
    'Payment is chosen from saved methods only.';

final RegExp _snakeCase = RegExp(r'[a-z]+_[a-z_]+');

void main() {
  test('the submit_order tool carries a non-blank confirmationText', () {
    final store = sampleStore();
    final preset = EcommercePreset(mapping: store.mapping);
    final tool = preset.tools.singleWhere(
      (tool) => tool.name == 'submit_order',
    );
    expect(tool.confirmationText, isNotNull);
    expect(tool.confirmationText!.trim(), isNotEmpty);
  });

  testWidgets('the presentation callback resolves the shipped language', (
    tester,
  ) async {
    final store = sampleStore();
    final preset = EcommercePreset(mapping: store.mapping);
    final presentation = preset.actions['submit_order']!;
    expect(presentation.confirmationText, isNotNull);

    expect(
      await _resolve(tester, const Locale('en'), preset),
      CommerceStrings.en.orderConfirmation,
    );
    expect(
      await _resolve(tester, const Locale('ar'), preset),
      CommerceStrings.ar.orderConfirmation,
    );
  });

  test('no shipped wording leaks instruction-style content', () {
    final candidates = <String>[
      CommerceStrings.en.orderConfirmation,
      CommerceStrings.ar.orderConfirmation,
    ];
    final store = sampleStore();
    final preset = EcommercePreset(mapping: store.mapping);
    final tool = preset.tools.singleWhere(
      (tool) => tool.name == 'submit_order',
    );
    candidates.add(tool.confirmationText!);

    for (final text in candidates) {
      expect(text, isNot(contains('=')));
      expect(_snakeCase.hasMatch(text), isFalse, reason: text);
      for (final token in ['status', 'acknowledge', 'submitted']) {
        expect(text.toLowerCase(), isNot(contains(token)), reason: text);
      }
      expect(text.toLowerCase(), isNot(contains('never')), reason: text);
      expect(text.toLowerCase(), isNot(contains('must')), reason: text);
    }
  });

  testWidgets('a host override replaces the presentation text', (tester) async {
    final store = sampleStore();
    final preset = EcommercePreset(mapping: store.mapping);
    final overridden = CommerceLocalizations.withOverrides({
      'en': CommerceStrings.en.copyWith(orderConfirmation: 'Host wording'),
    });

    expect(
      await _resolve(tester, const Locale('en'), preset, delegate: overridden),
      'Host wording',
    );
  });

  test('the model-facing submit_order definition is unchanged', () {
    final store = sampleStore();
    final preset = EcommercePreset(mapping: store.mapping);
    final tool = preset.tools.singleWhere(
      (tool) => tool.name == 'submit_order',
    );
    final definition =
        tool.toToolDefinition()['function']! as Map<String, Object?>;
    expect(definition['description'], _submitOrderDescription);
    expect(
      jsonEncode(tool.toToolDefinition()),
      isNot(contains('Place your order using')),
    );
  });
}

class _PermissiveWidgetsDelegate
    extends LocalizationsDelegate<WidgetsLocalizations> {
  const _PermissiveWidgetsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<WidgetsLocalizations> load(Locale locale) {
    return DefaultWidgetsLocalizations.load(locale);
  }

  @override
  bool shouldReload(_PermissiveWidgetsDelegate old) => false;
}

class _PermissiveMaterialDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _PermissiveMaterialDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) {
    return DefaultMaterialLocalizations.load(locale);
  }

  @override
  bool shouldReload(_PermissiveMaterialDelegate old) => false;
}

class _PermissiveCupertinoDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _PermissiveCupertinoDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<CupertinoLocalizations> load(Locale locale) {
    return DefaultCupertinoLocalizations.load(locale);
  }

  @override
  bool shouldReload(_PermissiveCupertinoDelegate old) => false;
}

/// Resolves the preset's `submit_order` presentation text under [locale].
Future<String?> _resolve(
  WidgetTester tester,
  Locale locale,
  EcommercePreset preset, {
  LocalizationsDelegate<CommerceStrings>? delegate,
}) async {
  String? resolved;
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: [
        if (delegate != null) delegate else CommerceLocalizations.delegate,
        const _PermissiveWidgetsDelegate(),
        const _PermissiveMaterialDelegate(),
        const _PermissiveCupertinoDelegate(),
      ],
      home: Builder(
        builder: (context) {
          final callback = preset.actions['submit_order']!.confirmationText!;
          resolved = callback(context);
          return const SizedBox();
        },
      ),
    ),
  );
  return resolved;
}
