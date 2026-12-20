// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart' as _annotations;
import 'package:shikkit_core/shikkit_core.dart' as _core;

import 'structured_actions.dart';
import 'structured_models.dart' as _record0 show OrderLine;

final List<_core.AgentTool> structuredActionsAgentTools = [
  _core.AgentTool(
    name: 'create_order',
    description: 'Create an order',
    params: [
      _core.ParamSpec.list(
        'lines',
        'Order lines',
        'object',
        properties: [
          _core.ParamSpec.string('productId', 'Product id', required: true),
          _core.ParamSpec.integer('quantity', 'Quantity', required: true),
          _core.ParamSpec.string(
            'note',
            'Note',
            required: false,
            nullable: true,
          ),
        ],
        required: true,
      ),
    ],
    risk: _annotations.Risk.critical,
    requiresConfirmation: true,
    handler: (args, ctx) => createOrder(
      (args['lines'] as List<Object?>)
          .map((item) => _decodeOrderLine(item))
          .toList(),
    ),
  ),
  _core.AgentTool(
    name: 'send_delivery',
    description: 'Send a delivery',
    params: [
      _core.ParamSpec.object('delivery', 'Delivery', [
        _core.ParamSpec.object('shipment', 'Shipment', [
          _core.ParamSpec.string('carrier', 'Carrier', required: true),
          _core.ParamSpec.number('price', 'Price', required: true),
          _core.ParamSpec.enumeration('priority', 'Priority', [
            'low',
            'high',
          ], required: false),
        ], required: true),
        _core.ParamSpec.list(
          'lines',
          'Lines',
          'object',
          properties: [
            _core.ParamSpec.string('productId', 'Product id', required: true),
            _core.ParamSpec.integer('quantity', 'Quantity', required: true),
            _core.ParamSpec.string(
              'note',
              'Note',
              required: false,
              nullable: true,
            ),
          ],
          required: true,
        ),
      ], required: true),
    ],
    risk: _annotations.Risk.write,
    handler: (args, ctx) => sendDelivery(_decodeDelivery(args['delivery'])),
  ),
  _core.AgentTool(
    name: 'schedule_pickup',
    description: 'Schedule a pickup',
    params: [
      _core.ParamSpec.string(
        'pickupAt',
        'Pickup time',
        required: true,
        format: 'date-time',
      ),
      _core.ParamSpec.string(
        'expiry',
        'Expiry',
        required: true,
        format: 'date',
      ),
      _core.ParamSpec.string(
        'promoEnds',
        'Promo ends',
        required: true,
        format: 'date',
      ),
      _core.ParamSpec(
        name: 'alternates',
        description: 'Alternate times',
        type: 'list',
        itemType: 'string',
        format: 'date-time',
        required: false,
        nullable: true,
      ),
    ],
    risk: _annotations.Risk.write,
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

_record0.OrderLine _decodeOrderLine(Object? value) {
  final map = (value as Map).cast<String, Object?>();
  return _record0.OrderLine(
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
