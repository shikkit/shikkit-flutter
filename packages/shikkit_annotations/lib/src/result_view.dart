/// Which parts of an action result are sent back to the model.
///
/// Every field is optional. An empty view changes nothing. [fields] must be
/// non-empty when given. [maxItems] and [maxChars] must be at least 1.
class ResultView {
  /// Creates a view of an action result.
  const ResultView({this.fields, this.maxItems, this.itemsKey, this.maxChars})
    : assert(
        fields == null || fields != const <String>[],
        'fields must be non-empty',
      ),
      assert(maxItems == null || maxItems >= 1, 'maxItems must be >= 1'),
      assert(maxChars == null || maxChars >= 1, 'maxChars must be >= 1');

  /// Top-level keys kept on each item or map.
  final List<String>? fields;

  /// Maximum number of list items to keep.
  final int? maxItems;

  /// Key whose value is the list inside a map result.
  final String? itemsKey;

  /// Per-action character ceiling. Overrides the conversation default.
  final int? maxChars;
}
