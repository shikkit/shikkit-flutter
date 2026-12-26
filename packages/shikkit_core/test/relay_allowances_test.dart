import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
// ignore: implementation_imports
import 'package:shikkit_core/src/allowances/relay_allowances.dart';
// ignore: implementation_imports
import 'package:shikkit_core/src/loop/agent_conversation.dart'
    show actionAvailabilityNeedsCheck, endConversationActivityReports;
// ignore: implementation_imports
import 'package:shikkit_core/src/provider/openai_compatible_provider.dart';
import 'package:test/test.dart';

import 'support/proxy_fixtures.dart';
import 'support/scripted_provider.dart';

const _base = 'https://relay.example/base/v1';

class _Seen {
  _Seen(this.method, this.url, this.headers, this.bodyBytes);

  final String method;
  final Uri url;
  final Map<String, String> headers;
  final List<int> bodyBytes;

  String get body => utf8.decode(bodyBytes, allowMalformed: true);

  String? header(String name) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
    }
    return null;
  }
}

class _Client extends http.BaseClient {
  _Client(this.handler);

  final FutureOr<http.StreamedResponse> Function(_Seen seen, int index) handler;
  final List<_Seen> seen = [];
  var _index = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bytes = await request.finalize().toBytes();
    final record = _Seen(
      request.method,
      request.url,
      Map<String, String>.from(request.headers),
      bytes,
    );
    seen.add(record);
    return handler(record, _index++);
  }
}

http.StreamedResponse _answer(
  int status,
  String body, {
  Map<String, String> headers = const {'content-type': 'application/json'},
}) {
  return http.StreamedResponse(
    Stream.value(utf8.encode(body)),
    status,
    headers: headers,
  );
}

http.Response _okList(
  List<String> off, {
  Map<String, Object?> extra = const {},
}) {
  return http.Response(
    jsonEncode({'actions_off': off, ...extra}),
    200,
    headers: const {'content-type': 'application/json'},
  );
}

http.StreamedResponse _fromResponse(http.Response response) {
  return http.StreamedResponse(
    Stream.value(response.bodyBytes),
    response.statusCode,
    headers: response.headers,
  );
}

http.StreamedResponse _sseText(String text) {
  return _answer(
    200,
    [
      'data: ${jsonEncode({
        'choices': [
          {
            'delta': {'content': text},
            'finish_reason': 'stop',
          },
        ],
      })}\n\n',
      'data: [DONE]\n\n',
    ].join(),
    headers: const {'content-type': 'text/event-stream'},
  );
}

http.StreamedResponse _sseCall(
  String id,
  String name, [
  Map<String, Object?> arguments = const {},
]) {
  return _answer(
    200,
    [
      'data: ${jsonEncode({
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
      })}\n\n',
      'data: [DONE]\n\n',
    ].join(),
    headers: const {'content-type': 'text/event-stream'},
  );
}

OpenAiCompatibleProvider _provider(
  _Client client, {
  Future<String> Function()? token,
  Future<String> Function()? refreshToken,
  Map<String, String>? headers,
}) {
  return OpenAiCompatibleProvider(
    ProviderConfig(
      baseUrl: Uri.parse(_base),
      model: 'demo-model',
      tokenProvider: token ?? () async => 'user-token',
      refreshToken: refreshToken,
      headers: headers,
    ),
    client: client,
    warningSink: (_) {},
  );
}

AgentTool _tool(
  String name, {
  FutureOr<bool> Function()? availableWhen,
  bool needsConfirmation = false,
  FutureOr<Object?> Function(Map<String, Object?>, ActionContext)? handler,
}) {
  return AgentTool(
    name: name,
    description: 'Action $name',
    params: const [],
    risk: Risk.read,
    requiresConfirmation: needsConfirmation,
    availableWhen: availableWhen,
    handler: handler ?? (_, _) => 'done',
  );
}

AgentConversation _conversation(
  OpenAiCompatibleProvider provider,
  List<AgentTool> tools, {
  Future<bool> Function(ConfirmationRequest)? onConfirm,
  CostControls? costControls,
  ActivityReports? activityReports,
  bool relaySwitchesActions = true,
}) {
  return AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()..addAll(tools),
    isAuthenticated: () => true,
    onConfirm: onConfirm,
    costControls: costControls,
    activityReports: activityReports,
    relaySwitchesActions: relaySwitchesActions,
  );
}

