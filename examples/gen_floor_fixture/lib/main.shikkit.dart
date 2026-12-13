// GENERATED CODE - DO NOT MODIFY BY HAND
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';

import 'main.dart';

final List<AgentTool> mainAgentTools = [
  AgentTool(
    name: 'getItemStatus',
    description: 'Look up the status of an item',
    params: [ParamSpec.string('id', 'Item id', required: true)],
    risk: Risk.read,
    handler: (args, ctx) => getItemStatus(args['id'] as String),
  ),
];
