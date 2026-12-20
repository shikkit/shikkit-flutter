// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart' as _annotations;
import 'package:shikkit_core/shikkit_core.dart' as _core;

import 'name_clash_risk_actions.dart';

final List<_core.AgentTool> nameClashRiskActionsAgentTools = [
  _core.AgentTool(
    name: 'pingRisk',
    description: 'Ping beside a clashing risk class',
    params: [],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => pingRisk(),
  ),
];
