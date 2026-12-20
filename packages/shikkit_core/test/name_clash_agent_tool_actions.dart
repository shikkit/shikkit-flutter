import 'package:shikkit_annotations/shikkit_annotations.dart';

/// Empty class named like the kit's tool type. The generated tools list must
/// still be a list of the kit's type and must register with the kit.
class AgentTool {}

/// Simple action beside the clashing class.
@AgentAction(description: 'Ping beside a clashing tool class')
Future<Map<String, Object?>> pingAgentTool() async => <String, Object?>{
  'ok': true,
};
