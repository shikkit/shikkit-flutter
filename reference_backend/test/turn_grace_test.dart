import 'dart:convert';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/handler.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:shikkit_reference_backend/src/upstream/upstream_client.dart';
import 'package:shelf/shelf.dart' show Handler, Request, Response;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/request_end.dart';

/// Turn grace (CR-0024): after a user message is accepted under the limit,
/// up to four follow-up requests within 120 seconds are accepted although
/// the user is over the limit, and nothing else changes.
///
/// The relay is driven through `createHandler` with a fake clock, so the
/// time is moved by assignment instead of waiting. A request "costs" 8
/// tokens; `rig.big()` makes the next provider reply push the user past
/// the 100-token limit.
void main() {
  group('a turn admitted under the limit finishes', () {
    test('a follow-up is accepted after the usage passes the limit', () async {
      final rig = await _Rig.open();
      addTearDown(rig.close);

      expect((await rig.post(_user())).statusCode, 200);
      rig.big();
      expect((await rig.post(_tool())).statusCode, 200);

      // Over the limit now; the follow-up below is the defect case.
      final response = await rig.post(_tool());
      expect(response.statusCode, 200);
      expect(rig.outcomes.last, endedAs('completed'));
    });

    test('four follow-ups are accepted and the fifth is refused', () async {
      final rig = await _Rig.open();
      addTearDown(rig.close);

      await rig.post(_user());
      rig.big();
      await rig.post(_tool());

      for (var i = 0; i < 3; i++) {
        expect((await rig.post(_tool())).statusCode, 200, reason: 'call $i');
      }
      await _expectLimitRefused(rig.post(_tool()));
      expect(rig.upstream.requests, hasLength(5));
    });

    test('follow-ups accepted under the limit also count', () async {
      final rig = await _Rig.open();
      addTearDown(rig.close);

      await rig.post(_user());
      // Two follow-ups while the user is still under the limit.
      await rig.post(_tool());
      await rig.post(_tool());
      rig.big();
      // Third follow-up: pushes the usage past the limit.
      expect((await rig.post(_tool())).statusCode, 200);

      expect((await rig.post(_tool())).statusCode, 200); // fourth
      _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');
    });

    test('the allowance lasts 120 seconds and is not extended', () async {
      final rig = await _Rig.open();
      addTearDown(rig.close);

      await rig.post(_user()); // allowance starts at 12:00:00
      rig.big();
      await rig.post(_tool());
      rig.now = rig.now.add(const Duration(seconds: 90));

      expect((await rig.post(_tool())).statusCode, 200);
      // A follow-up never moves the end of the window: 120 s from the user
      // message, not from the follow-up above.
      rig.now = DateTime.utc(2026, 12, 25, 12, 2);
      expect((await rig.post(_tool())).statusCode, 200);
      rig.now = rig.now.add(const Duration(milliseconds: 1));
      _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');
    });

    test('a new accepted user message restores the calls', () async {
      // Room for four requests under the limit, so a second user message
      // still fits after the first allowance has spent two of its calls.
      final rig = await _Rig.open(limitTokens: 40);
      addTearDown(rig.close);

      await rig.post(_user()); // 8
      await rig.post(_tool()); // 16
      await rig.post(_tool()); // 24, two calls left on the first allowance

      rig.now = rig.now.add(const Duration(seconds: 100));
      expect((await rig.post(_user())).statusCode, 200); // 32

      rig.big();
      expect((await rig.post(_tool())).statusCode, 200); // over the limit
      // At 200 s the first allowance is long gone; the new one has four
      // calls, and the two left on the old one are not added to them.
      rig.now = DateTime.utc(2026, 12, 25, 12, 3, 20);
      expect((await rig.post(_tool())).statusCode, 200);
      expect((await rig.post(_tool())).statusCode, 200);
      expect((await rig.post(_tool())).statusCode, 200);
      _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');
    });

    test('a new accepted user message starts a fresh 120 seconds', () async {
      final rig = await _Rig.open(limitTokens: 40);
      addTearDown(rig.close);

      rig.now = DateTime.utc(2026, 12, 25, 12); // 12:00:00
      await rig.post(_user());
      rig.now = rig.now.add(const Duration(seconds: 100)); // 12:01:40
      expect((await rig.post(_user())).statusCode, 200);
      rig.big();
      expect((await rig.post(_tool())).statusCode, 200);

      // 12:03:40: the first allowance would have ended at 12:02:00.
      rig.now = DateTime.utc(2026, 12, 25, 12, 3, 40);
      expect((await rig.post(_tool())).statusCode, 200);
      rig.now = rig.now.add(const Duration(milliseconds: 1));
      _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');
    });
  });

  group('the limit still stops new messages', () {
    test(
      'a user message over the limit is refused and starts nothing',
      () async {
        final rig = await _Rig.open();
        addTearDown(rig.close);

        await rig.post(_user());
        rig.big();
        await rig.post(_tool());
        // The allowance of that user message is used up.
        for (var i = 0; i < 3; i++) {
          await rig.post(_tool());
        }

        await _expectLimitRefused(rig.post(_user()));
        expect(
          rig.outcomes.last,
          endedAs('refused', reason: 'usage_limit_reached'),
        );
        // It gave no new calls: the next follow-up is refused too.
        _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');
        expect(rig.upstream.requests, hasLength(5));
      },
    );

    test(
      'a refused user message neither cancels nor renews an allowance',
      () async {
        final rig = await _Rig.open();
        addTearDown(rig.close);

        await rig.post(_user()); // allowance starts at 12:00:00
        await rig.post(_tool()); // call 1
        rig.big();
        await rig.post(_tool()); // call 2, over the limit

        rig.now = rig.now.add(const Duration(seconds: 60));
        _expectError(await rig.post(_user()), 429, 'usage_limit_reached');

        rig.now = DateTime.utc(2026, 12, 25, 12, 1, 40);
        expect((await rig.post(_tool())).statusCode, 200); // call 3
        rig.now = DateTime.utc(2026, 12, 25, 12, 2);
        expect((await rig.post(_tool())).statusCode, 200); // call 4
        // Had the refusal renewed the allowance, this would still be valid.
        rig.now = rig.now.add(const Duration(milliseconds: 1));
        _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');
      },
    );

    test('a follow-up with no accepted user message is refused', () async {
      final rig = await _Rig.open();
      addTearDown(rig.close);

      // Under the limit, a follow-up is admitted by the ordinary check and
      // its usage is recorded; no user message was ever accepted.
      rig.big();
      expect((await rig.post(_tool(), token: 'b')).statusCode, 200);

      _expectError(
        await rig.post(_tool(), token: 'b'),
        429,
        'usage_limit_reached',
      );
    });

    test('the other checks are unchanged during grace', () async {
      final rig = await _Rig.open();
      addTearDown(rig.close);

      await rig.post(_user());
      rig.big();
      await rig.post(_tool());
      expect((await rig.post(_user())).statusCode, 429); // over the limit

      rig.killSwitch.active = true;
      _expectError(await rig.post(_tool()), 503, 'assistant_disabled');
      rig.killSwitch.active = false;

      _expectError(
        await rig.post(_tool(), token: 'bad'),
        401,
        'unauthenticated',
      );

      rig.pilot.ids = {'user-b'};
      _expectError(await rig.post(_tool()), 503, 'assistant_disabled');
      rig.pilot.ids = {'user-a', 'user-b'};

      _expectError(
        await rig.post(_tool(content: 'x' * 300000)),
        413,
        'request_too_large',
      );
      expect(rig.upstream.requests, hasLength(2));

      // None of the four refusals used a call: the three left after the
      // one that pushed the usage past the limit are still there.
      for (var i = 0; i < 3; i++) {
        expect((await rig.post(_tool())).statusCode, 200, reason: 'call $i');
      }
      _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');
    });

    test(
      'too many requests at once refuses a follow-up and keeps its call',
      () async {
        final rig = await _Rig.open(maxConcurrent: 1);
        addTearDown(rig.close);

        // A user message whose reply streams for a while and then reports a
        // usage past the limit.
        rig.upstream.enqueue(
          UpstreamBehavior.sse(
            frames: [
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'working'},
                  },
                ],
              }, delayBefore: const Duration(seconds: 1)),
            ],
            promptTokens: 150,
            completionTokens: 0,
          ),
        );
        final first = rig.post(_user(stream: true));
        await _until(() => rig.upstream.requests.isNotEmpty);

        // The user's only slot is taken, so the follow-up is refused.
        _expectError(await rig.post(_tool()), 429, 'too_many_requests');
        expect(
          rig.outcomes.last,
          endedAs('refused', reason: 'too_many_requests'),
        );
        expect((await first).statusCode, 200);

        // Over the limit, slot free again: the refused call was not used up.
        final response = await rig.post(_tool());
        expect(response.statusCode, 200);
        expect(rig.outcomes.last['grace'], isTrue);
      },
    );

    test('a follow-up refused by the clamp does not use up its call', () async {
      final rig = await _Rig.open();
      addTearDown(rig.close);

      await rig.post(_user());
      rig.big();
      await rig.post(_tool()); // call 1, over the limit

      // Passes the shape check and is admitted, then refused by the clamp.
      _expectError(
        await rig.post(_tool(extra: {'max_tokens': 'x'})),
        400,
        'invalid_request',
      );
      _expectError(
        await rig.post(_tool(content: 'x' * 70000)),
        413,
        'request_too_large',
      );

      for (var i = 0; i < 3; i++) {
        expect((await rig.post(_tool())).statusCode, 200, reason: 'call $i');
      }
      _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');
    });

    test('a user message refused by the clamp starts no allowance', () async {
      final rig = await _Rig.open();
      addTearDown(rig.close);

      _expectError(
        await rig.post(_user(extra: {'max_tokens': 'x'})),
        400,
        'invalid_request',
      );

      // Over the limit through an ordinary follow-up, which has no allowance.
      rig.big();
      final push = await rig.post(_tool());
      expect(push.statusCode, 200);
      expect(rig.outcomes.last.containsKey('grace'), isFalse);

      _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');
    });

    test('a store failure on admit gives the call back', () async {
      final rig = await _Rig.open();
      addTearDown(rig.close);

      await rig.post(_user());
      rig.big();
      await rig.post(_tool());

      rig.store.failNextAdmit();
      _expectError(await rig.post(_tool()), 503, 'upstream_unavailable');

      expect((await rig.post(_tool())).statusCode, 200);
    });

    test(
      'two concurrent follow-ups with one call: exactly one is accepted',
      () async {
        final rig = await _Rig.open(env: {'TURN_GRACE_CALLS': '1'});
        addTearDown(rig.close);

        // The reply to the user message itself pushes the usage past the
        // limit, so the single call is still unused.
        rig.big();
        await rig.post(_user());

        final responses = await Future.wait([
          rig.post(_tool()),
          rig.post(_tool()),
        ]);
        final statuses =
            responses.map((response) => response.statusCode).toList()..sort();
        expect(statuses, [200, 429]);
        final refused = responses.singleWhere((r) => r.statusCode == 429);
        expect(await _errorCode(refused), 'usage_limit_reached');
        expect(rig.upstream.requests, hasLength(2));
      },
    );

    test("one user's allowance is not usable by another", () async {
      final rig = await _Rig.open();
      addTearDown(rig.close);

      await rig.post(_user()); // user-a gets an allowance
      rig.big();
      expect((await rig.post(_tool(), token: 'b')).statusCode, 200);

      // user-b is over the limit and never had a user message accepted.
      _expectError(
        await rig.post(_tool(), token: 'b'),
        429,
        'usage_limit_reached',
      );
      expect((await rig.post(_tool())).statusCode, 200);
    });

    test(
      'a malformed body from an over-limit user is 400 and takes no slot',
      () async {
        final rig = await _Rig.open();
        addTearDown(rig.close);

        await rig.post(_user());
        rig.big();
        await rig.post(_tool());
        final admits = rig.store.limits.length;

        final response = await rig.post('{');
        _expectError(response, 400, 'invalid_request');
        expect(
          rig.outcomes.last,
          endedAs('refused', reason: 'invalid_request'),
        );
        expect(rig.store.limits, hasLength(admits));
      },
    );

    test(
      'a follow-up gets no grace from a new handler over the same store',
      () async {
        final rig = await _Rig.open();
        addTearDown(rig.close);

        await rig.post(_user());
        rig.big();
        await rig.post(_tool());

        // A restart: same usage store, new handler.
        rig.rebuildHandler();
        _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');
      },
    );

    test(
      'after the limit window rolls over, requests are admitted normally',
      () async {
        final rig = await _Rig.open();
        addTearDown(rig.close);

        await rig.post(_user());
        rig.big();
        await rig.post(_tool());
        _expectError(await rig.post(_user()), 429, 'usage_limit_reached');

        rig.now = DateTime.utc(2026, 12, 26, 0, 0, 1);
        expect((await rig.post(_user())).statusCode, 200);
        expect(rig.store.limits.last, _limit);
        expect(rig.outcomes.last.containsKey('grace'), isFalse);
        expect((await rig.post(_user())).statusCode, 200);
        expect(rig.store.limits.last, _limit);
        expect(rig.outcomes.last.containsKey('grace'), isFalse);
      },
    );

    test('a request that is neither a user message nor a follow-up', () async {
      final rig = await _Rig.open();
      addTearDown(rig.close);

      final shapes = [
        {'messages': []},
        {
          'messages': ['not a message'],
        },
        {
          'messages': [
            {'role': 'assistant', 'content': 'still thinking'},
          ],
        },
        {
          'messages': [
            {'role': 'tool', 'content': _toolText},
            {'role': 'user', 'content': _userText},
            'role',
          ],
        },
      ];
      // Under the limit each is admitted by the ordinary check and starts
      // no allowance.
      for (final shape in shapes) {
        final response = await rig.post(jsonEncode(shape));
        expect(response.statusCode, 200, reason: '$shape');
        expect(rig.outcomes.last.containsKey('grace'), isFalse);
      }

      // Over the limit, the same shapes are refused like any other request.
      rig.big();
      expect((await rig.post(_tool())).statusCode, 200);
      for (final shape in shapes) {
        final response = await rig.post(jsonEncode(shape));
        _expectError(response, 429, 'usage_limit_reached', reason: '$shape');
      }
      _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');
    });
  });

  group('stream and log', () {
    test(
      'a streamed follow-up accepted over the limit ends with DONE',
      () async {
        final rig = await _Rig.open();
        addTearDown(rig.close);

        await rig.post(_user());
        rig.big();
        await rig.post(_tool());
        rig.upstream.enqueue(
          UpstreamBehavior.sse(
            frames: [
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'the action worked'},
                  },
                ],
              }),
              UpstreamFrame({
                'choices': [
                  {'delta': {}, 'finish_reason': 'stop'},
                ],
              }),
            ],
            promptTokens: 6,
            completionTokens: 2,
          ),
        );

        final response = await rig.post(_tool(stream: true));
        expect(response.statusCode, 200);
        final text = await response.readAsString();
        final frames = text
            .split('\n\n')
            .where((frame) => frame.trim().isNotEmpty)
            .toList();
        expect(frames.last, 'data: [DONE]');
        expect(frames.where((frame) => frame.contains('[DONE]')), hasLength(1));
        expect(text, isNot(contains('upstream_unavailable')));
        expect(text, isNot(contains('"error"')));

        final outcome = rig.outcomes.last;
        expect(outcome['status'], 200);
        expect(outcome, endedAs('completed'));
        expect(outcome['promptTokens'], 6);
        expect(outcome['completionTokens'], 2);
        expect(outcome['grace'], isTrue);
        expect(rig.store.recordedTokens.last, 8);
      },
    );

    test('the log marks only a request accepted on an allowance', () async {
      final rig = await _Rig.open();
      addTearDown(rig.close);

      await rig.post(_user());
      _expectGrace(rig.outcomes.last, false); // user message

      await rig.post(_tool()); // under the limit, on the allowance
      _expectGrace(rig.outcomes.last, true);

      rig.big();
      await rig.post(_tool());
      _expectGrace(rig.outcomes.last, true);
      await rig.post(_tool());
      await rig.post(_tool());

      await rig.post(_tool()); // fifth: refused
      _expectGrace(rig.outcomes.last, false);
      expect(rig.outcomes.last['status'], 429);

      await rig.post(_user()); // user message: refused
      _expectGrace(rig.outcomes.last, false);

      await rig.post(_tool(), token: 'b'); // no allowance for user-b
      _expectGrace(rig.outcomes.last, false);
      expect(rig.outcomes.last['status'], 200);

      expect(rig.logs, isNotEmpty);
      for (final line in rig.logs) {
        expect(line.contains(_userText), isFalse, reason: line);
        expect(line.contains(_toolText), isFalse, reason: line);
        expect(line.contains('still thinking'), isFalse, reason: line);
      }
    });
  });

  group('the operator controls grace', () {
    test('zero calls turns grace off', () async {
      final rig = await _Rig.open(env: {'TURN_GRACE_CALLS': '0'});
      addTearDown(rig.close);

      await rig.post(_user());
      rig.big();
      // Admitted by the ordinary check: the user is still under the limit.
      expect((await rig.post(_tool())).statusCode, 200);

      _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');
      _expectError(await rig.post(_user()), 429, 'usage_limit_reached');
      expect(rig.logs.where((line) => line.contains('grace')), isEmpty);
    });

    test('two calls in ten seconds are applied', () async {
      final rig = await _Rig.open(
        env: {'TURN_GRACE_CALLS': '2', 'TURN_GRACE_SECONDS': '10'},
      );
      addTearDown(rig.close);

      for (final token in ['a', 'b', 'c']) {
        await rig.post(_user(), token: token);
        rig.big();
        await rig.post(_tool(), token: token); // call 1 for each user
      }

      // user-a: the second call is accepted, the third refused.
      expect((await rig.post(_tool())).statusCode, 200);
      _expectError(await rig.post(_tool()), 429, 'usage_limit_reached');

      // Exactly ten seconds after the user message is still inside.
      rig.now = rig.now.add(const Duration(seconds: 10));
      expect((await rig.post(_tool(), token: 'b')).statusCode, 200);

      // user-c has a call left, but the ten seconds are over.
      rig.now = rig.now.add(const Duration(seconds: 1));
      _expectError(
        await rig.post(_tool(), token: 'c'),
        429,
        'usage_limit_reached',
      );
    });
  });
}

