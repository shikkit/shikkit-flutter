import 'dart:io';

import 'package:test/test.dart';

/// Guard for CR-0008: the kit packages stay domain-clean. Every `.dart`
/// file under `lib/` of the five packages is scanned for one app domain's
/// words, as whole words, case-insensitively.
const List<String> _guardPackages = [
  'shikkit_annotations',
  'shikkit_generator',
  'shikkit_core',
  'shikkit_ui',
  'shikkit_dio',
];

/// Whole words only, so `production` and `order` stay allowed. The Dart
/// compile flag `dart.vm.product` is not wording and is allow-listed.
final RegExp _domainWord = RegExp(
  r'\b(?:shop|shopper|cart|checkout|commerce|product|buyer)\b',
  caseSensitive: false,
);

/// The only allow-listed hit: the `dart.vm.product` compile flag in
/// `openai_compatible_provider.dart`.
bool _isAllowListed(String path, String line) =>
    path.endsWith('openai_compatible_provider.dart') &&
    line.contains('dart.vm.product');

/// Resolves the repo's `packages/` directory, starting from this test
/// file's location and falling back to the current directory, so the test
/// works however `dart test` was invoked.
Directory _findPackagesDir() {
  final starts = <Directory>[
    if (Platform.script.scheme == 'file')
      File(Platform.script.toFilePath()).parent,
    Directory.current,
  ];
  for (final start in starts) {
    var dir = start;
    while (true) {
      final candidate = Directory('${dir.path}/packages');
      if (File('${candidate.path}/shikkit_core/pubspec.yaml').existsSync()) {
        return candidate;
      }
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
  }
  fail(
    'Could not find packages/ from '
    '${starts.map((dir) => dir.path).join(' or ')}.',
  );
}

void main() {
  test('package lib/ source carries no domain wording (CR-0008)', () {
    final packagesDir = _findPackagesDir();
    final violations = <String>[];
    for (final packageName in _guardPackages) {
      final libDir = Directory('${packagesDir.path}/$packageName/lib');
      expect(libDir.existsSync(), isTrue, reason: 'missing ${libDir.path}');
      final dartFiles =
          libDir
              .listSync(recursive: true)
              .whereType<File>()
              .where((file) => file.path.endsWith('.dart'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      for (final file in dartFiles) {
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (!_domainWord.hasMatch(line)) continue;
          if (_isAllowListed(file.path, line)) continue;
          violations.add('${file.path}:${i + 1}: ${line.trim()}');
        }
      }
    }
    expect(
      violations,
      isEmpty,
      reason: 'Domain wording found in package lib/:\n${violations.join('\n')}',
    );
  });
}
