// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';

import 'structured_actions.dart';
import 'structured_models.dart' as record0 show OrderLine;

final List<AgentTool> structuredActionsAgentTools = [
  AgentTool(
    name: 'create_order',
    description: 'Create an order',
    params: [
      ParamSpec.list(
        'lines',
        'Order lines',
        'object',
        properties: [
          ParamSpec.string('productId', 'Product id', required: true),
          ParamSpec.integer('quantity', 'Quantity', required: true),
          ParamSpec.string('note', 'Note', required: false, nullable: true),
        ],
        required: true,
      ),
    ],
    risk: Risk.critical,
    requiresConfirmation: true,
    handler: (args, ctx) => createOrder(
      (args['lines'] as List<Object?>)
          .map((item) => _decodeOrderLine(item))
          .toList(),
    ),
  ),
  AgentTool(
    name: 'send_delivery',
    description: 'Send a delivery',
    params: [
      ParamSpec.object('delivery', 'Delivery', [
        ParamSpec.object('shipment', 'Shipment', [
          ParamSpec.string('carrier', 'Carrier', required: true),
          ParamSpec.number('price', 'Price', required: true),
          ParamSpec.enumeration('priority', 'Priority', [
            'low',
            'high',
          ], required: false),
        ], required: true),
        ParamSpec.list(
          'lines',
          'Lines',
          'object',
          properties: [
            ParamSpec.string('productId', 'Product id', required: true),
            ParamSpec.integer('quantity', 'Quantity', required: true),
            ParamSpec.string('note', 'Note', required: false, nullable: true),
          ],
          required: true,
        ),
      ], required: true),
    ],
    risk: Risk.write,
    handler: (args, ctx) => sendDelivery(_decodeDelivery(args['delivery'])),
  ),
  AgentTool(
    name: 'schedule_pickup',
    description: 'Schedule a pickup',
    params: [
      ParamSpec.string(
        'pickupAt',
        'Pickup time',
        required: true,
        format: 'date-time',
      ),
      ParamSpec.string('expiry', 'Expiry', required: true, format: 'date'),
      ParamSpec.string(
        'promoEnds',
        'Promo ends',
        required: true,
        format: 'date',
      ),
      ParamSpec(
        name: 'alternates',
        description: 'Alternate times',
        type: 'list',
        itemType: 'string',
        format: 'date-time',
        required: false,
        nullable: true,
      ),
    ],
    risk: Risk.write,
    handler: (args, ctx) => schedulePickup(
      pickupAt: _parseDateTime(args['pickupAt']),
      expiry: _parseDateTime(args['expiry']),
      promoEnds: args['promoEnds'] as String,
      alternates: args['alternates'] == null
          ? null
          : (args['alternates'] as List<Object?>).map(_parseDateTime).toList(),
    ),
  ),
];

DateTime _parseDateTime(Object? value) =>
    DateTime.parse((value as String).toUpperCase());

record0.OrderLine _decodeOrderLine(Object? value) {
  final map = (value as Map).cast<String, Object?>();
  return record0.OrderLine(
    productId: map['productId'] as String,
    quantity: map['quantity'] as int,
    note: map['note'] as String?,
  );
}

Delivery _decodeDelivery(Object? value) {
  final map = (value as Map).cast<String, Object?>();
  return Delivery(
    shipment: _decodeShipmentInfo(map['shipment']),
    lines: (map['lines'] as List<Object?>)
        .map((item) => _decodeOrderLine(item))
        .toList(),
  );
}

ShipmentInfo _decodeShipmentInfo(Object? value) {
  final map = (value as Map).cast<String, Object?>();
  return ShipmentInfo(
    carrier: map['carrier'] as String,
    price: (map['price'] as num).toDouble(),
    priority: map.containsKey('priority')
        ? (Priority.values.byName(map['priority'] as String))
        : (Priority.low),
  );
}
