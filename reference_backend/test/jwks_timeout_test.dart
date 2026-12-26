import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shikkit_reference_backend/src/auth/jwt_verifier.dart';
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/jwt_fixtures.dart';
import 'support/relay_session.dart';
import 'support/silent_key_server.dart';
import 'support/request_end.dart';

/// A key server that takes too long to answer. The relay stops waiting,
/// answers `503 auth_unavailable`, and tries again on the next request. A
/// key it already holds is used without asking again.
void main() {
  late SilentKeyServer keys;

  setUp(() async {
    keys = await SilentKeyServer.start();
  });

  tearDown(() async {
    await keys.close();
  });

  test('a key server that never answers gives 503 auth_unavailable', () async {
    keys.mode = SilentKeyServerMode.silent;
    final session = await _open(keys);
    final token = keys.mint();

    final response = await _post(session, token);

    _expectAuthUnavailable(response);
    expect(keys.requestCount, 1);
    expect(session.upstream.requests, isEmpty);
    expect(
      session.outcomeFor(response),
      endedAs('failed', reason: 'auth_unavailable'),
    );
  });

  test('a key server that stalls inside its body gives the same', () async {
    keys.mode = SilentKeyServerMode.stalledBody;
    final session = await _open(keys);
    final token = keys.mint();

    final response = await _post(session, token);

    _expectAuthUnavailable(response);
    expect(keys.requestCount, 1);
    expect(session.upstream.requests, isEmpty);
  });

  test('the next request tries the key server again', () async {
    keys.mode = SilentKeyServerMode.silent;
    final session = await _open(keys);
    final token = keys.mint();

    _expectAuthUnavailable(await _post(session, token));

    keys.mode = SilentKeyServerMode.answer;
    final next = await _post(session, token);

    expect(next.statusCode, 200, reason: next.body);
    expect(_content(next.body), 'ok');
    expect(keys.requestCount, 2);
  });

  test('a key fetched earlier is used without a new fetch', () async {
    final session = await _open(keys);
    final token = keys.mint();

    final first = await _post(session, token);
    expect(first.statusCode, 200, reason: first.body);
    expect(keys.requestCount, 1);

    keys.mode = SilentKeyServerMode.silent;
    final again = await _post(session, token);

    expect(again.statusCode, 200, reason: again.body);
    expect(keys.requestCount, 1);
  });

  test('an unknown key id asks again, and a held key still works', () async {
    final session = await _open(keys);
    final token = keys.mint();

    final first = await _post(session, token);
    expect(first.statusCode, 200, reason: first.body);

    keys.mode = SilentKeyServerMode.silent;
    final other = Rs256KeyPair.generate(kid: 'kid-2').mint();

    _expectAuthUnavailable(await _post(session, other));

    final held = await _post(session, token);
    expect(held.statusCode, 200, reason: held.body);
    expect(keys.requestCount, 2);
  });

  test('requests that wait together share one fetch', () async {
    keys.mode = SilentKeyServerMode.silent;
    final session = await _open(keys);
    final token = keys.mint();

    final responses = await Future.wait([
      for (var i = 0; i < 4; i++) _post(session, token),
    ]);

    for (final response in responses) {
      _expectAuthUnavailable(response);
    }
    expect(keys.requestCount, 1);
  });
}

/// One relay whose verifier fetches its key set from [keys] and gives up
/// far sooner than the limit users see.
Future<RelaySession> _open(SilentKeyServer keys) async {
  final verifier = runZoned(
    () => JwtVerifier.jwks(
      keys.url,
      issuer: Hs256Tokens.defaultIssuer,
      audience: Hs256Tokens.defaultAudience,
    ),
    zoneValues: {#shikkitJwksFetchTimeout: const Duration(milliseconds: 300)},
  );
  // The fake provider answers every request, so a refusal can only come
  // from the key fetch.
  final session = await RelaySession.start(verifier: verifier);
  session.upstream.every = _ok;
  return session;
}

/// One scripted successful reply.
const _ok = UpstreamBehavior.json(
  text: 'ok',
  promptTokens: 5,
  completionTokens: 3,
);

const _chat =
    '{"model":"client-model","stream":false,'
    '"messages":[{"role":"user","content":"hello"}]}';

/// A signed chat request, bounded well under the verifier's real limit so
/// a relay that waits forever fails the test instead of hanging.
Future<http.Response> _post(RelaySession session, String token) {
  return session
      .post('/chat/completions', body: _chat, token: token)
      .timeout(const Duration(seconds: 2));
}

void _expectAuthUnavailable(http.Response response) {
  expect(response.statusCode, 503, reason: response.body);
  expect(_errorCode(response.body), 'auth_unavailable');
}

/// `error.code` of a JSON error body.
String _errorCode(String body) {
  final decoded = jsonDecode(body) as Map<String, Object?>;
  return (decoded['error'] as Map<String, Object?>)['code']! as String;
}

/// `choices[0].message.content` of a chat completion body.
String _content(String body) {
  final decoded = jsonDecode(body) as Map<String, Object?>;
  final choices = decoded['choices'] as List<Object?>;
  final message =
      (choices.single as Map<String, Object?>)['message']
          as Map<String, Object?>;
  return message['content']! as String;
}
