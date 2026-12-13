import 'package:flutter/semantics.dart';

/// Starter-local copy of `packages/shikkit_ui/test/support/semantics_flags.dart`
/// (test code cannot be imported across packages; keep the two in sync).
///
/// Flag checks through `SemanticsData.hasFlag`, the API that exists on the
/// Flutter 3.32 floor. `SemanticsData.flagsCollection` does not. Remove the
/// ignore when the floor reaches the Flutter version that removes `hasFlag`.
bool semanticsHasFlag(SemanticsData data, SemanticsFlag flag) {
  // ignore: deprecated_member_use
  return data.hasFlag(flag);
}

/// Pre-3.35 stand-in for `isEnabled != Tristate.isFalse`: a missing
/// `hasEnabledState` is `Tristate.none` (not disabled), and `isEnabled` is set
/// only for the true state.
bool semanticsEnabled(SemanticsData data) {
  return !semanticsHasFlag(data, SemanticsFlag.hasEnabledState) ||
      semanticsHasFlag(data, SemanticsFlag.isEnabled);
}

bool semanticsIsButton(SemanticsData data) {
  return semanticsHasFlag(data, SemanticsFlag.isButton);
}

bool semanticsIsLiveRegion(SemanticsData data) {
  return semanticsHasFlag(data, SemanticsFlag.isLiveRegion);
}
