import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/relay_session.dart' hide StaticTokenVerifier;
import 'support/request_end.dart';

/// `POST {base}/events`: the relay takes activity reports, logs checked
/// fields only, and lets nothing of a report change the user's allowance.
const _events = '/events';
const _chatBody = '{"model":"m","messages":[{"role":"user","content":"hi"}]}';
const _validToken = 'good';

/// Largest report the relay takes, in bytes, and most events.
const _maxBytes = 65536;
const _maxEvents = 50;

void main() {
  group('a valid report', () {
    late RelaySession session;

    setUp(() async {
      session = await RelaySession.start();
    });

    tearDown(() async {
      await session.close();
    });

    test('gives 202 with an empty body and the usual request line', () async {
      final response = await session.post(
        _events,
        body: _report([_event('turn', fields: _turnFields)]),
        token: _validToken,
      );

      expect(response.statusCode, 202);
      expect(response.body, isEmpty);
      final line = session.outcomeFor(response);
      expect(line['status'], 202);
      expect(line, endedAs('completed'));
      expect(line['userId'], 'user-a');
      expect(line['promptTokens'], isNull);
      expect(line['completionTokens'], isNull);
    });

    test('writes one activity line per valid event', () async {
      final response = await session.post(
        _events,
        body: _report([
          _event(
            'action',
            fields: const {
              'turn_id': 't1',
              'tool_call_id': 'call-1',
              'action': 'add_item',
              'origin': 'quick_reply',
              'status': 'succeeded',
              'returned': 'failed',
              'stopped': true,
              'run_ms': 84,
              'confirm_ms': 900,
              'details': {'reason': 'out_of_stock', 'value': 250},
            },
          ),
          _event('turn', base: const {'id': 'e2'}, fields: _turnFields),
          _event(
            'outcome',
            base: const {'id': 'e3'},
            fields: const {
              'name': 'order_sent',
              'tool_call_id': 'call-9',
              'turn_id': 't7',
              'details': {'currency': 'EGP'},
            },
          ),
        ]),
        token: _validToken,
      );

      expect(response.statusCode, 202);
      final activity = _activityLines(session);
      final request = _requestLines(session);
      expect(request, hasLength(1));
      expect(activity, [
        {
          'record': 'activity',
          'userId': 'user-a',
          'id': 'e1',
          'type': 'action',
          'conversation_id': 'conv-1_ABC',
          'age_ms': 12,
          'turn_id': 't1',
          'tool_call_id': 'call-1',
          'action': 'add_item',
          'origin': 'quick_reply',
          'status': 'succeeded',
          'returned': 'failed',
          'stopped': true,
          'run_ms': 84,
          'confirm_ms': 900,
          'details': {'reason': 'out_of_stock', 'value': 250},
        },
        {
          'record': 'activity',
          'userId': 'user-a',
          'id': 'e2',
          'type': 'turn',
          'conversation_id': 'conv-1_ABC',
          'age_ms': 12,
          ..._turnFields,
        },
        {
          'record': 'activity',
          'userId': 'user-a',
          'id': 'e3',
          'type': 'outcome',
          'conversation_id': 'conv-1_ABC',
          'age_ms': 12,
          'name': 'order_sent',
          'tool_call_id': 'call-9',
          'turn_id': 't7',
          'details': {'currency': 'EGP'},
        },
      ]);
    });

    test('puts a valid client block on every activity line', () async {
      final response = await session.post(
        _events,
        body: _report(
          [_event('turn', fields: _turnFields)],
          client: const {
            'kit': 'flutter/1.13.0',
            'app_version': '2.4.0',
            'platform': 'android',
            'language': 'ar',
            'device_id': 'device-secret-1',
          },
        ),
        token: _validToken,
      );

      expect(response.statusCode, 202);
      expect(_activityLines(session).single['client'], {
        'kit': 'flutter/1.13.0',
        'app_version': '2.4.0',
        'platform': 'android',
        'language': 'ar',
      });
    });

    test('takes the user from the token and never from the body', () async {
      final response = await session.post(
        _events,
        body: jsonEncode({
          'userId': 'intruder',
          'user_id': 'intruder',
          'client': const {'kit': 'flutter/1.13.0', 'userId': 'intruder'},
          'events': [
            _event('turn', fields: {..._turnFields, 'userId': 'intruder'}),
          ],
        }),
        token: _validToken,
      );

      expect(response.statusCode, 202);
      final line = _activityLines(session).single;
      expect(line['userId'], 'user-a');
      expect(session.logs.join(), isNot(contains('intruder')));
    });

    test('over the user limit it is taken and uses no allowance', () async {
      final limited = await RelaySession.start(limitTokens: 1);
      try {
        // The first call is admitted below the limit and records 8 tokens.
        expect(
          (await limited.post(
            '/chat/completions',
            body: _chatBody,
            token: _validToken,
          )).statusCode,
          200,
        );
        final refused = await limited.post(
          '/chat/completions',
          body: _chatBody,
          token: _validToken,
        );
        expect(refused.statusCode, 429);
        final admits = limited.spy.admitCalls;
        final records = limited.spy.recordCalls;
        final releases = limited.spy.releaseCalls;
        final admitted = limited.spy.admitted;
        final chatLines = _requestLines(limited).length;

        final response = await limited.post(
          _events,
          body: _report([_event('turn', fields: _turnFields)]),
          token: _validToken,
        );

        expect(response.statusCode, 202);
        expect(_activityLines(limited), hasLength(1));
        expect(_requestLines(limited).length, chatLines + 1);
        expect(limited.spy.admitCalls, admits);
        expect(limited.spy.recordCalls, records);
        expect(limited.spy.releaseCalls, releases);
        expect(limited.spy.admitted, admitted);
        expect(limited.upstream.requests, hasLength(1));
      } finally {
        await limited.close();
      }
    });

    test('is taken while the kill switch is active', () async {
      session.killSwitch.active = true;
      expect(
        (await session.post(
          '/chat/completions',
          body: _chatBody,
          token: _validToken,
        )).statusCode,
        503,
      );
      final response = await session.post(
        _events,
        body: _report([_event('turn', fields: _turnFields)]),
        token: _validToken,
      );

      expect(response.statusCode, 202);
      expect(_activityLines(session), hasLength(1));
      expect(session.outcomeFor(response), endedAs('completed'));
      expect(session.killSwitch.active, isTrue, reason: 'it stays active');
    });
  });

  group('refused, with no activity line', () {
    late RelaySession session;

    setUp(() async {
      session = await RelaySession.start();
    });

    tearDown(() async {
      await session.close();
    });

    Future<void> expectRefused(
      Future<http.Response> response, {
      required int status,
      required String code,
    }) async {
      final answer = await response;
      expect(answer.statusCode, status, reason: answer.body);
      final error =
          (jsonDecode(answer.body) as Map<String, Object?>)['error']
              as Map<String, Object?>;
      expect(error['code'], code);
      expect(_activityLines(session), isEmpty);
      // The record says the request was refused with the answer's code.
      expect(session.outcomeFor(answer), endedAs('refused', reason: code));
    }

    test('with no token it is 401', () {
      return expectRefused(
        session.post(_events, body: _report([_event('turn')])),
        status: 401,
        code: 'unauthenticated',
      );
    });

    test('with a bad token it is 401', () {
      return expectRefused(
        session.post(
          _events,
          body: _report([_event('turn')]),
          token: 'not-a-token',
        ),
        status: 401,
        code: 'unauthenticated',
      );
    });

    test('for a user off the allow list it is 503', () async {
      final gated = await RelaySession.start(
        extraEnv: const {'ALLOWLIST': 'someone-else'},
      );
      try {
        final response = await gated.post(
          _events,
          body: _report([_event('turn')]),
          token: _validToken,
        );
        expect(response.statusCode, 503);
        expect(
          ((jsonDecode(response.body) as Map<String, Object?>)['error']
              as Map<String, Object?>)['code'],
          'assistant_disabled',
        );
        expect(_activityLines(gated), isEmpty);
        expect(
          gated.outcomeFor(response),
          endedAs('refused', reason: 'assistant_disabled'),
        );
        expect(gated.verifierCalls.calls, 1, reason: 'the token is checked');
        expect(gated.spy.admitCalls, 0);
      } finally {
        await gated.close();
      }
    });

    test('when the verifier fails it is 503', () async {
      final broken = await RelaySession.start(verifier: _ThrowingVerifier());
      try {
        final response = await broken.post(
          _events,
          body: _report([_event('turn')]),
          token: _validToken,
        );
        expect(response.statusCode, 503);
        expect(
          ((jsonDecode(response.body) as Map<String, Object?>)['error']
              as Map<String, Object?>)['code'],
          'auth_unavailable',
        );
        expect(response.body, isNot(contains('verifier-detail')));
        expect(_activityLines(broken), isEmpty);
        expect(
          broken.outcomeFor(response),
          endedAs('refused', reason: 'auth_unavailable'),
        );
        expect(broken.outcomeFor(response)['userId'], isNull);
        expect(broken.spy.admitCalls, 0);
      } finally {
        await broken.close();
      }
    });

    test('a declared size over 65536 bytes is 413 before the token', () async {
      final exchange = await _rawExchange(
        session,
        bodyBytes: _maxBytes + 1,
        declaredBytes: _maxBytes + 1,
      );

      expect(exchange.status, 413);
      expect(exchange.error['code'], 'request_too_large');
      expect(exchange.answeredAtBytes, 0, reason: 'answered before any body');
      expect(session.verifierCalls.calls, 0);
      expect(_activityLines(session), isEmpty);
      expect(
        _lastRequestLine(session),
        endedAs('refused', reason: 'request_too_large'),
      );
    });

    test(
      'a declared size of exactly 65536 bytes is not refused by size',
      () async {
        final bare = _report([
          _event('turn', fields: {..._turnFields, 'note': ''}),
        ]);
        final padding = 'x' * (_maxBytes - utf8.encode(bare).length);
        final body = _report([
          _event('turn', fields: {..._turnFields, 'note': padding}),
        ]);
        expect(utf8.encode(body).length, _maxBytes);

        final response = await session.post(
          _events,
          body: body,
          token: _validToken,
        );

        expect(response.statusCode, 202);
        expect(_activityLines(session), hasLength(1));
        expect(session.logs.join(), isNot(contains(padding)));
      },
    );

    test('a streamed body over 65536 bytes is 413 for a valid token', () async {
      final exchange = await _rawExchange(
        session,
        bodyBytes: _maxBytes + 1,
        token: _validToken,
      );

      expect(exchange.status, 413);
      expect(exchange.error['code'], 'request_too_large');
      expect(_activityLines(session), isEmpty);
      expect(
        _lastRequestLine(session),
        endedAs('refused', reason: 'request_too_large'),
      );
      expect(_lastRequestLine(session)['userId'], 'user-a');
      expect(_lastRequestLine(session)['status'], 413);
      expect(exchange.serverClosed, isTrue);
      expect(session.spy.admitCalls, 0);
    });

    test('a streamed body over 65536 bytes without a token is 401', () async {
      final exchange = await _rawExchange(
        session,
        token: null,
        bodyBytes: _maxBytes + 1,
      );

      expect(exchange.status, 401);
      expect(exchange.error['code'], 'unauthenticated');
      expect(_activityLines(session), isEmpty);
    });

    test('a body that is not UTF-8 is 400', () async {
      final response = await _postBytes(session, [
        ...utf8.encode('{"client":{"kit":"flutter/1.13.0"},"events":['),
        ...utf8.encode(
          '{"id":"e1","type":"turn","conversation_id":"conv-1",'
          '"age_ms":1,"stop_reason":"',
        ),
        0xC3,
        0x28,
        ...utf8.encode('"}]}'),
      ], token: _validToken);

      expect(response.statusCode, 400);
      expect(_activityLines(session), isEmpty);
      expect(
        session.outcomeFor(response),
        endedAs('refused', reason: 'invalid_request'),
      );
    });

    test('a body that is not JSON is 400', () async {
      final response = await session.post(
        _events,
        body: 'this is not json',
        token: _validToken,
      );

      expect(response.statusCode, 400);
      expect(
        ((jsonDecode(response.body) as Map<String, Object?>)['error']
            as Map<String, Object?>)['code'],
        'invalid_request',
      );
      expect(_activityLines(session), isEmpty);
      expect(
        session.outcomeFor(response),
        endedAs('refused', reason: 'invalid_request'),
      );
      expect(session.logs.join(), isNot(contains('this is not json')));
    });

    test('a body that is not an object is 400', () async {
      for (final body in ['[]', '"events"', '42', 'null']) {
        final response = await session.post(
          _events,
          body: body,
          token: _validToken,
        );
        expect(response.statusCode, 400, reason: body);
      }
      expect(_activityLines(session), isEmpty);
    });

    test('a body without an events list is 400', () async {
      for (final body in [
        '{"client":{"kit":"flutter/1.13.0"}}',
        '{"events":"e1"}',
        '{"events":{"id":"e1"}}',
      ]) {
        final response = await session.post(
          _events,
          body: body,
          token: _validToken,
        );
        expect(response.statusCode, 400, reason: body);
      }
      expect(_activityLines(session), isEmpty);
    });

    test('a body with 0 events is 400', () async {
      final response = await session.post(
        _events,
        body: '{"events":[]}',
        token: _validToken,
      );

      expect(response.statusCode, 400);
      expect(_activityLines(session), isEmpty);
      expect(_requestLines(session), hasLength(1));
    });

    test('a body with 51 events is 400', () async {
      final events = [
        for (var i = 0; i < _maxEvents + 1; i++)
          _event('turn', base: {'id': 'e$i'}, fields: _turnFields),
      ];
      final response = await session.post(
        _events,
        body: _report(events),
        token: _validToken,
      );

      expect(response.statusCode, 400);
      expect(_activityLines(session), isEmpty);
      expect(_requestLines(session), hasLength(1));
    });

    test('a body with 50 events is taken', () async {
      final events = [
        for (var i = 0; i < _maxEvents; i++)
          _event('turn', base: {'id': 'e$i'}, fields: _turnFields),
      ];
      final response = await session.post(
        _events,
        body: _report(events),
        token: _validToken,
      );

      expect(response.statusCode, 202);
      expect(_activityLines(session), hasLength(_maxEvents));
    });

    test('a refused report calls no provider and takes no slot', () async {
      await session.post(_events, body: '{"events":[]}', token: _validToken);
      expect(session.upstream.requests, isEmpty);
      expect(session.spy.admitCalls, 0);
    });
  });

  group('checked fields', () {
    late RelaySession session;

    setUp(() async {
      session = await RelaySession.start();
    });

    tearDown(() async {
      await session.close();
    });

    Future<Map<String, Object?>> postOne(
      Map<String, Object?> event, {
      Object? client,
    }) async {
      session.logs.clear();
      final response = await session.post(
        _events,
        body: _report([event], client: client),
        token: _validToken,
      );
      expect(response.statusCode, 202);
      final activity = _activityLines(session);
      expect(activity, hasLength(1));
      return activity.single;
    }

    test('drops an event of an unknown type', () async {
      final response = await session.post(
        _events,
        body: _report([
          _event('telemetry', fields: const {'screen': 'home'}),
          _event('turn', base: const {'id': 'e2'}, fields: _turnFields),
        ]),
        token: _validToken,
      );

      expect(response.statusCode, 202);
      final activity = _activityLines(session);
      expect(activity, hasLength(1));
      expect(activity.single['id'], 'e2');
      expect(session.logs.join(), isNot(contains('home')));
    });

    test(
      'ignores an event without a valid id, type, conversation_id or age_ms',
      () async {
        final bad = <String, Map<String, Object?>>{
          'no id': {..._event('turn', fields: _turnFields)}..remove('id'),
          'empty id': _event(
            'turn',
            base: const {'id': ''},
            fields: _turnFields,
          ),
          'id of 201 characters': _event(
            'turn',
            base: {'id': 'e' * 201},
            fields: _turnFields,
          ),
          'id with a control code': _event(
            'turn',
            base: const {'id': 'e\u00011'},
            fields: _turnFields,
          ),
          'id not text': _event(
            'turn',
            base: const {'id': 7},
            fields: _turnFields,
          ),
          'no type': {..._event('turn', fields: _turnFields)}..remove('type'),
          'type not text': _event(
            'turn',
            base: const {'type': 3},
            fields: _turnFields,
          ),
          'no conversation_id': {..._event('turn', fields: _turnFields)}
            ..remove('conversation_id'),
          'conversation_id too long': _event(
            'turn',
            base: {'conversation_id': 'c' * 65},
            fields: _turnFields,
          ),
          'conversation_id with a dot': _event(
            'turn',
            base: const {'conversation_id': 'conv.1'},
            fields: _turnFields,
          ),
          'conversation_id not text': _event(
            'turn',
            base: const {'conversation_id': 12},
            fields: _turnFields,
          ),
          'no age_ms': {..._event('turn', fields: _turnFields)}
            ..remove('age_ms'),
          'age_ms negative': _event(
            'turn',
            base: const {'age_ms': -1},
            fields: _turnFields,
          ),
          'age_ms not whole': _event(
            'turn',
            base: const {'age_ms': 1.5},
            fields: _turnFields,
          ),
          'age_ms text': _event(
            'turn',
            base: const {'age_ms': '12'},
            fields: _turnFields,
          ),
        };
        for (final entry in bad.entries) {
          session.logs.clear();
          final response = await session.post(
            _events,
            body: _report([entry.value]),
            token: _validToken,
          );
          expect(response.statusCode, 202, reason: entry.key);
          expect(_activityLines(session), isEmpty, reason: entry.key);
          expect(_requestLines(session), hasLength(1), reason: entry.key);
        }
      },
    );

    test('accepts every valid form of the common fields', () async {
      final line = await postOne(
        _event(
          'turn',
          base: {'id': 'a' * 200, 'conversation_id': 'A9-_z', 'age_ms': 0},
          fields: _turnFields,
        ),
      );
      expect(line['id'], 'a' * 200);
      expect(line['conversation_id'], 'A9-_z');
      expect(line['age_ms'], 0);
    });

    test(
      'drops unknown fields and fields with a bad value, keeps the rest',
      () async {
        final line = await postOne(
          _event(
            'action',
            fields: const {
              'turn_id': 't1',
              'tool_call_id': 'call-1',
              'action': 'add_item',
              'origin': 'quick_reply',
              'status': 'succeeded',
              'returned': 'maybe',
              'stopped': false,
              'run_ms': -5,
              'confirm_ms': '900',
              'reason': 'because',
              'details': 'many',
              'request_ids': ['r1'],
              'name': 'order_sent',
              'stop_reason': 'completed',
              'failure': 'unavailable',
              'content': 'the user wrote a secret',
              'user_id': 'someone',
            },
          ),
        );

        expect(line, {
          'record': 'activity',
          'userId': 'user-a',
          'id': 'e1',
          'type': 'action',
          'conversation_id': 'conv-1_ABC',
          'age_ms': 12,
          'turn_id': 't1',
          'tool_call_id': 'call-1',
          'action': 'add_item',
          'origin': 'quick_reply',
          'status': 'succeeded',
        });
        expect(session.logs.join(), isNot(contains('secret')));
        expect(session.logs.join(), isNot(contains('someone')));
      },
    );

    test('drops bad action fields one by one', () async {
      Future<Map<String, Object?>> postAction(Map<String, Object?> fields) {
        return postOne(_event('action', fields: fields));
      }

      expect(
        await postAction({'turn_id': '', 'tool_call_id': 'x' * 201}),
        _commonLine,
      );
      expect(
        await postAction(const {
          'action': 'has space',
          'action_2': 'ok',
          'origin': 'device',
        }),
        _commonLine,
      );
      expect(
        await postAction(const {'action': 'Add_Item_2', 'origin': 'assistant'}),
        {..._commonLine, 'action': 'Add_Item_2', 'origin': 'assistant'},
      );
      expect(await postAction(const {'status': 'invalid_arguments'}), {
        ..._commonLine,
        'status': 'invalid_arguments',
      });
      expect(
        await postAction(const {'status': 'failed', 'returned': 'succeeded'}),
        {..._commonLine, 'status': 'failed', 'returned': 'succeeded'},
      );
      expect(
        await postAction(const {'status': 'ok', 'returned': 'error'}),
        _commonLine,
      );
      expect(
        await postAction(const {'stopped': 'true', 'run_ms': 1.25}),
        _commonLine,
      );
      expect(
        await postAction(const {'confirm_ms': -1, 'reason': 'nope'}),
        _commonLine,
      );
      expect(await postAction(const {'reason': 'bad_arguments'}), {
        ..._commonLine,
        'reason': 'bad_arguments',
      });
      expect(
        await postAction(const {'origin': 'assistant', 'status': 'declined'}),
        {..._commonLine, 'origin': 'assistant', 'status': 'declined'},
      );
      expect(
        await postAction(const {
          'returned': 'unknown',
          'stopped': true,
          'run_ms': 0,
          'confirm_ms': 0,
          'reason': 'unknown_action',
        }),
        {
          ..._commonLine,
          'returned': 'unknown',
          'stopped': true,
          'run_ms': 0,
          'confirm_ms': 0,
          'reason': 'unknown_action',
        },
      );
    });

    test('drops bad turn fields one by one', () async {
      Future<Map<String, Object?>> postTurn(Map<String, Object?> fields) {
        return postOne(_event('turn', fields: fields));
      }

      expect(await postTurn(const {'stop_reason': 'Completed'}), _line('turn'));
      expect(await postTurn(const {'stop_reason': 'has space'}), _line('turn'));
      expect(await postTurn({'stop_reason': 'x' * 65}), _line('turn'));
      expect(
        await postTurn(const {'failure': 'provider_error'}),
        _line('turn'),
      );
      expect(await postTurn(const {'request_ids': 'r1'}), _line('turn'));
      expect(await postTurn(const {'request_ids': []}), _line('turn'));
      expect(await postTurn({'turn_id': 't' * 201}), _line('turn'));
      expect(
        await postTurn({
          'request_ids': ['r1', 5, '', 'r' * 201, 'r2'],
        }),
        {
          ..._line('turn'),
          'request_ids': ['r1', 'r2'],
        },
      );
      expect(
        await postTurn(const {
          'stop_reason': 'action_failed',
          'failure': 'limit_reached',
        }),
        {
          ..._line('turn'),
          'stop_reason': 'action_failed',
          'failure': 'limit_reached',
        },
      );
      expect(
        await postTurn(const {
          'stop_reason': 'cancelled',
          'failure': 'unauthenticated',
        }),
        {
          ..._line('turn'),
          'stop_reason': 'cancelled',
          'failure': 'unauthenticated',
        },
      );
      expect(
        await postTurn(const {
          'stop_reason': 'max_steps',
          'failure': 'unavailable',
        }),
        _line('turn', {'stop_reason': 'max_steps', 'failure': 'unavailable'}),
      );
    });

    test('drops bad outcome fields one by one', () async {
      Future<Map<String, Object?>> postOutcome(Map<String, Object?> fields) {
        return postOne(_event('outcome', fields: fields));
      }

      expect(await postOutcome(const {'name': 'has-dash'}), _line('outcome'));
      expect(await postOutcome(const {'turn_id': ''}), _line('outcome'));
      expect(await postOutcome({'name': 'n' * 65}), _line('outcome'));
      expect(await postOutcome(const {'name': 3}), _line('outcome'));
      expect(await postOutcome(const {'turn_id': 't', 'tool_call_id': 9}), {
        ..._line('outcome'),
        'turn_id': 't',
      });
      expect(await postOutcome(const {'name': 'order_sent'}), {
        ..._line('outcome'),
        'name': 'order_sent',
      });
    });

    test(
      'keeps a field of another type only on an event that may have it',
      () async {
        expect(
          await postOne(_event('turn', fields: const {'name': 'order_sent'})),
          _line('turn'),
        );
        expect(
          await postOne(
            _event('outcome', fields: const {'stop_reason': 'completed'}),
          ),
          _line('outcome'),
        );
        expect(
          await postOne(_event('turn', fields: const {'action': 'add_item'})),
          _line('turn'),
        );
        expect(
          await postOne(_event('outcome', fields: _turnFields)),
          _line('outcome', {'turn_id': 't1'}),
        );
      },
    );

    test('drops bad detail entries and keeps the rest', () async {
      // Written by hand: JSON cannot write a value past the last number, but
      // a decoder still produces one from an exponent that runs out of range.
      // The text of `long` and `edge` is too long to write out and is put in
      // below.
      final body =
          '{"events":[{"id":"e1","type":"outcome","conversation_id":"conv-1_ABC",'
                  '"age_ms":12,"name":"order_sent","details":{'
                  '"value":250,"currency":"EGP","ok":true,"ratio":1.5,"zero":0,'
                  '"false":false,"long":"LONG","edge":"EDGE",'
                  '"nested":{"a":1},"list":[1],"null":null,"infinite":1e999,'
                  '"has space":1,"has-dash":1,"":1,"big":1e308}}]}'
              .replaceFirst('LONG', 'x' * 201)
              .replaceFirst('EDGE', 'y' * 200);
      final response = await session.post(
        _events,
        body: body,
        token: _validToken,
      );

      expect(response.statusCode, 202);
      final line = _activityLines(session).single;
      expect(line['details'], {
        'value': 250,
        'currency': 'EGP',
        'ok': true,
        'ratio': 1.5,
        'zero': 0,
        'false': false,
        'edge': 'y' * 200,
        'big': 1e308,
      });
      expect(line.containsKey('long'), isFalse);
    });

    test('keeps the first 20 valid detail entries', () async {
      final details = <String, Object?>{
        for (var i = 0; i < 30; i++)
          if (i % 3 == 0) 'bad key $i': i else 'k$i': i,
      };
      final line = await postOne(
        _event('action', fields: {'details': details}),
      );

      final kept = Map<String, Object?>.from(line['details']! as Map);
      expect(kept, hasLength(20));
      expect(
        kept.keys.toList()..sort(),
        [
          for (var i = 0; i < 30; i++)
            if (i % 3 != 0) 'k$i',
        ].take(20).toList()..sort(),
      );
    });

    test('leaves out details that are not an object', () async {
      expect(
        (await postOne(
          _event(
            'action',
            fields: const {
              'details': ['a'],
            },
          ),
        )).containsKey('details'),
        isFalse,
      );
      expect(
        (await postOne(
          _event('action', fields: const {'details': 'a'}),
        )).containsKey('details'),
        isFalse,
      );
    });

    test('never logs arguments, result or content_cut', () async {
      const argumentsText = '{"ARGUMENT-SECRET":"x"}';
      const resultText = 'RESULT-SECRET-VALUE';
      final response = await session.post(
        _events,
        body: _report(
          [
            _event(
              'action',
              fields: const {
                'action': 'add_item',
                'origin': 'assistant',
                'status': 'succeeded',
                'arguments': argumentsText,
                'result': resultText,
                'content_cut': true,
              },
            ),
            _event(
              'outcome',
              base: const {'id': 'e2'},
              fields: const {
                'name': 'order_sent',
                'arguments': argumentsText,
                'result': resultText,
              },
            ),
          ],
          client: const {
            'kit': 'flutter/1.13.0',
            'arguments': argumentsText,
            'result': resultText,
          },
        ),
        token: _validToken,
      );

      expect(response.statusCode, 202);
      final activity = _activityLines(session);
      expect(activity, hasLength(2));
      for (final line in session.logs) {
        expect(line, isNot(contains('ARGUMENT-SECRET')));
        expect(line, isNot(contains('RESULT-SECRET')));
        expect(line, isNot(contains('arguments')));
        expect(line, isNot(contains('"result"')));
        expect(line, isNot(contains('content_cut')));
      }
      expect(activity.first.keys.toList(), [
        'record',
        'userId',
        'client',
        'id',
        'type',
        'conversation_id',
        'age_ms',
        'action',
        'origin',
        'status',
      ]);
      expect(activity.last.keys.toList(), [
        'record',
        'userId',
        'client',
        'id',
        'type',
        'conversation_id',
        'age_ms',
        'name',
      ]);
    });

    test('ignores a client that is not an object', () async {
      for (final client in [
        'flutter/1.13.0',
        7,
        ['flutter'],
        true,
      ]) {
        session.logs.clear();
        final line = await postOne(
          _event('turn', fields: _turnFields),
          client: client,
        );
        expect(line.containsKey('client'), isFalse, reason: '$client');
      }
    });

    test('keeps only the valid fields of the client', () async {
      final line = await postOne(
        _event('turn', fields: _turnFields),
        client: const {
          'kit': 'flutter/1.13.0',
          'platform': 'androidtv',
          'device_id': 'device-secret-1',
        },
      );
      expect(line['client'], {'kit': 'flutter/1.13.0'});

      final platforms = await postOne(
        _event('turn', fields: _turnFields),
        client: const {
          'platform': 'ios',
          'app_version': '2.4.0 beta',
          'language': 'ar-EG',
        },
      );
      expect(platforms['client'], {
        'platform': 'ios',
        'app_version': '2.4.0 beta',
        'language': 'ar-EG',
      });
    });

    test('leaves the client out when no field of it is valid', () async {
      for (final client in [
        <String, Object?>{},
        const {'kit': ''},
        {'kit': 'k' * 65},
        const {'kit': 'flutt\ter'},
        const {'platform': 'tvos'},
        const {'device_id': 'device-secret-1'},
      ]) {
        session.logs.clear();
        final line = await postOne(
          _event('turn', fields: _turnFields),
          client: client,
        );
        expect(line.containsKey('client'), isFalse, reason: '$client');
        expect(session.logs.join(), isNot(contains('device-secret')));
      }
    });

    test('keeps the valid fields of the client beside invalid ones', () async {
      final line = await postOne(
        _event('turn', fields: _turnFields),
        client: {'app_version': 'x' * 64, 'extra': 1, 'platform': 'tv'},
      );
      expect(line['client'], {'app_version': 'x' * 64});
    });

    test('ignores an entry of events that is not an object', () async {
      final response = await session.post(
        _events,
        body:
            '{"events":[1,"x",null,[],{"id":"e2","type":"turn","conversation_id":"conv-1_ABC","age_ms":1,"stop_reason":"completed"}]}',
        token: _validToken,
      );

      expect(response.statusCode, 202);
      expect(_activityLines(session).single['id'], 'e2');
    });
  });

  group('action content with LOG_ACTION_CONTENT on', () {
    Future<RelaySession> contentSession() async {
      final session = await RelaySession.start(
        extraEnv: const {'LOG_ACTION_CONTENT': 'on'},
      );
      addTearDown(session.close);
      return session;
    }

    test('an action event logs arguments, result and content_cut', () async {
      final session = await contentSession();
      final response = await session.post(
        _events,
        body: _report([
          _event(
            'action',
            fields: const {
              'action': 'add_item',
              'status': 'succeeded',
              'arguments': '{"id":"7"}',
              'result': '{"ok":true}',
              'content_cut': true,
            },
          ),
        ]),
        token: _validToken,
      );

      expect(response.statusCode, 202);
      final line = _activityLines(session).single;
      expect(line['action'], 'add_item');
      expect(line['status'], 'succeeded');
      expect(line['arguments'], '{"id":"7"}');
      expect(line['result'], '{"ok":true}');
      expect(line['content_cut'], true);
    });

    test(
      'keeps strings up to 8000 units and leaves out longer or non-string ones',
      () async {
        final session = await contentSession();
        final response = await session.post(
          _events,
          body: _report([
            _event(
              'action',
              base: const {'id': 'e1'},
              fields: {
                'status': 'succeeded',
                'arguments': 'a' * 8000,
                'result': 'b' * 8001,
                'content_cut': true,
              },
            ),
            _event(
              'action',
              base: const {'id': 'e2'},
              fields: const {
                'status': 'failed',
                'arguments': 42,
                'result': ['x'],
                'content_cut': 'true',
              },
            ),
            _event(
              'action',
              base: const {'id': 'e3'},
              fields: const {
                'status': 'declined',
                'content_cut': false,
                'arguments': '',
                'result': '',
              },
            ),
          ]),
          token: _validToken,
        );

        expect(response.statusCode, 202);
        final lines = _activityLines(session);
        expect(lines, hasLength(3));
        expect(lines[0]['arguments'], 'a' * 8000);
        expect(lines[0].containsKey('result'), isFalse);
        expect(lines[0]['content_cut'], true);
        expect(lines[0]['status'], 'succeeded');
        expect(lines[1].containsKey('arguments'), isFalse);
        expect(lines[1].containsKey('result'), isFalse);
        expect(lines[1].containsKey('content_cut'), isFalse);
        expect(lines[1]['status'], 'failed');
        expect(lines[2]['arguments'], '');
        expect(lines[2]['result'], '');
        expect(lines[2].containsKey('content_cut'), isFalse);
        expect(lines[2]['status'], 'declined');
      },
    );

    test('turn and outcome events never get content fields', () async {
      final session = await contentSession();
      final response = await session.post(
        _events,
        body: _report([
          _event(
            'turn',
            fields: const {
              ..._turnFields,
              'arguments': '{"id":"7"}',
              'result': 'ok',
              'content_cut': true,
            },
          ),
          _event(
            'outcome',
            base: const {'id': 'e2'},
            fields: const {
              'name': 'order_sent',
              'arguments': '{"id":"7"}',
              'result': 'ok',
              'content_cut': true,
            },
          ),
        ]),
        token: _validToken,
      );

      expect(response.statusCode, 202);
      final lines = _activityLines(session);
      expect(lines, hasLength(2));
      for (final line in lines) {
        expect(line.containsKey('arguments'), isFalse);
        expect(line.containsKey('result'), isFalse);
        expect(line.containsKey('content_cut'), isFalse);
      }
      expect(lines[0]['type'], 'turn');
      expect(lines[1]['type'], 'outcome');
    });

    test('line breakers in content are escaped and decode unchanged', () async {
      final session = await contentSession();
      const arguments = 'a\u2028b\u0085c';
      const result = 'r\u2029\u007f';
      final response = await session.post(
        _events,
        body: _report([
          _event(
            'action',
            fields: const {'arguments': arguments, 'result': result},
          ),
        ]),
        token: _validToken,
      );

      expect(response.statusCode, 202);
      final raw = session.logs.singleWhere(
        (line) => (jsonDecode(line) as Map)['record'] == 'activity',
      );
      expect(raw.contains('\n'), isFalse);
      expect(raw.contains('\u2028'), isFalse);
      expect(raw.contains('\u2029'), isFalse);
      expect(raw.contains('\u0085'), isFalse);
      expect(raw.contains('\u007f'), isFalse);
      expect(raw.contains('\\u2028'), isTrue);
      expect(raw.contains('\\u2029'), isTrue);
      expect(raw.contains('\\u0085'), isTrue);
      expect(raw.contains('\\u007f'), isTrue);
      final decoded = Map<String, Object?>.from(jsonDecode(raw) as Map);
      expect(decoded['arguments'], arguments);
      expect(decoded['result'], result);
    });

    test(
      'a logger that throws on a content line gets the event without content',
      () async {
        final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final port = socket.port;
        await socket.close();
        final logs = <String>[];
        final config = BackendConfig.fromEnvironment({
          'PROVIDER_API_KEY': 'sk-relay-session-test',
          'UPSTREAM_BASE_URL': 'http://127.0.0.1:1',
          'MODEL': 'server-model',
          'AUTH_MODE': 'static',
          'ENVIRONMENT': 'development',
          'LIMIT_TOKENS': '100000',
          'PORT': '$port',
          'LOG_ACTION_CONTENT': 'on',
        });
        final server = await startServer(
          config,
          verifier: StaticTokenVerifier(
            tokens: const {_validToken: 'user-a'},
            environment: 'development',
          ),
          store: MemoryUsageStore(),
          logger: (line) {
            if (line.contains('"arguments"') ||
                line.contains('"result"') ||
                line.contains('"content_cut"')) {
              throw StateError('logger is down');
            }
            logs.add(line);
          },
        );
        addTearDown(server.close);
        final client = http.Client();
        addTearDown(client.close);

        final response = await client
            .post(
              server.baseUrl.replace(path: _events),
              headers: const {
                'content-type': 'application/json',
                'authorization': 'Bearer $_validToken',
              },
              body: _report([
                _event(
                  'action',
                  fields: const {
                    'action': 'add_item',
                    'status': 'succeeded',
                    'arguments': '{"id":"7"}',
                    'result': 'ok',
                    'content_cut': true,
                  },
                ),
              ]),
            )
            .timeout(const Duration(seconds: 3));

        expect(response.statusCode, 202);
        final activity = [
          for (final line in logs)
            Map<String, Object?>.from(jsonDecode(line) as Map),
        ].where((line) => line['record'] == 'activity').toList();
        expect(activity, hasLength(1));
        final line = activity.single;
        expect(line.containsKey('arguments'), isFalse);
        expect(line.containsKey('result'), isFalse);
        expect(line.containsKey('content_cut'), isFalse);
        expect(line['action'], 'add_item');
        expect(line['status'], 'succeeded');
      },
    );

    test('LOG_MESSAGES=on alone logs no action content', () async {
      final session = await RelaySession.start(
        extraEnv: const {'LOG_MESSAGES': 'on'},
      );
      addTearDown(session.close);
      final response = await session.post(
        _events,
        body: _report([
          _event(
            'action',
            fields: const {
              'action': 'add_item',
              'arguments': '{"ARGUMENT_SECRET":"x"}',
              'result': 'RESULT_SECRET',
              'content_cut': true,
            },
          ),
        ]),
        token: _validToken,
      );

      expect(response.statusCode, 202);
      final line = _activityLines(session).single;
      expect(line.containsKey('arguments'), isFalse);
      expect(line.containsKey('result'), isFalse);
      expect(line.containsKey('content_cut'), isFalse);
      expect(session.logs.join('\n').contains('SECRET'), isFalse);
    });

    test('LOG_ACTION_CONTENT=on alone logs no messages line', () async {
      final session = await contentSession();
      final response = await session.post(
        '/chat/completions',
        body: _chatBody,
        token: _validToken,
        headers: const {
          'x-shikkit-conversation-id': 'c1',
          'x-shikkit-record-messages': 'true',
        },
      );

      expect(response.statusCode, 200);
      expect(
        session.outcomes.where((line) => line['record'] == 'messages'),
        isEmpty,
      );
      expect(session.logs.join('\n').contains('"record":"messages"'), isFalse);
    });
  });

  group('paths and methods', () {
    test('a trailing slash is taken too', () async {
      final session = await RelaySession.start();
      try {
        final response = await session.post(
          '$_events/',
          body: _report([_event('turn', fields: _turnFields)]),
          token: _validToken,
        );
        expect(response.statusCode, 202);
        expect(_activityLines(session), hasLength(1));
      } finally {
        await session.close();
      }
    });

    test('under BASE_PATH it is served with the prefix only', () async {
      final session = await RelaySession.start(
        extraEnv: const {'BASE_PATH': '/prefix/v1'},
      );
      try {
        final prefixed = await session.post(
          '/prefix/v1$_events',
          body: _report([_event('turn', fields: _turnFields)]),
          token: _validToken,
        );
        final withSlash = await session.post(
          '/prefix/v1$_events/',
          body: _report([_event('turn', fields: _turnFields)]),
          token: _validToken,
        );
        final atRoot = await session.post(
          _events,
          body: _report([_event('turn', fields: _turnFields)]),
          token: _validToken,
        );

        expect(prefixed.statusCode, 202);
        expect(withSlash.statusCode, 202);
        expect(atRoot.statusCode, 404);
        expect(_activityLines(session), hasLength(2));
        expect(session.upstream.requests, isEmpty);
      } finally {
        await session.close();
      }
    });

    test('a path beside /events gives 404', () async {
      final session = await RelaySession.start();
      try {
        for (final path in [
          '/event',
          '/events/other',
          '/v1/events',
          '/eventsx',
          '/chat/completions/events',
        ]) {
          final response = await session.post(
            path,
            body: _report([_event('turn', fields: _turnFields)]),
            token: _validToken,
          );
          expect(response.statusCode, 404, reason: path);
          expect(
            session.outcomeFor(response),
            endedAs('refused'),
            reason: path,
          );
        }
        expect(_activityLines(session), isEmpty);
        expect(session.verifierCalls.calls, 0);
        expect(session.upstream.requests, isEmpty);
      } finally {
        await session.close();
      }
    });

    test(
      'a preflight from an allowed origin allows the conversation id header',
      () async {
        final session = await RelaySession.start(
          extraEnv: const {'CORS_ALLOWED_ORIGINS': 'https://app.example'},
        );
        try {
          final response = await session.options(
            _events,
            origin: 'https://app.example',
            headers: const {
              'access-control-request-headers':
                  'authorization, x-shikkit-conversation-id',
            },
          );

          expect(response.statusCode, 204);
          expect(
            response.headers['access-control-allow-origin'],
            'https://app.example',
          );
          expect(response.headers['access-control-allow-methods'], 'POST');
          expect(
            response.headers['access-control-allow-headers'],
            'authorization, x-shikkit-conversation-id',
          );
          expect(response.headers['access-control-max-age'], '600');
          expect(response.headers['access-control-allow-credentials'], isNull);
          expect(_activityLines(session), isEmpty);

          final other = await session.options(
            _events,
            origin: 'https://evil.example',
            headers: const {
              'access-control-request-headers': 'x-shikkit-conversation-id',
            },
          );
          expect(other.statusCode, 405);
          expect(other.headers['access-control-allow-origin'], isNull);
        } finally {
          await session.close();
        }
      },
    );

    test(
      'a preflight that asks for nothing allows the default headers',
      () async {
        final session = await RelaySession.start(
          extraEnv: const {'CORS_ALLOWED_ORIGINS': 'https://app.example'},
        );
        try {
          final response = await session.options(
            '$_events/',
            origin: 'https://app.example',
          );
          expect(response.statusCode, 204);
          expect(
            response.headers['access-control-allow-headers'],
            'Authorization, Content-Type',
          );
        } finally {
          await session.close();
        }
      },
    );

    test('another method gives 405', () async {
      final session = await RelaySession.start();
      try {
        final get = await session.get(_events);
        final put = await _put(session, _events);
        expect(get.statusCode, 405);
        expect(put.statusCode, 405);
        expect(session.outcomeFor(get), endedAs('refused'));
        expect(session.outcomeFor(put), endedAs('refused'));
        expect(_activityLines(session), isEmpty);
        expect(session.verifierCalls.calls, 0);
      } finally {
        await session.close();
      }
    });

    test('carries the request id on every answer', () async {
      final session = await RelaySession.start();
      try {
        final taken = await session.post(
          _events,
          body: _report([_event('turn', fields: _turnFields)]),
          token: _validToken,
        );
        final refused = await session.post(
          _events,
          body: '{"events":[]}',
          token: _validToken,
        );
        final unauthorized = await session.post(_events, body: '{"events":[]}');
        final notFound = await session.post('/event', body: '{"events":[]}');

        final ids = <String>{};
        for (final response in [taken, refused, unauthorized, notFound]) {
          final id = response.headers['x-shikkit-request-id'];
          expect(id, matches(RegExp(r'^[0-9a-f]{24}$')));
          expect(ids.add(id!), isTrue, reason: 'a request id repeats');
          final line = session.outcomeFor(response);
          expect(line['requestId'], id);
        }
        // Four request lines, plus one activity line for the report taken.
        expect(session.logs, hasLength(5));
      } finally {
        await session.close();
      }
    });

    test(
      'a refusal decided before the body is read closes the connection early',
      () async {
        final small = await RelaySession.start(maxRequestBytes: 4096);
        try {
          final exchange = await _rawExchange(
            small,
            bodyBytes: 4096,
            declaredBytes: 4096,
          );

          expect(exchange.status, 401);
          expect(exchange.error['code'], 'unauthenticated');
          expect(
            exchange.answeredAtBytes,
            0,
            reason: 'answered before a byte of the body',
          );
          expect(
            exchange.serverClosed,
            isTrue,
            reason: 'the connection stayed open',
          );
          expect(_activityLines(small), isEmpty);
        } finally {
          await small.close();
        }
      },
    );
  });

  group('the conversation id of a chat request', () {
    late RelaySession session;

    setUp(() async {
      // Every chat request of the group is answered by the upstream.
      session = await RelaySession.start(
        script: List.filled(
          8,
          UpstreamBehavior.json(
            text: 'ok',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ),
      );
    });

    tearDown(() async {
      await session.close();
    });

    Future<http.Response> chat(String? conversationId) {
      return session.post(
        '/chat/completions',
        body: _chatBody,
        token: _validToken,
        headers: conversationId == null
            ? null
            : {'X-ShikKit-Conversation-Id': conversationId},
      );
    }

    test('is on the request line when the header is well formed', () async {
      final response = await chat('0abcXYZ-_-9');

      expect(response.statusCode, 200);
      expect(session.outcomeFor(response)['conversationId'], '0abcXYZ-_-9');
    });

    test('is absent when the header is missing or badly formed', () async {
      for (final bad in [null, '', 'has space', 'a' * 65, 'conv.1', 'conv/1']) {
        final before = session.logs.length;
        final response = await chat(bad);

        expect(response.statusCode, 200);
        final line = session.outcomeFor(response);
        expect(line.containsKey('conversationId'), isFalse, reason: '$bad');
        expect(
          session.logs
              .skip(before)
              .expand((line) => [line])
              .any((line) => line.contains('conversationId')),
          isFalse,
          reason: '$bad',
        );
      }
    });

    test('is on the line of a refused chat request too', () async {
      // The limit of 1 token is passed once: the first call records 8.
      final limited = await RelaySession.start(limitTokens: 1);
      try {
        const header = {'X-ShikKit-Conversation-Id': 'conv-1'};
        Future<http.Response> limitedChat({String? token}) {
          return limited.post(
            '/chat/completions',
            body: _chatBody,
            token: token,
            headers: header,
          );
        }

        final first = await limitedChat(token: _validToken);
        final refused = await limitedChat(token: _validToken);
        final unauthenticated = await limitedChat();

        expect(first.statusCode, 200);
        expect(refused.statusCode, 429);
        expect(limited.outcomeFor(first)['conversationId'], 'conv-1');
        expect(limited.outcomeFor(refused)['conversationId'], 'conv-1');
        expect(unauthenticated.statusCode, 401);
        expect(
          limited.outcomeFor(unauthenticated)['conversationId'],
          'conv-1',
          reason: 'the line is per request, whatever its answer',
        );
      } finally {
        await limited.close();
      }
    });

    test('is never sent to the provider', () async {
      final response = await chat('conv-SECRET-1');

      expect(response.statusCode, 200);
      final request = session.upstream.requests.single;
      expect(
        request.headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('x-shikkit-conversation-id')),
      );
      expect(
        '${request.headers} ${request.body}',
        isNot(contains('conv-SECRET-1')),
      );
    });

    test('is not read from the body', () async {
      final response = await session.post(
        '/chat/completions',
        body:
            '{"model":"m","conversationId":"body-conv","messages":[{"role":"user","content":"hi"}]}',
        token: _validToken,
      );

      expect(response.statusCode, 200);
      expect(
        session.outcomeFor(response).containsKey('conversationId'),
        isFalse,
      );
    });

    test('is not taken from an events request', () async {
      final response = await session.post(
        _events,
        body: _report([_event('turn', fields: _turnFields)]),
        token: _validToken,
        headers: const {'X-ShikKit-Conversation-Id': 'conv-of-report'},
      );

      expect(response.statusCode, 202);
      expect(
        session.outcomeFor(response).containsKey('conversationId'),
        isFalse,
      );
    });
  });
}

