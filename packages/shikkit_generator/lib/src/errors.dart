import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:source_gen/source_gen.dart';

/// Clause shared by unsupported-type build errors.
const String supportedTypesClause =
    'Supported: String, int, double, num, bool, enums, and List of those '
    '(optionally nullable).';

/// Parameter [parameterName] of [functionName] is not a supported type.
///
/// [path] locates the parameter inside a record, like `'order.line.tag'`.
InvalidGenerationSourceError unsupportedParameterType({
  required Element element,
  required String parameterName,
  required String functionName,
  required String typeName,
  String? path,
}) {
  return InvalidGenerationSourceError(
    '${_structuredPrefix(parameterName, functionName, path)} has '
    "unsupported type '$typeName'. $supportedTypesClause",
    element: element,
  );
}

/// The record class used by [parameterName] of [functionName] has [problem].
InvalidGenerationSourceError recordClassProblem({
  required Element element,
  required String parameterName,
  required String functionName,
  required String className,
  required String problem,
  String? path,
}) {
  return InvalidGenerationSourceError(
    '${_structuredPrefix(parameterName, functionName, path)} uses record '
    "class '$className', which $problem.",
    element: element,
  );
}

/// The enum used by [parameterName] of [functionName] is private.
///
/// The generated file is a separate library, so it can never name the enum:
/// not through an import, not bare. Reject it here with a clear build error.
InvalidGenerationSourceError privateEnum({
  required Element element,
  required String parameterName,
  required String functionName,
  required String enumName,
  String? path,
}) {
  return InvalidGenerationSourceError(
    '${_structuredPrefix(parameterName, functionName, path)} uses enum '
    "'$enumName', which is private.",
    element: element,
  );
}

/// The record type used by [parameterName] of [functionName] contains itself.
InvalidGenerationSourceError recordCycle({
  required Element element,
  required String parameterName,
  required String functionName,
  required String className,
  String? path,
}) {
  return InvalidGenerationSourceError(
    '${_structuredPrefix(parameterName, functionName, path)} has a record '
    "type '$className' that contains itself.",
    element: element,
  );
}

/// The records under [parameterName] of [functionName] nest too deeply.
InvalidGenerationSourceError recordNestingTooDeep({
  required Element element,
  required String parameterName,
  required String functionName,
}) {
  return InvalidGenerationSourceError(
    '${_structuredPrefix(parameterName, functionName, null)} nests records '
    'more than 3 levels deep.',
    element: element,
  );
}

/// [parameterName] of [functionName] carries a format on [typeName].
InvalidGenerationSourceError formatOnUnsupportedType({
  required Element element,
  required String parameterName,
  required String functionName,
  required String typeName,
  String? path,
}) {
  return InvalidGenerationSourceError(
    '${_structuredPrefix(parameterName, functionName, path)} has a format on '
    "unsupported type '$typeName'. A format applies to String, DateTime, or "
    'a list of either.',
    element: element,
  );
}

/// A default value of [parameterName] of [functionName] cannot be written as
/// generated code.
InvalidGenerationSourceError ungeneratableDefault({
  required Element element,
  required String parameterName,
  required String functionName,
  String? path,
}) {
  return InvalidGenerationSourceError(
    '${_structuredPrefix(parameterName, functionName, path)} has a default '
    'value that cannot be generated.',
    element: element,
  );
}

String _structuredPrefix(
  String parameterName,
  String functionName,
  String? path,
) {
  final at = path == null ? '' : " at '$path'";
  return "shikkit: parameter '$parameterName' of '$functionName'$at";
}

/// [functionName] has no description for the model.
InvalidGenerationSourceError emptyDescription({
  required Element element,
  required String functionName,
}) {
  return InvalidGenerationSourceError(
    "shikkit: '$functionName' needs a non-empty description.",
    element: element,
  );
}

/// [name] is used by more than one action in the library.
InvalidGenerationSourceError duplicateActionName({
  required Element element,
  required String name,
}) {
  return InvalidGenerationSourceError(
    "shikkit: duplicate action name '$name'.",
    element: element,
  );
}

/// [element] or [node] is annotated but is not a top-level function.
InvalidGenerationSourceError onlyTopLevelFunctions({
  Element? element,
  AstNode? node,
}) {
  return InvalidGenerationSourceError(
    'shikkit: only top-level functions can be actions in this version.',
    element: element,
    node: node,
  );
}

/// [functionName] declares a `resultView` whose `fields` list is empty.
InvalidGenerationSourceError emptyResultViewFields({
  required String functionName,
  AstNode? node,
  Element? element,
}) {
  return _anchored(
    "shikkit: resultView of '$functionName' has an empty fields list.",
    node: node,
    element: element,
  );
}

/// [functionName] declares a `resultView` whose `maxItems` or `maxChars` is
/// below 1.
InvalidGenerationSourceError resultViewLimit({
  required String functionName,
  AstNode? node,
  Element? element,
}) {
  return _anchored(
    "shikkit: resultView of '$functionName' needs maxItems/maxChars of "
    'at least 1.',
    node: node,
    element: element,
  );
}

/// [functionName] declares a `resultView` whose `fields` or `itemsKey` is not
/// a constant expression.
InvalidGenerationSourceError nonConstantResultView({
  required String functionName,
  AstNode? node,
  Element? element,
}) {
  return _anchored(
    "shikkit: resultView of '$functionName' must be a constant expression.",
    node: node,
    element: element,
  );
}

/// A resolved view that breaks the field or limit rules, or null when it is
/// usable. An empty view (every argument omitted) is usable.
InvalidGenerationSourceError? invalidResultView({
  required String functionName,
  required List<String>? fields,
  required int? maxItems,
  required int? maxChars,
  AstNode? node,
  Element? element,
}) {
  if (fields != null && fields.isEmpty) {
    return emptyResultViewFields(
      functionName: functionName,
      node: node,
      element: element,
    );
  }
  if ((maxItems != null && maxItems < 1) ||
      (maxChars != null && maxChars < 1)) {
    return resultViewLimit(
      functionName: functionName,
      node: node,
      element: element,
    );
  }
  return null;
}

/// Prefers [node] so the span covers the annotation, which includes
/// `resultView:`. An element span covers only the function name.
InvalidGenerationSourceError _anchored(
  String message, {
  AstNode? node,
  Element? element,
}) {
  if (node != null) {
    return InvalidGenerationSourceError(message, node: node);
  }
  return InvalidGenerationSourceError(message, element: element);
}
