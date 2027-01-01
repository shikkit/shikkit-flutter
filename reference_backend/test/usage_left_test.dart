import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/relay_session.dart';
import 'support/request_end.dart';

const _allowances = '/allowances';
const _token = 'good';
const _auth = {'authorization': 'Bearer $_token'};
const _day = Duration(hours: 24);

Map<String, Object?> _body(http.Response response) =>
    jsonDecode(response.body) as Map<String, Object?>;

Map<String, Object?> _usage(http.Response response) {
  final body = _body(response);
  expect(body, contains('usage'));
  return body['usage'] as Map<String, Object?>;
}

Object? _errorCode(http.Response response) {
  final body = _body(response);
  return (body['error'] as Map<String, Object?>)['code'];
}

final class _Users implements TokenVerifier {
  const _Users(this.users);

  final Map<String, String> users;

  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    final id = users[bearerToken];
    return id == null ? null : VerifiedUser(id);
  }
}

/// A store written before usage existed: it can count tokens but not report
/// them.
final class _PlainStore implements UsageStore {
  final MemoryUsageStore _inner = MemoryUsageStore();

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) {
    return _inner.admit(
      userId,
      now,
      limitTokens: limitTokens,
      window: window,
      maxConcurrent: maxConcurrent,
    );
  }

  @override
  Future<void> record(
    String userId,
    int tokens,
    DateTime now, {
    required Duration window,
  }) {
    return _inner.record(userId, tokens, now, window: window);
  }

  @override
  Future<void> release(String userId) => _inner.release(userId);
}

final class _ThrowingReader implements UsageStore, UsageReader {
  final MemoryUsageStore _inner = MemoryUsageStore();

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) {
    return _inner.admit(
      userId,
      now,
      limitTokens: limitTokens,
      window: window,
      maxConcurrent: maxConcurrent,
    );
  }

  @override
  Future<void> record(
    String userId,
    int tokens,
    DateTime now, {
    required Duration window,
  }) {
    return _inner.record(userId, tokens, now, window: window);
  }

  @override
  Future<void> release(String userId) => _inner.release(userId);

  @override
  Future<int> usedTokens(
    String userId,
    DateTime now, {
    required Duration window,
  }) {
    throw StateError('usage unreadable');
  }
}