const _turnFields = <String, Object?>{
  'turn_id': 't1',
  'stop_reason': 'completed',
};

/// The log line of the event `_event([type])` gives, with [fields] added.
Map<String, Object?> _line(
  String type, [
  Map<String, Object?> fields = const {},
]) {
  return {..._commonLine, 'type': type, ...fields};
}

const _commonLine = <String, Object?>{
  'record': 'activity',
  'userId': 'user-a',
  'id': 'e1',
  'type': 'action',
  'conversation_id': 'conv-1_ABC',
  'age_ms': 12,
};

/// A valid event of [type], [fields] on top of the common fields, [base]
/// replacing a common field.
Map<String, Object?> _event(
  String type, {
  Map<String, Object?> fields = const {},
  Map<String, Object?> base = const {},
}) {
  return {
    'id': 'e1',
    'type': type,
    'conversation_id': 'conv-1_ABC',
    'age_ms': 12,
    ...base,
    ...fields,
  };
}

/// The body of a report. [client] is left out when null.
String _report(List<Object?> events, {Object? client}) {
  return jsonEncode({'client': ?client, 'events': events});
}

List<Map<String, Object?>> _activityLines(RelaySession session) =>
    session.outcomes.where((line) => line['record'] == 'activity').toList();

List<Map<String, Object?>> _requestLines(RelaySession session) =>
    session.outcomes.where((line) => !line.containsKey('record')).toList();

