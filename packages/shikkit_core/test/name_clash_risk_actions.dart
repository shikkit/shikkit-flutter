import 'package:shikkit_annotations/shikkit_annotations.dart';

/// Empty class named like the kit's risk enum. The generated tools list must
/// still name the risk through the kit.
class Risk {}

/// Simple action beside the clashing class.
@AgentAction(description: 'Ping beside a clashing risk class')
Future<Map<String, Object?>> pingRisk() async => <String, Object?>{'ok': true};
