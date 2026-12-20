import 'package:shikkit_annotations/shikkit_annotations.dart';

export 'package:shikkit_annotations/shikkit_annotations.dart' show Risk;

/// Reads the kit's own `Risk` enum, which this file also re-exports, so the
/// action receives the kit's value and the generated file cannot name it bare.
@AgentAction(description: 'Read a risk level')
Future<Map<String, Object?>> readRiskLevel({
  @Param('Risk level') required Risk risk,
}) async => <String, Object?>{'risk': risk};
