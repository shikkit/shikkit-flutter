/// Session-scoped map from host items to short opaque handles.
///
/// Handles look like `<prefix><n>` (`p1`, `c2`). [n] comes from a per-instance
/// counter that starts at 1 and only increases. A number is never issued twice,
/// including after [sync] drops a key or after [clear].
///
/// [register] is additive: keys missing from a later call stay valid, so a
/// second page does not invalidate the first. [sync] reconciles a whole
/// collection: keys missing from [items] are permanently invalidated, survivors
/// keep their handles, and a key seen again later receives a new number.
class OpaqueRefRegistry<T> {
  /// Creates a registry. [prefix] is copied into every handle. [keyOf] extracts
  /// the stable host key from an item.
  OpaqueRefRegistry(this.prefix, {required this.keyOf});

  /// Immutable handle prefix for this registry.
  final String prefix;

  /// Host function that extracts the stable key from [T].
  final String Function(T item) keyOf;

  int _next = 1;
  final Map<String, String> _handleByKey = {};
  final Map<String, T> _itemByHandle = {};
  final Set<String> _retired = {};

  /// Remembers [items] without invalidating keys that are absent.
  ///
  /// Known keys keep their handles. New keys take the next counter values.
  /// The returned handles follow [items] order; a repeated key is listed once
  /// per occurrence and maps to one handle.
  List<String> register(Iterable<T> items) {
    return [for (final item in items) _bind(item)];
  }

  /// Replaces the live set with [items].
  ///
  /// Survivors keep their handles. New keys take the next counter values.
  /// Keys absent from [items] are removed and their handles never resolve
  /// again. The returned handles follow [items] order.
  List<String> sync(Iterable<T> items) {
    final present = <String>{};
    final refs = <String>[];
    for (final item in items) {
      final key = keyOf(item);
      present.add(key);
      refs.add(_bind(item));
    }
    final stale = [
      for (final key in _handleByKey.keys)
        if (!present.contains(key)) key,
    ];
    for (final key in stale) {
      final handle = _handleByKey.remove(key)!;
      _itemByHandle.remove(handle);
      _retired.add(handle);
    }
    return refs;
  }

  /// Handle currently bound to [hostKey], or null when the key is not live.
  String? refFor(String hostKey) => _handleByKey[hostKey];

  /// Item for a live handle. Null when [ref] is unknown, malformed, or retired.
  T? resolve(String ref) {
    if (_retired.contains(ref)) return null;
    return _itemByHandle[ref];
  }

  /// True only while [ref] still maps to a live item.
  bool containsRef(String ref) =>
      !_retired.contains(ref) && _itemByHandle.containsKey(ref);

  /// Drops every live binding. Issued numbers stay retired; the counter
  /// continues from its current value.
  void clear() {
    _retired.addAll(_itemByHandle.keys);
    _handleByKey.clear();
    _itemByHandle.clear();
  }

  String _bind(T item) {
    final key = keyOf(item);
    final existing = _handleByKey[key];
    if (existing != null) {
      _itemByHandle[existing] = item;
      return existing;
    }
    var handle = '$prefix$_next';
    _next++;
    while (_retired.contains(handle)) {
      handle = '$prefix$_next';
      _next++;
    }
    _handleByKey[key] = handle;
    _itemByHandle[handle] = item;
    return handle;
  }
}
