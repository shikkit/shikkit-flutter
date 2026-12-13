import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:jose/jose.dart';
import 'package:shikkit_reference_backend/src/auth/jwt_verifier.dart';
import 'package:test/test.dart';

import 'support/jwt_fixtures.dart';
import 'support/relay_session.dart';

/// CR-0015 (GHSA-vm9r-h74p-hg97): a token signed with a key carried in its
/// own header must be refused in both signed-token modes, with no provider
/// call and no usage. Cases (a) and (b) failed on jose 0.3.5: the relay
/// answered 200 and called the provider (finding R1).
///
/// Nothing here prints or logs a token or a secret.
void main() {
  /// 33 ASCII bytes: long enough for HS256, different from the operator's.
  const attackerSecret = 'attacker-secret-0123456789abcdef0';

  final chatBody = jsonEncode({
    'model': 'forged-model',
    'messages': [
      {'role': 'user', 'content': 'hi'},
    ],
  });

  /// Claims an attacker wants accepted: the operator's issuer and audience,
  /// a real user's id, and a valid lifetime.
  Map<String, Object?> forgedClaims() {
    final now = DateTime.now().toUtc();
    return {
      'iss': Hs256Tokens.defaultIssuer,
      'aud': Hs256Tokens.defaultAudience,
      'sub': Hs256Tokens.defaultSubject,
      'iat': now.millisecondsSinceEpoch ~/ 1000,
      'exp': now.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
    };
  }

  Map<String, Object?> attackerOctJwk() => {
    'kty': 'oct',
    'k': base64Url.encode(utf8.encode(attackerSecret)).replaceAll('=', ''),
    'alg': 'HS256',
  };

  String forgeHs256({
    String secret = attackerSecret,
    Map<String, Object?>? embeddedJwk,
    Map<String, String> extraHeader = const {},
  }) {
    final builder = JsonWebSignatureBuilder()
      ..jsonContent = forgedClaims()
      ..setProtectedHeader('typ', 'JWT');
    if (embeddedJwk != null) builder.setProtectedHeader('jwk', embeddedJwk);
    extraHeader.forEach(builder.setProtectedHeader);
    builder.addRecipient(octKey(secret), algorithm: 'HS256');
    return builder.build().toCompactSerialization();
  }

  String forgeRs256(
    Rs256KeyPair attacker, {
    required String kid,
    Map<String, Object?>? embeddedJwk,
    Map<String, String> extraHeader = const {},
  }) {
    final builder = JsonWebSignatureBuilder()
      ..jsonContent = forgedClaims()
      ..setProtectedHeader('typ', 'JWT')
      ..setProtectedHeader('kid', kid);
    if (embeddedJwk != null) builder.setProtectedHeader('jwk', embeddedJwk);
    extraHeader.forEach(builder.setProtectedHeader);
    builder.addRecipient(attacker.privateKey, algorithm: 'RS256');
    return builder.build().toCompactSerialization();
  }

  void expectRefused(http.Response response, RelaySession session) {
    expect(response.statusCode, 401);
    final body = jsonDecode(response.body) as Map<String, Object?>;
    final error = body['error']! as Map<String, Object?>;
    expect(error['code'], 'unauthenticated');
    expect(session.upstream.requests, isEmpty);
    expect(session.spy.admitCalls, 0);
    expect(session.spy.recordCalls, 0);
  }

  /// US2: a validly signed token is served once and attributed to its user.
  void expectAccepted(http.Response response, RelaySession session) {
    expect(response.statusCode, 200);
    expect(session.upstream.requests, hasLength(1));
    expect(session.outcomes.last['userId'], Hs256Tokens.defaultSubject);
  }

  group('hs256 mode', () {
    test(
      'a token signed with its own embedded oct jwk is refused (a)',
      () async {
        final session = await RelaySession.jwt();
        addTearDown(session.close);

        final response = await session.post(
          '/chat/completions',
          body: chatBody,
          token: forgeHs256(embeddedJwk: attackerOctJwk()),
        );

        expectRefused(response, session);
      },
    );

    test('a jku header is refused and its URL is never fetched (d)', () async {
      final second = await JwksServer.start();
      addTearDown(second.close);
      final session = await RelaySession.jwt();
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: forgeHs256(extraHeader: {'jku': second.jwksUrl}),
      );

      expectRefused(response, session);
      expect(second.requestCount, 0);
    });

    test('an x5u header is refused and its URL is never fetched (d)', () async {
      final second = await JwksServer.start();
      addTearDown(second.close);
      final session = await RelaySession.jwt();
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: forgeHs256(extraHeader: {'x5u': second.jwksUrl}),
      );

      expectRefused(response, session);
      expect(second.requestCount, 0);
    });
  });

  group('jwks mode', () {
    test(
      'a known kid signed with an embedded RSA jwk is refused (b)',
      () async {
        final jwks = await JwksServer.start();
        addTearDown(jwks.close);
        final session = await RelaySession.jwt(
          verifier: JwtVerifier.jwks(
            Uri.parse(jwks.jwksUrl),
            issuer: Hs256Tokens.defaultIssuer,
            audience: Hs256Tokens.defaultAudience,
          ),
        );
        addTearDown(session.close);

        final attacker = Rs256KeyPair.generate(kid: jwks.current.kid);
        final response = await session.post(
          '/chat/completions',
          body: chatBody,
          token: forgeRs256(
            attacker,
            kid: jwks.current.kid,
            embeddedJwk: attacker.publicJwk,
          ),
        );

        expectRefused(response, session);
      },
    );

    test('an unknown kid with an embedded jwk is refused (c)', () async {
      final jwks = await JwksServer.start();
      addTearDown(jwks.close);
      final session = await RelaySession.jwt(
        verifier: JwtVerifier.jwks(
          Uri.parse(jwks.jwksUrl),
          issuer: Hs256Tokens.defaultIssuer,
          audience: Hs256Tokens.defaultAudience,
        ),
      );
      addTearDown(session.close);

      final attacker = Rs256KeyPair.generate(kid: 'attacker-kid');
      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: forgeRs256(
          attacker,
          kid: 'attacker-kid',
          embeddedJwk: attacker.publicJwk,
        ),
      );

      expectRefused(response, session);
      // Only the single refresh an unknown kid already causes.
      expect(jwks.requestCount, lessThanOrEqualTo(1));
    });

    test('a jku header is refused and its URL is never fetched (d)', () async {
      final jwks = await JwksServer.start();
      addTearDown(jwks.close);
      final session = await RelaySession.jwt(
        verifier: JwtVerifier.jwks(
          Uri.parse(jwks.jwksUrl),
          issuer: Hs256Tokens.defaultIssuer,
          audience: Hs256Tokens.defaultAudience,
        ),
      );
      addTearDown(session.close);

      // Without the known kid the relay refuses the token before the library
      // reads the header, and the case proves nothing.
      final attacker = Rs256KeyPair.generate(kid: jwks.current.kid);
      final second = await JwksServer.start(key: attacker);
      addTearDown(second.close);

      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: forgeRs256(
          attacker,
          kid: jwks.current.kid,
          extraHeader: {'jku': second.jwksUrl},
        ),
      );

      expectRefused(response, session);
      expect(second.requestCount, 0);
    });

    test('an x5u header is refused and its URL is never fetched (d)', () async {
      final jwks = await JwksServer.start();
      addTearDown(jwks.close);
      final session = await RelaySession.jwt(
        verifier: JwtVerifier.jwks(
          Uri.parse(jwks.jwksUrl),
          issuer: Hs256Tokens.defaultIssuer,
          audience: Hs256Tokens.defaultAudience,
        ),
      );
      addTearDown(session.close);

      final attacker = Rs256KeyPair.generate(kid: jwks.current.kid);
      final second = await JwksServer.start(key: attacker);
      addTearDown(second.close);

      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: forgeRs256(
          attacker,
          kid: jwks.current.kid,
          extraHeader: {'x5u': second.jwksUrl},
        ),
      );

      expectRefused(response, session);
      expect(second.requestCount, 0);
    });
  });

  group('valid tokens are not affected (US2)', () {
    test('hs256: a valid token is accepted as user-1 (a)', () async {
      final session = await RelaySession.jwt();
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: session.tokens.valid,
      );

      expectAccepted(response, session);
    });

    test('jwks: a valid token is accepted as user-1 (b)', () async {
      final jwks = await JwksServer.start();
      addTearDown(jwks.close);
      final session = await RelaySession.jwt(
        verifier: JwtVerifier.jwks(
          Uri.parse(jwks.jwksUrl),
          issuer: Hs256Tokens.defaultIssuer,
          audience: Hs256Tokens.defaultAudience,
        ),
      );
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: jwks.mint(),
      );

      expectAccepted(response, session);
    });

    test('hs256: a valid token carrying an unrelated attacker jwk is '
        'accepted, the header key ignored (c)', () async {
      final session = await RelaySession.jwt();
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: forgeHs256(
          secret: session.tokens.secret,
          embeddedJwk: attackerOctJwk(),
        ),
      );

      expectAccepted(response, session);
    });

    test('jwks: a valid token carrying an unrelated attacker jwk is '
        'accepted, the header key ignored (c)', () async {
      final jwks = await JwksServer.start();
      addTearDown(jwks.close);
      final session = await RelaySession.jwt(
        verifier: JwtVerifier.jwks(
          Uri.parse(jwks.jwksUrl),
          issuer: Hs256Tokens.defaultIssuer,
          audience: Hs256Tokens.defaultAudience,
        ),
      );
      addTearDown(session.close);

      final unrelated = Rs256KeyPair.generate(kid: 'unrelated-attacker');
      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: forgeRs256(
          jwks.current,
          kid: jwks.current.kid,
          embeddedJwk: unrelated.publicJwk,
        ),
      );

      expectAccepted(response, session);
    });
  });
}

JsonWebKey octKey(String secret) => JsonWebKey.fromJson({
  'kty': 'oct',
  'k': base64Url.encode(utf8.encode(secret)).replaceAll('=', ''),
  'alg': 'HS256',
});
