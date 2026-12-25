import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:meta/meta.dart';

import '../cost/cost_controls.dart';
import '../events/agent_event.dart';
import '../loop/turn_result.dart';
import '../provider/openai_compatible_provider.dart';
import 'activity_reports.dart';
import 'kit_version.dart';
import 'report_platform.dart' if (dart.library.io) 'report_platform_io.dart';

/// Most events one report holds.
const int _maxEventsPerReport = 50;

/// Largest report body, in UTF-8 bytes.
const int _maxReportBytes = 65536;

/// Most events that wait in memory; the oldest go first.
const int _maxWaitingEvents = 200;

/// Most UTF-16 units of the arguments or the result of one event.
const int _maxContentUnits = 8000;

/// Fields of an event that are content: the first to go when an event alone
/// is too large to send.
const Set<String> _contentKeys = {'arguments', 'result', 'content_cut'};

/// Most values one event's `details` holds.
const int _maxDetails = 20;

/// Most characters of the text of one value of `details`.
const int _maxDetailChars = 200;

/// The key of a value of `details`: the form of an action name.
final RegExp _detailKey = RegExp(r'^[a-zA-Z0-9_]{1,64}$');

const String _detailKeyRule = 'a key must be 1 to 64 letters, digits or "_"';
const String _detailValueRule =
    'a value must be a bool, a finite number or a string of at most '
    '200 characters';
const String _detailCountRule = 'at most 20 values are reported';

/// Source of the random ids of events and runs.
final Random _idRandom = Random.secure();

/// Why a call was not valid, as an `action` event says it: the name is not
/// registered, the action is withheld, or the arguments did not pass.
const String actionReasonUnknown = 'unknown_action';
const String actionReasonUnavailable = 'unavailable';
const String actionReasonBadArguments = 'bad_arguments';

/// Zone value holding the report context of the run in progress.
const Symbol _activityRunKey = #_activityRun;

/// The report context of the run in progress, or null outside a run and for
/// every run while reports are off.
@internal
ActivityRun? get currentActivityRun =>
    Zone.current[_activityRunKey] as ActivityRun?;

