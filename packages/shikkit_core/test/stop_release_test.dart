@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

/// How long a stopped run may take to end and let the next one be answered.
///
/// A stopped run that waits for its provider to close never ends, so any
/// generous limit tells the two apart.
const Duration _limit = Duration(seconds: 5);

/// Stop ends a streamed run without waiting for the provider to close.
///
/// The first group uses the real [OpenAiCompatibleProvider] with its default
/// HTTP client against a local server: a scripted provider closes cleanly on
/// cancel and cannot show a run that stays open after Stop. The second group
/// covers a provider whose cancel never succeeds.
void main() {
  group('with the real provider and its default client', () {
    test('stopped while reply text is streaming', () async {
      final conversation = await _conversation((index, response) {
        if (index == 0) {
          _holdOpen(response, [
            _delta({'content': 'Par'}),
            _delta({'content': 'tial'}),
          ]);
          return;
        }
        _answer(response, 'Second answer');
      });

      await _expectStopReleases(
        conversation,
        ready: (events) =>
            _saw(events, () => events.whereType<TextDelta>().length == 2),
      );
    });

    test('stopped before the server answers', () async {
      final arrived = Completer<void>();
      final conversation = await _conversation((index, response) {
        if (index == 0) {
          // Receives the request and never answers it.
          arrived.complete();
          return;
        }
        _answer(response, 'Second answer');
      });

      await _expectStopReleases(conversation, ready: (_) => arrived.future);
    });

    test('stopped while the access token is still pending', () async {
      final token = Completer<String>();
      var tokenCalls = 0;
      final conversation = await _conversation(
        (index, response) => _answer(response, 'Second answer'),
        tokenProvider: () =>
            ++tokenCalls == 1 ? token.future : Future<String>.value('ok'),
      );

      await _expectStopReleases(
        conversation,
        ready: (_) => _saw(const [], () => tokenCalls == 1),
        // The stopped run ended while the token it asked for was still on
        // its way. Let that request unwind too: it raises nothing.
        thenRelease: () {
          token.complete('late-token');
          return pumpEventQueue();
        },
      );
    });

    test('an action already started finishes, once', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      var runs = 0;
      final conversation = await _conversation(
        (index, response) {
          if (index == 0) return _answerWithToolCall(response);
          return _answer(response, 'Second answer');
        },
        tools: AgentToolRegistry()
          ..add(
            AgentTool(
              name: 'slow_action',
              description: 'Runs slowly.',
              params: [ParamSpec.string('id', 'Item id.')],
              handler: (args, _) async {
                runs++;
                started.complete();
                await release.future;
                return {'ok': true};
              },
            ),
          ),
      );

      final token = TurnCancellation();
      final events = <AgentEvent>[];
      final zoneErrors = <Object>[];
      Object? problem;
      await runZonedGuarded(() async {
        final done = conversation
            .sendStream('first', cancellation: token)
            .listen(events.add)
            .asFuture<void>();
        problem = await _outcome(
          () => started.future,
          'the action never started',
        );
        token.cancel();
        release.complete();
        problem ??= await _outcome(() => done, 'the stopped run did not end');
      }, (error, stackTrace) => zoneErrors.add(error));

      expect(zoneErrors, isEmpty);
      expect(problem, isNull);
      expect(runs, 1);
      final outcome = events.whereType<ActionFinished>().single.outcome;
      expect(outcome.status, ActionStatus.succeeded);
      expect(outcome.result, {'ok': true});
      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.cancelled,
      );
    });
  });

  group('with a provider whose cancel does not succeed', () {
    for (final mode in _BadCancel.values) {
      test('cancel ${mode.label}', () async {
        final conversation = AgentConversation(
          provider: _BadCancelProvider(mode),
          tools: AgentToolRegistry(),
          isAuthenticated: () => true,
        );

        await _expectStopReleases(
          conversation,
          ready: (events) =>
              _saw(events, () => events.whereType<TextDelta>().isNotEmpty),
        );
      });
    }
  });
}

/// A conversation on the real provider, served by a local endpoint that
/// answers each request through [answer] in order.
Future<AgentConversation> _conversation(
  FutureOr<void> Function(int index, HttpResponse response) answer, {
  Future<String> Function()? tokenProvider,
  AgentToolRegistry? tools,
}) async {
  final endpoint = await _Endpoint.start(answer);
  addTearDown(endpoint.close);
  return AgentConversation(
    provider: OpenAiCompatibleProvider(
      ProviderConfig.proxy(
        baseUrl: endpoint.base,
        model: 'demo-model',
        tokenProvider: tokenProvider ?? () async => 'test-token',
      ),
    ),
    tools: tools ?? AgentToolRegistry(),
    isAuthenticated: () => true,
  );
}

