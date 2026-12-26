import 'package:test/test.dart';

/// Matches a request log line by how its request ended: [outcome], and
/// [reason] when the outcome has one.
///
/// A completed or stopped request has no `reason` key; a refused or failed
/// one has exactly [reason]. The two are always checked together, so a line
/// can no longer say one thing and mean another.
Matcher endedAs(String outcome, {String? reason}) {
  return isA<Map<String, Object?>>()
      .having((line) => line['outcome'], 'outcome', outcome)
      .having(
        (line) => line.containsKey('reason'),
        'has a reason',
        reason != null,
      )
      .having((line) => line['reason'], 'reason', reason ?? isNull);
}
