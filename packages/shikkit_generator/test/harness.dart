import 'package:build/build.dart';
import 'package:build_test/build_test.dart';

/// In-memory filesystem that can resolve `package:shikkit_annotations`.
Future<TestReaderWriter> annotationsReader() async {
  final readerWriter = TestReaderWriter(rootPackage: 'shikkit_generator');
  final reader = await PackageAssetReader.currentIsolate();
  const paths = [
    'lib/shikkit_annotations.dart',
    'lib/src/action_context.dart',
    'lib/src/action_object.dart',
    'lib/src/agent_action.dart',
    'lib/src/param.dart',
    'lib/src/result_view.dart',
    'lib/src/risk.dart',
  ];
  for (final path in paths) {
    final id = AssetId('shikkit_annotations', path);
    readerWriter.testing.writeBytes(id, await reader.readAsBytes(id));
  }
  return readerWriter;
}

/// Annotated library source with the annotations import.
String actionSource(String body) =>
    "import 'package:shikkit_annotations/shikkit_annotations.dart';\n\n"
    '$body';