/// Stops the first run on [conversation] once [ready] holds, and checks what
/// a stopped run must keep: it ends at once as cancelled, nothing reaches the
/// surrounding zone as an unhandled error, and the next message is answered.
///
/// [thenRelease], when given, runs inside the same zone once both runs ended,
/// before the zone's errors are read.
///
/// The runs happen in a guarded zone, which is an error zone: an error thrown
/// there never reaches the code awaiting it, only the zone's own handler. So
/// the zone's body records what went wrong instead of throwing, and every
/// check runs after it returns.
Future<void> _expectStopReleases(
  AgentConversation conversation, {
  required Future<void> Function(List<AgentEvent> events) ready,
  FutureOr<void> Function()? thenRelease,
}) async {
  final token = TurnCancellation();
  final events = <AgentEvent>[];
  final zoneErrors = <Object>[];
  List<AgentEvent>? second;
  Object? stopProblem;
  Object? answerProblem;
  await runZonedGuarded(() async {
    final done = conversation
        .sendStream('first', cancellation: token)
        .listen(events.add)
        .asFuture<void>();
    stopProblem = await _outcome(
      () => ready(events),
      'the first run never reached its stop point',
    );
    if (stopProblem != null) return;
    token.cancel();
    stopProblem = await _outcome(() => done, 'the stopped run did not end');
    if (stopProblem != null) return;
    answerProblem = await _outcome(() async {
      second = await conversation.sendStream('second').toList();
    }, 'the message sent after Stop was not answered');
    await thenRelease?.call();
  }, (error, stackTrace) => zoneErrors.add(error));

  expect(zoneErrors, isEmpty);
  expect(stopProblem, isNull);
  expect(answerProblem, isNull);
  expect(
    events.whereType<TurnFinished>().single.result.stopReason,
    TurnStopReason.cancelled,
  );
  expect(
    second!.whereType<TurnFinished>().single.result.stopReason,
    TurnStopReason.completed,
  );
  expect(second!.whereType<TextDelta>().map((event) => event.text), [
    'Second answer',
  ]);
}

/// Awaits [step] and returns what went wrong, or null when it ended in time.
///
/// A step that outlives [_limit] reads as "[what] within [_limit]"; any other
/// error is returned as it is. Nothing is thrown.
Future<Object?> _outcome(Future<void> Function() step, String what) async {
  try {
    await step().timeout(_limit);
    return null;
  } on TimeoutException catch (error) {
    return '$what within $_limit ($error)';
  } on Object catch (error) {
    return error;
  }
}

/// Completes once [holds] is true, or throws: the run never got there.
Future<void> _saw(List<AgentEvent> events, bool Function() holds) async {
  for (var i = 0; i < 500 && !holds(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  if (!holds()) throw StateError('the first run never reached the stop point');
}

// --- A local OpenAI-compatible endpoint ------------------------------------

/// A local endpoint that answers each request through [answer], in order.
class _Endpoint {
  _Endpoint._serve(this._server);

  final HttpServer _server;

  late final Uri base = Uri.parse('http://127.0.0.1:${_server.port}/v1');

  static Future<_Endpoint> start(
    FutureOr<void> Function(int index, HttpResponse response) answer,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var index = 0;
    server.listen((request) {
      final current = index++;
      unawaited(
        request.drain<void>().then((_) async {
          try {
            await answer(current, request.response);
          } on Object {
            // The client stopped the request, so writing to it fails.
          }
        }),
      );
    });
    return _Endpoint._serve(server);
  }

  Future<void> close() => _server.close(force: true);
}

String _delta(Object? delta, {String? finishReason}) {
  return 'data: ${jsonEncode({
    'choices': [
      {'delta': delta, 'finish_reason': ?finishReason},
    ],
  })}\n\n';
}

const _done = 'data: [DONE]\n\n';

void _startStream(HttpResponse response) {
  response
    // Unbuffered, so a reply that stays open still sends what it wrote. A
    // buffered one sends only its headers until it closes.
    ..bufferOutput = false
    ..statusCode = HttpStatus.ok
    ..headers.set('Content-Type', 'text/event-stream');
}

/// Sends [frames], then keeps the reply open without another byte.
void _holdOpen(HttpResponse response, List<String> frames) {
  _startStream(response);
  for (final frame in frames) {
    response.write(frame);
  }
  unawaited(response.flush().then((_) {}, onError: (Object _) {}));
}

/// One complete reply of [text].
Future<void> _answer(HttpResponse response, String text) async {
  _startStream(response);
  response.write(_delta({'content': text}));
  response.write(_delta({}, finishReason: 'stop'));
  response.write(_done);
  return response.close();
}

/// One complete reply that asks for `slow_action`.
Future<void> _answerWithToolCall(HttpResponse response) {
  _startStream(response);
  response.write(
    _delta({
      'tool_calls': [
        {
          'index': 0,
          'id': 'call-1',
          'function': {'name': 'slow_action', 'arguments': '{"id":"1"}'},
        },
      ],
    }, finishReason: 'tool_calls'),
  );
  response.write(_done);
  return response.close();
}

// --- A provider whose cancel does not succeed ------------------------------

enum _BadCancel {
  neverCompletes('never completes'),
  fails('fails');

  const _BadCancel(this.label);

  /// How the cancel ends, for the test name.
  final String label;
}

/// Streams one text delta, then stays open. Cancelling the first stream ends
/// as [mode] says: it never completes, or it fails. Later streams answer with
/// a complete reply, so the run after the stopped one can be checked.
class _BadCancelProvider implements AgentProvider, StreamingAgentProvider {
  _BadCancelProvider(this.mode);

  final _BadCancel mode;

  var _calls = 0;

  static const _reply = ModelCompleted(
    ModelResponse(content: 'Second answer', finishReason: 'stop'),
  );

  @override
  Future<ModelResponse> complete(ModelRequest request) async => _reply.response;

  @override
  Stream<ModelStreamEvent> completeStream(
    ModelRequest request, {
    Future<void>? abort,
  }) {
    if (_calls++ > 0) {
      return Stream<ModelStreamEvent>.fromIterable([
        const ModelTextDelta('Second answer'),
        _reply,
      ]);
    }
    final controller = StreamController<ModelStreamEvent>();
    controller.onListen = () => controller.add(const ModelTextDelta('Part'));
    controller.onCancel = switch (mode) {
      _BadCancel.neverCompletes => () => Completer<void>().future,
      _BadCancel.fails => () async => throw StateError('close failed'),
    };
    return controller.stream;
  }
}