const _limit = 100;

const _userText = 'user-text-never-logged-7f3a';
const _toolText = 'tool-text-never-logged-9c1d';

/// A provider reply that costs 8 tokens.
const _ok = UpstreamBehavior.json(
  text: 'ok',
  promptTokens: 5,
  completionTokens: 3,
);

/// A provider reply that pushes the user past [_limit].
const _big = UpstreamBehavior.json(
  text: 'ok',
  promptTokens: 150,
  completionTokens: 0,
);

/// One relay under test: the handler is called in-process with a mutable
/// clock.
final class _Rig {
  _Rig._(this.config, this.upstream, this.store, this.client);

  final BackendConfig config;
  final FakeUpstream upstream;
  final _Spy store;
  final UpstreamClient client;
  final logs = <String>[];
  final killSwitch = _KillSwitch();
  final pilot = _PilotList();

  /// The time the relay sees. Move it to pass time.
  DateTime now = DateTime.utc(2026, 12, 25, 12);

  late Handler handler;

  static Future<_Rig> open({
    int limitTokens = _limit,
    int maxConcurrent = 2,
    Map<String, String> env = const {},
  }) async {
    final upstream = await FakeUpstream.start(every: _ok);
    final config = BackendConfig.fromEnvironment({
      'PROVIDER_API_KEY': 'sk-turn-grace-test',
      'UPSTREAM_BASE_URL': upstream.baseUrl,
      'MODEL': 'server-model',
      'AUTH_MODE': 'custom',
      'ENVIRONMENT': 'development',
      'LIMIT_TOKENS': '$limitTokens',
      'MAX_CONCURRENT_PER_USER': '$maxConcurrent',
      'UPSTREAM_TIMEOUT_SECONDS': '5',
      'STREAM_IDLE_TIMEOUT_SECONDS': '5',
      ...env,
    });
    final rig = _Rig._(
      config,
      upstream,
      _Spy(),
      UpstreamClient(
        apiKey: config.providerApiKey,
        baseUrl: config.upstreamBaseUrl,
        timeout: config.upstreamTimeout,
        idleTimeout: config.idleTimeout,
      ),
    );
    rig.rebuildHandler();
    return rig;
  }

