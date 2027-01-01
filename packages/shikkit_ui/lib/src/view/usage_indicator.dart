/// Chooses whether the chat shows how much of the user's usage limit is left.
///
/// The default is [UsageIndicator.hidden]: an app that sets nothing looks and
/// behaves as before and sends no request for the usage.
class UsageIndicator {
  const UsageIndicator._(this._kind, this._percentLeft);

  /// Never shown, and no request is sent for the usage.
  static const UsageIndicator hidden = UsageIndicator._(
    _IndicatorKind.hidden,
    0,
  );

  /// Shown whenever a usable number is held.
  static const UsageIndicator always = UsageIndicator._(
    _IndicatorKind.always,
    0,
  );

  /// Shown when the share left is at or below [percentLeft] percent.
  ///
  /// [percentLeft] must be from 0 to 100; it defaults to 25.
  const UsageIndicator.nearLimit({int percentLeft = 25})
    : assert(percentLeft >= 0 && percentLeft <= 100),
      _kind = _IndicatorKind.nearLimit,
      _percentLeft = percentLeft;

  final _IndicatorKind _kind;
  final int _percentLeft;

  @override
  bool operator ==(Object other) {
    return other is UsageIndicator &&
        other._kind == _kind &&
        other._percentLeft == _percentLeft;
  }

  @override
  int get hashCode => Object.hash(_kind, _percentLeft);
}

enum _IndicatorKind { hidden, always, nearLimit }

/// Whether [indicator] shows for a relay answer of [usedPercent].
///
/// Internal to the view layer; hidden from the package export.
bool usageIndicatorShows(UsageIndicator indicator, int usedPercent) {
  switch (indicator._kind) {
    case _IndicatorKind.hidden:
      return false;
    case _IndicatorKind.always:
      return true;
    case _IndicatorKind.nearLimit:
      return 100 - usedPercent <= indicator._percentLeft;
  }
}
