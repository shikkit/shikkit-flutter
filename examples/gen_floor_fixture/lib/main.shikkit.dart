// GENERATED CODE - DO NOT MODIFY BY HAND
import 'package:shikkit_annotations/shikkit_annotations.dart' as _annotations;
import 'package:shikkit_core/shikkit_core.dart' as _core;

import 'main.dart';

final List<_core.AgentTool> mainAgentTools = [
  _core.AgentTool(
    name: 'getItemStatus',
    description: 'Look up the status of an item',
    params: [_core.ParamSpec.string('id', 'Item id', required: true)],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => getItemStatus(args['id'] as String),
  ),
];
