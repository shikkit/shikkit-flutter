import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/relay_session.dart';

/// CR-0004: `BASE_PATH` serves chat under the prefix and keeps root health.
void main() {
  const chatBody = '{"model":"m","messages":[{"role":"user","content":"hi"}]}';

  group('with BASE_PATH=/prefix/v1', () {
    late RelaySession prefixed;
    late RelaySession plain;

    setUp(() async {
      prefixed = await RelaySession.start(
        extraEnv: {'BASE_PATH': '/prefix/v1'},
        script: List.filled(
          4,
          UpstreamBehavior.json(
            text: 'ok',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ),
      );
      plain = await RelaySession.start();
    });

    tearDown(() async {
      await prefixed.close();
      await plain.close();
    });

    test('prefixed chat returns the same body as the root behavior', () async {
      final atRoot = await plain.post(
        '/chat/completions',
        body: chatBody,
        token: 'good',
      );
      final underPrefix = await prefixed.post(
        '/prefix/v1/chat/completions',
        body: chatBody,
        token: 'good',
      );
      expect(atRoot.statusCode, 200);
      expect(underPrefix.statusCode, 200);
      expect(underPrefix.body, atRoot.body);
    });

    test('prefixed chat also answers with one trailing slash', () async {
      final response = await prefixed.post(
        '/prefix/v1/chat/completions/',
        body: chatBody,
        token: 'good',
      );
      expect(response.statusCode, 200);
    });

    test('health answers under the prefix and at the root', () async {
      expect((await prefixed.get('/prefix/v1/healthz')).statusCode, 200);
      expect((await prefixed.get('/healthz')).statusCode, 200);
    });

    test('root chat is 404 with zero upstream and store calls', () async {
      final response = await prefixed.post(
        '/chat/completions',
        body: chatBody,
        token: 'good',
      );
      expect(response.statusCode, 404);
      expect(prefixed.upstream.requests, isEmpty);
      expect(prefixed.spy.admitCalls, 0);
      expect(prefixed.spy.recordCalls, 0);
      expect(prefixed.spy.releaseCalls, 0);
    });

    test(
      'a different prefix is 404 with zero upstream and store calls',
      () async {
        final response = await prefixed.post(
          '/other/v1/chat/completions',
          body: chatBody,
          token: 'good',
        );
        expect(response.statusCode, 404);
        expect(prefixed.upstream.requests, isEmpty);
        expect(prefixed.spy.admitCalls, 0);
        expect(prefixed.spy.recordCalls, 0);
        expect(prefixed.spy.releaseCalls, 0);
      },
    );

    test('extra segments after the chat path are 404', () async {
      final response = await prefixed.post(
        '/prefix/v1/chat/completions/extra',
        body: chatBody,
        token: 'good',
      );
      expect(response.statusCode, 404);
      expect(prefixed.upstream.requests, isEmpty);
      expect(prefixed.spy.admitCalls, 0);
      expect(prefixed.spy.recordCalls, 0);
      expect(prefixed.spy.releaseCalls, 0);
    });
  });

  group('with no BASE_PATH', () {
    late RelaySession session;

    setUp(() async {
      session = await RelaySession.start();
    });

    tearDown(() async {
      await session.close();
    });

    test('root chat is 200 (today behavior)', () async {
      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: 'good',
      );
      expect(response.statusCode, 200);
    });

    test('the prefixed path is 404', () async {
      final response = await session.post(
        '/prefix/v1/chat/completions',
        body: chatBody,
        token: 'good',
      );
      expect(response.statusCode, 404);
      expect(session.upstream.requests, isEmpty);
      expect(session.spy.admitCalls, 0);
    });

    test('health answers at the root', () async {
      expect((await session.get('/healthz')).statusCode, 200);
    });
  });
}
