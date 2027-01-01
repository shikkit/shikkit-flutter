import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';

/// Fake relay of the chat package's activity report tests (CR-0037).
///
/// A `MockClient` behind the kit's own provider in proxy mode, so a
/// conversation on it sends activity reports. It answers chat requests from
/// a script, as streams, takes reports, and records every report body.
class FakeRelay {
  FakeRelay({List<Object> chat = const []}) : _chat = List.of(chat);

  /// Answers to the chat requests, in order: a [relayText] or a [relayCall]
  /// reply, or a function that builds or holds one. A request past the
  /// script gets a short text reply.
  final List<Object> _chat;

  /// Answers a report in place of the usual `202`. May wait.
  Future<http.Response> Function()? onReport;

  /// Answers `GET {base}/allowances` in place of the default list. May wait.
  Future<http.Response> Function()? onAllowances;

  /// The list the default `/allowances` answer carries.
  List<String> actionsOff = const [];

  /// The `usage` object the default `/allowances` answer carries, if any.
  Map<String, Object?>? usage;

  /// Every `/allowances` request received, in order.
  final List<http.Request> allowanceRequests = [];

  /// Number of `/allowances` requests received.
  int get allowanceReads => allowanceRequests.length;

  /// Every chat request received, in order.
  final List<http.Request> chatRequests = [];

  /// A `404` answer for `/allowances`, for a relay without the list.
  Future<http.Response> Function() get notFoundAllowances =>
      () async => http.Response('', 404);

  /// The sign-in call of every chat request and report. A test may replace
  /// it to wait or to throw.
  Future<String> Function() signIn = () async => 'user-token';

  /// Decoded report bodies, in the order they arrived.
  final List<Map<String, Object?>> reports = [];

  var _chats = 0;

  late final http.Client client = MockClient(_answer);

  /// The kit's provider in proxy mode on this relay.
  OpenAiCompatibleProvider get provider => OpenAiCompatibleProvider(
    ProviderConfig.proxy(
      baseUrl: Uri.parse('https://relay.example/v1'),
      model: 'demo-model',
      tokenProvider: () => signIn(),
    ),
    client: client,
    warningSink: (_) {},
  );

  /// Every event of every report that arrived, in order.
  List<Map<String, Object?>> get events => [
    for (final report in reports)
      ...(report['events'] as List).cast<Map<String, Object?>>(),
  ];

  /// The `type` of every event that arrived, in order.
  List<String> get types => [
    for (final event in events) event['type'] as String,
  ];

  /// The conversation ids the events that arrived name.
  Set<String?> get conversationIds => {
    for (final event in events) event['conversation_id'] as String?,
  };

  Future<http.Response> _answer(http.Request request) async {
    if (request.url.path.endsWith('/events')) {
      reports.add(jsonDecode(request.body) as Map<String, Object?>);
      final answer = onReport;
      return answer == null ? http.Response('', 202) : await answer();
    }
    if (request.url.path.endsWith('/allowances')) {
      allowanceRequests.add(request);
      final answer = onAllowances;
      if (answer != null) return answer();
      return http.Response(
        jsonEncode({
          'actions_off': actionsOff,
          if (usage != null) 'usage': usage,
        }),
        200,
        headers: const {'content-type': 'application/json'},
      );
    }
    chatRequests.add(request);
    final index = _chats++;
    final scripted = index < _chat.length ? _chat[index] : relayText('Done.');
    if (scripted is FutureOr<http.Response> Function()) return scripted();
    return scripted as http.Response;
  }
}

http.Response _stream(Iterable<Object?> frames) => http.Response(
  [
    for (final frame in frames) 'data: ${jsonEncode(frame)}\n\n',
    'data: [DONE]\n\n',
  ].join(),
  200,
  headers: const {'content-type': 'text/event-stream'},
);

/// A streamed reply that ends with [text].
http.Response relayText(String text) => _stream([
  {
    'choices': [
      {
        'delta': {'content': text},
        'finish_reason': 'stop',
      },
    ],
  },
]);

/// A streamed reply that asks for the action [name] with [arguments], and
/// ends there.
http.Response relayCall(
  String id,
  String name, [
  Map<String, Object?> arguments = const {},
]) => _stream([
  {
    'choices': [
      {
        'delta': {
          'tool_calls': [
            {
              'index': 0,
              'id': id,
              'function': {'name': name, 'arguments': jsonEncode(arguments)},
            },
          ],
        },
        'finish_reason': 'tool_calls',
      },
    ],
  },
]);

/// The read-only action the chat package's tests share: it answers with the
/// status of its item.
AgentTool lookupStatusTool() => AgentTool(
  name: 'lookup_status',
  description: 'Look up the status of one item.',
  params: [ParamSpec.string('id', 'Item id.')],
  risk: Risk.read,
  handler: (args, _) => {'id': args['id'], 'status': 'ready'},
);

/// A quick reply that runs [lookupStatusTool].
const lookupReply = QuickReply(
  id: 'lookup',
  label: 'Look up',
  actionName: 'lookup_status',
  arguments: {'id': '42'},
);

/// A signed-in conversation on [relay] with [tools], activity reports on.
AgentConversation relayConversation(
  FakeRelay relay, {
  List<AgentTool>? tools,
  bool signedIn = true,
  bool relaySwitchesActions = false,
  CostControls? costControls,
}) {
  return AgentConversation(
    provider: relay.provider,
    tools: AgentToolRegistry()..addAll(tools ?? [lookupStatusTool()]),
    isAuthenticated: () => signedIn,
    activityReports: const ActivityReports(),
    relaySwitchesActions: relaySwitchesActions,
    costControls: costControls,
  );
}
