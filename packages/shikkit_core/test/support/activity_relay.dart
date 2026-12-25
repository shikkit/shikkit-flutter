import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_core/src/activity/kit_version.dart';

import 'proxy_fixtures.dart';

/// Helpers of the activity report tests (CR-0037).
///
/// [ActivityRelay] is a fake relay: a `MockClient` behind a real proxy-mode
/// [OpenAiCompatibleProvider]. It answers chat requests from a script, takes
/// reports, and records every request.

/// Builds the answer to one chat request. The script of an `ActivityRelay`
/// holds these or fixed responses. An async one can hold the request until
/// the test lets it go.
typedef ActivityChatReply =
    FutureOr<http.Response> Function(http.Request request);

/// Start of the system text of the request that writes a summary.
const activitySummaryAsk = 'You keep the memory of a chat assistant';

/// The fake relay of the activity report tests.
class ActivityRelay {
  ActivityRelay({List<Object> chat = const [], this.onReport})
    : _chat = List.of(chat);

  /// A fixed answer, or a function that builds one.
  final List<Object> _chat;

  /// Answers a report request in place of the usual `202`.
  final Future<http.Response> Function(http.Request request)? onReport;

  /// Decoded report bodies, in the order they arrived.
  final List<Map<String, Object?>> reports = [];

  var _chats = 0;

  late final RecordingClient client = RecordingClient.handler(_answer);

  /// Chat requests, in order. The answer to the nth one names it `req-n`.
  List<RecordedRequest> get chatRequests => [
    for (final request in client.requests)
      if (request.url.path.endsWith('/chat/completions')) request,
  ];

  /// Report requests, in order.
  List<RecordedRequest> get reportRequests => [
    for (final request in client.requests)
      if (request.url.path.endsWith('/events')) request,
  ];

  /// Index of the first request that writes a summary, or -1.
  int get summaryRequestIndex => chatRequests.indexWhere(
    (request) => request.body.contains(activitySummaryAsk),
  );

  Future<http.Response> _answer(http.Request request) async {
    if (request.url.path.endsWith('/events')) {
      reports.add(jsonDecode(request.body) as Map<String, Object?>);
      final answer = onReport;
      return answer == null ? relayTaken() : answer(request);
    }
    final index = _chats++;
    final scripted = index < _chat.length ? _chat[index] : relayText('Done.');
    final reply = scripted is ActivityChatReply
        ? scripted(request)
        : scripted as http.Response;
    // Like the reference relay, every answer names its request.
    return _named(await reply, 'req-$index');
  }
}

http.Response _jsonBody(Object? body, int status, String type) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': type});

/// The answer of a relay that took a report.
http.Response relayTaken() => http.Response('', 202);

/// A completed reply with [text].
http.Response relayText(String text) => _jsonBody(
  {
    'choices': [
      {
        'finish_reason': 'stop',
        'message': {'content': text},
      },
    ],
  },
  200,
  'application/json',
);

/// A reply that asks for the action [name] with [arguments].
http.Response relayCall(
  String id,
  String name, [
  Map<String, Object?>? arguments,
]) {
  return _jsonBody(
    {
      'choices': [
        {
          'finish_reason': 'tool_calls',
          'message': {
            'tool_calls': [
              {
                'id': id,
                'type': 'function',
                'function': {
                  'name': name,
                  'arguments': jsonEncode(
                    arguments ?? const <String, Object?>{},
                  ),
                },
              },
            ],
          },
        },
      ],
    },
    200,
    'application/json',
  );
}

/// An error answer of the relay.
http.Response relayFailure(int status, String code) => _jsonBody(
  {
    'error': {'code': code, 'message': 'relay refusal'},
  },
  status,
  'application/json',
);

/// A streamed reply of [payloads], ended with `[DONE]`.
http.Response relaySse(List<Object?> payloads) => http.Response(
  [
    for (final payload in payloads) 'data: ${jsonEncode(payload)}\n\n',
    ...['data: [DONE]\n\n'],
  ].join(),
  200,
  headers: const {'content-type': 'text/event-stream'},
);