  /// A new handler over the same store: what a restart leaves.
  void rebuildHandler() {
    handler = createHandler(
      config: config,
      verifier: _Tokens(),
      store: store,
      killSwitch: killSwitch,
      upstream: client,
      allowlist: pilot,
      logger: logs.add,
      clock: () => now,
    );
  }

  /// Makes the next provider reply push the user past the limit.
  void big() => upstream.enqueue(_big);

  /// Sends one chat request. Token `a`, `b` or `c` is a different user.
  Future<Response> post(String body, {String token = 'a'}) async {
    return await handler(
      Request(
        'POST',
        Uri.parse('http://localhost/chat/completions'),
        headers: {'authorization': 'Bearer $token'},
        body: utf8.encode(body),
      ),
    );
  }

  /// Decoded log lines, oldest first.
  List<Map<String, Object?>> get outcomes => logs
      .map((line) => Map<String, Object?>.from(jsonDecode(line) as Map))
      .toList();

  Future<void> close() async {
    await client.close();
    await upstream.close();
  }
}

/// The usage store with what was asked of it recorded.
final class _Spy implements UsageStore {
  _Spy();

  final MemoryUsageStore _inner = MemoryUsageStore();

  /// `limitTokens` of every `admit`, in order.
  final limits = <int>[];

