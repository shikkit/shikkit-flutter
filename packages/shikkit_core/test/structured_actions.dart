import 'package:shikkit_annotations/shikkit_annotations.dart';

import 'structured_models.dart';

/// How many times the create_order handler ran.
int createOrderRuns = 0;

/// How many times the send_delivery handler ran.
int deliveryRuns = 0;

/// How many times the schedule_pickup handler ran.
int pickupRuns = 0;

/// The lines received by the last create_order call.
List<OrderLine>? receivedOrderLines;

/// The delivery received by the last send_delivery call.
Delivery? receivedDelivery;

/// The pickup time received by the last schedule_pickup call.
DateTime? receivedPickupAt;

/// The expiry date received by the last schedule_pickup call.
DateTime? receivedExpiry;

/// The promo end date received by the last schedule_pickup call.
String? receivedPromoEnds;

/// The alternate times received by the last schedule_pickup call.
List<DateTime>? receivedAlternates;

/// Priority of a shipment.
enum Priority { low, high }

/// Shipment details nested inside a delivery.
@ActionObject()
class ShipmentInfo {
  const ShipmentInfo({
    @Param('Carrier') required this.carrier,
    @Param('Price') required this.price,
    @Param('Priority') this.priority = Priority.low,
  });

  final String carrier;
  final double price;
  final Priority priority;
}

/// A delivery that nests a shipment and a list of order lines.
@ActionObject()
class Delivery {
  const Delivery({
    @Param('Shipment') required this.shipment,
    @Param('Lines') required this.lines,
  });

  final ShipmentInfo shipment;
  final List<OrderLine> lines;
}

/// Creates an order from a list of order lines.
@AgentAction(
  description: 'Create an order',
  risk: Risk.critical,
  requiresConfirmation: true,
  name: 'create_order',
)
Future<String> createOrder(@Param('Order lines') List<OrderLine> lines) async {
  createOrderRuns++;
  receivedOrderLines = lines;
  return 'created';
}

/// Sends a delivery with nested records.
@AgentAction(
  description: 'Send a delivery',
  risk: Risk.write,
  name: 'send_delivery',
)
Future<String> sendDelivery(@Param('Delivery') Delivery delivery) async {
  deliveryRuns++;
  receivedDelivery = delivery;
  return 'sent';
}

/// Schedules a pickup with dates and date-times.
@AgentAction(
  description: 'Schedule a pickup',
  risk: Risk.write,
  name: 'schedule_pickup',
)
Future<String> schedulePickup({
  @Param('Pickup time') required DateTime pickupAt,
  @Param('Expiry', format: ParamFormat.date) required DateTime expiry,
  @Param('Promo ends', format: ParamFormat.date) required String promoEnds,
  @Param('Alternate times') List<DateTime>? alternates,
}) async {
  pickupRuns++;
  receivedPickupAt = pickupAt;
  receivedExpiry = expiry;
  receivedPromoEnds = promoEnds;
  receivedAlternates = alternates;
  return 'scheduled';
}
