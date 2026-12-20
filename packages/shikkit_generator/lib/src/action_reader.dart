import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:source_gen/source_gen.dart';

import 'errors.dart';
import 'type_mapper.dart';

const _agentAction = TypeChecker.typeNamed(
  AgentAction,
  inPackage: 'shikkit_annotations',
);

const _param = TypeChecker.typeNamed(Param, inPackage: 'shikkit_annotations');

/// One parameter of an annotated top-level function.
class ParsedParam {
  /// Creates a parsed parameter.
  ParsedParam({
    required this.element,
    required this.name,
    required this.description,
    required this.named,
    required this.required,
    required this.defaultValueCode,
    required this.kitDefault,
    required this.format,
  });

  /// Analyzer element for this parameter.
  final FormalParameterElement element;

  /// Parameter name.
  final String name;

  /// Text from `@Param`, or empty when the parameter has no `@Param`.
  final String description;

  /// True when the parameter is named.
  final bool named;

  /// True when the caller must pass the parameter.
  final bool required;

  /// Source of the default value, when the parameter has one.
  final String? defaultValueCode;

  /// Kit-enum default rendered for generated code, when the parameter type is
  /// a kit enum, or a list of them, and it has a default.
  final FieldDefault? kitDefault;

  /// `date` or `date-time` from `@Param`, when the parameter has a format.
  final String? format;
}

/// One top-level function annotated with `@AgentAction`.
class ParsedAction {
  /// Creates a parsed action.
  ParsedAction({
    required this.element,
    required this.functionName,
    required this.toolName,
    required this.description,
    required this.risk,
    required this.requiresConfirmation,
    required this.confirmationText,
    required this.resultMapper,
    required this.resultView,
    required this.parameters,
    required this.offset,
  });

  /// The annotated function.
  final TopLevelFunctionElement element;

  /// Dart function name.
  final String functionName;

  /// Tool name sent to the model.
  final String toolName;

  /// Description from the annotation. May be empty.
  final String description;

  /// `read`, `write`, or `critical`.
  final String risk;

  /// Annotation flag. Critical actions confirm even when this is false.
  final bool requiresConfirmation;

  /// User-facing sentence from the annotation, when set.
  final String? confirmationText;

  /// Tear-off name for [AgentAction.resultMapper], when set.
  final String? resultMapper;

  /// View of the handler result, when the annotation sets one.
  final ParsedResultView? resultView;

  /// Parameters in source order.
  final List<ParsedParam> parameters;

  /// Source offset used to keep generation in source order.
  final int offset;
}

/// `resultView` arguments that were set on an annotation.
class ParsedResultView {
  /// Creates a parsed view. Null fields were omitted on the annotation.
  ParsedResultView({
    required this.fields,
    required this.maxItems,
    required this.itemsKey,
    required this.maxChars,
  });

  /// Top-level keys kept on each item or map.
  final List<String>? fields;

  /// Maximum number of list items to keep.
  final int? maxItems;

  /// Key whose value is the list inside a map result.
  final String? itemsKey;

  /// Per-action character ceiling.
  final int? maxChars;
}

/// Annotated functions and errors found in one library.
class ReadResult {
  /// Creates a read result.
  ReadResult({required this.actions, required this.errors});

  /// Top-level annotated functions, in source order.
  final List<ParsedAction> actions;

  /// Annotations that are not on top-level functions, plus local functions.
  final List<InvalidGenerationSourceError> errors;
}

/// Reads `@AgentAction` functions from [library].
///
/// [units] are the library's compilation units, used to find annotated local
/// functions. Those are not top-level and become errors.
ReadResult readActions(LibraryElement library, List<CompilationUnit> units) {
  final actions = <ParsedAction>[];
  final errors = <InvalidGenerationSourceError>[];
  final seen = <Element>{};

  void visit(Element element) {
    if (!seen.add(element)) return;
    if (element is! LibraryElement) {
      final annotation = _agentActionAnnotation(element);
      if (annotation != null) {
        if (element is TopLevelFunctionElement) {
          final action = _readAction(element, annotation, units, errors);
          if (action != null) actions.add(action);
        } else {
          errors.add(onlyTopLevelFunctions(element: element));
        }
      }
    }
    for (final child in element.children) {
      visit(child);
    }
  }

  visit(library);

  for (final unit in units) {
    unit.accept(_LocalFunctionVisitor(errors));
  }

  actions.sort((a, b) => a.offset.compareTo(b.offset));
  return ReadResult(actions: actions, errors: errors);
}

ElementAnnotation? _agentActionAnnotation(Element element) {
  for (final annotation in element.metadata.annotations) {
    final target = annotation.element;
    if (target is ConstructorElement &&
        _agentAction.isExactly(target.enclosingElement)) {
      return annotation;
    }
  }
  return null;
}