  /// `maxConcurrent` of every `admit`, in order.
  final concurrentLimits = <int>[];

  /// Tokens of every `record`, in order.
  final recordedTokens = <int>[];

  bool _failNextAdmit = false;

  /// Makes the next `admit` throw, like a store that cannot be reached.
  void failNextAdmit() => _failNextAdmit = true;

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) async {
    limits.add(limitTokens);
    concurrentLimits.add(maxConcurrent);
    // A real store answers after a pause, so other requests run meanwhile.
    await Future<void>.delayed(Duration.zero);
    if (_failNextAdmit) {
      _failNextAdmit = false;
      throw StateError('usage store is unreachable');
    }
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
    recordedTokens.add(tokens);
    return _inner.record(userId, tokens, now, window: window);
  }

  @override
  Future<void> release(String userId) => _inner.release(userId);
}

/// `a`, `b` and `c` are three users; any other token is refused.
final class _Tokens implements TokenVerifier {
  const _Tokens();

  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    if (bearerToken != 'a' && bearerToken != 'b' && bearerToken != 'c') {
      return null;
    }
    return VerifiedUser('user-$bearerToken');
  }
}

/// Off switch the test flips.
final class _KillSwitch implements KillSwitch {
  bool active = false;

  @override
  bool isActive() => active;
}

