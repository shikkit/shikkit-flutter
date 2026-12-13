import 'package:build/build.dart';
import 'package:dart_style/dart_style.dart';
import 'package:source_gen/source_gen.dart';

import 'src/generator.dart';

/// Builds `<file>.shikkit.dart` for libraries that annotate actions.
Builder shikKitBuilder(BuilderOptions options) {
  return LibraryBuilder(
    const ShikKitGenerator(),
    generatedExtension: '.shikkit.dart',
    writeDescriptions: false,
    formatOutput: (code, languageVersion) {
      return DartFormatter(languageVersion: languageVersion).format(code);
    },
    options: options,
  );
}
