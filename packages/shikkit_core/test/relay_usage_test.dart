import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
// ignore: implementation_imports
import 'package:shikkit_core/src/allowances/relay_allowances.dart';
// ignore: implementation_imports
import 'package:shikkit_core/src/loop/agent_conversation.dart'
    show endConversationActivityReports;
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

http.StreamedResponse _fromResponse(http.Response response) {
  return http.StreamedResponse(
    Stream.value(response.bodyBytes),
    response.statusCode,
    headers: response.headers,
  );
}

http.Response _json(Object body, {int status = 200}) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: const {'content-type': 'application/json'},
  );
}

http.Response _good({
  int percent = 62,
  String resetsAt = '2027-01-02T00:00:00.000Z',
  List<String> off = const [],
}) {
  return _json({
    'actions_off': off,
    'usage': {'used_percent': percent, 'resets_at': resetsAt},
  });
}

OpenAiCompatibleProvider _provider(
  _Client client, {
  Future<String> Function()? token,
  Future<String> Function()? refreshToken,
}) {
  return OpenAiCompatibleProvider(
    ProviderConfig(
      baseUrl: Uri.parse(_base),
      model: 'demo-model',
      tokenProvider: token ?? () async => 'user-token',
      refreshToken: refreshToken,
      headers: const {},
    ),
    client: client,
    warningSink: (_) {},
  );
}

AgentTool _tool(String name) {
  return AgentTool(
    name: name,
    description: 'Action $name',
    params: const [],
    risk: Risk.read,
    handler: (_, _) => 'done',
  );
}

AgentConversation _conversation(
  AgentProvider provider, {
  bool relaySwitchesActions = true,
  CostControls? costControls,
}) {
  return AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()..add(_tool('lookup_status')),
    isAuthenticated: () => true,
    costControls: costControls,
    relaySwitchesActions: relaySwitchesActions,
  );
}