/// Pilot list the test changes.
final class _PilotList implements Allowlist {
  Set<String> ids = {'user-a', 'user-b', 'user-c'};

  @override
  bool admits(String userId) => ids.contains(userId);
}

/// A request whose last message is from the user.
String _user({bool stream = false, Map<String, Object?> extra = const {}}) {
  return jsonEncode({
    'model': 'client-model',
    'messages': [
      {'role': 'user', 'content': _userText},
    ],
    if (stream) 'stream': true,
    ...extra,
  });
}

/// A request whose last message is an action result: the turn continues.
String _tool({
  bool stream = false,
  String content = _toolText,
  Map<String, Object?> extra = const {},
}) {
  return jsonEncode({
    'model': 'client-model',
    'messages': [
      {'role': 'user', 'content': _userText},
      {
        'role': 'assistant',
        'content': null,
        'tool_calls': [
          {
            'id': 'call_1',
            'type': 'function',
            'function': {'name': 'look_up'},
          },
        ],
      },
      {'role': 'tool', 'tool_call_id': 'call_1', 'content': content},
    ],
    if (stream) 'stream': true,
    ...extra,
  });
}

Future<void> _expectError(
  Response response,
  int status,
  String code, {
  String? reason,
}) async {
  expect(response.statusCode, status, reason: reason);
  expect(await _errorCode(response), code, reason: reason);
}

Future<String> _errorCode(Response response) async {
  final decoded = jsonDecode(await response.readAsString()) as Map;
  return (decoded['error'] as Map)['code'] as String;
}

/// The request was refused as "usage limit reached", with the end of the
/// 24 hour window that contains the test clock's start as `reset_at`.
Future<void> _expectLimitRefused(Future<Response> pending) async {
  final response = await pending;
  expect(response.statusCode, 429);
  final decoded = jsonDecode(await response.readAsString()) as Map;
  final error = decoded['error'] as Map;
  expect(error['code'], 'usage_limit_reached');
  final resetAt = error['reset_at'];
  expect(resetAt, isA<String>());
  expect(DateTime.parse(resetAt as String).toUtc(), DateTime.utc(2026, 12, 26));
}

/// The log record carries `grace` set to [expected], or no `grace` at all
/// when [expected] is false.
void _expectGrace(Map<String, Object?> outcome, bool expected) {
  if (expected) {
    expect(outcome['grace'], isTrue, reason: '$outcome');
  } else {
    expect(outcome.containsKey('grace'), isFalse, reason: '$outcome');
  }
}

Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for the handler');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
