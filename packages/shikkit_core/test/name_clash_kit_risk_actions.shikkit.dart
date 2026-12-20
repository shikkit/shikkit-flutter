// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart' as _annotations;
import 'package:shikkit_core/shikkit_core.dart' as _core;

import 'name_clash_kit_risk_actions.dart';

final List<_core.AgentTool> nameClashKitRiskActionsAgentTools = [
  _core.AgentTool(
    name: 'readRiskLevel',
    description: 'Read a risk level',
    params: [
      _core.ParamSpec.enumeration('risk', 'Risk level', [
        'read',
        'write',
        'critical',
      ], required: true),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readRiskLevel(
      risk: _annotations.Risk.values.byName(args['risk'] as String),
    ),
  ),
];
