import 'package:shikkit_annotations/shikkit_annotations.dart';

/// Empty class named like the kit's parameter-spec type. The generated tools
/// list must still build its parameter specs with the kit's type.
class ParamSpec {}

/// Simple action beside the clashing class.
@AgentAction(description: 'Ping beside a clashing spec class')
Future<Map<String, Object?>> pingParamSpec() async => <String, Object?>{
  'ok': true,
};
