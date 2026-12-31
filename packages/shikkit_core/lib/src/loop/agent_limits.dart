import 'package:meta/meta.dart';

/// Hard caps for one conversation.
class AgentLimits {
  /// Creates limits.
  ///
  /// [maxSteps] and [maxResponseTokens] must each be at least 1.
  /// [maxResponseTokens] is 4096 when omitted.
  const AgentLimits({this.maxSteps = 5, int? maxResponseTokens})
    : _maxResponseTokens = maxResponseTokens,
      assert(maxSteps >= 1, 'maxSteps must be at least 1'),
      assert(
        maxResponseTokens == null || maxResponseTokens >= 1,
        'maxResponseTokens must be at least 1',
      );

  /// Most model calls allowed in one [send].
  ///
  /// When this is above 1, the last allowed call still offers the tools but
  /// asks the model not to call them, so it answers instead of running one
  /// more action. A limit of 1 lets its only call request an action.
  final int maxSteps;

  final int? _maxResponseTokens;

  /// Completion cap sent as `max_tokens` on every model request.
  ///
  /// 4096 when omitted. In proxy mode with the kit's own provider,
  /// `max_tokens` is sent only when this limit was set; otherwise the relay's
  /// ceiling applies.
  int get maxResponseTokens => _maxResponseTokens ?? 4096;

  bool get _hasMaxResponseTokens => _maxResponseTokens != null;
}

/// Whether [limits] was created with an explicit [AgentLimits.maxResponseTokens].
///
/// Internal: a class that only implements [AgentLimits] has no private field,
/// so its value is treated as set.
@internal
bool maxResponseTokensIsSet(AgentLimits limits) {
  try {
    return limits._hasMaxResponseTokens;
  } on NoSuchMethodError {
    return true;
  }
}
