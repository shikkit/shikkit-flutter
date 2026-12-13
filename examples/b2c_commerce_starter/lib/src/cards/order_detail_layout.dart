import 'package:flutter/widgets.dart';

import '../l10n/commerce_strings.dart';
import '../models/address.dart';
import '../models/cart.dart';
import '../models/money.dart';
import 'money_text.dart';

/// Items, address, and payment that scroll, with [total] kept in view.
class OrderDetailLayout extends StatelessWidget {
  /// Creates the shared order body.
  const OrderDetailLayout({
    super.key,
    required this.strings,
    required this.lines,
    required this.total,
    required this.address,
    this.paymentLabel,
    this.header = const <Widget>[],
    this.lineMoneyRich = true,
  });

  /// Copy for headings and quantity labels.
  final CommerceStrings strings;

  /// Item lines. Each name wraps; nothing past the list is synthesized.
  final List<CartLine> lines;

  /// Store total. Shown from [Money.displayText], never recomputed.
  final Money total;

  /// Delivery address. Blank fields are omitted.
  final Address address;

  /// Sanitized payment label. Null omits the payment row.
  final String? paymentLabel;

  /// Widgets kept above the scrolling items, such as a success title.
  final List<Widget> header;

  /// When true, line amounts are [RichText] so one [Text] holds [total].
  final bool lineMoneyRich;

  @override
  Widget build(BuildContext context) {
    final body = <Widget>[
      Text(strings.orderItems),
      for (final line in lines)
        _OrderLine(line: line, strings: strings, richMoney: lineMoneyRich),
      ..._AddressBlock(strings: strings, address: address).lines(context),
      if (paymentLabel != null) ...[
        Padding(
          padding: const EdgeInsetsDirectional.only(top: 12),
          child: Text(strings.paymentWith),
        ),
        SafeText(paymentLabel!),
      ],
    ];
    final footer = _OrderTotal(label: strings.orderTotal, total: total);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedHeight) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [...header, ...body, footer],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ...header,
            Flexible(
              fit: FlexFit.loose,
              child: ListView(
                shrinkWrap: true,
                primary: false,
                padding: EdgeInsets.zero,
                children: body,
              ),
            ),
            footer,
          ],
        );
      },
    );
  }
}

class _OrderLine extends StatelessWidget {
  const _OrderLine({
    required this.line,
    required this.strings,
    required this.richMoney,
  });

  final CartLine line;
  final CommerceStrings strings;
  final bool richMoney;

  @override
  Widget build(BuildContext context) {
    final name = sanitizedOrNull(line.name, maxChars: 500) ?? '';
    final variant = sanitizedOrNull(line.variantLabel, maxChars: 120);
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (name.isNotEmpty) SafeText(name),
          if (variant != null) SafeText(variant),
          Text(strings.quantityShort(line.quantity)),
          MoneyText(line.lineTotal, rich: richMoney, isolate: true),
        ],
      ),
    );
  }
}

class _OrderTotal extends StatelessWidget {
  const _OrderTotal({required this.label, required this.total});

  final String label;
  final Money total;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '$label ${total.displayText}',
      child: Padding(
        padding: const EdgeInsetsDirectional.only(top: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(label)),
            Flexible(child: MoneyText(total, isolate: true)),
          ],
        ),
      ),
    );
  }
}

class _AddressBlock {
  const _AddressBlock({required this.strings, required this.address});

  final CommerceStrings strings;
  final Address address;

  List<Widget> lines(BuildContext context) {
    final ambient = Directionality.of(context);
    final style = DefaultTextStyle.of(context).style;
    final plain = <String?>[
      sanitizedOrNull(address.recipient, maxChars: 200),
      sanitizedOrNull(address.line1, maxChars: 200),
      sanitizedOrNull(address.line2, maxChars: 200),
      sanitizedOrNull(address.city, maxChars: 120),
      sanitizedOrNull(address.region, maxChars: 120),
    ].whereType<String>();
    final country = sanitizedOrNull(address.country, maxChars: 80);
    final numbers = <String?>[
      sanitizedOrNull(address.postalCode, maxChars: 40),
      sanitizedOrNull(address.phone, maxChars: 40),
    ].whereType<String>();
    if (plain.isEmpty && country == null && numbers.isEmpty) {
      return const <Widget>[];
    }
    return [
      Padding(
        padding: const EdgeInsetsDirectional.only(top: 12),
        child: Text(strings.deliveryTo),
      ),
      for (final line in plain) SafeText(line),
      if (country != null)
        RichText(
          textDirection: textDirectionFor(country, ambient),
          text: TextSpan(text: country, style: style),
        ),
      for (final line in numbers)
        Text(isolateLtr(line), textDirection: textDirectionFor(line, ambient)),
    ];
  }
}
