import 'dart:convert';
import 'dart:io';

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';

import '../support/chat_harness.dart';

void main() {
  const userText = 'Look up item 7 and submit it';

  testWidgets('widget and send request bodies match aside from stream flags', (
    tester,
  ) async {
    final widgetChat = await pumpChat(
      tester,
      fixture: ChatFixture(responses: _scripts()),
    );
    addTearDown(widgetChat.controller!.dispose);
    await _typeAndSend(tester, userText);
    await _untilPhase(widgetChat.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();
    await tester.tap(find.text(ShikKitStrings.en.acceptLabel));
    await tester.pump();
    await _untilPhase(widgetChat.controller!, ChatPhase.idle);

    final coreProvider = ScriptedStreamingProvider(_scripts());
    final core = AgentConversation(
      provider: coreProvider,
      tools: _tools(),
      isAuthenticated: () => true,
      onConfirm: (_) async => true,
    );
    final result = await core.send(userText);

    expect(result.stopReason, TurnStopReason.completed);
    final widgetRequests = widgetChat.provider.requests;
    final coreRequests = coreProvider.requests;
    expect(widgetRequests, isNotEmpty);
    expect(
      widgetRequests.map(_requestSnapshot),
      coreRequests.map(_requestSnapshot),
    );

    // Real HTTP bodies are produced by the OpenAI provider. Replay each
    // captured request outside the test clock: completeStream is the widget
    // path, complete is send().
    for (var i = 0; i < widgetRequests.length; i++) {
      final streamed = await _httpBody(tester, widgetRequests[i], stream: true);
      final blocking = await _httpBody(tester, coreRequests[i], stream: false);
      expect(_withoutStreamFlags(streamed), _withoutStreamFlags(blocking));
      expect(streamed['stream'], isTrue);
      expect(streamed['stream_options'], {'include_usage': true});
      expect(blocking.containsKey('stream'), isFalse);
      expect(blocking.containsKey('stream_options'), isFalse);
    }
  });

  testWidgets('a quick reply and its state display make no provider calls', (
    tester,
  ) async {
    final chat = await pumpChat(
      tester,
      quickReplies: const [
        QuickReply(
          id: 'lookup',
          label: 'Look up',
          actionName: 'lookup_status',
          arguments: {'id': '7'},
        ),
      ],
    );
    addTearDown(chat.controller!.dispose);

    await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
    await _untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();

    expect(
      find.text(ShikKitStrings.en.actionDone('Lookup status')),
      findsOneWidget,
    );
    expect(chat.provider.requests, isEmpty);
  });

  testWidgets('the widget makes no network request of its own', (tester) async {
    final previous = HttpOverrides.current;
    final guard = _CountingHttpOverrides();
    HttpOverrides.global = guard;
    addTearDown(() => HttpOverrides.global = previous);

    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            chunks: ['Ready'],
            response: ModelResponse(content: 'Ready', finishReason: 'stop'),
          ),
        ],
      ),
    );
    addTearDown(chat.controller!.dispose);

    await _typeAndSend(tester, 'Hello');
    await _untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();

    expect(find.text('Ready'), findsOneWidget);
    expect(chat.provider.requests, hasLength(1));
    expect(guard.created, 0);
  });
}

List<ScriptedStreamResponse> _scripts() {
  return const [
    ScriptedStreamResponse(
      response: ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call-lookup',
            name: 'lookup_status',
            argumentsJson: '{"id":"7"}',
          ),
        ],
        finishReason: 'tool_calls',
      ),
    ),
    ScriptedStreamResponse(
      response: ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call-submit',
            name: 'submit_request',
            argumentsJson: '{"id":"7","note":"ready"}',
          ),
        ],
        finishReason: 'tool_calls',
      ),
    ),
    ScriptedStreamResponse(
      chunks: ['The item is ready and the request is filed.'],
      response: ModelResponse(
        content: 'The item is ready and the request is filed.',
        finishReason: 'stop',
      ),
    ),
  ];
}

AgentToolRegistry _tools() {
  return AgentToolRegistry()
    ..add(
      AgentTool(
        name: 'lookup_status',
        description: 'Look up the status of one item.',
        params: [ParamSpec.string('id', 'Item id.')],
        risk: Risk.read,
        handler: (args, _) => {'id': args['id'], 'status': 'ready'},
      ),
    )
    ..add(
      AgentTool(
        name: 'submit_request',
        description: 'Submit a request for one item.',
        params: [
          ParamSpec.string('id', 'Item id.'),
          ParamSpec.string('note', 'Note to attach.'),
        ],
        risk: Risk.critical,
        handler: (args, _) => {'submitted': true},
      ),
    );
}

Map<String, Object?> _requestSnapshot(ModelRequest request) {
  return {
    'system': request.system,
    'maxTokens': request.maxTokens,
    'tools': [for (final tool in request.tools) tool.toToolDefinition()],
    'history': [
      for (final message in request.history) _messageSnapshot(message),
    ],
  };
}

Map<String, Object?> _messageSnapshot(Message message) {
  return {
    'role': message.role.name,
    'content': message.content,
    'toolCallId': message.toolCallId,
    'toolCalls': [
      if (message.toolCalls != null)
        for (final call in message.toolCalls!)
          {'id': call.id, 'name': call.name, 'arguments': call.argumentsJson},
    ],
  };
}

/// Sends [request] through [OpenAiCompatibleProvider] and returns the JSON body.
///
/// [stream] selects `completeStream` or `complete`. The call runs on the real
/// clock because the provider's idle timeout does not elapse under the widget
/// test's fake async.
Future<Map<String, Object?>> _httpBody(
  WidgetTester tester,
  ModelRequest request, {
  required bool stream,
}) async {
  final captured = await tester.runAsync(() async {
    final bodies = <Map<String, Object?>>[];
    final provider = OpenAiCompatibleProvider(
      ProviderConfig(
        baseUrl: Uri.parse('https://example.test/v1'),
        model: 'parity-model',
        tokenProvider: () async => 'token',
      ),
      client: MockClient.streaming((httpRequest, bodyStream) async {
        final decoded = jsonDecode(utf8.decode(await bodyStream.toBytes()));
        if (decoded is! Map) {
          throw StateError('Provider request body must be a JSON object.');
        }
        bodies.add(Map<String, Object?>.from(decoded));
        final payload = stream ? _sseOk : _jsonOk;
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode(payload)),
          200,
        );
      }),
      warningSink: (_) {},
      timeout: const Duration(seconds: 2),
    );
    if (stream) {
      await provider.completeStream(request).drain<void>();
    } else {
      await provider.complete(request);
    }
    return bodies.single;
  });
  expect(captured, isNotNull);
  return captured!;
}

Map<String, Object?> _withoutStreamFlags(Map<String, Object?> body) {
  return Map<String, Object?>.from(body)
    ..remove('stream')
    ..remove('stream_options');
}

const _jsonOk =
    '{"choices":[{"message":{"role":"assistant","content":"ok"},"finish_reason":"stop"}]}';

const _sseOk =
    'data: {"choices":[{"delta":{"content":"ok"},"finish_reason":"stop"}]}\n\n'
    'data: [DONE]\n\n';

Future<void> _typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

Future<void> _untilPhase(
  AgentChatController controller,
  ChatPhase phase,
) async {
  for (var i = 0; i < 40 && controller.phase != phase; i++) {
    await (WidgetsBinding.instance as TestWidgetsFlutterBinding).pump(
      Duration.zero,
    );
  }
  expect(controller.phase, phase);
}

class _CountingHttpOverrides extends HttpOverrides {
  int created = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    created++;
    return super.createHttpClient(context);
  }
}
