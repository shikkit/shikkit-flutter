// Brand guard (CR-0012, FR-008 and FR-009): fails while the old kit brand
// survives anywhere in the tracked tree, in file paths or in text-file
// content. CR-0016 adds a case-sensitive rule for the old brand casing
// (only its first letter capitalized), applied to paths and lines outside
// specs/, where point-in-time documents may still quote it.
//
// Usage (from the repository root): dart run tool/brand_guard.dart
//
// The old-name patterns are assembled from parts so that this file's own
// source carries no old-name literal; allow-list entry (e) covers the file
// regardless. The test in tool/test/brand_guard_test.dart builds any old
// name it needs from parts the same way. The allow-list itself is
// tool/brand_guard_allowlist.txt, one `path-or-glob | token | reason`
// entry per line (see the header comment there).

import 'dart:convert';
import 'dart:io';

const String allowListPath = 'tool/brand_guard_allowlist.txt';

/// One `path-or-glob | optional token | reason` allow-list line.
class AllowEntry {
  AllowEntry(this.glob, this.token, this.reason) : matcher = _globToRegex(glob);

  /// Glob against the tracked path (`**` crosses `/`, `*` does not).
  final String glob;

  /// When null, every match in a file the glob selects is allowed.
  /// When set, only this token's matches are suppressed in those files.
  final String? token;

  /// Why the entry exists (entries must map to plan.md a to i).
  final String reason;

  final RegExp matcher;
}

/// A surviving old-brand occurrence. [line] is 0 for a file-path hit.
class BrandHit {
  const BrandHit(this.file, this.line, this.text);

  final String file;
  final int line;
  final String text;

  @override
  String toString() => '$file:$line: $text';
}

/// Old-brand patterns, case-insensitive, each built from parts so this
/// source never spells a full pattern (allow-list entry e).
final List<RegExp> patterns = <RegExp>[
  RegExp(
    'agent'
    '_'
    'kit',
    caseSensitive: false,
  ),
  RegExp(
    'agent'
    '-'
    'kit',
    caseSensitive: false,
  ),
  RegExp(
    'agent'
    'kit',
    caseSensitive: false,
  ),
  RegExp(
    'agent'
    ' '
    'kit',
    caseSensitive: false,
  ),
];

/// The old brand casing rule (CR-0016): case-sensitive, built from parts
/// like the patterns above and kept separate from them, so the correct
/// casing, the all-lowercase form and SHOUTING_CASE all pass. It applies to
/// paths and lines outside specs/ only.
final RegExp oldCasingPattern = RegExp(
  'Shik'
  'kit',
);

RegExp _globToRegex(String glob) {
  final buffer = StringBuffer('^');
  for (var i = 0; i < glob.length; i++) {
    final char = glob[i];
    if (char == '*') {
      if (i + 1 < glob.length && glob[i + 1] == '*') {
        buffer.write('.*');
        i++;
      } else {
        buffer.write('[^/]*');
      }
    } else {
      buffer.write(RegExp.escape(char));
    }
  }
  buffer.write(r'$');
  return RegExp(buffer.toString());
}

/// Parses allow-list lines, skipping blanks and `#` comments.
List<AllowEntry> parseAllowList(List<String> lines) {
  final entries = <AllowEntry>[];
  for (final raw in lines) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final parts = raw.split('|');
    if (parts.length < 3) {
      throw FormatException(
        'allow-list lines must be "path-or-glob | token | reason": $raw',
      );
    }
    final glob = parts[0].trim();
    final token = parts[1].trim();
    final reason = parts.sublist(2).join('|').trim();
    if (glob.isEmpty) {
      throw FormatException('allow-list entry is missing its path: $raw');
    }
    entries.add(AllowEntry(glob, token.isEmpty ? null : token, reason));
  }
  return entries;
}

class GuardReport {
  const GuardReport(this.hits);

  final List<BrandHit> hits;