ParsedAction? _readAction(
  TopLevelFunctionElement element,
  ElementAnnotation annotation,
  List<CompilationUnit> units,
  List<InvalidGenerationSourceError> errors,
) {
  final functionName = element.name ?? element.displayName;
  final value = annotation.computeConstantValue();
  final node = _agentActionNode(units, element);
  if (value == null) {
    errors.add(
      _unresolvedResultView(
        functionName: functionName,
        annotation: node,
        element: element,
      ),
    );
    return null;
  }
  final reader = ConstantReader(value);
  final resultView = _readResultView(reader);
  if (resultView != null) {
    final problem = invalidResultView(
      functionName: functionName,
      fields: resultView.fields,
      maxItems: resultView.maxItems,
      maxChars: resultView.maxChars,
      node: node,
      element: node == null ? element : null,
    );
    if (problem != null) {
      errors.add(problem);
      return null;
    }
  }
  final nameReader = reader.read('name');
  final toolName = nameReader.isNull ? functionName : nameReader.stringValue;
  final mapper = reader.read('resultMapper');
  final text = reader.read('confirmationText');
  return ParsedAction(
    element: element,
    functionName: functionName,
    toolName: toolName.isEmpty ? functionName : toolName,
    description: reader.read('description').stringValue,
    risk: _riskName(reader),
    requiresConfirmation: reader.read('requiresConfirmation').boolValue,
    confirmationText: text.isNull ? null : text.stringValue,
    resultMapper: mapper.isNull ? null : _tearOff(mapper),
    resultView: resultView,
    parameters: [
      for (final parameter in element.formalParameters)
        ParsedParam(
          element: parameter,
          name: parameter.name ?? '_',
          description: _paramDescription(parameter),
          named: parameter.isNamed,
          required: parameter.isRequired,
          defaultValueCode: parameter.hasDefaultValue
              ? parameter.defaultValueCode
              : null,
          kitDefault: kitEnumDefault(parameter),
          format: _paramFormat(parameter),
        ),
    ],
    offset: element.firstFragment.nameOffset ?? element.firstFragment.offset,
  );
}

ParsedResultView? _readResultView(ConstantReader annotation) {
  final view = annotation.read('resultView');
  if (view.isNull) return null;
  return ParsedResultView(
    fields: _optionalStrings(view.read('fields')),
    maxItems: _optionalInt(view.read('maxItems')),
    itemsKey: _optionalString(view.read('itemsKey')),
    maxChars: _optionalInt(view.read('maxChars')),
  );
}

List<String>? _optionalStrings(ConstantReader reader) {
  if (reader.isNull) return null;
  return [
    for (final value in reader.listValue) ConstantReader(value).stringValue,
  ];
}

int? _optionalInt(ConstantReader reader) =>
    reader.isNull ? null : reader.intValue;

String? _optionalString(ConstantReader reader) =>
    reader.isNull ? null : reader.stringValue;

/// `ResultView` asserts reject an empty `fields` list and limits below 1, and
/// a non-constant argument rejects the whole annotation. Either way
/// [computeConstantValue] is null, so the arguments are read from the syntax.
InvalidGenerationSourceError _unresolvedResultView({
  required String functionName,
  required Annotation? annotation,
  required Element element,
}) {
  final arguments = annotation == null
      ? null
      : _resultViewArguments(annotation);
  if (annotation == null || arguments == null) {
    return nonConstantResultView(
      functionName: functionName,
      node: annotation,
      element: annotation == null ? element : null,
    );
  }
  final fields = arguments['fields'];
  final itemsKey = arguments['itemsKey'];
  if (fields != null && !_isConstStringList(fields)) {
    return nonConstantResultView(functionName: functionName, node: annotation);
  }
  if (itemsKey != null && itemsKey is! SimpleStringLiteral) {
    return nonConstantResultView(functionName: functionName, node: annotation);
  }
  final maxItems = arguments['maxItems'];
  final maxChars = arguments['maxChars'];
  final maxItemsValue = maxItems == null ? null : _constInt(maxItems);
  final maxCharsValue = maxChars == null ? null : _constInt(maxChars);
  if ((maxItems != null && maxItemsValue == null) ||
      (maxChars != null && maxCharsValue == null)) {
    return nonConstantResultView(functionName: functionName, node: annotation);
  }
  return invalidResultView(
        functionName: functionName,
        fields: fields is ListLiteral ? _stringLiterals(fields) : null,
        maxItems: maxItemsValue,
        maxChars: maxCharsValue,
        node: annotation,
      ) ??
      nonConstantResultView(functionName: functionName, node: annotation);
}

Annotation? _agentActionNode(
  List<CompilationUnit> units,
  TopLevelFunctionElement element,
) {
  final nameOffset = element.firstFragment.nameOffset;
  if (nameOffset == null) return null;
  for (final unit in units) {
    for (final declaration in unit.declarations) {
      if (declaration is! FunctionDeclaration) continue;
      if (declaration.name.offset != nameOffset) continue;
      for (final annotation in declaration.metadata) {
        if (_annotationName(annotation) == 'AgentAction') return annotation;
      }
    }
  }
  return null;
}

