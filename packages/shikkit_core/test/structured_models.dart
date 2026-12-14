import 'package:shikkit_annotations/shikkit_annotations.dart';

/// One ordered product with an optional note.
@ActionObject()
class OrderLine {
  const OrderLine({
    @Param('Product id') required this.productId,
    @Param('Quantity') required this.quantity,
    @Param('Note') this.note,
  });

  final String productId;
  final int quantity;
  final String? note;
}
