/// The share of the relay usage limit that the signed-in user has used.
///
/// The relay computes the share and the renewal time; the kit never
/// calculates a percentage or assumes a window length.
final class RelayUsage {
  /// Creates a usage share.
  ///
  /// [usedPercent] is 0 to 100, rounded down by the relay; 100 means the next
  /// user message would be refused. [resetsAt] is the UTC end of the current
  /// window.
  const RelayUsage({required this.usedPercent, required this.resetsAt})
    : assert(usedPercent >= 0 && usedPercent <= 100);

  /// Share of the limit used, 0 to 100.
  final int usedPercent;

  /// UTC end of the current usage window.
  final DateTime resetsAt;

  @override
  bool operator ==(Object other) {
    return other is RelayUsage &&
        usedPercent == other.usedPercent &&
        resetsAt == other.resetsAt;
  }

  @override
  int get hashCode => Object.hash(usedPercent, resetsAt);
}
