import 'dart:io';

/// Operator stop for every chat request.
abstract interface class KillSwitch {
  /// True when new requests must be refused with `assistant_disabled`.
  bool isActive();
}

/// Env flag captured at construction, plus an optional file checked live.
///
/// `KILL_SWITCH=on` stays on even if the map is changed later.
/// `KILL_SWITCH_FILE` is tested with [File.existsSync] on every [isActive].
final class DefaultKillSwitch implements KillSwitch {
  /// Reads `KILL_SWITCH` and `KILL_SWITCH_FILE` from [env].
  ///
  /// [filePath] overrides `KILL_SWITCH_FILE` when set.
  DefaultKillSwitch(Map<String, String> env, {String? filePath})
    : _envOn = env['KILL_SWITCH'] == 'on',
      _filePath = filePath ?? env['KILL_SWITCH_FILE'];

  final bool _envOn;
  final String? _filePath;

  @override
  bool isActive() {
    if (_envOn) return true;
    final path = _filePath;
    if (path == null || path.isEmpty) return false;
    return File(path).existsSync();
  }
}
