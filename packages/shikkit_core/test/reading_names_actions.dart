import 'package:shikkit_annotations/shikkit_annotations.dart';

import 'reading_enums.dart';

/// Record with a required dollar-named field and an optional one with a
/// default.
@ActionObject()
class NameLeaf {
  const NameLeaf({
    @Param('Tag') required this.tag$,
    @Param('Level') this.level$ = 2,
  });

  final String tag$;
  final int level$;
}

/// Record nesting [NameLeaf] under a dollar-named field.
@ActionObject()
class NameBranch {
  const NameBranch({@Param('Leaf') required this.leaf$});

  final NameLeaf leaf$;
}

/// Reads required parameters whose names contain a dollar sign.
@AgentAction(description: 'Read dollar names')
Future<Map<String, Object?>> readDollarNames({
  @Param('First name') required String a$b,
  @Param('Identifier') required String $id,
  @Param('Double dollar') required String x$$y,
}) async => <String, Object?>{'ab': a$b, 'id': $id, 'xy': x$$y};

/// Reads an optional dollar-named parameter with a default value.
@AgentAction(description: 'Read an optional dollar name')
Future<Map<String, Object?>> readOptionalDollarName({
  @Param('Suffix') int d$ = 7,
}) async => <String, Object?>{'d': d$};

/// Reads a nullable decimal list under a dollar-named parameter.
@AgentAction(description: 'Read dollar scores')
Future<Map<String, Object?>> readDollarScores({
  @Param('Scores') required List<double>? scores$,
}) async => <String, Object?>{'scores': scores$};

/// Reads a nullable imported-only enum list under a dollar-named parameter.
@AgentAction(description: 'Read dollar tones')
Future<Map<String, Object?>> readDollarTones({
  @Param('Tones') required List<ReadingTone>? tones$,
}) async => <String, Object?>{'tones': tones$};

/// Reads nested records whose fields have dollar-named fields.
@AgentAction(description: 'Read a dollar branch')
Future<Map<String, Object?>> readDollarBranch({
  @Param('Branch') required NameBranch branch,
}) async => <String, Object?>{
  'tag': branch.leaf$.tag$,
  'level': branch.leaf$.level$,
};
