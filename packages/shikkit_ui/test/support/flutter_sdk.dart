import 'dart:convert';
import 'dart:io';

/// The Flutter SDK the checked-in goldens were captured on: 3.41.0. Engine
/// rasterization drifts across SDKs (3.32 antialiases the composer focus ring
/// and empty state a few pixels differently; so does any newer stable), so the
/// same PNGs cannot pass two engines. Goldens run only here and skip
/// everywhere else.
const goldenCaptureFlutterVersion = (major: 3, minor: 41, patch: 0);

/// Whether UI golden tests should be skipped on this toolchain.
///
/// Fails closed: if the running SDK's version cannot be determined, the
/// goldens skip rather than run against a possibly drifted engine.
bool get skipUiGoldensOffCaptureSdk {
  final version = runningFlutterVersion();
  if (version == null) return true;
  return version != goldenCaptureFlutterVersion;
}

/// Version of the running Flutter SDK, from the tool's `flutter.version.json`
/// stamp (every SDK layout this repo targets has it), falling back to the
/// legacy `bin/cache/version` file.
({int major, int minor, int patch})? runningFlutterVersion() {
  final root = _flutterSdkRoot();
  if (root == null) return null;
  final binCache =
      '${root.path}${Platform.pathSeparator}bin'
      '${Platform.pathSeparator}cache';
  final json = File('$binCache${Platform.pathSeparator}flutter.version.json');
  if (json.existsSync()) {
    try {
      final map = jsonDecode(json.readAsStringSync()) as Map<String, dynamic>;
      return _parseVersion(map['frameworkVersion'] as String? ?? '');
    } catch (_) {
      // Corrupt stamp: fall through to the legacy file.
    }
  }
  final file = File('$binCache${Platform.pathSeparator}version');
  if (!file.existsSync()) return null;
  return _parseVersion(file.readAsStringSync());
}

Directory? _flutterSdkRoot() {
  final starts = <String>[Platform.resolvedExecutable];
  final script = Platform.script;
  if (script.scheme == 'file') starts.add(script.toFilePath());
  for (final start in starts) {
    final root = _walkToFlutterRoot(start);
    if (root != null) return root;
  }
  return null;
}

/// The Flutter SDK root is the nearest ancestor with a `bin/flutter` —
/// layout-independent (FVM dirs, hostedtoolcache tarballs, and git clones all
/// have it), unlike the version files this used to key on.
Directory? _walkToFlutterRoot(String start) {
  var dir = File(start).parent;
  for (var i = 0; i < 10; i++) {
    final flutter = File(
      '${dir.path}${Platform.pathSeparator}bin${Platform.pathSeparator}flutter',
    );
    if (flutter.existsSync()) return dir;
    final parent = dir.parent;
    if (parent.path == dir.path) return null;
    dir = parent;
  }
  return null;
}

({int major, int minor, int patch})? _parseVersion(String raw) {
  final match = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(raw.trim());
  if (match == null) return null;
  return (
    major: int.parse(match.group(1)!),
    minor: int.parse(match.group(2)!),
    patch: int.parse(match.group(3)!),
  );
}