Map<String, Object?> _lastRequestLine(RelaySession session) =>
    _requestLines(session).last;

/// `PUT [path]` with a bearer token.
Future<http.Response> _put(RelaySession session, String path) {
  return http
      .put(
        session.server.baseUrl.replace(path: path),
        headers: {'authorization': 'Bearer $_validToken'},
        body: '{"events":[]}',
      )
      .timeout(const Duration(seconds: 3));
}

/// `POST /events` with raw [bytes] as the body.
Future<http.Response> _postBytes(
  RelaySession session,
  List<int> bytes, {
  String? token,
}) {
  return http
      .post(
        session.server.baseUrl.replace(path: _events),
        headers: {
          'content-type': 'application/json',
          if (token != null) 'authorization': 'Bearer $token',
        },
        body: bytes,
      )
      .timeout(const Duration(seconds: 3));
}

/// One `POST /events` over a raw socket, with raw bytes for a body so the
/// declared size can differ from what is sent and the body can be chunked.
///
/// The body is [bodyBytes] of `x`, written in pauses of 2 ms so the relay
/// answers while it is still arriving. [declaredBytes] is the
/// `content-length` sent; without it the body is chunked.
Future<_RawExchange> _rawExchange(
  RelaySession session, {
  required int bodyBytes,
  int? declaredBytes,
  String? token,
}) async {
  final uri = session.server.baseUrl;
  final socket = await Socket.connect(uri.host, uri.port);
  // A destroyed socket fails `done`; nothing in this exchange needs that.
  unawaited(socket.done.then((_) {}, onError: (Object _) {}));
  final answer = StringBuffer();
  var written = 0;
  var answeredAtBytes = -1;
  var closed = false;
  final answered = Completer<void>();
  final connectionClosed = Completer<void>();
  void noteClose() {
    closed = true;
    if (!connectionClosed.isCompleted) connectionClosed.complete();
    if (!answered.isCompleted) answered.complete();
  }

  socket.listen(
    (chunk) {
      answer.write(latin1.decode(chunk, allowInvalid: true));
      if (!answered.isCompleted && answer.toString().contains('\r\n\r\n')) {
        answeredAtBytes = written;
        answered.complete();
      }
    },
    onError: (Object _) => noteClose(),
    onDone: noteClose,
  );

  final head = StringBuffer()
    ..write('POST $_events HTTP/1.1\r\n')
    ..write('host: ${uri.host}:${uri.port}\r\n')
    ..write('content-type: application/json\r\n');
  if (token != null) head.write('authorization: Bearer $token\r\n');
  if (declaredBytes != null) {
    head.write('content-length: $declaredBytes\r\n\r\n');
  } else {
    head.write('transfer-encoding: chunked\r\n\r\n');
  }
  socket.write(head.toString());
  // A moment for the relay to act on the head alone, so an answer that does
  // not wait for the body is seen before the first byte of it.
  await Future<void>.delayed(const Duration(milliseconds: 150));
  const chunkSize = 8 * 1024;
  while (written < bodyBytes && !closed) {
    final size = chunkSize < bodyBytes - written
        ? chunkSize
        : bodyBytes - written;
    if (declaredBytes == null) socket.write('${size.toRadixString(16)}\r\n');
    socket.write('x' * size);
    if (declaredBytes == null) socket.write('\r\n');
    written += size;
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  if (declaredBytes == null && !closed) socket.write('0\r\n\r\n');
  await answered.future.timeout(const Duration(seconds: 5));
  // The relay closes once it had, or gave up on, the rest of the body.
  await connectionClosed.future.timeout(
    const Duration(seconds: 2),
    onTimeout: () {},
  );
  socket.destroy();

  final text = answer.toString();
  final headEnd = text.indexOf('\r\n\r\n');
  return _RawExchange(
    status: int.parse(text.substring(0, headEnd).split(' ')[1]),
    error: Map<String, Object?>.from(
      (jsonDecode(text.substring(headEnd + 4))
              as Map<String, Object?>)['error']!
          as Map,
    ),
    answeredAtBytes: answeredAtBytes,
    serverClosed: closed,
  );
}

final class _RawExchange {
  _RawExchange({
    required this.status,
    required this.error,
    required this.answeredAtBytes,
    required this.serverClosed,
  });

  final int status;

  /// The `error` object of the answer's body.
  final Map<String, Object?> error;

  /// How many body bytes the client had written when the answer began.
  final int answeredAtBytes;

  /// Whether the relay closed the connection before the client did.
  final bool serverClosed;
}

/// A verifier that fails, as a broken auth service does.
final class _ThrowingVerifier implements TokenVerifier {
  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    throw StateError('verifier-detail');
  }
}
