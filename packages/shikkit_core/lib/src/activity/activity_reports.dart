import 'package:meta/meta.dart';

/// Turns on activity reports for a conversation.
///
/// Reports are off by default: while they are off, the kit sends no report
/// and no conversation id, stores none, and requests, saved chats and the
/// timing of a run stay as they are. Pass an instance to
/// `AgentConversation(activityReports: ...)` to turn them on.
///
/// With reports on, the kit tells the relay how each action and each run
/// ended, through the address, the sign-in and the HTTP client the chat
/// already uses. Every conversation then has a random id that goes on
/// reports, on chat requests and into the saved chat.
///
/// Reports need the kit's own provider in proxy mode. With a direct
/// connection to a model provider, or with a provider the app wrote itself,
/// nothing is reported, and that is not an error.
///
/// Every report holds the basic facts: the name of an action, how it ended,
/// times, why an action did not run, the kit version, the platform, and the
/// app version and language when they are given here. It never holds message
/// text, a device id, a device model or a system version.
@immutable
class ActivityReports {
  /// Creates the setting.
  const ActivityReports({
    this.includeContent = false,
    this.recordMessages = false,
    this.appVersion,
    this.language,
  });

  /// Whether a report also holds the arguments and the result of an action,
  /// exactly as the model has them.
  ///
  /// Off by default. It does nothing while reports are off. What the app
  /// hides from the model is not in a report either. A relay logs this content
  /// only when its own setting is on.
  final bool includeContent;

  /// Whether the relay may record the text of the user's messages and of the
  /// replies.
  ///
  /// Off by default. It permits the relay to record that text; the relay
  /// needs its own setting turned on too. It is independent of
  /// [includeContent], and it does nothing while reports are off. A report
  /// itself never holds message text.
  final bool recordMessages;

  /// Version of the app, sent with every report.
  ///
  /// Sent only when it is 1 to 64 printable ASCII characters; anything else
  /// is left out.
  final String? appVersion;

  /// Language of the app as a language tag, for example `ar` or `en-US`.
  ///
  /// Sent only when it is 1 to 64 printable ASCII characters; anything else
  /// is left out.
  final String? language;
}