Map<String, Expression>? _resultViewArguments(Annotation annotation) {
  final arguments = annotation.arguments;
  if (arguments == null) return null;
  for (final argument in arguments.arguments) {
    // Named args are `name: value`. `beginToken` is the name on analyzer
    // 8.1.1 through 14.x; `NamedExpression` / `Label` are not.
    if (argument.beginToken.next?.lexeme != ':') continue;
    if (argument.beginToken.lexeme != 'resultView') continue;
    final invocation = _resultViewInvocation(_argumentExpression(argument));
    if (invocation == null) return null;
    return _namedArguments(invocation);
  }
  return null;
}

/// A failed const constructor call stays a [MethodInvocation]. A resolved one
/// is an [InstanceCreationExpression].
ArgumentList? _resultViewInvocation(Expression expression) {
  if (expression is InstanceCreationExpression &&
      expression.constructorName.type.name.lexeme == 'ResultView') {
    return expression.argumentList;
  }
  if (expression is MethodInvocation &&
      expression.methodName.name == 'ResultView') {
    return expression.argumentList;
  }
  return null;
}

Map<String, Expression> _namedArguments(ArgumentList arguments) {
  final named = <String, Expression>{};
  for (final argument in arguments.arguments) {
    if (argument.beginToken.next?.lexeme != ':') continue;
    named[argument.beginToken.lexeme] = _argumentExpression(argument);
  }
  return named;
}

/// Value expression of a named argument.
///
/// Analyzer <13: the node is a `NamedExpression` (itself an [Expression]) and
/// the value is its `expression` child. Analyzer >=13: the node is a sealed
/// `Argument` and the value is `argumentExpression`. The `is Expression`
/// check is the era probe; it has to live on `Object` so each analyzer's
/// static argument type does not fold it away.
Expression _argumentExpression(Object argument) {
  if (argument is! Expression) {
    return (argument as dynamic).argumentExpression as Expression;
  }
  return (argument as dynamic).expression as Expression;
}

bool _isConstStringList(Expression expression) {
  if (expression is! ListLiteral) return false;
  for (final element in expression.elements) {
    if (element is! SimpleStringLiteral) return false;
  }
  return true;
}

List<String> _stringLiterals(ListLiteral literal) {
  return [
    for (final element in literal.elements)
      if (element is SimpleStringLiteral) element.value,
  ];
}

int? _constInt(Expression expression) {
  if (expression is IntegerLiteral) return expression.value;
  if (expression is PrefixExpression &&
      expression.operator.lexeme == '-' &&
      expression.operand is IntegerLiteral) {
    final value = (expression.operand as IntegerLiteral).value;
    if (value == null) return null;
    return -value;
  }
  return null;
}

String _riskName(ConstantReader annotation) {
  switch (annotation.read('risk').objectValue.variable?.name) {
    case 'write':
      return 'write';
    case 'critical':
      return 'critical';
    default:
      return 'read';
  }
}

String? _tearOff(ConstantReader mapper) {
  // toFunctionValue() is experimental on analyzer 8.1.1 and stable by 9.x.
  // Drop this ignore when the floor no longer includes 8.1.1.
  // ignore: experimental_member_use
  final fn = mapper.objectValue.toFunctionValue();
  final name = fn?.name;
  if (fn == null || name == null) return null;
  final parent = fn.enclosingElement;
  if (parent is InterfaceElement && parent.name != null) {
    return '${parent.name}.$name';
  }
  return name;
}

String _paramDescription(FormalParameterElement parameter) {
  final annotation = _param.firstAnnotationOfExact(parameter);
  if (annotation == null) return '';
  return ConstantReader(annotation).read('description').stringValue;
}

String? _paramFormat(FormalParameterElement parameter) {
  final annotation = _param.firstAnnotationOfExact(parameter);
  if (annotation == null) return null;
  final format = ConstantReader(annotation).read('format');
  if (format.isNull) return null;
  return format.objectValue.variable?.name == 'dateTime' ? 'date-time' : 'date';
}

class _LocalFunctionVisitor extends RecursiveAstVisitor<void> {
  _LocalFunctionVisitor(this.errors);

  final List<InvalidGenerationSourceError> errors;

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.parent is! CompilationUnit && _isAgentAction(node.metadata)) {
      errors.add(onlyTopLevelFunctions(node: node));
    }
    super.visitFunctionDeclaration(node);
  }
}

bool _isAgentAction(Iterable<Annotation> metadata) {
  for (final annotation in metadata) {
    final type = annotation.elementAnnotation?.computeConstantValue()?.type;
    if (type != null && _agentAction.isExactlyType(type)) return true;
    // Local functions are not in the element model, so their annotations stay
    // unresolved. The name is enough to reject them.
    if (type == null && _annotationName(annotation) == 'AgentAction') {
      return true;
    }
  }
  return false;
}

String _annotationName(Annotation annotation) {
  final name = annotation.name;
  if (name is PrefixedIdentifier) return name.identifier.token.lexeme;
  if (name is SimpleIdentifier) return name.token.lexeme;
  return name.toSource();
}