/// [bytes] random bytes as lowercase hex, from a secure source.
String randomHexId(int bytes) {
  final digits = StringBuffer();
  for (var i = 0; i < bytes; i++) {
    digits.write(_idRandom.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return digits.toString();
}

/// Whether [text] can be an id of a report: 1 to 200 characters of ASCII
/// without control codes or spaces.
bool _isId(String? text) => _isAscii(text, max: 200);

/// Whether [text] is [min] to [max] characters of ASCII without control
/// codes; a space counts only when [spaces] is true.
bool _isAscii(
  String? text, {
  int min = 1,
  required int max,
  bool spaces = false,
}) {
  if (text == null || text.length < min || text.length > max) return false;
  for (final code in text.codeUnits) {
    if (code > 0x7E || code < (spaces ? 0x20 : 0x21)) return false;
  }
  return true;
}

/// [name] of an enum value as a report says it: `quickReply` is `quick_reply`.
String _snake(String name) {
  return name.replaceAllMapped(
    RegExp(r'[A-Z]'),
    (letter) => '_${letter[0]!.toLowerCase()}',
  );
}

/// What one run lets its events be built from. Memory only, never stored.
///
/// Made by the reporter when the run starts and read by the conversation's
/// event sink through the run's zone. [conversationId] and [epoch] are the
/// reporter's at the start: a run that began before the reports of its chat
/// ended is older than the current epoch and is never reported.
@internal
class ActivityRun {
  ActivityRun._({
    required this.conversationId,
    required this.epoch,
    required this.turnId,
    required this.quickReply,
  });

  /// Id of the conversation when the run started.
  final String conversationId;

  /// The reporter's epoch when the run started.
  final int epoch;

  /// Random id of the run.
  final String turnId;

  /// Whether a quick reply started the run, so no model was called.
  final bool quickReply;

  /// Relay request ids of the model calls of the run, a failed one included.
  final List<String> requestIds = [];

  /// Per tool call, keyed by call id, from [ActionStarted] to its end.
  final Map<String, ActivityActionRun> actions = {};
}

/// What is known about one action of a run while it runs. Memory only.
@internal
class ActivityActionRun {
  /// Reporter clock, in milliseconds, when the handler started.
  int? startedAt;

  /// How long the user took to answer, when they answered.
  int? confirmMs;

  /// A stop by the user kept the action from running.
  bool stopped = false;

  /// Why the call was not valid; recorded by the loop where it refuses.
  String? reason;

  /// Text of the arguments as the model has them.
  String? argumentsText;

  /// Text of the result as the model has it.
  String? resultText;
}

/// One event that waits to be sent.
class _WaitingEvent {
  _WaitingEvent(this.fields);

  /// Every field of the event except `age_ms`.
  final Map<String, Object?> fields;

  /// Running since the event happened; `age_ms` is read at each send.
  final Stopwatch age = Stopwatch()..start();

  /// The event as it is sent now.
  Map<String, Object?> asSent() => {
    ...fields,
    'age_ms': age.elapsedMilliseconds,
  };

  /// Takes the content out of the event. False when it had none.
  bool stripContent() {
    var had = false;
    for (final key in _contentKeys) {
      had = fields.remove(key) != null || had;
    }
    return had;
  }
}

/// Whether [value] may be a value of an event's `details`.
bool _isDetailValue(Object? value) => switch (value) {
  bool() => true,
  num() => value.isFinite,
  String() => value.length <= _maxDetailChars,
  _ => false,
};

/// [text] as an event may hold it: at most [_maxContentUnits] UTF-16 units,
/// and whether it was cut.
///
/// The cut never splits a surrogate pair: a high surrogate on the last unit
/// kept is left out together with its pair.
(String? text, bool cut) _cutContent(String? text) {
  if (text == null || text.length <= _maxContentUnits) return (text, false);
  var end = _maxContentUnits;
  final last = text.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end--;
  return (text.substring(0, end), true);
}

/// Queues the events of one conversation and posts them to the relay.
///
/// Internal: one exists for a conversation with activity reports on and the
/// kit's own provider in proxy mode. Nothing here is awaited by a run, and
/// no error reaches the chat.
///
/// State, per conversation: at most [_maxWaitingEvents] waiting events
/// (the oldest are dropped first), a `sending` flag, an epoch raised whenever
/// the reports of a chat end, an active flag, the conversation ids the relay
/// refused reports for, and the turn of each action started since the last
/// import.
@internal
class ActivityReporter {
  /// Creates the reporter of a conversation whose id is [conversationId].
  ActivityReporter(
    OpenAiCompatibleProvider provider,
    this.settings, {
    required String conversationId,
    required this.diagnose,
  }) : _provider = provider,
       _conversationId = conversationId;

  final OpenAiCompatibleProvider _provider;

  /// The setting of the conversation.
  final ActivityReports settings;

  /// Receives a diagnostic about a report. Never throws into the chat.
  final void Function(CostDiagnostic diagnostic) diagnose;

  /// Clock of run and confirmation times.
  final Stopwatch _clock = Stopwatch()..start();

  String _conversationId;
  int _epoch = 0;
  bool _active = true;
  bool _sending = false;
  bool _again = false;
  final ListQueue<_WaitingEvent> _waiting = ListQueue();
  final Set<String> _refused = <String>{};

  /// Turn of each action started since the last import, by tool call id.
  final Map<String, String> _turnOfAction = <String, String>{};

  /// Whether this setting sends arguments and results.
  bool get includeContent => settings.includeContent;

  /// Whether an event of this conversation is taken now: its reports are not
  /// ended, and the relay did not refuse them for its conversation id.
  bool get acceptsEvents => _active && !_refused.contains(_conversationId);

  /// The reporter's clock, in milliseconds.
  int get now => _clock.elapsedMilliseconds;

  /// Id for `X-ShikKit-Conversation-Id`: none once the reports of the chat
  /// ended, until the next import starts them again.
  String? get conversationIdForRequests => _active ? _conversationId : null;

  /// Starts the context of a run of this conversation.
  ActivityRun _startRun({required bool quickReply}) {
    return ActivityRun._(
      conversationId: _conversationId,
      epoch: _epoch,
      turnId: randomHexId(16),
      quickReply: quickReply,
    );
  }

  /// Runs [run] inside a zone in which [currentActivityRun] is its context.
  ///
  /// Runs can overlap, so the context cannot be a field of the conversation,
  /// and no signature of the loop changes to carry it.
  Future<T> inRunZone<T>(Future<T> Function() run, {required bool quickReply}) {
    return runZoned(
      run,
      zoneValues: {_activityRunKey: _startRun(quickReply: quickReply)},
    );
  }

  /// Whether [run] is still reported: it began in the current epoch and the
  /// reports of the chat are on.
  bool reports(ActivityRun run) => acceptsEvents && run.epoch == _epoch;

  /// Tells the diagnostics that a value of the report of [name] was left
  /// out, with [problem]. Never throws.
  void _detailProblem(String name, Object problem) {
    try {
      diagnose(ShapingFailed(name, problem));
    } catch (_) {
      // A report never disturbs the chat, whatever went wrong.
    }
  }

  /// [details] as an event may hold them: the first [_maxDetails] valid
  /// entries, in order.
  ///
  /// An entry that breaks a rule is left out whole, never cut, and named in
  /// a [StateError] that says the key and the rule but never the value. Null
  /// when nothing valid is left.
  (Map<String, Object?>?, List<StateError>) _checkedDetails(
    Map<String, Object?>? details,
  ) {
    if (details == null) return (null, const []);
    final kept = <String, Object?>{};
    final problems = <StateError>[];
    for (final entry in details.entries) {
      // Read without a cast: a map built without types may hold any key.
      final Object key = entry.key;
      final Object? value = entry.value;
      final named = key is String ? jsonEncode(key) : key.runtimeType;
      final String rule;
      if (key is! String || !_detailKey.hasMatch(key)) {
        rule = _detailKeyRule;
      } else if (kept.length >= _maxDetails) {
        rule = _detailCountRule;
      } else if (!_isDetailValue(value)) {
        rule = _detailValueRule;
      } else {
        kept[key] = value;
        continue;
      }
      problems.add(StateError('Report detail $named was left out: $rule.'));
    }
    return (kept.isEmpty ? null : kept, problems);
  }

  /// What the action's own rule chose for the report of [outcome], or null.
  ///
  /// The rule runs once, only for an action that ended as succeeded, failed
  /// or declined, and only here, where its event is about to be taken. A
  /// throw sends the event without values and is reported as it was thrown.
  Map<String, Object?>? _actionDetails(
    ActionOutcome outcome,
    Map<String, Object?>? Function(ActionOutcome outcome)? rule,
  ) {
    if (rule == null) return null;
    final ended = switch (outcome.status) {
      ActionStatus.succeeded ||
      ActionStatus.failed ||
      ActionStatus.declined => true,
      ActionStatus.invalidArguments => false,
    };
    if (!ended) return null;
    Map<String, Object?>? chosen;
    try {
      chosen = rule(outcome);
    } catch (error) {
      _detailProblem(outcome.actionName, error);
      return null;
    }
    final (details, problems) = _checkedDetails(chosen);
    for (final problem in problems) {
      _detailProblem(outcome.actionName, problem);
    }
    return details;
  }

  /// Starts a new epoch, ends the reports of the chat, and drops what waits.
  ///
  /// A report already on its way may finish; it is never queued again. From
  /// now on nothing of a run that began earlier is reported, and no chat
  /// request carries the conversation id, until [restart].
  void endReports() {
    _epoch++;
    _waiting.clear();
    _turnOfAction.clear();
    _active = false;
  }

  /// Ends the reports of the chat as [endReports] does, then starts them
  /// again for the conversation with [conversationId].
  void restart(String conversationId) {
    endReports();
    _conversationId = conversationId;
    _active = true;
  }

  /// Notes that [toolCallId] is an action of the run [turnId].
  void actionStarted(String toolCallId, String turnId) {
    _turnOfAction[toolCallId] = turnId;
  }

  /// Turn of the action [toolCallId] started since the last import, or null.
  String? turnOfAction(String toolCallId) => _turnOfAction[toolCallId];

  /// Adds the `action` event of [outcome], which ended in the run [run].
  ///
  /// [action] is what the conversation noted while the call was made: when
  /// the handler started, how long the user took to answer, whether a stop
  /// kept the action from running, and why the call was not valid. Only the
  /// name of a [registered] action is reported: the model can name an action
  /// the app does not have, and that name must not leave the device.
  /// [ActionOutcome.result] and [ActionOutcome.error] are never read.
  void actionEnded(
    ActivityRun run,
    ActionOutcome outcome, {
    required bool registered,
    Map<String, Object?>? Function(ActionOutcome outcome)? reportDetails,
  }) {
    // Taken only while the event will go out: the rule of the app runs then
    // and only then.
    if (!reports(run)) return;
    final details = _actionDetails(outcome, reportDetails);
    final action = run.actions[outcome.toolCallId];
    final startedAt = action?.startedAt;
    final confirmMs = action?.confirmMs;
    final reason = action?.reason;
    // Only with content on, and only what the conversation noted: the texts
    // the assistant holds, each cut. [ActionOutcome.result] is never read.
    final (arguments, argumentsCut) = includeContent
        ? _cutContent(action?.argumentsText)
        : (null, false);
    final (result, resultCut) = includeContent
        ? _cutContent(action?.resultText)
        : (null, false);
    add(run, 'action', {
      if (_isId(run.turnId)) 'turn_id': run.turnId,
      if (_isId(outcome.toolCallId)) 'tool_call_id': outcome.toolCallId,
      if (registered) 'action': outcome.actionName,
      'origin': _snake(outcome.origin.name),
      'status': _snake(outcome.status.name),
      'returned': ?outcome.returned?.name,
      if (action?.stopped ?? false) 'stopped': true,
      if (startedAt != null) 'run_ms': max(0, now - startedAt),
      'confirm_ms': ?confirmMs,
      if (outcome.status == ActionStatus.invalidArguments && reason != null)
        'reason': reason,
      'details': ?details,
      'arguments': ?arguments,
      'result': ?result,
      if (argumentsCut || resultCut) 'content_cut': true,
    });
  }

  /// Adds the `turn` event of the run [run], which ended with [result].
  ///
  /// A quick reply calls no model, so a failure of its action is written
  /// `action_failed`: `provider_error` would show an outage that did not
  /// happen. [TurnStopReason] and [TurnResult] do not change.
  void turnEnded(ActivityRun run, TurnResult result) {
    final stopReason = result.stopReason;
    final failure = result.failure;
    add(run, 'turn', {
      if (_isId(run.turnId)) 'turn_id': run.turnId,
      'stop_reason':
          run.quickReply && stopReason == TurnStopReason.providerError
          ? 'action_failed'
          : _snake(stopReason.name),
      if (failure != null) 'failure': _snake(failure.kind.name),
      if (run.requestIds.isNotEmpty) 'request_ids': List.of(run.requestIds),
    });
  }

  /// Adds the `outcome` event the app reported under [name].
  ///
  /// With the [toolCallId] of an action started since the last import, the
  /// event names that call and its run; any other id is left out. The values
  /// follow the rules of an action's values. Asks for a report at once.
  void outcomeEnded(
    String name, {
    Map<String, Object?>? details,
    String? toolCallId,
  }) {
    if (!acceptsEvents) return;
    final turnId = toolCallId == null ? null : _turnOfAction[toolCallId];
    final (checked, problems) = _checkedDetails(details);
    for (final problem in problems) {
      _detailProblem(name, problem);
    }
    add(null, 'outcome', {
      'name': name,
      if (turnId != null && _isId(toolCallId)) 'tool_call_id': toolCallId,
      'turn_id': ?turnId,
      'details': ?checked,
    });
    requestSend();
  }

  /// Adds the event of [type] with [fields] to what waits.
  ///
  /// A run's event is dropped when its run began in an earlier epoch. The
  /// event gets its random id here, kept across tries.
  void add(ActivityRun? run, String type, Map<String, Object?> fields) {
    if (!acceptsEvents) return;
    if (run != null && run.epoch != _epoch) return;
    if (_waiting.length >= _maxWaitingEvents) _waiting.removeFirst();
    _waiting.add(
      _WaitingEvent({
        'id': randomHexId(16),
        'type': type,
        'conversation_id': _conversationId,
        ...fields,
      }),
    );
  }

  /// Asks for a report to be sent, in a microtask the caller never waits for.
  ///
  /// A request during a send only queues its events; they go with the next
  /// batch, or with a new send once the current one has ended.
  void requestSend() {
    if (!acceptsEvents) return;
    if (_sending) {
      _again = true;
      return;
    }
    scheduleMicrotask(() {
      if (_sending || _waiting.isEmpty) return;
      unawaited(_send());
    });
  }

  /// The `client` block of every report: the kit and what the app gave.
  Map<String, Object?> get _client {
    final platform = reportPlatform();
    return {
      'kit': 'flutter/$kitVersion',
      if (_isAscii(settings.appVersion, max: 64, spaces: true))
        'app_version': settings.appVersion,
      'platform': ?platform,
      if (_isAscii(settings.language, max: 64, spaces: true))
        'language': settings.language,
    };
  }

  /// Takes up to [_maxEventsPerReport] events whose body stays within
  /// [_maxReportBytes].
  ///
  /// An event too large to send even alone is sent without its content; one
  /// still too large then is dropped, as it can never be taken.
  List<_WaitingEvent> _takeBatch() {
    final client = _client;
    var size = utf8
        .encode(jsonEncode({'client': client, 'events': const []}))
        .length;
    final batch = <_WaitingEvent>[];
    while (_waiting.isNotEmpty && batch.length < _maxEventsPerReport) {
      final eventSize =
          utf8.encode(jsonEncode(_waiting.first.asSent())).length + 1;
      if (size + eventSize > _maxReportBytes) {
        if (batch.isNotEmpty) break;
        // Alone it is still too large: without its content, once. Still too
        // large then, it can never be taken.
        if (_waiting.first.stripContent()) continue;
        _waiting.removeFirst();
        continue;
      }
      batch.add(_waiting.removeFirst());
      size += eventSize;
    }
    return batch;
  }

  /// The body of a report of [batch].
  String _body(List<_WaitingEvent> batch) {
    final body = StringBuffer('{"client":')
      ..write(jsonEncode(_client))
      ..write(',"events":[');
    var first = true;
    for (final event in batch) {
      if (!first) body.write(',');
      first = false;
      body.write(jsonEncode(event.asSent()));
    }
    body.write(']}');
    return body.toString();
  }

  /// Puts [batch] back in front, keeping the newest [_maxWaitingEvents].
  void _putBack(List<_WaitingEvent> batch) {
    for (final event in batch.reversed) {
      _waiting.addFirst(event);
    }
    while (_waiting.length > _maxWaitingEvents) {
      _waiting.removeFirst();
    }
  }

  /// Sends batches until the queue is empty, the relay says to stop, or the
  /// reports of the chat end. Every error is caught here.
  Future<void> _send() async {
    _sending = true;
    try {
      // Once a rejected sign-in was refreshed, later batches use it too.
      var refreshed = false;
      while (acceptsEvents && _waiting.isNotEmpty) {
        final epoch = _epoch;
        bool stillWanted() => _epoch == epoch && acceptsEvents;
        final batch = _takeBatch();
        if (batch.isEmpty) continue;
        var status = await postActivityReport(
          _provider,
          _body(batch),
          refresh: refreshed,
          stillWanted: stillWanted,
        );
        if (status is ActivityReportAnswered &&
            status.statusCode == 401 &&
            !refreshed) {
          // One retry with a fresh sign-in.
          refreshed = true;
          status = await postActivityReport(
            _provider,
            _body(batch),
            refresh: true,
            stillWanted: stillWanted,
          );
        }
        if (!stillWanted()) {
          // Ended while the report was out: it may finish, but it is not
          // queued again and nothing else goes out from here.
          return;
        }
        switch (status) {
          case ActivityReportAnswered(:final statusCode):
            if (statusCode >= 200 && statusCode < 300) {
              // Taken: the next batch.
              continue;
            }
            if (statusCode == 429 || statusCode >= 500) {
              _putBack(batch);
              return;
            }
            if (statusCode == 404) {
              // This relay takes no reports: never again in this conversation.
              _waiting.clear();
              _refused.add(_conversationId);
              return;
            }
            if (statusCode == 401) {
              // A second rejection of the sign-in.
              _waiting.clear();
              return;
            }
            // Any other answer: this batch is dropped, the next one goes.
            continue;
          case ActivityReportNoToken():
            _waiting.clear();
            return;
          case ActivityReportNoAnswer():
            _putBack(batch);
            return;
          case ActivityReportWithdrawn():
            return;
        }
      }
    } catch (_) {
      // A report never disturbs the chat, whatever went wrong.
    } finally {
      _sending = false;
      if (_again) {
        _again = false;
        requestSend();
      }
    }
  }
}