void main() {
  late DateTime now;
  final originalFresh = relayAllowancesFreshFor;
  final originalBudget = relayAllowancesReadBudget;
  final originalFailure = relayAllowancesFailureWait;
  final originalClock = relayAllowancesClock;

  setUp(() {
    now = DateTime.utc(2026, 12, 26, 12);
    relayAllowancesFreshFor = const Duration(milliseconds: 100);
    relayAllowancesReadBudget = const Duration(milliseconds: 100);
    relayAllowancesFailureWait = const Duration(milliseconds: 100);
    relayAllowancesClock = () => now;
  });

  tearDown(() {
    relayAllowancesFreshFor = originalFresh;
    relayAllowancesReadBudget = originalBudget;
    relayAllowancesFailureWait = originalFailure;
    relayAllowancesClock = originalClock;
  });

  group('getAllowances', () {
    test(
      'sends GET {base}/allowances with the chat headers and no body',
      () async {
        final client = _Client(
          (seen, _) => _answer(
            200,
            jsonEncode({
              'actions_off': ['a'],
            }),
          ),
        );
        final provider = _provider(
          client,
          token: () async => 'tok-1',
          headers: const {
            'X-Custom': 'yes',
            'Content-Type': 'application/json',
          },
        );

        final answer = await getAllowances(provider, refresh: false);

        expect(answer, isA<AllowanceListAnswered>());
        final answered = answer as AllowanceListAnswered;
        expect(answered.statusCode, 200);
        expect(jsonDecode(answered.body), {
          'actions_off': ['a'],
        });
        final request = client.seen.single;
        expect(request.method, 'GET');
        expect(request.url.toString(), '$_base/allowances');
        expect(request.header('authorization'), 'Bearer tok-1');
        expect(request.header('x-custom'), 'yes');
        expect(request.bodyBytes, isEmpty);
        expect(request.header('x-shikkit-conversation-id'), isNull);
      },
    );

    test(
      'answers no sign-in when the token call throws or gives nothing',
      () async {
        final throwing = _provider(
          _Client((seen, _) => _answer(200, '{}')),
          token: () async => throw StateError('no token'),
        );
        expect(
          await getAllowances(throwing, refresh: false),
          isA<AllowanceListNoToken>(),
        );

        final empty = _provider(
          _Client((seen, _) => _answer(200, '{}')),
          token: () async => '',
        );
        expect(
          await getAllowances(empty, refresh: false),
          isA<AllowanceListNoToken>(),
        );
      },
    );

    test('answers no answer on a transport error', () async {
      final provider = _provider(
        _Client((seen, _) => throw http.ClientException('down')),
      );
      expect(
        await getAllowances(provider, refresh: false),
        isA<AllowanceListNoAnswer>(),
      );
    });

    test('answers too large over 64 KB while the body arrives', () async {
      final big = 'x' * (64 * 1024 + 1);
      final provider = _provider(_Client((seen, _) => _answer(200, big)));
      expect(
        await getAllowances(provider, refresh: false),
        isA<AllowanceListTooLarge>(),
      );
    });

    test(
      'abort wins over a hanging send and cancels a late response stream',
      () async {
        final sendCompleter = Completer<http.StreamedResponse>();
        final client = _Client((seen, _) => sendCompleter.future);
        final provider = _provider(client);
        final abort = Completer<void>();
        final pending = getAllowances(
          provider,
          refresh: false,
          abort: abort.future,
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        abort.complete();
        expect(
          await pending.timeout(const Duration(seconds: 1)),
          isA<AllowanceListNoAnswer>(),
        );

        final bodyController = StreamController<List<int>>();
        var canceled = false;
        bodyController.onCancel = () {
          canceled = true;
        };
        sendCompleter.complete(
          http.StreamedResponse(bodyController.stream, 200),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(canceled, isTrue);
        await bodyController.close();
      },
    );

    test('abort wins over a hanging body read', () async {
      final bodyController = StreamController<List<int>>();
      final client = _Client(
        (seen, _) => http.StreamedResponse(bodyController.stream, 200),
      );
      final provider = _provider(client);
      final abort = Completer<void>();
      final pending = getAllowances(
        provider,
        refresh: false,
        abort: abort.future,
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      abort.complete();
      expect(
        await pending.timeout(const Duration(seconds: 1)),
        isA<AllowanceListNoAnswer>(),
      );
      await bodyController.close();
    });
  });

  group('reader', () {
    late _Client client;
    late List<CostDiagnostic> diagnostics;
    late List<Object Function()> answers;

    RelayAllowances newReader([OpenAiCompatibleProvider? provider]) {
      client = _Client((seen, index) {
        final answer = answers.removeAt(0)();
        return answer is http.Response
            ? _fromResponse(answer)
            : answer as http.StreamedResponse;
      });
      diagnostics = [];
      return RelayAllowances(
        provider: provider ?? _provider(client),
        onDiagnostic: diagnostics.add,
      );
    }

    Future<void> read(RelayAllowances reader) async {
      final pending = reader.readIfDue();
      if (pending != null) await pending;
    }

    test(
      '200 replaces the list, ignores unknown names and fields, and tells listeners',
      () async {
        answers = [
          () => _okList(
            ['submit_order', 'unknown_action'],
            extra: {'extra': true},
          ),
        ];
        final reader = newReader();
        var changes = 0;
        final sub = reader.changes.listen((_) => changes++);
        await read(reader);
        await Future<void>.delayed(Duration.zero);

        expect(reader.allows('submit_order'), isFalse);
        expect(reader.allows('lookup_status'), isTrue);
        expect(changes, 1);
        expect(diagnostics, isEmpty);
        await sub.cancel();
      },
    );

    test(
      '503 assistant_disabled switches everything off and is not reported',
      () async {
        answers = [
          () => proxyError(
            status: 503,
            code: 'assistant_disabled',
            message: 'Assistant disabled',
          ),
          () => _okList([]),
        ];
        final reader = newReader();
        await read(reader);
        expect(reader.allows('lookup_status'), isFalse);
        expect(diagnostics, isEmpty);

        now = now.add(relayAllowancesFailureWait);
        await read(reader);
        expect(reader.allows('lookup_status'), isTrue);
        expect(diagnostics, isEmpty);
      },
    );

    test(
      '404 drops the list and all-off, ends reading, notifies and reports once',
      () async {
        answers = [
          () => proxyError(
            status: 503,
            code: 'assistant_disabled',
            message: 'Assistant disabled',
          ),
          () => _answer(404, ''),
          () => _okList(['lookup_status']),
        ];
        final reader = newReader();
        await read(reader);
        expect(reader.allows('lookup_status'), isFalse);

        now = now.add(relayAllowancesFailureWait);
        var changes = 0;
        final sub = reader.changes.listen((_) => changes++);
        await read(reader);
        await Future<void>.delayed(Duration.zero);

        expect(reader.allows('lookup_status'), isTrue);
        expect(reader.state.notOffered, isTrue);
        expect(changes, 1);
        expect(
          diagnostics.whereType<AvailabilityFailed>().map((d) => d.toolName),
          ['allowances'],
        );
        expect(diagnostics, hasLength(1));

        now = now.add(const Duration(days: 1));
        expect(reader.readIfDue(), isNull);
        expect(client.seen, hasLength(2));

        reader.drop();
        final next = reader.readIfDue();
        expect(next, isNotNull);
        await next;
        expect(reader.allows('lookup_status'), isFalse);
        expect(client.seen, hasLength(3));
        await sub.cancel();
      },
    );

    test('a list then 404 clears the list too', () async {
      answers = [
        () => _okList(['lookup_status']),
        () => _answer(404, ''),
      ];
      final reader = newReader();
      await read(reader);
      expect(reader.allows('lookup_status'), isFalse);

      now = now.add(relayAllowancesFreshFor);
      await read(reader);
      expect(reader.allows('lookup_status'), isTrue);
      expect(reader.state.notOffered, isTrue);
      expect(diagnostics, hasLength(1));
    });

    test('401 once is retried with a fresh token and 200 succeeds', () async {
      var tokens = 0;
      final provider = _provider(
        _Client((seen, index) {
          return _fromResponse(
            index == 0
                ? proxyError(
                    status: 401,
                    code: 'unauthenticated',
                    message: 'no',
                  )
                : _okList(['lookup_status']),
          );
        }),
        token: () async {
          tokens++;
          return 'first';
        },
        refreshToken: () async {
          tokens++;
          return 'fresh';
        },
      );
      answers = [];
      final reader = RelayAllowances(provider: provider);
      await read(reader);
      expect(reader.allows('lookup_status'), isFalse);
      expect(tokens, 2);
      expect(reader.state.failedAt, isNull);
    });

    test('401 twice keeps the old list and reports the status once', () async {
      var request = 0;
      final provider = _provider(
        _Client((seen, index) {
          request++;
          return _fromResponse(
            proxyError(status: 401, code: 'unauthenticated', message: 'no'),
          );
        }),
      );
      final diagnostics = <CostDiagnostic>[];
      final reader = RelayAllowances(
        provider: provider,
        onDiagnostic: diagnostics.add,
      );
      answers = [];
      await read(reader);
      expect(request, 2);
      expect(
        diagnostics.whereType<AvailabilityFailed>().single.error.toString(),
        contains('401'),
      );
    });

    for (final status in [429, 500, 503]) {
      test('$status keeps the old list and reports once', () async {
        answers = [
          () => _okList(['lookup_status']),
          () => proxyError(status: status, code: 'other', message: 'nope'),
        ];
        final reader = newReader();
        await read(reader);
        now = now.add(relayAllowancesFreshFor);
        await read(reader);
        expect(reader.allows('lookup_status'), isFalse);
        expect(diagnostics.whereType<AvailabilityFailed>(), hasLength(1));
        expect(
          diagnostics.whereType<AvailabilityFailed>().single.error.toString(),
          contains('$status'),
        );
      });
    }

    test(
      'transport error, hanging answer and hanging token keep the old list and report no answer',
      () async {
        for (final mode in ['transport', 'answer', 'token']) {
          final diagnostics = <CostDiagnostic>[];
          final seen = <String>[];
          final provider = _provider(
            _Client((seenRequest, _) async {
              seen.add(seenRequest.url.path);
              if (mode == 'transport') throw http.ClientException('down');
              if (mode == 'answer') {
                return Completer<http.StreamedResponse>().future;
              }
              return _answer(200, jsonEncode({'actions_off': []}));
            }),
            token: mode == 'token'
                ? () => Completer<String>().future
                : () async => 'tok',
          );
          final reader = RelayAllowances(
            provider: provider,
            onDiagnostic: diagnostics.add,
          );
          final pending = reader.readIfDue();
          expect(pending, isNotNull);
          await pending!.timeout(const Duration(seconds: 1));
          expect(reader.allows('lookup_status'), isTrue);
          expect(reader.state.failedAt, isNotNull);
          expect(diagnostics.whereType<AvailabilityFailed>(), hasLength(1));
          expect(seen, isNot(contains('allowances')));
        }
      },
    );

    test('no sign-in keeps the old list and reports once', () async {
      final provider = _provider(
        _Client((seen, _) => _answer(200, jsonEncode({'actions_off': []}))),
        token: () async => throw StateError('no token'),
      );
      final diagnostics = <CostDiagnostic>[];
      final reader = RelayAllowances(
        provider: provider,
        onDiagnostic: diagnostics.add,
      );
      await read(reader);
      expect(reader.state.failedAt, isNotNull);
      expect(
        diagnostics.whereType<AvailabilityFailed>().single.error.toString(),
        isNot(contains('no token')),
      );
    });

    test(
      'too large and bad shapes keep the old list and report once',
      () async {
        final cases = <Object Function()>[
          () => http.Response('x' * (64 * 1024 + 1), 200),
          () => http.Response('not json', 200),
          () => http.Response(jsonEncode({'other': []}), 200),
          () => http.Response(
            jsonEncode({
              'actions_off': ['a', 1],
            }),
            200,
          ),
        ];
        for (final make in cases) {
          answers = [
            () => _okList(['lookup_status']),
            make,
          ];
          final reader = newReader();
          await read(reader);
          now = now.add(relayAllowancesFreshFor);
          await read(reader);
          expect(reader.allows('lookup_status'), isFalse);
          expect(diagnostics.whereType<AvailabilityFailed>(), hasLength(1));
        }
      },
    );

    test(
      'diagnostics are once per chat and cause and contain no secret',
      () async {
        answers = [
          () => proxyError(status: 500, code: 'other', message: 'secret body'),
          () => proxyError(status: 500, code: 'other', message: 'secret body'),
        ];
        final reader = newReader();
        await read(reader);
        now = now.add(relayAllowancesFailureWait);
        await read(reader);
        final failures = diagnostics.whereType<AvailabilityFailed>().toList();
        expect(failures, hasLength(1));
        final text = failures.single.error.toString();
        expect(text, isNot(contains('secret body')));
        expect(text, isNot(contains('user-token')));
      },
    );

    test(
      'due rule: fresh, old, clock moved back, failure wait and 404',
      () async {
        answers = [
          () => _okList([]),
          () => _okList([]),
          () => _okList([]),
          () => proxyError(status: 500, code: 'x', message: 'x'),
        ];
        final reader = newReader();
        await read(reader);
        expect(client.seen, hasLength(1));

        now = now.add(const Duration(milliseconds: 50));
        expect(reader.readIfDue(), isNull);

        now = now.add(const Duration(milliseconds: 60));
        await read(reader);
        expect(client.seen, hasLength(2));

        now = now.subtract(const Duration(minutes: 1));
        await read(reader);
        expect(client.seen, hasLength(3));

        now = now.add(relayAllowancesFreshFor);
        await read(reader);
        expect(client.seen, hasLength(4));
        expect(reader.state.failedAt, isNotNull);

        now = now.add(const Duration(milliseconds: 50));
        expect(reader.readIfDue(), isNull);
        now = now.add(const Duration(milliseconds: 60));
        expect(reader.readIfDue(), isNotNull);
      },
    );

    test('two needs at once share one read', () async {
      final completer = Completer<http.StreamedResponse>();
      final provider = _provider(_Client((seen, _) => completer.future));
      final reader = RelayAllowances(provider: provider);
      final first = reader.readIfDue();
      final second = reader.readIfDue();
      expect(first, isNotNull);
      expect(identical(first, second), isTrue);

      final empty = _fromResponse(_okList([]));
      completer.complete(empty);
      await first!.timeout(const Duration(seconds: 1));
    });

    test(
      'a read ends within the budget even when the client ignores abort',
      () async {
        relayAllowancesReadBudget = const Duration(milliseconds: 30);
        final provider = _provider(
          _Client((seen, _) => Completer<http.StreamedResponse>().future),
        );
        final reader = RelayAllowances(provider: provider);
        final stopwatch = Stopwatch()..start();
        await reader.readIfDue()!.timeout(const Duration(seconds: 1));
        expect(stopwatch.elapsedMilliseconds, lessThan(500));
        expect(reader.state.failedAt, isNotNull);
      },
    );
  });

  group('conversation enforcement', () {
    test(
      'a listed action is not offered and is refused from a model call',
      () async {
        for (final streamed in [false, true]) {
          var handlerRuns = 0;
          var listServed = 0;
          final client = _Client((seen, _) {
            if (seen.url.path.endsWith('/allowances')) {
              listServed++;
              return _fromResponse(_okList(['submit_order']));
            }
            final body = seen.body;
            if (streamed) {
              if (body.contains('"role":"tool"')) return _sseText('Refused.');
              return _sseCall('call_submit', 'submit_order');
            }
            if (body.contains('"role":"tool"')) {
              return _fromResponse(
                okCompletion(
                  text: 'Refused.',
                  promptTokens: 1,
                  completionTokens: 1,
                ),
              );
            }
            return _fromResponse(
              okCompletion(
                toolCalls: [
                  {
                    'id': 'call_submit',
                    'type': 'function',
                    'function': {'name': 'submit_order', 'arguments': '{}'},
                  },
                ],
                promptTokens: 1,
                completionTokens: 1,
              ),
            );
          });
          final conversation = _conversation(_provider(client), [
            _tool('lookup_status', handler: (args, ctx) => 'ok'),
            _tool(
              'submit_order',
              handler: (args, ctx) {
                handlerRuns++;
                return 'submitted';
              },
            ),
          ]);

          if (streamed) {
            final events = await conversation.sendStream('Go').toList();
            final actions = events.whereType<ActionFinished>().toList();
            expect(actions, hasLength(1));
            expect(
              actions.single.outcome.status,
              ActionStatus.invalidArguments,
            );
            expect(
              actions.single.outcome.error,
              'The action is currently unavailable.',
            );
          } else {
            final result = await conversation.send('Go');
            expect(result.stopReason, TurnStopReason.completed);
          }
          expect(handlerRuns, 0);
          expect(listServed, greaterThan(0));
          final toolMessages = client.seen
              .where((s) => s.url.path.endsWith('/chat/completions'))
              .map((s) => s.body)
              .where((b) => b.contains('The action is currently unavailable.'));
          expect(toolMessages, isNotEmpty);
        }
      },
    );

    test(
      'runAction before the list arrives waits, then refuses; isActionAvailable is false for a listed action',
      () async {
        final listCompleter = Completer<http.StreamedResponse>();
        final client = _Client((seen, _) {
          if (seen.url.path.endsWith('/allowances')) {
            return listCompleter.future;
          }
          return _fromResponse(
            okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
          );
        });
        var handlerRuns = 0;
        final conversation = _conversation(_provider(client), [
          _tool(
            'submit_order',
            handler: (args, ctx) {
              handlerRuns++;
              return 'submitted';
            },
          ),
        ]);
        var finished = false;
        final eventsFuture = conversation
            .runActionStream('submit_order', const {})
            .toList();
        unawaited(eventsFuture.then((_) => finished = true));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(finished, isFalse);

        listCompleter.complete(_fromResponse(_okList(['submit_order'])));
        final events = await eventsFuture;
        expect(handlerRuns, 0);
        final finishedEvent = events.whereType<ActionFinished>().single;
        expect(finishedEvent.outcome.status, ActionStatus.invalidArguments);
        expect(
          finishedEvent.outcome.error,
          'The action is currently unavailable.',
        );
        expect(await conversation.isActionAvailable('submit_order'), isFalse);
      },
    );

    test(
      'approval after 5 minutes re-reads and a listed action does not run',
      () async {
        var call = 0;
        final client = _Client((seen, _) {
          if (seen.url.path.endsWith('/allowances')) {
            call++;
            return _fromResponse(
              call == 1 ? _okList([]) : _okList(['submit_order']),
            );
          }
          return _fromResponse(
            okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
          );
        });
        var handlerRuns = 0;
        final conversation = _conversation(_provider(client), [
          _tool(
            'submit_order',
            needsConfirmation: true,
            handler: (args, ctx) {
              handlerRuns++;
              return 'submitted';
            },
          ),
        ]);
        expect(await conversation.isActionAvailable('submit_order'), isTrue);
        final events = <AgentEvent>[];
        final done = Completer<void>();
        conversation
            .runActionStream('submit_order', const {})
            .listen(
              (event) {
                events.add(event);
                if (event is ConfirmationRequested) {
                  now = now.add(relayAllowancesFreshFor);
                  event.decision.approve();
                }
              },
              onDone: () {
                if (!done.isCompleted) done.complete();
              },
            );
        await done.future;
        expect(handlerRuns, 0);
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.invalidArguments);
        expect(finished.outcome.error, 'The action is currently unavailable.');
        expect(call, 2);
      },
    );

    test(
      'assistant_disabled refuses every action and a later usable answer restores them',
      () async {
        var call = 0;
        final client = _Client((seen, _) {
          if (seen.url.path.endsWith('/allowances')) {
            call++;
            if (call == 1) {
              return _fromResponse(
                proxyError(
                  status: 503,
                  code: 'assistant_disabled',
                  message: 'disabled',
                ),
              );
            }
            return _fromResponse(_okList([]));
          }
          return _fromResponse(
            okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
          );
        });
        var handlerRuns = 0;
        final conversation = _conversation(_provider(client), [
          _tool(
            'lookup_status',
            handler: (args, ctx) {
              handlerRuns++;
              return 'ok';
            },
          ),
        ]);
        expect(await conversation.isActionAvailable('lookup_status'), isFalse);
        final events = await conversation
            .runActionStream('lookup_status', const {})
            .toList();
        expect(handlerRuns, 0);
        expect(
          events.whereType<ActionFinished>().single.outcome.status,
          ActionStatus.invalidArguments,
        );

        now = now.add(relayAllowancesFailureWait);
        expect(await conversation.isActionAvailable('lookup_status'), isTrue);
        final events2 = await conversation
            .runActionStream('lookup_status', const {})
            .toList();
        expect(handlerRuns, 1);
        expect(
          events2.whereType<ActionFinished>().single.outcome.status,
          ActionStatus.succeeded,
        );
      },
    );

    test(
      'own availableWhen false stays unavailable and does not wait for the relay',
      () async {
        final hanging = Completer<http.StreamedResponse>();
        final client = _Client((seen, _) {
          if (seen.url.path.endsWith('/allowances')) return hanging.future;
          return _fromResponse(
            okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
          );
        });
        final conversation = _conversation(_provider(client), [
          _tool(
            'submit_order',
            availableWhen: () => false,
            handler: (args, ctx) => 'ran',
          ),
        ]);
        final stopwatch = Stopwatch()..start();
        expect(await conversation.isActionAvailable('submit_order'), isFalse);
        expect(stopwatch.elapsedMilliseconds, lessThan(50));
      },
    );

    test(
      'a listed-as-on confirmation-required action still asks for confirmation',
      () async {
        final client = _Client((seen, _) {
          if (seen.url.path.endsWith('/allowances')) {
            return _fromResponse(_okList([]));
          }
          return _fromResponse(
            okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
          );
        });
        var confirmed = 0;
        var handlerRuns = 0;
        final conversation = _conversation(_provider(client), [
          _tool(
            'submit_order',
            needsConfirmation: true,
            handler: (args, ctx) {
              handlerRuns++;
              return 'submitted';
            },
          ),
        ]);
        final events = <AgentEvent>[];
        final done = Completer<void>();
        conversation
            .runActionStream('submit_order', const {})
            .listen(
              (event) {
                events.add(event);
                if (event is ConfirmationRequested) {
                  confirmed++;
                  event.decision.approve();
                }
              },
              onDone: () {
                if (!done.isCompleted) done.complete();
              },
            );
        await done.future;
        expect(confirmed, 1);
        expect(events.whereType<ConfirmationRequested>(), hasLength(1));
        expect(handlerRuns, 1);
      },
    );

    test('a listed action is left out of the next model request', () async {
      final client = _Client((seen, _) {
        if (seen.url.path.endsWith('/allowances')) {
          return _fromResponse(_okList(['submit_order']));
        }
        return _fromResponse(
          okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
        );
      });
      final conversation = _conversation(_provider(client), [
        _tool('lookup_status'),
        _tool(
          'submit_order',
          availableWhen: () => true,
          handler: (args, ctx) => 'submitted',
        ),
      ]);
      expect(await conversation.isActionAvailable('lookup_status'), isTrue);
      final result = await conversation.send('Go');
      expect(result.stopReason, TurnStopReason.completed);
      final chatRequest = client.seen.lastWhere(
        (seen) => seen.url.path.endsWith('/chat/completions'),
      );
      final decoded = jsonDecode(chatRequest.body) as Map<String, Object?>;
      final tools = (decoded['tools'] as List)
          .cast<Map<String, Object?>>()
          .map((t) => (t['function'] as Map)['name'])
          .toList();
      expect(tools, ['lookup_status']);
    });

    test('a model request never waits on a hanging relay', () async {
      relayAllowancesReadBudget = const Duration(seconds: 5);
      final client = _Client((seen, _) {
        if (seen.url.path.endsWith('/allowances')) {
          return Completer<http.StreamedResponse>().future;
        }
        return _fromResponse(
          okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
        );
      });
      final conversation = _conversation(_provider(client), [
        _tool('lookup_status'),
      ]);
      final stopwatch = Stopwatch()..start();
      final result = await conversation
          .send('Go')
          .timeout(const Duration(seconds: 1));
      expect(result.stopReason, TurnStopReason.completed);
      expect(stopwatch.elapsedMilliseconds, lessThan(1000));
    });

    test('an action runs when the relay hangs and there is no list', () async {
      relayAllowancesReadBudget = const Duration(milliseconds: 40);
      final client = _Client((seen, _) {
        if (seen.url.path.endsWith('/allowances')) {
          return Completer<http.StreamedResponse>().future;
        }
        return _fromResponse(
          okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
        );
      });
      var handlerRuns = 0;
      final conversation = _conversation(_provider(client), [
        _tool(
          'lookup_status',
          handler: (args, ctx) {
            handlerRuns++;
            return 'ok';
          },
        ),
      ]);
      final stopwatch = Stopwatch()..start();
      final events = await conversation
          .runActionStream('lookup_status', const {})
          .toList();
      expect(handlerRuns, 1);
      expect(
        events.whereType<ActionFinished>().single.outcome.status,
        ActionStatus.succeeded,
      );
      final elapsed = stopwatch.elapsedMilliseconds;
      expect(elapsed, greaterThanOrEqualTo(30));
      expect(elapsed, lessThan(1000));
    });

    test(
      'stop during the first check waits for the shared read and never runs',
      () async {
        relayAllowancesReadBudget = const Duration(milliseconds: 50);
        final client = _Client((seen, _) {
          if (seen.url.path.endsWith('/allowances')) {
            return Completer<http.StreamedResponse>().future;
          }
          return _fromResponse(
            okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
          );
        });
        var handlerRuns = 0;
        final conversation = _conversation(_provider(client), [
          _tool(
            'lookup_status',
            handler: (args, ctx) {
              handlerRuns++;
              return 'ok';
            },
          ),
        ]);
        final token = TurnCancellation();
        final stopwatch = Stopwatch()..start();
        final eventsFuture = conversation
            .runActionStream('lookup_status', const {}, cancellation: token)
            .toList();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        token.cancel();
        final events = await eventsFuture.timeout(const Duration(seconds: 1));
        expect(handlerRuns, 0);
        expect(
          events.whereType<ActionFinished>().single.outcome.status,
          ActionStatus.declined,
        );
        expect(stopwatch.elapsedMilliseconds, lessThan(1000));
      },
    );

    test(
      'stop during the second check after confirmation ends at once',
      () async {
        relayAllowancesReadBudget = const Duration(seconds: 5);
        var listCalls = 0;
        final client = _Client((seen, _) {
          if (seen.url.path.endsWith('/allowances')) {
            listCalls++;
            if (listCalls == 1) return _fromResponse(_okList([]));
            return Completer<http.StreamedResponse>().future;
          }
          return _fromResponse(
            okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
          );
        });
        var handlerRuns = 0;
        final conversation = _conversation(_provider(client), [
          _tool(
            'submit_order',
            needsConfirmation: true,
            handler: (args, ctx) {
              handlerRuns++;
              return 'submitted';
            },
          ),
        ]);
        expect(await conversation.isActionAvailable('submit_order'), isTrue);
        final token = TurnCancellation();
        final events = <AgentEvent>[];
        final requested = Completer<ConfirmationRequested>();
        final done = Completer<void>();
        conversation
            .runActionStream('submit_order', const {}, cancellation: token)
            .listen(
              (event) {
                events.add(event);
                if (event is ConfirmationRequested && !requested.isCompleted) {
                  requested.complete(event);
                }
              },
              onDone: () {
                if (!done.isCompleted) done.complete();
              },
            );
        final confirmation = await requested.future.timeout(
          const Duration(seconds: 2),
        );
        now = now.add(relayAllowancesFreshFor);
        confirmation.decision.approve();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(handlerRuns, 0);
        final stopwatch = Stopwatch()..start();
        token.cancel();
        await done.future.timeout(const Duration(seconds: 1));
        expect(stopwatch.elapsedMilliseconds, lessThan(500));
        expect(handlerRuns, 0);
        expect(
          events.whereType<ActionFinished>().single.outcome.status,
          ActionStatus.declined,
        );
      },
    );

    test(
      'setting off, a direct provider, or a host provider makes no allowance request',
      () async {
        // Setting off through the kit's provider.
        final offClient = _Client((seen, _) {
          return _fromResponse(
            okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
          );
        });
        final off = _conversation(_provider(offClient), [
          _tool('lookup_status'),
        ], relaySwitchesActions: false);
        final offResult = await off.send('Go');
        expect(offResult.stopReason, TurnStopReason.completed);
        expect(offClient.seen, hasLength(1));
        expect(offClient.seen.single.url.path, endsWith('/chat/completions'));

        // Direct provider.
        final directClient = _Client((seen, _) {
          return _fromResponse(
            okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
          );
        });
        final directProvider = OpenAiCompatibleProvider(
          ProviderConfig.direct(
            baseUrl: Uri.parse(_base),
            model: 'demo-model',
            apiKey: 'sk-test',
          ),
          client: directClient,
          warningSink: (_) {},
        );
        final direct = _conversation(directProvider, [_tool('lookup_status')]);
        final directResult = await direct.send('Go');
        expect(directResult.stopReason, TurnStopReason.completed);
        expect(directClient.seen, hasLength(1));
        expect(
          directClient.seen.single.url.path,
          endsWith('/chat/completions'),
        );

        // Host's own provider.
        final hostProvider = ScriptedProvider(const [
          ModelResponse(content: 'Done.'),
        ]);
        final host = AgentConversation(
          provider: hostProvider,
          tools: AgentToolRegistry()..add(_tool('lookup_status')),
          isAuthenticated: () => true,
          relaySwitchesActions: true,
        );
        final hostResult = await host.send('Go');
        expect(hostResult.stopReason, TurnStopReason.completed);
        expect(hostProvider.requests, hasLength(1));
      },
    );

    test(
      'actionAvailabilityNeedsCheck stops answering true after 404',
      () async {
        var call = 0;
        final client = _Client((seen, _) {
          if (seen.url.path.endsWith('/allowances')) {
            call++;
            if (call == 1) return _fromResponse(_okList(['lookup_status']));
            return _answer(404, '');
          }
          return _fromResponse(
            okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
          );
        });
        final conversation = _conversation(_provider(client), [
          _tool('lookup_status'),
        ]);
        await conversation.isActionAvailable('lookup_status');
        expect(
          actionAvailabilityNeedsCheck(conversation, 'lookup_status'),
          isTrue,
        );
        now = now.add(relayAllowancesFreshFor);
        await conversation.isActionAvailable('lookup_status');
        expect(
          actionAvailabilityNeedsCheck(conversation, 'lookup_status'),
          isFalse,
        );
      },
    );
  });

  group('list lifetime', () {
    test('several actions within 5 minutes make one request', () async {
      var allowanceCalls = 0;
      final client = _Client((seen, _) {
        if (seen.url.path.endsWith('/allowances')) {
          allowanceCalls++;
          return _fromResponse(_okList(['submit_order']));
        }
        return _fromResponse(
          okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
        );
      });
      final conversation = _conversation(_provider(client), [
        _tool('lookup_status'),
        _tool('submit_order'),
      ]);

      expect(await conversation.isActionAvailable('lookup_status'), isTrue);
      expect(await conversation.isActionAvailable('submit_order'), isFalse);
      now = now.add(const Duration(milliseconds: 50));
      expect(await conversation.isActionAvailable('lookup_status'), isTrue);
      expect(allowanceCalls, 1);
    });

    test('several actions needing the list at once share one read', () async {
      final listCompleter = Completer<http.StreamedResponse>();
      var allowanceCalls = 0;
      final client = _Client((seen, _) {
        if (seen.url.path.endsWith('/allowances')) {
          allowanceCalls++;
          return listCompleter.future;
        }
        return _fromResponse(
          okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
        );
      });
      final conversation = _conversation(_provider(client), [
        _tool('lookup_status'),
        _tool('submit_order'),
      ]);

      final first = conversation.isActionAvailable('lookup_status');
      final second = conversation.isActionAvailable('submit_order');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(allowanceCalls, 1);
      listCompleter.complete(_fromResponse(_okList(['submit_order'])));
      expect(await first, isTrue);
      expect(await second, isFalse);
      expect(allowanceCalls, 1);
    });

    test('a successful importHistory drops the list, with and without reports '
        'and a conversation id', () async {
      for (final reports in [false, true]) {
        for (final id in [null, 'conv-1']) {
          now = DateTime.utc(2026, 12, 26, 12);
          var allowanceCalls = 0;
          final client = _Client((seen, _) {
            if (seen.url.path.endsWith('/allowances')) {
              allowanceCalls++;
              return _fromResponse(
                allowanceCalls == 1 ? _okList(['lookup_status']) : _okList([]),
              );
            }
            return _fromResponse(
              okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
            );
          });
          final conversation = _conversation(
            _provider(client),
            [_tool('lookup_status')],
            activityReports: reports ? const ActivityReports() : null,
          );

          expect(
            await conversation.isActionAvailable('lookup_status'),
            isFalse,
          );
          expect(allowanceCalls, 1);
          conversation.importHistory(const [], from: now, conversationId: id);
          expect(await conversation.isActionAvailable('lookup_status'), isTrue);
          expect(allowanceCalls, 2);
        }
      }
    });

    test(
      'endConversationActivityReports drops the list, with reports on and off',
      () async {
        for (final reports in [false, true]) {
          now = DateTime.utc(2026, 12, 26, 12);
          var allowanceCalls = 0;
          final client = _Client((seen, _) {
            if (seen.url.path.endsWith('/allowances')) {
              allowanceCalls++;
              return _fromResponse(
                allowanceCalls == 1 ? _okList(['lookup_status']) : _okList([]),
              );
            }
            return _fromResponse(
              okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
            );
          });
          final conversation = _conversation(
            _provider(client),
            [_tool('lookup_status')],
            activityReports: reports ? const ActivityReports() : null,
          );

          expect(
            await conversation.isActionAvailable('lookup_status'),
            isFalse,
          );
          expect(allowanceCalls, 1);
          endConversationActivityReports(conversation);
          expect(await conversation.isActionAvailable('lookup_status'), isTrue);
          expect(allowanceCalls, 2);
        }
      },
    );

    test('a failed importHistory keeps the list', () async {
      var allowanceCalls = 0;
      final client = _Client((seen, _) {
        if (seen.url.path.endsWith('/allowances')) {
          allowanceCalls++;
          return _fromResponse(_okList(['lookup_status']));
        }
        return _fromResponse(
          okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
        );
      });
      final conversation = _conversation(_provider(client), [
        _tool('lookup_status'),
      ]);

      expect(await conversation.isActionAvailable('lookup_status'), isFalse);
      expect(allowanceCalls, 1);
      expect(
        () => conversation.importHistory(
          const [],
          from: now,
          conversationId: 'bad id',
        ),
        throwsFormatException,
      );
      expect(await conversation.isActionAvailable('lookup_status'), isFalse);
      expect(allowanceCalls, 1);
    });

    test('an answer for the chat before is ignored after a drop', () async {
      final first = Completer<http.StreamedResponse>();
      var allowanceCalls = 0;
      final client = _Client((seen, _) {
        if (seen.url.path.endsWith('/allowances')) {
          allowanceCalls++;
          if (allowanceCalls == 1) return first.future;
          return _fromResponse(_okList(['submit_order']));
        }
        return _fromResponse(
          okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
        );
      });
      final reader = RelayAllowances(provider: _provider(client));
      final pending = reader.readIfDue();
      expect(pending, isNotNull);
      reader.drop();
      final fresh = reader.readIfDue();
      expect(fresh, isNotNull);
      first.complete(_fromResponse(_okList(['lookup_status'])));
      await pending!.timeout(const Duration(seconds: 1));
      await fresh!.timeout(const Duration(seconds: 1));
      expect(allowanceCalls, 2);
      expect(reader.allows('lookup_status'), isTrue);
      expect(reader.allows('submit_order'), isFalse);
    });

    test('a run already waiting on a read judges by it after a drop', () async {
      final listCompleter = Completer<http.StreamedResponse>();
      final client = _Client((seen, _) {
        if (seen.url.path.endsWith('/allowances')) {
          return listCompleter.future;
        }
        return _fromResponse(
          okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
        );
      });
      var handlerRuns = 0;
      final conversation = _conversation(_provider(client), [
        _tool(
          'submit_order',
          handler: (args, ctx) {
            handlerRuns++;
            return 'submitted';
          },
        ),
      ]);

      final eventsFuture = conversation
          .runActionStream('submit_order', const {})
          .toList();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      endConversationActivityReports(conversation);
      listCompleter.complete(_fromResponse(_okList(['submit_order'])));
      final events = await eventsFuture;
      expect(handlerRuns, 0);
      final outcome = events.whereType<ActionFinished>().single.outcome;
      expect(outcome.status, ActionStatus.invalidArguments);
      expect(outcome.error, 'The action is currently unavailable.');
    });

    test('with no list and an unreachable relay actions run; an old list stays '
        'in force', () async {
      final unreachable = _Client((seen, _) {
        if (seen.url.path.endsWith('/allowances')) {
          throw http.ClientException('down');
        }
        return _fromResponse(
          okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
        );
      });
      var runs = 0;
      final noList = _conversation(_provider(unreachable), [
        _tool(
          'lookup_status',
          handler: (args, ctx) {
            runs++;
            return 'ok';
          },
        ),
      ]);
      final noListEvents = await noList
          .runActionStream('lookup_status', const {})
          .toList();
      expect(runs, 1);
      expect(
        noListEvents.whereType<ActionFinished>().single.outcome.status,
        ActionStatus.succeeded,
      );

      now = DateTime.utc(2026, 12, 26, 12);
      var allowanceCalls = 0;
      final flaky = _Client((seen, _) {
        if (seen.url.path.endsWith('/allowances')) {
          allowanceCalls++;
          if (allowanceCalls == 1) {
            return _fromResponse(_okList(['submit_order']));
          }
          throw http.ClientException('down');
        }
        return _fromResponse(
          okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
        );
      });
      var oldRuns = 0;
      final withOldList = _conversation(_provider(flaky), [
        _tool(
          'submit_order',
          handler: (args, ctx) {
            oldRuns++;
            return 'submitted';
          },
        ),
      ]);
      expect(await withOldList.isActionAvailable('submit_order'), isFalse);
      expect(allowanceCalls, 1);
      now = now.add(relayAllowancesFreshFor);
      final oldEvents = await withOldList
          .runActionStream('submit_order', const {})
          .toList();
      expect(oldRuns, 0);
      expect(allowanceCalls, 2);
      expect(
        oldEvents.whereType<ActionFinished>().single.outcome.status,
        ActionStatus.invalidArguments,
      );
    });

    test(
      'assistant_disabled holds while the relay is then unreachable',
      () async {
        var allowanceCalls = 0;
        final client = _Client((seen, _) {
          if (seen.url.path.endsWith('/allowances')) {
            allowanceCalls++;
            if (allowanceCalls == 1) {
              return _fromResponse(
                proxyError(
                  status: 503,
                  code: 'assistant_disabled',
                  message: 'Assistant disabled',
                ),
              );
            }
            throw http.ClientException('down');
          }
          return _fromResponse(
            okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
          );
        });
        var runs = 0;
        final conversation = _conversation(_provider(client), [
          _tool(
            'lookup_status',
            handler: (args, ctx) {
              runs++;
              return 'ok';
            },
          ),
        ]);
        expect(await conversation.isActionAvailable('lookup_status'), isFalse);
        expect(allowanceCalls, 1);
        now = now.add(relayAllowancesFailureWait);
        final events = await conversation
            .runActionStream('lookup_status', const {})
            .toList();
        expect(runs, 0);
        expect(allowanceCalls, 2);
        expect(
          events.whereType<ActionFinished>().single.outcome.status,
          ActionStatus.invalidArguments,
        );
      },
    );

    test(
      'a 404 relay is asked once per chat, drops the list and is asked again '
      'after a drop',
      () async {
        var allowanceCalls = 0;
        final client = _Client((seen, _) {
          if (seen.url.path.endsWith('/allowances')) {
            allowanceCalls++;
            if (allowanceCalls == 1) {
              return _fromResponse(_okList(['lookup_status']));
            }
            if (allowanceCalls == 2 || allowanceCalls == 3) {
              return _answer(404, '');
            }
            return _fromResponse(_okList([]));
          }
          return _fromResponse(
            okCompletion(text: 'Done.', promptTokens: 1, completionTokens: 1),
          );
        });
        var runs = 0;
        final conversation = _conversation(_provider(client), [
          _tool(
            'lookup_status',
            handler: (args, ctx) {
              runs++;
              return 'ok';
            },
          ),
        ]);
        expect(await conversation.isActionAvailable('lookup_status'), isFalse);
        now = now.add(relayAllowancesFreshFor);
        expect(await conversation.isActionAvailable('lookup_status'), isTrue);
        expect(allowanceCalls, 2);
        expect(
          actionAvailabilityNeedsCheck(conversation, 'lookup_status'),
          isFalse,
        );
        expect(await conversation.isActionAvailable('lookup_status'), isTrue);
        expect(allowanceCalls, 2);
        final events = await conversation
            .runActionStream('lookup_status', const {})
            .toList();
        expect(runs, 1);
        expect(
          events.whereType<ActionFinished>().single.outcome.status,
          ActionStatus.succeeded,
        );
        expect(allowanceCalls, 2);

        endConversationActivityReports(conversation);
        expect(
          actionAvailabilityNeedsCheck(conversation, 'lookup_status'),
          isTrue,
        );
        expect(await conversation.isActionAvailable('lookup_status'), isTrue);
        expect(allowanceCalls, 3);
        expect(
          actionAvailabilityNeedsCheck(conversation, 'lookup_status'),
          isFalse,
        );
      },
    );
  });
}