  bool get clean => hits.isEmpty;
}

/// Scans [files] (tracked paths by default) against the patterns.
///
/// [files] lets the test inject a file list without touching the index;
/// entries may be repo-relative or absolute. [repoRoot] overrides the
/// git-detected repository root (where the allow-list is read from).
Future<GuardReport> scanRepository({
  List<String>? files,
  String? repoRoot,
}) async {
  final root = repoRoot ?? await _gitRoot();
  final allowList = parseAllowList(
    await File('$root/$allowListPath').readAsLines(),
  );
  final tracked = files ?? await _gitLsFiles(root);
  final hits = <BrandHit>[];
  for (final path in tracked) {
    hits.addAll(await _scanFile(root, path, allowList));
  }
  return GuardReport(hits);
}

Future<List<BrandHit>> _scanFile(
  String root,
  String path,
  List<AllowEntry> allowList,
) async {
  final matching = allowList
      .where((entry) => entry.matcher.hasMatch(path))
      .toList();
  // A token-less entry whitelists the whole file.
  if (matching.any((entry) => entry.token == null)) return const <BrandHit>[];

  final tokenMatchers = <RegExp>[
    for (final token
        in matching.map((entry) => entry.token).whereType<String>())
      RegExp(RegExp.escape(token), caseSensitive: false),
  ];

  String redact(String text) => tokenMatchers.fold<String>(
    text,
    (line, matcher) => line.replaceAll(matcher, '\u0000'),
  );

  final hits = <BrandHit>[];
  // The old brand casing rule applies outside specs/ only (CR-0016).
  final bool casingApplies = !path.startsWith('specs/');
  final redactedPath = redact(path);
  final bool pathHit =
      patterns.any((matcher) => matcher.hasMatch(redactedPath)) ||
      (casingApplies && oldCasingPattern.hasMatch(redactedPath));
  if (pathHit) {
    hits.add(BrandHit(path, 0, path));
  }

  final file = File(path.startsWith('/') ? path : '$root/$path');
  final List<int> bytes;
  try {
    bytes = await file.readAsBytes();
  } on FileSystemException {
    return hits;
  }
  if (bytes.contains(0)) return hits; // Binary: the path check above is enough.
  final String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    return hits;
  }
  final lines = const LineSplitter().convert(text);
  for (var i = 0; i < lines.length; i++) {
    final line = redact(lines[i]);
    if (patterns.any((matcher) => matcher.hasMatch(line)) ||
        (casingApplies && oldCasingPattern.hasMatch(line))) {
      hits.add(BrandHit(path, i + 1, lines[i].trimRight()));
    }
  }
  return hits;
}

Future<String> _gitRoot() async {
  final result = await Process.run('git', ['rev-parse', '--show-toplevel']);
  if (result.exitCode != 0) {
    throw StateError('not inside a git repository: ${result.stderr}');
  }
  return (result.stdout as String).trim();
}

Future<List<String>> _gitLsFiles(String root) async {
  final result = await Process.run('git', [
    'ls-files',
    '-z',
  ], workingDirectory: root);
  if (result.exitCode != 0) {
    throw StateError('git ls-files failed: ${result.stderr}');
  }
  return (result.stdout as String)
      .split('\u0000')
      .where((path) => path.isNotEmpty)
      .toList();
}

/// Returns the process exit code: 0 when clean, 1 on any hit.
///
/// [files] lets the test inject a file list without touching the index.
Future<int> guardMain({List<String>? files}) async {
  final report = await scanRepository(files: files);
  for (final hit in report.hits) {
    stdout.writeln(hit);
  }
  if (report.clean) {
    stdout.writeln('brand guard: clean, no old-name hits');
    return 0;
  }
  stderr.writeln('brand guard: ${report.hits.length} hit(s) listed above');
  return 1;
}

Future<void> main(List<String> args) async {
  exitCode = await guardMain();
}
