import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter/widgets.dart';

import '../controller/chat_entry.dart';
import '../view/action_card.dart';
import 'action_presentation.dart';

/// Display name for [actionName].
///
/// Uses [ActionPresentation.label] when one is registered. Otherwise the
/// humanized action name.
String actionDisplayLabel(
  BuildContext context,
  String actionName,
  Map<String, ActionPresentation> actions,
) {
  final label = actions[actionName]?.label;
  if (label == null) return humanizeActionName(actionName);
  return label(context);
}

/// Display name for an argument [key].
///
/// Uses [ActionPresentation.argumentLabels] when that key is registered.
/// Otherwise the key itself.
String argumentDisplayLabel(
  BuildContext context,
  String actionName,
  String key,
  Map<String, ActionPresentation> actions,
) {
  final label = actions[actionName]?.argumentLabels[key];
  if (label == null) return key;
  return label(context);
}

/// The what-will-happen line on the confirmation card.
///
/// Resolution order: [ActionPresentation.confirmationText], then
/// [ConfirmationRequest.confirmationText], then
/// [ConfirmationRequest.description]. A candidate counts as provided only
/// when it is non-null and not blank; the first provided candidate is shown
/// unmodified, not trimmed. A presentation callback that throws counts as not
/// provided. The description is the last candidate and is returned as-is,
/// even when blank.
String confirmationLine(
  BuildContext context,
  ConfirmationRequest request,
  Map<String, ActionPresentation> actions,
) {
  final presented = actions[request.actionName]?.confirmationText;
  if (presented != null) {
    try {
      final text = presented(context);
      if (text != null && text.trim().isNotEmpty) return text;
    } catch (_) {
      // A throw counts as not provided.
    }
  }
  final carried = request.confirmationText;
  if (carried != null && carried.trim().isNotEmpty) return carried;
  return request.description;
}

/// Widget for one [ActionEntry].
///
/// Looks up [actions] by action name. A registered [ActionPresentation.resultCard]
/// is called inside `try/catch` only after the entry has succeeded or failed.
/// Any throw, a missing card, or a running or declined entry falls back to
/// [ActionCard]. Confirmation entries are not resolved here. [toneIndex] is
/// the entry's position in its action chain, for tone rotation.
Widget resolveActionCard(
  BuildContext context, {
  required ActionEntry entry,
  required Map<String, ActionPresentation> actions,
  int toneIndex = 0,
}) {
  final fallback = ActionCard(
    entry: entry,
    label: actionDisplayLabel(context, entry.actionName, actions),
    toneIndex: toneIndex,
  );
  final builder = actions[entry.actionName]?.resultCard;
  final view = _resultView(entry);
  if (builder == null || view == null) return fallback;
  try {
    return _ResultCardBoundary(child: builder(context, view));
  } catch (_) {
    return fallback;
  }
}

ActionResultView? _resultView(ActionEntry entry) {
  final status = switch (entry.status) {
    ActionEntryStatus.succeeded => ActionResultStatus.succeeded,
    ActionEntryStatus.failed => ActionResultStatus.failed,
    ActionEntryStatus.running || ActionEntryStatus.declined => null,
  };
  if (status == null) return null;
  return ActionResultView(
    actionName: entry.actionName,
    arguments: entry.arguments,
    result: entry.result,
    status: status,
  );
}

/// Keeps a custom result card's build failures inside this subtree.
///
/// A throwing descendant becomes an [ErrorWidget]. That box is given tight
/// constraints: the framework's error box otherwise grows to 100000 pixels and
/// pushes the rest of the transcript out of the list.
class _ResultCardBoundary extends StatelessWidget {
  const _ResultCardBoundary({required this.child});

  final Widget child;

  @override
  StatelessElement createElement() => _ResultCardElement(this);

  @override
  Widget build(BuildContext context) => child;
}

class _ResultCardElement extends StatelessElement {
  _ResultCardElement(super.widget);

  @override
  void performRebuild() {
    final previous = ErrorWidget.builder;
    ErrorWidget.builder = (details) {
      return SizedBox.square(
        dimension: 1,
        child: ErrorWidget(details.exception),
      );
    };
    try {
      super.performRebuild();
    } finally {
      ErrorWidget.builder = previous;
    }
  }
}