/// A streamed frame asking for the action [name] with no arguments.
Map<String, Object?> streamCall(String id, String name) => {
  'choices': [
    {
      'delta': {
        'tool_calls': [
          {
            'index': 0,
            'id': id,
            'function': {'name': name, 'arguments': '{}'},
          },
        ],
      },
      'finish_reason': 'tool_calls',
    },
  ],
};

/// A streamed frame with [text], finishing the reply.
Map<String, Object?> streamText(String text) => {
  'choices': [
    {
      'delta': {'content': text},
      'finish_reason': 'stop',
    },
  ],
};

/// A streamed frame in which the relay reports a fault.
Map<String, Object?> streamFailure() => {
  'error': {'code': 'server_error', 'message': 'down'},
};

http.Response _named(http.Response response, String id) => http.Response(
  response.body,
  response.statusCode,
  headers: {
    ...response.headers,
    if (!response.headers.containsKey('x-shikkit-request-id'))
      'x-shikkit-request-id': id,
  },
);

/// Lets the reporter send what waits: several turns of the event loop.
Future<void> settleReports() async {
  for (var i = 0; i < 40; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Listens to [stream] until it closes; [onEvent] sees the events so far.
Future<List<AgentEvent>> collectEvents(
  Stream<AgentEvent> stream, {
  void Function(List<AgentEvent> events)? onEvent,
}) async {
  final events = <AgentEvent>[];
  await for (final event in stream) {
    events.add(event);
    onEvent?.call(events);
  }
  return events;
}

/// Runs [run] in a zone that notes the duration of every timer created in
/// it, as the parent zone would have created that timer.
Future<T> countingTimers<T>(List<Duration> timers, Future<T> Function() run) {
  return runZoned(
    run,
    zoneSpecification: ZoneSpecification(
      createTimer:
          (
            Zone self,
            ZoneDelegate delegate, [
            Object? a,
            Object? b,
            Object? c,
          ]) => _createTimer(timers, self, a, b, c),
    ),
  );
}

/// The `createTimer` handler of [countingTimers].
///
/// Its parameters are optional and untyped because the handler's shape
/// changed in Dart 3.10: the zone that asked for the timer comes third, so
/// the duration and the callback move one place. Written this way the same
/// test compiles on Dart 3.8 and later.
Timer _createTimer(
  List<Duration> timers,
  Zone self,
  Object? a,
  Object? b,
  Object? c,
) {
  final moved = a is Zone;
  final duration = (moved ? b : a) as Duration;
  final callback = (moved ? c : b) as void Function();
  final parent = self.parent!;
  final bound = parent.bindCallbackGuarded(callback);
  timers.add(duration);
  return parent.createTimer(duration, bound);
}

final _hex32 = RegExp(r'^[0-9a-f]{32}$');

/// [events] with what differs from run to run replaced: the random ids, the
/// conversation id, and the measured times (each checked to be a count of
/// milliseconds). Anything else stays, so a wrong value is seen as it is.
List<Map<String, Object?>> normalisedEvents(
  Iterable<Map<String, Object?>> events,
  String conversationId,
) {
  return [
    for (final event in events)
      () {
        final copy = Map<String, Object?>.from(event);
        for (final (key, mark) in const [
          ('id', '<id>'),
          ('turn_id', '<turn>'),
        ]) {
          final value = copy[key];
          if (value is String && _hex32.hasMatch(value)) copy[key] = mark;
        }
        if (copy['conversation_id'] == conversationId) {
          copy['conversation_id'] = '<chat>';
        }
        for (final key in const ['age_ms', 'run_ms', 'confirm_ms']) {
          final value = copy[key];
          if (value is int && value >= 0) copy[key] = '<ms>';
        }
        return copy;
      }(),
  ];
}

List<Map<String, Object?>> _castEvents(Object? raw) =>
    (raw as List).cast<Map<String, Object?>>();

/// Every event of every report [relay] took.
List<Map<String, Object?>> eventsOf(ActivityRelay relay) => [
  for (final report in relay.reports) ..._castEvents(report['events']),
];

/// Value of the header [name] of [request], matched without regard to case.
String? headerOf(RecordedRequest request, String name) {
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
  }
  return null;
}

/// The `turn` events of every report [relay] took, in order.
List<Map<String, Object?>> turnEventsOf(ActivityRelay relay) => [
  for (final event in eventsOf(relay))
    if (event['type'] == 'turn') event,
];

/// The one report the relay took, or the test fails. Its `client` block is
/// checked on the way: the kit and the platform, and nothing else.
List<Map<String, Object?>> oneReport(ActivityRelay relay) {
  if (relay.reports.length != 1) {
    throw StateError(
      'Expected exactly one report, got ${relay.reports.length}.',
    );
  }
  final report = relay.reports.single;
  if (report.keys.toList().toString() != '[client, events]') {
    throw StateError('Unexpected report keys: ${report.keys}');
  }
  final client = report['client'] as Map<String, Object?>;
  if (client['kit'] != 'flutter/$kitVersion' ||
      !client.keys.toSet().containsAll(['kit', 'platform']) ||
      client.length != 2 ||
      !const [
        'android',
        'ios',
        'web',
        'macos',
        'windows',
        'linux',
      ].contains(client['platform'])) {
    throw StateError('Unexpected client block: $client');
  }
  return _castEvents(report['events']);
}

/// An expected event, as [normalisedEvents] shows one.
Map<String, Object?> expectedEvent(String type, Map<String, Object?> fields) =>
    {
      'id': '<id>',
      'type': type,
      'conversation_id': '<chat>',
      'age_ms': '<ms>',
      'turn_id': '<turn>',
      ...fields,
    };

/// An expected `action` event, without `action` when it is null.
Map<String, Object?> expectedAction(
  String call, {
  String? action = 'lookup',
  String origin = 'assistant',
  required String status,
  Map<String, Object?> more = const {},
}) => expectedEvent('action', {
  'tool_call_id': call,
  'action': ?action,
  'origin': origin,
  'status': status,
  ...more,
});

/// An expected `turn` event.
Map<String, Object?> expectedTurn(
  String stopReason, {
  List<String>? requestIds,
  Map<String, Object?> more = const {},
}) => expectedEvent('turn', {
  'stop_reason': stopReason,
  ...more,
  'request_ids': ?requestIds,
});

/// The messages of a history, as JSON that two histories can be compared by.
List<String> historyOf(AgentConversation conversation) => [
  for (final message in conversation.exportHistory())
    jsonEncode({
      'role': message.role.name,
      'content': message.content,
      'toolCallId': message.toolCallId,
      'toolCalls': [
        for (final call in message.toolCalls ?? const <ToolCall>[])
          {'id': call.id, 'name': call.name, 'arguments': call.argumentsJson},
      ],
    }),
];

/// A read-only action that answers with the status of its item.
AgentTool lookupTool({void Function()? onRun}) {
  return AgentTool(
    name: 'lookup',
    description: 'Look up the status of one item.',
    params: [ParamSpec.string('id', 'Item id.')],
    handler: (args, _) {
      onRun?.call();
      return {'id': args['id'], 'status': 'ready'};
    },
  );
}

/// An action that needs the user's confirmation.
AgentTool removeTool() {
  return AgentTool(
    name: 'remove',
    description: 'Remove one item.',
    params: const [],
    requiresConfirmation: true,
    handler: (args, _) => {'removed': true},
  );
}

/// An action whose handler throws. Its text must never reach a report.
AgentTool boomTool() {
  return AgentTool(
    name: 'boom',
    description: 'Always fails.',
    params: const [],
    handler: (args, _) => throw StateError('disk full at /home/me'),
  );
}

/// An action the app withholds, as [availableWhen] says.
AgentTool hiddenTool({FutureOr<bool> Function()? availableWhen}) {
  return AgentTool(
    name: 'hidden',
    description: 'Maybe not offered.',
    params: const [],
    availableWhen: availableWhen ?? () => false,
    handler: (args, _) => 'ran',
  );
}

List<AgentTool> standardTools() => [
  lookupTool(),
  removeTool(),
  boomTool(),
  hiddenTool(),
];

/// A proxy-mode configuration with a sign-in call.
ProviderConfig activityProxyConfig() => ProviderConfig.proxy(
  baseUrl: Uri.parse('https://relay.example/v1'),
  model: 'demo-model',
  tokenProvider: () async => 'user-token',
);

/// The kit's own provider in proxy mode, on the fake relay [relay].
OpenAiCompatibleProvider activityProxy(ActivityRelay relay) =>
    OpenAiCompatibleProvider(
      activityProxyConfig(),
      client: relay.client,
      warningSink: (_) {},
    );

/// A provider the app wrote itself around the kit's own.
final class HostProvider implements StreamingAgentProvider {
  HostProvider(this._inner);

  final StreamingAgentProvider _inner;

  @override
  Future<ModelResponse> complete(ModelRequest request) =>
      _inner.complete(request);

  @override
  Stream<ModelStreamEvent> completeStream(
    ModelRequest request, {
    Future<void>? abort,
  }) => _inner.completeStream(request, abort: abort);
}

/// A conversation on the fake relay. Reports are on unless [reports] is null.
AgentConversation reportConversation(
  ActivityRelay relay, {
  List<AgentTool>? tools,
  ActivityReports? reports = const ActivityReports(),
  AgentProvider? provider,
  bool signedIn = true,
  AgentLimits limits = const AgentLimits(),
  ConfirmationHandler? onConfirm,
  CostControls? costControls,
  UsageCallback? onUsage,
  BudgetGuard? budget,
}) {
  return AgentConversation(
    provider: provider ?? activityProxy(relay),
    tools: AgentToolRegistry()..addAll(tools ?? standardTools()),
    isAuthenticated: () async => signedIn,
    limits: limits,
    onConfirm: onConfirm,
    onUsage: onUsage,
    budget: budget,
    costControls: costControls,
    activityReports: reports,
  );
}

/// A reply that asks for the action [name] with [argumentsJson] exactly as
/// given: the text the model wrote, spacing and order included.
http.Response relayRawCall(String id, String name, String argumentsJson) {
  return _jsonBody(
    {
      'choices': [
        {
          'finish_reason': 'tool_calls',
          'message': {
            'tool_calls': [
              {
                'id': id,
                'type': 'function',
                'function': {'name': name, 'arguments': argumentsJson},
              },
            ],
          },
        },
      ],
    },
    200,
    'application/json',
  );
}

/// The kit's own provider in proxy mode on the fake relay [relay], with the
/// sign-in calls the test gives instead of a fixed token.
///
/// [tokenProvider] may wait, throw or answer an empty string. [refreshToken]
/// answers the retry after a rejected sign-in. With neither, the
/// configuration has no token call at all, as its chat requests show.
OpenAiCompatibleProvider activityProxyWith(
  ActivityRelay relay, {
  Future<String> Function()? tokenProvider,
  Future<String> Function()? refreshToken,
}) {
  return OpenAiCompatibleProvider(
    tokenProvider == null && refreshToken == null
        ? ProviderConfig(
            baseUrl: Uri.parse('https://relay.example/v1'),
            model: 'demo-model',
          )
        : ProviderConfig.proxy(
            baseUrl: Uri.parse('https://relay.example/v1'),
            model: 'demo-model',
            tokenProvider: tokenProvider ?? () async => 'user-token',
            refreshToken: refreshToken,
          ),
    client: relay.client,
    warningSink: (_) {},
  );
}

/// Runs [run] in a zone where every timer of [atLeast] or more fires at
/// once, as if its time had passed. Shorter timers are made as usual.
///
/// The report's own limit is ten seconds: a test of "no answer" fires it
/// here instead of waiting. Like [countingTimers], its handler takes
/// optional untyped parameters because its shape changed in Dart 3.10.
Future<T> firingTimers<T>(
  Future<T> Function() run, {
  required Duration atLeast,
}) {
  return runZoned(
    run,
    zoneSpecification: ZoneSpecification(
      createTimer:
          (
            Zone self,
            ZoneDelegate delegate, [
            Object? a,
            Object? b,
            Object? c,
          ]) => _fireAtOnce(atLeast, self, a, b, c),
    ),
  );
}

/// The `createTimer` handler of [firingTimers], shaped like the one of
/// [countingTimers].
Timer _fireAtOnce(
  Duration atLeast,
  Zone self,
  Object? a,
  Object? b,
  Object? c,
) {
  final moved = a is Zone;
  final duration = (moved ? b : a) as Duration;
  final callback = (moved ? c : b) as void Function();
  final parent = self.parent!;
  final bound = parent.bindCallbackGuarded(callback);
  return parent.createTimer(
    duration >= atLeast ? Duration.zero : duration,
    bound,
  );
}
