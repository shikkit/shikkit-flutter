import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:jose/jose.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shikkit_reference_backend/src/auth/jwt_verifier.dart';
import 'package:test/test.dart';

import 'support/jwt_fixtures.dart';
import 'support/relay_session.dart';

/// Mints a correctly signed token carrying [extraClaims], in the mode the
/// relay session was opened with.
typedef ClaimMint = String Function({Map<String, Object?> extraClaims});

/// CR-0017: the relay's two signed-token modes must handle four kinds of
/// user token correctly: a not-before time in the future, malformed claim
/// or header values, a key id named by the token header (hs256), and a key
/// set holding keys the relay cannot use (jwks). Every refusal also
/// asserts `401 unauthenticated` with no provider call and no usage, as
/// `header_key_test.dart` does; some cases were written to fail on the
/// verifier as it was before CR-0017.
///
/// Nothing here prints or logs a token or a secret.
void main() {
  /// One chat request with one user message.
  final chatBody = jsonEncode({
    'model': 'claims-model',
    'messages': [
      {'role': 'user', 'content': 'hi'},
    ],
  });

  /// Both signed-token modes every story runs in.
  final modes = ['hs256', 'jwks'];

  /// Opens a relay session in [mode], `hs256` or `jwks`.
  ///
  /// Returns the session, a [ClaimMint] for correctly signed tokens with
  /// extra claims, and the [JwksServer] in `jwks` mode ([extraKeys] are
  /// published beside the server's own key). Everything opened is closed
  /// with `addTearDown`.
  Future<({RelaySession session, ClaimMint mint, JwksServer? jwks})> open(
    String mode, {
    List<Object?> extraKeys = const [],
  }) async {
    switch (mode) {
      case 'hs256':
        final session = await RelaySession.jwt();
        addTearDown(session.close);
        return (
          session: session,
          mint: ({Map<String, Object?> extraClaims = const {}}) =>
              session.tokens.mint(extraClaims: extraClaims),
          jwks: null,
        );
      case 'jwks':
        final jwks = await JwksServer.start(extraKeys: extraKeys);
        addTearDown(jwks.close);
        final session = await RelaySession.jwt(
          verifier: JwtVerifier.jwks(
            Uri.parse(jwks.jwksUrl),
            issuer: Hs256Tokens.defaultIssuer,
            audience: Hs256Tokens.defaultAudience,
          ),
        );
        addTearDown(session.close);
        return (
          session: session,
          mint: ({Map<String, Object?> extraClaims = const {}}) =>
              jwks.mint(extraClaims: extraClaims),
          jwks: jwks,
        );
      default:
        throw ArgumentError.value(mode, 'mode', 'Use hs256 or jwks.');
    }
  }

  /// Posts one chat request authorized by [token].
  Future<http.Response> send(RelaySession session, String token) =>
      session.post('/chat/completions', body: chatBody, token: token);

  /// `401 unauthenticated`, with no provider call and no usage recorded.
  void expectRefused(http.Response response, RelaySession session) {
    expect(response.statusCode, 401);
    final body = jsonDecode(response.body) as Map<String, Object?>;
    final error = body['error']! as Map<String, Object?>;
    expect(error['code'], 'unauthenticated');
    expect(session.upstream.requests, isEmpty);
    expect(session.spy.admitCalls, 0);
    expect(session.spy.recordCalls, 0);
  }

  /// `200`, served once and attributed to the token's user.
  void expectAccepted(http.Response response, RelaySession session) {
    expect(response.statusCode, 200);
    expect(session.upstream.requests, hasLength(1));
    expect(session.outcomes.last['userId'], Hs256Tokens.defaultSubject);
  }

  /// The current UTC epoch time in whole seconds, plus [s].
  int secondsFromNow(int s) =>
      DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 + s;

  /// [secret] with its first character changed, as `wrongSecret` does: a
  /// different secret of the same length, derived at run time.
  String firstCharChanged(String secret) => secret.startsWith('z')
      ? 'a${secret.substring(1)}'
      : 'z${secret.substring(1)}';

  /// [token] with its protected header replaced by [header], base64url
  /// without padding. The signature no longer matches; the token only has
  /// to reach the header reader.
  String withHeader(String token, Map<String, Object?> header) {
    final parts = token.split('.');
    parts[0] = base64Url
        .encode(utf8.encode(jsonEncode(header)))
        .replaceAll('=', '');
    return parts.join('.');
  }

  group('not-before', () {
    for (final mode in modes) {
      group(mode, () {
        /// Sends one correctly signed token whose `nbf` is [extraClaims].
        Future<http.Response> sendNbf(
          ({RelaySession session, ClaimMint mint, JwksServer? jwks}) opened,
          Map<String, Object?> nbf,
        ) {
          return send(opened.session, opened.mint(extraClaims: nbf));
        }

        test('an nbf one hour ahead is refused', () async {
          final opened = await open(mode);
          expectRefused(
            await sendNbf(opened, {'nbf': secondsFromNow(3600)}),
            opened.session,
          );
        });

        test('an nbf 90 seconds ahead is refused', () async {
          final opened = await open(mode);
          expectRefused(
            await sendNbf(opened, {'nbf': secondsFromNow(90)}),
            opened.session,
          );
        });

        test('a huge nbf is refused', () async {
          final opened = await open(mode);
          expectRefused(await sendNbf(opened, {'nbf': 1e18}), opened.session);
        });

        test('a text nbf is refused', () async {
          final opened = await open(mode);
          expectRefused(
            await sendNbf(opened, {'nbf': '${secondsFromNow(0)}'}),
            opened.session,
          );
        });

        test('a JSON null nbf is refused', () async {
          final opened = await open(mode);
          expectRefused(await sendNbf(opened, {'nbf': null}), opened.session);
        });

        test('an nbf 30 seconds ahead is accepted', () async {
          final opened = await open(mode);
          expectAccepted(
            await sendNbf(opened, {'nbf': secondsFromNow(30)}),
            opened.session,
          );
        });

        test('a past nbf is accepted', () async {
          final opened = await open(mode);
          expectAccepted(
            await sendNbf(opened, {'nbf': secondsFromNow(-3600)}),
            opened.session,
          );
        });

        test('no nbf at all is accepted', () async {
          final opened = await open(mode);
          expectAccepted(
            await send(opened.session, opened.mint()),
            opened.session,
          );
        });
      });
    }
  });

  group('key set', () {
    final random = Random.secure();

    /// 32 run-time random bytes, base64url without padding.
    String randomMaterial() {
      final bytes = List<int>.generate(32, (_) => random.nextInt(256));
      return base64Url.encode(bytes).replaceAll('=', '');
    }

    /// An Ed25519 key the relay cannot use (no OKP support).
    Map<String, Object?> ed25519Entry() => {
      'kty': 'OKP',
      'crv': 'Ed25519',
      'kid': 'ed-1',
      'x': randomMaterial(),
    };

    /// Every unusable entry one set can hold at once: an Ed25519 key, an
    /// entry without `kty`, an EC entry with an unknown curve, an entry
    /// with a numeric `kid`, and an entry that is not an object.
    List<Object?> unusableEntries() => [
      ed25519Entry(),
      {'kid': 'no-kty'},
      {
        'kty': 'EC',
        'crv': 'P-999',
        'kid': 'ec-1',
        'x': randomMaterial(),
        'y': randomMaterial(),
      },
      {
        'kty': 'EC',
        'crv': 'P-256',
        'kid': 7,
        'x': randomMaterial(),
        'y': randomMaterial(),
      },
      42,
    ];

    /// `503 auth_unavailable`, with no provider call and no usage recorded.
    void expectAuthUnavailable(http.Response response, RelaySession session) {
      expect(response.statusCode, 503);
      final body = jsonDecode(response.body) as Map<String, Object?>;
      final error = body['error']! as Map<String, Object?>;
      expect(error['code'], 'auth_unavailable');
      expect(session.upstream.requests, isEmpty);
      expect(session.spy.admitCalls, 0);
      expect(session.spy.recordCalls, 0);
    }

    /// Serves [body] as a fixed JWKS document on loopback.
    Future<Uri> serveDocument(String body) async {
      final server = await shelf_io.serve(
        (request) => shelf.Response.ok(
          body,
          headers: {'content-type': 'application/json'},
        ),
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(server.close);
      return Uri.parse('http://127.0.0.1:${server.port}/.well-known/jwks.json');
    }

    /// Sends a token naming `kid-1` to a relay whose key set is the fixed
    /// [document], and expects [status] (`401` or `503`).
    Future<void> expectDocumentAnswer(String document, int status) async {
      final session = await RelaySession.jwt(
        verifier: JwtVerifier.jwks(
          await serveDocument(document),
          issuer: Hs256Tokens.defaultIssuer,
          audience: Hs256Tokens.defaultAudience,
        ),
      );
      addTearDown(session.close);
      final response = await send(
        session,
        Rs256KeyPair.generate(kid: 'kid-1').mint(),
      );
      if (status == 401) {
        expectRefused(response, session);
      } else {
        expectAuthUnavailable(response, session);
      }
    }

    test('a usable key still works beside an Ed25519 key', () async {
      final opened = await open('jwks', extraKeys: [ed25519Entry()]);

      expectAccepted(await send(opened.session, opened.mint()), opened.session);
    });

    test('a usable key still works beside every unusable entry', () async {
      final opened = await open('jwks', extraKeys: unusableEntries());

      expectAccepted(await send(opened.session, opened.mint()), opened.session);
    });

    test(
      'a token naming the unusable key is refused after one fetch',
      () async {
        final opened = await open('jwks', extraKeys: [ed25519Entry()]);
        final response = await send(
          opened.session,
          Rs256KeyPair.generate(kid: 'ed-1').mint(),
        );

        expectRefused(response, opened.session);
        expect(opened.jwks!.requestCount, 1);
      },
    );

    test('a fetch failure still answers auth_unavailable', () async {
      final opened = await open('jwks');
      opened.jwks!.failWithStatus(500);

      expectAuthUnavailable(
        await send(opened.session, opened.mint()),
        opened.session,
      );
    });

    test('an Ed25519-only key set is refused as unauthenticated', () async {
      await expectDocumentAnswer(
        jsonEncode({
          'keys': [ed25519Entry()],
        }),
        401,
      );
    });

    test(
      'a document without a keys member is refused as unauthenticated',
      () async {
        await expectDocumentAnswer('{}', 401);
      },
    );

    test('a keys member that is not a list is auth_unavailable', () async {
      await expectDocumentAnswer(jsonEncode({'keys': 'x'}), 503);
    });

    test('a document that is not an object is auth_unavailable', () async {
      await expectDocumentAnswer('[]', 503);
    });

    test('a document that is not json is auth_unavailable', () async {
      await expectDocumentAnswer('not json', 503);
    });
  });

  group('malformed values', () {
    for (final mode in modes) {
      group(mode, () {
        for (final entry in <String, Map<String, Object?>>{
          'exp as text': const {'exp': 'soon'},
          'iat as text': {'iat': '${secondsFromNow(0)}'},
          'iat as JSON null': const {'iat': null},
          'iss as a number': const {'iss': 5},
          'aud as a number': const {'aud': 5},
          'aud as a list holding a number': const {
            'aud': [5],
          },
        }.entries) {
          test('${entry.key} is refused as unauthenticated', () async {
            final opened = await open(mode);
            final response = await send(
              opened.session,
              opened.mint(extraClaims: entry.value),
            );

            expectRefused(response, opened.session);
          });
        }
      });
    }

    test('hs256: a wrong type with a bad signature is still refused', () async {
      final session = await RelaySession.jwt();
      addTearDown(session.close);
      final response = await send(
        session,
        session.tokens.mint(
          secret: firstCharChanged(session.tokens.secret),
          extraClaims: const {'exp': 'soon'},
        ),
      );

      expectRefused(response, session);
    });

    test(
      'jwks: a numeric kid in the header is refused, not unavailable',
      () async {
        final opened = await open('jwks');
        final response = await send(
          opened.session,
          withHeader(opened.mint(), {'typ': 'JWT', 'alg': 'RS256', 'kid': 5}),
        );

        expectRefused(response, opened.session);
      },
    );

    test(
      'jwks: a numeric alg in the header is refused, not unavailable',
      () async {
        final opened = await open('jwks');
        final response = await send(
          opened.session,
          withHeader(opened.mint(), {
            'typ': 'JWT',
            'alg': 5,
            'kid': opened.jwks!.current.kid,
          }),
        );

        expectRefused(response, opened.session);
      },
    );
  });

  group('hs256 key id', () {
    /// Claims an attacker wants accepted: the operator's issuer and
    /// audience, a real user's id, and a valid lifetime.
    Map<String, Object?> operatorClaims() {
      final now = DateTime.now().toUtc();
      return {
        'iss': Hs256Tokens.defaultIssuer,
        'aud': Hs256Tokens.defaultAudience,
        'sub': Hs256Tokens.defaultSubject,
        'iat': now.millisecondsSinceEpoch ~/ 1000,
        'exp': now.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
      };
    }

    JsonWebKey octKey(String secret) => JsonWebKey.fromJson({
      'kty': 'oct',
      'k': base64Url.encode(utf8.encode(secret)).replaceAll('=', ''),
      'alg': 'HS256',
    });

    test('a valid token naming a key id is accepted', () async {
      final session = await RelaySession.jwt();
      addTearDown(session.close);

      final response = await send(session, session.tokens.mint(keyId: 'k1'));

      expectAccepted(response, session);
    });

    test('a valid token naming an empty key id is accepted', () async {
      final session = await RelaySession.jwt();
      addTearDown(session.close);

      final response = await send(session, session.tokens.mint(keyId: ''));

      expectAccepted(response, session);
    });

    test(
      'a token naming a key id but signed with another secret is refused',
      () async {
        final session = await RelaySession.jwt();
        addTearDown(session.close);

        final response = await send(
          session,
          session.tokens.mint(
            keyId: 'k1',
            secret: firstCharChanged(session.tokens.secret),
          ),
        );

        expectRefused(response, session);
      },
    );

    test('a token naming a key id and carrying its own embedded oct jwk is '
        'refused (FR-007)', () async {
      final session = await RelaySession.jwt();
      addTearDown(session.close);
      final otherSecret = firstCharChanged(session.tokens.secret);
      final builder = JsonWebSignatureBuilder()
        ..jsonContent = operatorClaims()
        ..setProtectedHeader('typ', 'JWT')
        ..setProtectedHeader('kid', 'k1')
        ..setProtectedHeader('jwk', {
          'kty': 'oct',
          'k': base64Url.encode(utf8.encode(otherSecret)).replaceAll('=', ''),
          'alg': 'HS256',
          'kid': 'k1',
        })
        ..addRecipient(octKey(otherSecret), algorithm: 'HS256');

      final response = await send(
        session,
        builder.build().toCompactSerialization(),
      );

      expectRefused(response, session);
    });
  });
}
