// Brand guard test (CR-0012, FR-009): the repository carries no old-name
// hit, and a stray file that carries one is reported and fails the guard.
//
// Old names are built from parts so this file spells none of them; it is
// covered by allow-list entry (e) either way.

import 'dart:io';

import 'package:test/test.dart';

import '../brand_guard.dart' as guard;

final String snakeBrand =
    'agent'
    '_'
    'kit';
final String hyphenBrand =
    'agent'
    '-'
    'kit';

void main() {
  test('repository has no old-name hits', () async {
    final report = await guard.scanRepository();
    expect(
      report.hits,
      isEmpty,
      reason: report.hits.take(10).map((hit) => '$hit').join('\n'),
    );
  });

  test('a stray old-name file is reported and fails the guard', () async {
    final dir = await Directory.systemTemp.createTemp('brand_guard_test');
    addTearDown(() => dir.delete(recursive: true));

    final badContent = File('${dir.path}/stray_notes.md');
    await badContent.writeAsString('See the ${snakeBrand}_core package.\n');

    final badPath = File('${dir.path}/stray_$hyphenBrand.dart');
    await badPath.writeAsString('void main() {}\n');

    final report = await guard.scanRepository(
      files: [badContent.path, badPath.path],
    );
    expect(report.clean, isFalse);
    expect(report.hits, hasLength(2));
    expect(
      report.hits,
      contains(
        predicate<guard.BrandHit>(
          (hit) => hit.file == badContent.path && hit.line == 1,
        ),
      ),
      reason: 'a content hit on line 1 of the stray notes file',
    );
    expect(
      report.hits,
      contains(
        predicate<guard.BrandHit>(
          (hit) => hit.file == badPath.path && hit.line == 0,
        ),
      ),
      reason: 'a path hit (line 0) for the stray old-name file name',
    );

    expect(await guard.guardMain(files: [badContent.path]), 1);
  });

  test('old brand casing is reported; other casings are not', () async {
    final dir = await Directory.systemTemp.createTemp('brand_guard_casing');
    addTearDown(() => dir.delete(recursive: true));

    final String oldCasing =
        'Shik'
        'kit';

    final notes = File('${dir.path}/notes.md');
    await notes.writeAsString('A note that still writes $oldCasing.\n');

    final strayName = File('${dir.path}/stray_$oldCasing.dart');
    await strayName.writeAsString('void main() {}\n');

    final ok = File('${dir.path}/ok.md');
    await ok.writeAsString('ShikKit shikkit SHIKKIT\n');

    final specsPath = 'specs/001-x/$oldCasing.md';
    await Directory('${dir.path}/specs/001-x').create(recursive: true);
    await File(
      '${dir.path}/$specsPath',
    ).writeAsString('A spec may still write $oldCasing.\n');

    await Directory('${dir.path}/tool').create(recursive: true);
    await File('${dir.path}/${guard.allowListPath}').create();

    final report = await guard.scanRepository(
      files: [notes.path, strayName.path, ok.path, specsPath],
      repoRoot: dir.path,
    );
    expect(report.hits, hasLength(2));
    expect(
      report.hits,
      contains(
        predicate<guard.BrandHit>(
          (hit) => hit.file == notes.path && hit.line == 1,
        ),
      ),
      reason: 'a content hit on line 1 for the old brand casing',
    );
    expect(
      report.hits,
      contains(
        predicate<guard.BrandHit>(
          (hit) => hit.file == strayName.path && hit.line == 0,
        ),
      ),
      reason: 'a path hit (line 0) for the old brand casing in the name',
    );

    expect(await guard.guardMain(files: [notes.path]), 1);
  });

  test('allow-list parsing skips comments and scopes tokens', () {
    final entries = guard.parseAllowList([
      '# a comment line',
      '',
      'specs/023-x/** | | whole-path entry',
      'README.md | some_token | token entry',
    ]);
    expect(entries, hasLength(2));
    expect(entries[0].token, isNull);
    expect(entries[1].token, 'some_token');
    expect(entries[0].matcher.hasMatch('specs/023-x/deep/file.md'), isTrue);
    expect(entries[0].matcher.hasMatch('specs/023-other/file.md'), isFalse);
  });
}