void main() {
  group('usage in GET /allowances', () {
    test('reports the share used and the UTC end of the window', () async {
      final now = DateTime.utc(2027, 1, 1, 10, 20);
      final session = await RelaySession.start(
        limitTokens: 1000,
        clock: () => now,
        extraEnv: const {'ACTIONS_OFF': 'submit_order'},
      );
      addTearDown(session.close);
      await session.spy.record('user-a', 620, now, window: _day);

      final response = await session.get(_allowances, headers: _auth);

      expect(response.statusCode, 200);
      expect(response.headers['content-type'], contains('application/json'));
      expect(response.headers['cache-control'], 'no-store');
      expect(_body(response), {
        'actions_off': ['submit_order'],
        'usage': {
          'used_percent': 62,
          'resets_at': DateTime.utc(2027, 1, 2).toIso8601String(),
        },
      });
    });

    test('99.9% used says 99', () async {
      final now = DateTime.utc(2027, 1, 1, 10);
      final session = await RelaySession.start(
        limitTokens: 1000,
        clock: () => now,
      );
      addTearDown(session.close);
      await session.spy.record('user-a', 999, now, window: _day);

      final response = await session.get(_allowances, headers: _auth);

      expect(_usage(response)['used_percent'], 99);
    });

    test('says 100 exactly when the next message is refused, and matches '
        'the refusal reset time', () async {
      final now = DateTime.utc(2027, 1, 1, 10);
      final session = await RelaySession.start(
        limitTokens: 10,
        clock: () => now,
      );
      addTearDown(session.close);
      await session.spy.record('user-a', 9, now, window: _day);

      final almost = await session.get(_allowances, headers: _auth);
      expect(_usage(almost)['used_percent'], 90);

      final admitted = await session.post(
        '/chat/completions',
        body: '{"model":"m","messages":[{"role":"user","content":"hi"}]}',
        token: _token,
      );
      expect(admitted.statusCode, 200);

      final refused = await session.post(
        '/chat/completions',
        body: '{"model":"m","messages":[{"role":"user","content":"hi"}]}',
        token: _token,
      );
      expect(refused.statusCode, 429);
      final error = _body(refused)['error'] as Map<String, Object?>;

      final readsBefore = (
        session.spy.admitCalls,
        session.spy.recordCalls,
        session.spy.releaseCalls,
        session.upstream.requests.length,
      );
      final response = await session.get(_allowances, headers: _auth);
      final again = await session.get(_allowances, headers: _auth);

      expect(response.statusCode, 200);
      final usage = _usage(response);
      expect(usage['used_percent'], 100);
      expect(usage['resets_at'], error['reset_at']);
      expect(_usage(again), usage);
      expect((
        session.spy.admitCalls,
        session.spy.recordCalls,
        session.spy.releaseCalls,
        session.upstream.requests.length,
      ), readsBefore);
    });

    test('a read uses no slot', () async {
      final now = DateTime.utc(2027, 1, 1, 10);
      final session = await RelaySession.start(
        limitTokens: 1000,
        maxConcurrent: 1,
        clock: () => now,
        script: const [
          UpstreamBehavior.json(
            text: 'one',
            promptTokens: 1,
            completionTokens: 1,
          ),
          UpstreamBehavior.json(
            text: 'two',
            promptTokens: 1,
            completionTokens: 1,
          ),
        ],
      );
      addTearDown(session.close);

      final first = await session.post(
        '/chat/completions',
        body: '{"model":"m","messages":[{"role":"user","content":"hi"}]}',
        token: _token,
      );
      expect(first.statusCode, 200);
      expect((await session.get(_allowances, headers: _auth)).statusCode, 200);
      expect((await session.get(_allowances, headers: _auth)).statusCode, 200);
      final second = await session.post(
        '/chat/completions',
        body: '{"model":"m","messages":[{"role":"user","content":"hi"}]}',
        token: _token,
      );
      expect(second.statusCode, 200, reason: second.body);
    });

    test('one user never sees another user usage', () async {
      final now = DateTime.utc(2027, 1, 1, 10);
      final session = await RelaySession.start(
        limitTokens: 1000,
        clock: () => now,
        verifier: const _Users({'token-a': 'user-a', 'token-b': 'user-b'}),
      );
      addTearDown(session.close);
      await session.spy.record('user-a', 250, now, window: _day);

      final a = await session.get(
        _allowances,
        headers: const {'authorization': 'Bearer token-a'},
      );
      final b = await session.get(
        _allowances,
        headers: const {'authorization': 'Bearer token-b'},
      );
      expect(_usage(a)['used_percent'], 25);
      expect(_usage(b)['used_percent'], 0);

      await session.spy.record('user-b', 500, now, window: _day);
      final againA = await session.get(
        _allowances,
        headers: const {'authorization': 'Bearer token-a'},
      );
      final againB = await session.get(
        _allowances,
        headers: const {'authorization': 'Bearer token-b'},
      );
      expect(_usage(againA)['used_percent'], 25);
      expect(_usage(againB)['used_percent'], 50);
    });

    test('a new window gives 0', () async {
      var now = DateTime.utc(2027, 1, 1, 10);
      final session = await RelaySession.start(
        limitTokens: 1000,
        clock: () => now,
      );
      addTearDown(session.close);
      await session.spy.record('user-a', 400, now, window: _day);

      final before = await session.get(_allowances, headers: _auth);
      expect(_usage(before)['used_percent'], 40);
      expect(
        _usage(before)['resets_at'],
        DateTime.utc(2027, 1, 2).toIso8601String(),
      );

      now = DateTime.utc(2027, 1, 2);
      final after = await session.get(_allowances, headers: _auth);
      expect(_usage(after)['used_percent'], 0);
      expect(
        _usage(after)['resets_at'],
        DateTime.utc(2027, 1, 3).toIso8601String(),
      );
    });

    test(
      'a store that is not a UsageReader sends only the switched-off list',
      () async {
        final session = await RelaySession.start(
          store: _PlainStore(),
          extraEnv: const {'ACTIONS_OFF': 'lookup_status'},
        );
        addTearDown(session.close);

        final response = await session.get(_allowances, headers: _auth);

        expect(response.statusCode, 200);
        expect(response.headers['cache-control'], 'no-store');
        expect(_body(response), {
          'actions_off': ['lookup_status'],
        });
      },
    );

    test(
      'a store whose read throws sends only the switched-off list',
      () async {
        final session = await RelaySession.start(
          store: _ThrowingReader(),
          extraEnv: const {'ACTIONS_OFF': 'lookup_status'},
        );
        addTearDown(session.close);

        final response = await session.get(_allowances, headers: _auth);

        expect(response.statusCode, 200);
        expect(_body(response), {
          'actions_off': ['lookup_status'],
        });
      },
    );

    test(
      'kill switch, missing token and allowlist answers are unchanged',
      () async {
        final killed = await RelaySession.start(killActive: true);
        addTearDown(killed.close);
        final killAnswer = await killed.get(_allowances, headers: _auth);
        expect(killAnswer.statusCode, 503);
        expect(_errorCode(killAnswer), 'assistant_disabled');
        expect(
          killed.outcomeFor(killAnswer),
          endedAs('refused', reason: 'assistant_disabled'),
        );

        final sessions = await RelaySession.start();
        addTearDown(sessions.close);
        final missing = await sessions.get(_allowances);
        expect(missing.statusCode, 401);
        expect(_errorCode(missing), 'unauthenticated');
        expect(
          sessions.outcomeFor(missing),
          endedAs('refused', reason: 'unauthenticated'),
        );

        final limited = await RelaySession.start(
          extraEnv: const {'ALLOWLIST': 'someone-else'},
        );
        addTearDown(limited.close);
        final blocked = await limited.get(_allowances, headers: _auth);
        expect(blocked.statusCode, 503);
        expect(_errorCode(blocked), 'assistant_disabled');
        expect(
          limited.outcomeFor(blocked),
          endedAs('refused', reason: 'assistant_disabled'),
        );
      },
    );
  });
}