void main() {
  late DateTime now;
  final originalBudget = relayAllowancesReadBudget;
  final originalClock = relayAllowancesClock;

  setUp(() {
    now = DateTime.utc(2026, 12, 26, 12);
    relayAllowancesReadBudget = const Duration(milliseconds: 100);
    relayAllowancesClock = () => now;
  });

  tearDown(() {
    relayAllowancesReadBudget = originalBudget;
    relayAllowancesClock = originalClock;
  });

  test('RelayUsage carries the values with value equality', () {
    final at = DateTime.utc(2027, 1, 2);
    final first = RelayUsage(usedPercent: 62, resetsAt: at);
    final same = RelayUsage(
      usedPercent: 62,
      resetsAt: DateTime.utc(2027, 1, 2),
    );
    expect(first, same);
    expect(first.hashCode, same.hashCode);
    expect(first, isNot(RelayUsage(usedPercent: 61, resetsAt: at)));
    expect(
      first,
      isNot(
        RelayUsage(usedPercent: 62, resetsAt: at.add(const Duration(hours: 1))),
      ),
    );
  });

  test('(a) a good answer gives usedPercent and a UTC resetsAt', () async {
    for (final percent in <Object>[62, 62.0]) {
      final client = _Client(
        (_, _) => _fromResponse(
          _json({
            'actions_off': [],
            'usage': {
              'used_percent': percent,
              'resets_at': '2027-01-02T00:00:00.000Z',
            },
          }),
        ),
      );
      final conversation = _conversation(_provider(client));
      final usage = await conversation.readUsage();
      expect(
        usage,
        RelayUsage(usedPercent: 62, resetsAt: DateTime.utc(2027, 1, 2)),
      );
      expect(usage!.resetsAt.isUtc, isTrue);
    }

    final offsetClient = _Client(
      (_, _) => _fromResponse(
        _good(percent: 38, resetsAt: '2027-01-02T03:00:00.000+03:00'),
      ),
    );
    final offset = await _conversation(_provider(offsetClient)).readUsage();
    expect(offset, isNotNull);
    expect(offset!.usedPercent, 38);
    expect(offset.resetsAt.isUtc, isTrue);
    expect(offset.resetsAt, DateTime.utc(2027, 1, 2));
  });

  test(
    '(b) one new GET per call, also while the action list is fresh',
    () async {
      for (final switches in [true, false]) {
        final client = _Client((seen, _) {
          expect(seen.method, 'GET');
          expect(seen.url.toString(), '$_base/allowances');
          return _fromResponse(_good(percent: 62));
        });
        final conversation = _conversation(
          _provider(client),
          relaySwitchesActions: switches,
        );
        final first = await conversation.readUsage();
        final second = await conversation.readUsage();
        expect(first, isNotNull);
        expect(second, isNotNull);
        expect(client.seen, hasLength(2));

        if (switches) {
          expect(await conversation.isActionAvailable('lookup_status'), isTrue);
          expect(client.seen, hasLength(2));
        }
      }
    },
  );

  test('(c) unusable answers give null and never throw', () async {
    // Direct mode.
    final directClient = _Client((_, _) => _fromResponse(_good()));
    final directConversation = _conversation(
      OpenAiCompatibleProvider(
        ProviderConfig.direct(
          baseUrl: Uri.parse(_base),
          model: 'demo-model',
          apiKey: 'sk-test',
        ),
        client: directClient,
        warningSink: (_) {},
      ),
    );
    expect(await directConversation.readUsage(), isNull);
    expect(directClient.seen, isEmpty);

    // The app's own provider.
    final ownConversation = _conversation(
      ScriptedProvider(const [ModelResponse(content: 'Done.')]),
    );
    expect(await ownConversation.readUsage(), isNull);

    // No token.
    final noTokenClient = _Client((_, _) => _fromResponse(_good()));
    final noToken = _conversation(
      _provider(noTokenClient, token: () async => throw StateError('no token')),
    );
    expect(await noToken.readUsage(), isNull);
    expect(noTokenClient.seen, isEmpty);

    final emptyTokenClient = _Client((_, _) => _fromResponse(_good()));
    final emptyToken = _conversation(
      _provider(emptyTokenClient, token: () async => ''),
    );
    expect(await emptyToken.readUsage(), isNull);
    expect(emptyTokenClient.seen, isEmpty);

    // No answer within the read budget.
    final hangingClient = _Client(
      (_, _) => Completer<http.StreamedResponse>().future,
    );
    final hanging = _conversation(_provider(hangingClient));
    await expectLater(
      hanging.readUsage().timeout(const Duration(seconds: 1)),
      completion(isNull),
    );

    // Body over 64 KB.
    final bigClient = _Client((_, _) => _answer(200, 'x' * (64 * 1024 + 1)));
    expect(await _conversation(_provider(bigClient)).readUsage(), isNull);

    // Status 500.
    final errorClient = _Client(
      (_, _) => _fromResponse(
        proxyError(status: 500, code: 'other', message: 'nope'),
      ),
    );
    expect(await _conversation(_provider(errorClient)).readUsage(), isNull);

    // A second 401 after one refresh.
    var authRequests = 0;
    final authClient = _Client((_, _) {
      authRequests++;
      return _fromResponse(
        proxyError(status: 401, code: 'unauthenticated', message: 'no'),
      );
    });
    final auth = _conversation(
      _provider(
        authClient,
        token: () async => 'first',
        refreshToken: () async => 'fresh',
      ),
    );
    expect(await auth.readUsage(), isNull);
    expect(authRequests, 2);

    // usage missing, not an object, or misshapen.
    final badBodies = <Map<String, Object?>>[
      {'actions_off': []},
      {'actions_off': [], 'usage': null},
      {'actions_off': [], 'usage': 'nope'},
      {'actions_off': [], 'usage': []},
      {
        'actions_off': [],
        'usage': {'used_percent': 101, 'resets_at': '2027-01-02T00:00:00Z'},
      },
      {
        'actions_off': [],
        'usage': {'used_percent': -1, 'resets_at': '2027-01-02T00:00:00Z'},
      },
      {
        'actions_off': [],
        'usage': {'used_percent': 38.5, 'resets_at': '2027-01-02T00:00:00Z'},
      },
      {
        'actions_off': [],
        'usage': {'used_percent': '62', 'resets_at': '2027-01-02T00:00:00Z'},
      },
      {
        'actions_off': [],
        'usage': {'used_percent': 62, 'resets_at': '2027-01-02T00:00:00'},
      },
      {
        'actions_off': [],
        'usage': {'used_percent': 62, 'resets_at': 'not a time'},
      },
      {
        'actions_off': [],
        'usage': {'used_percent': 62, 'resets_at': '2026-12-26T12:00:00.000Z'},
      },
      {
        'actions_off': [],
        'usage': {'used_percent': 62, 'resets_at': '2026-12-26T11:00:00.000Z'},
      },
      {
        'usage': {'used_percent': 62, 'resets_at': '2027-01-02T00:00:00Z'},
      },
      {
        'actions_off': 'none',
        'usage': {'used_percent': 62, 'resets_at': '2027-01-02T00:00:00Z'},
      },
      {
        'actions_off': ['a', 1],
        'usage': {'used_percent': 62, 'resets_at': '2027-01-02T00:00:00Z'},
      },
    ];
    for (final body in badBodies) {
      final client = _Client((_, _) => _fromResponse(_json(body)));
      final conversation = _conversation(_provider(client));
      await expectLater(
        conversation.readUsage().timeout(const Duration(seconds: 1)),
        completion(isNull),
        reason: jsonEncode(body),
      );
    }
  });

  test('(d) after a 404 no request until an empty import', () async {
    // The 404 came from a usage read, with switches off.
    var requests = 0;
    final offClient = _Client((_, _) {
      requests++;
      if (requests == 1) return _answer(404, '');
      return _fromResponse(_good());
    });
    final off = _conversation(
      _provider(offClient),
      relaySwitchesActions: false,
    );
    expect(await off.readUsage(), isNull);
    expect(await off.readUsage(), isNull);
    expect(requests, 1);
    off.importHistory(const [], from: now);
    expect(await off.readUsage(), isNotNull);
    expect(requests, 2);

    // The 404 came from the list read.
    var listRequests = 0;
    final listClient = _Client((_, _) {
      listRequests++;
      if (listRequests == 1) return _answer(404, '');
      return _fromResponse(_good(off: ['lookup_status']));
    });
    final list = _conversation(_provider(listClient));
    expect(await list.isActionAvailable('lookup_status'), isTrue);
    expect(listRequests, 1);
    expect(await list.readUsage(), isNull);
    expect(listRequests, 1);
    list.importHistory(const [], from: now);
    expect(await list.readUsage(), isNotNull);
    expect(listRequests, 2);

    // A late older success does not undo the 404.
    final older = Completer<http.StreamedResponse>();
    var lateRequests = 0;
    final lateClient = _Client((_, _) {
      lateRequests++;
      if (lateRequests == 1) return older.future;
      return _answer(404, '');
    });
    final late = _conversation(_provider(lateClient));
    final latePending = late.readUsage();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(await late.readUsage(), isNull);
    older.complete(_fromResponse(_good()));
    expect(await latePending.timeout(const Duration(seconds: 1)), isNull);
    expect(await late.readUsage(), isNull);
    expect(lateRequests, 2);
  });

  test(
    '(e) null when the chat is replaced while the request is in flight',
    () async {
      for (final end in ['import', 'reports']) {
        for (final switches in [true, false]) {
          final response = Completer<http.StreamedResponse>();
          final client = _Client((_, _) => response.future);
          final conversation = _conversation(
            _provider(client),
            relaySwitchesActions: switches,
          );
          final pending = conversation.readUsage();
          await Future<void>.delayed(const Duration(milliseconds: 10));
          if (end == 'import') {
            conversation.importHistory(const [], from: now);
          } else {
            endConversationActivityReports(conversation);
          }
          response.complete(_fromResponse(_good()));
          expect(
            await pending.timeout(const Duration(seconds: 1)),
            isNull,
            reason: '$end switches=$switches',
          );
        }
      }
    },
  );

  test('(f) a usage answer shares the list read and respects order', () async {
    // One answer updates the switched-off list.
    final singleClient = _Client(
      (_, _) => _fromResponse(_good(off: ['lookup_status'])),
    );
    final single = _conversation(_provider(singleClient));
    expect(await single.readUsage(), isNotNull);
    expect(await single.isActionAvailable('lookup_status'), isFalse);
    expect(singleClient.seen, hasLength(1));

    // A due list read started meanwhile joins the usage request.
    final joinResponse = Completer<http.StreamedResponse>();
    var joinRequests = 0;
    final joinClient = _Client((_, _) {
      joinRequests++;
      return joinResponse.future;
    });
    final join = _conversation(_provider(joinClient));
    final usagePending = join.readUsage();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final allowed = join.isActionAvailable('lookup_status');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(joinRequests, 1);
    joinResponse.complete(_fromResponse(_good(off: ['lookup_status'])));
    expect(await usagePending.timeout(const Duration(seconds: 1)), isNotNull);
    expect(await allowed.timeout(const Duration(seconds: 1)), isFalse);
    expect(joinRequests, 1);

    // A fresh list never makes an action wait for a usage read.
    final freshResponse = Completer<http.StreamedResponse>();
    var freshRequests = 0;
    final freshClient = _Client((_, _) {
      freshRequests++;
      if (freshRequests == 1) return _fromResponse(_good());
      return freshResponse.future;
    });
    final fresh = _conversation(_provider(freshClient));
    expect(await fresh.isActionAvailable('lookup_status'), isTrue);
    expect(freshRequests, 1);
    final freshUsage = fresh.readUsage();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(freshRequests, 2);
    final stopwatch = Stopwatch()..start();
    expect(
      await fresh
          .isActionAvailable('lookup_status')
          .timeout(const Duration(milliseconds: 80)),
      isTrue,
    );
    expect(stopwatch.elapsedMilliseconds, lessThan(80));
    freshResponse.complete(_fromResponse(_good()));
    expect(await freshUsage.timeout(const Duration(seconds: 1)), isNotNull);

    // An answer older than the last applied one does not change the list.
    final firstResponse = Completer<http.StreamedResponse>();
    final secondResponse = Completer<http.StreamedResponse>();
    var orderRequests = 0;
    final orderClient = _Client((_, _) {
      orderRequests++;
      return orderRequests == 1 ? firstResponse.future : secondResponse.future;
    });
    final order = _conversation(_provider(orderClient));
    final olderRead = order.readUsage();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final newerRead = order.readUsage();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(orderRequests, 2);
    secondResponse.complete(_fromResponse(_good(off: ['lookup_status'])));
    expect(await newerRead.timeout(const Duration(seconds: 1)), isNotNull);
    firstResponse.complete(_fromResponse(_good()));
    expect(await olderRead.timeout(const Duration(seconds: 1)), isNotNull);
    expect(await order.isActionAvailable('lookup_status'), isFalse);
    expect(orderRequests, 2);
  });

  test('(g) a bad usage with a good list still applies the list', () async {
    final client = _Client(
      (_, _) => _fromResponse(
        _json({
          'actions_off': ['lookup_status'],
          'usage': {'used_percent': 101, 'resets_at': 'bad'},
        }),
      ),
    );
    final conversation = _conversation(_provider(client));
    expect(await conversation.readUsage(), isNull);
    expect(await conversation.isActionAvailable('lookup_status'), isFalse);
    expect(client.seen, hasLength(1));
  });

  test('(h) with switches off no AvailabilityFailed is reported', () async {
    for (final make in [
      () => proxyError(status: 500, code: 'other', message: 'nope'),
      () => http.Response('', 404),
      () => _json({'actions_off': 'bad'}),
    ]) {
      final diagnostics = <CostDiagnostic>[];
      final client = _Client((_, _) => _fromResponse(make()));
      final conversation = _conversation(
        _provider(client),
        relaySwitchesActions: false,
        costControls: CostControls(onDiagnostic: diagnostics.add),
      );
      expect(await conversation.readUsage(), isNull);
      expect(diagnostics.whereType<AvailabilityFailed>(), isEmpty);
    }
  });
}
