import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:shikkit_generator/shikkit_generator.dart';
import 'package:test/test.dart';

import 'harness.dart';

void main() {
  test('buildExtensions maps .dart to .shikkit.dart', () {
    expect(shikKitBuilder(BuilderOptions.empty).buildExtensions, {
      '.dart': ['.shikkit.dart'],
    });
  });

  test('generated output is written at the .shikkit.dart path', () async {
    final result = await testBuilder(
      shikKitBuilder(BuilderOptions.empty),
      {
        'shikkit_generator|lib/builder_probe.dart': actionSource('''
@AgentAction(description: 'Look up the status of an item')
Future<String> getItemStatus(@Param('Item id') String id) async => id;
'''),
      },
      flattenOutput: true,
      readerWriter: await annotationsReader(),
    );
    expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
    final actual = result.readerWriter.testing.readString(
      AssetId('shikkit_generator', 'lib/builder_probe.shikkit.dart'),
    );
    expect(
      actual,
      allOf(
        contains(
          "import 'package:shikkit_annotations/shikkit_annotations.dart'"
          ' as _annotations;',
        ),
        contains("import 'package:shikkit_core/shikkit_core.dart' as _core;"),
      ),
    );
  });
}
