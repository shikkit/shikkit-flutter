/// Pilot gating: which verified buyer ids may use the assistant.
///
/// A buyer that is not admitted is refused with `503 assistant_disabled`,
/// the same surface as the kill switch.
abstract interface class Allowlist {
  /// True when [userId] may use the assistant.
  bool admits(String userId);
}

/// Comma-separated buyer ids from the environment (trimmed, empty entries
/// dropped).
///
/// An empty or absent `ALLOWLIST` admits every verified buyer — the pilot
/// deployment MUST set `ALLOWLIST` to restrict access. The list is captured
/// at construction; operators change it by restarting (or wiring a live
/// source).
final class ConfigAllowlist implements Allowlist {
  /// Reads `ALLOWLIST` from [env].
  ConfigAllowlist(Map<String, String> env) : _ids = _parse(env['ALLOWLIST']);

  /// Builds from an id set directly (the parsed `ALLOWLIST` from config).
  ConfigAllowlist.forIds(Set<String> ids) : _ids = Set.unmodifiable(ids);

  final Set<String> _ids;

  @override
  bool admits(String userId) {
    if (_ids.isEmpty) return true;
    return _ids.contains(userId);
  }

  static Set<String> _parse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const {};
    return Set.unmodifiable(
      raw.split(',').map((entry) => entry.trim()).where((e) => e.isNotEmpty),
    );
  }
}

/// Admits every verified buyer. The default when no pilot allowlist is set.
final class AdmitAll implements Allowlist {
  const AdmitAll();

  @override
  bool admits(String userId) => true;
}
