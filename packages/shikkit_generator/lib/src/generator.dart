import 'package:analyzer/dart/ast/ast.dart';
import 'package:build/build.dart';
import 'package:source_gen/source_gen.dart';

import 'action_reader.dart';
import 'code_emitter.dart';
import 'errors.dart';
import 'type_mapper.dart';

/// Generates `<file>.shikkit.dart` from `@AgentAction` functions.
class ShikKitGenerator extends Generator {
  /// Creates a generator.
  const ShikKitGenerator();

  @override
  Future<String?> generate(LibraryReader library, BuildStep buildStep) async {
    final units = await _units(buildStep);
    final read = readActions(library.element, units);
    final errors = [...read.errors];
    final emitted = <EmittedAction>[];

    for (final action in read.actions) {
      var failed = false;
      if (action.description.isEmpty) {
        failed = true;
        errors.add(
          emptyDescription(
            element: action.element,
            functionName: action.functionName,
          ),
        );
      }
      final params = <EmittedParam>[];
      for (final param in action.parameters) {
        final mapped = mapParameter(
          parameter: param.element,
          functionName: action.functionName,
          format: param.format,
          sourceLibrary: library.element,
        );
        final error = mapped.error;
        if (error != null) {
          failed = true;
          errors.add(error);
          continue;
        }
        params.add(
          EmittedParam(
            name: param.name,
            description: param.description,
            named: param.named,
            required: param.required,
            defaultValueCode: param.defaultValueCode,
            kitDefault: param.kitDefault,
            type: mapped.mapping!,
          ),
        );
      }
      if (!failed) {
        emitted.add(
          EmittedAction(
            functionName: action.functionName,
            toolName: action.toolName,
            description: action.description,
            risk: action.risk,
            requiresConfirmation: action.requiresConfirmation,
            confirmationText: action.confirmationText,
            resultMapper: action.resultMapper,
            resultView: action.resultView,
            params: params,
          ),
        );
      }
    }

    final seen = <String>{};
    for (final action in read.actions) {
      if (seen.add(action.toolName)) continue;
      errors.add(
        duplicateActionName(element: action.element, name: action.toolName),
      );
    }

    if (errors.isNotEmpty) {
      errors.sort((a, b) => _position(a).compareTo(_position(b)));
      for (final error in errors) {
        log.severe(error);
      }
      return null;
    }
    if (emitted.isEmpty) return null;

    final fileName = buildStep.inputId.path.split('/').last;
    return emitLibrary(
      sourceImport: fileName,
      toolsName: '${camelCaseFileStem(fileName)}AgentTools',
      actions: emitted,
      recordImports: resolveRecordImports(
        actions: emitted,
        sourceLibrary: library.element,
        inputPath: buildStep.inputId.path,
      ),
    );
  }
}

Future<List<CompilationUnit>> _units(BuildStep buildStep) async {
  final root = await buildStep.resolver.compilationUnitFor(buildStep.inputId);
  final units = <CompilationUnit>[root];
  for (final directive in root.directives) {
    if (directive is! PartDirective) continue;
    final uri = directive.uri.stringValue;
    if (uri == null) continue;
    final id = AssetId.resolve(Uri.parse(uri), from: buildStep.inputId);
    units.add(await buildStep.resolver.compilationUnitFor(id));
  }
  return units;
}

int _position(InvalidGenerationSource error) {
  final element = error.element;
  if (element != null) {
    final fragment = element.firstFragment;
    return fragment.nameOffset ?? fragment.offset;
  }
  return error.node?.offset ?? 0;
}
