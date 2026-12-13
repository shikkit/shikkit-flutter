import 'package:shikkit_reference_backend/src/auth/jwt_verifier.dart';
import 'package:shikkit_reference_backend/src/auth/token_verifier.dart';
import 'package:test/test.dart';

import 'support/jwt_fixtures.dart';

/// One row of the hs256/jwks parity table. [subjectClaims] null means the
/// setting is unset (the `sub` default).
typedef _ParityCase = ({
  String name,
  List<String>? subjectClaims,
  bool includeSubject,
  String subject,
  Map<String, Object?> extraClaims,
  String? expectedId,
});

void main() {
  group('JwtVerifier.hs256', () {
    late Hs256Tokens tokens;
    late JwtVerifier verifier;

    setUp(() {
      tokens = Hs256Tokens();
      verifier = JwtVerifier.hs256(
        tokens.secret,
        issuer: tokens.issuer,
        audience: tokens.audience,
      );
    });

    test('a valid token returns the non-empty sub as the user id', () async {
      final user = await verifier.verify(tokens.valid);

      expect(user, isNotNull);
      expect(user!.id, tokens.subject);
      expect(user.id, isNotEmpty);
    });

    test('the id follows sub when the subject changes', () async {
      final user = await verifier.verify(tokens.mint(subject: 'user-42'));

      expect(user?.id, 'user-42');
    });

    test('an empty sub is not a user', () async {
      expect(await verifier.verify(tokens.mint(subject: '')), isNull);
    });

    for (final entry in <String, String Function(Hs256Tokens)>{
      'expired': (tokens) => tokens.expired,
      'wrong secret': (tokens) => tokens.wrongSecret,
      'wrong issuer': (tokens) => tokens.wrongIssuer,
      'wrong audience': (tokens) => tokens.wrongAudience,
      'missing sub': (tokens) => tokens.missingSub,
      'alg none': (tokens) => tokens.algNone,
    }.entries) {
      test('${entry.key} returns null', () async {
        expect(await verifier.verify(entry.value(tokens)), isNull);
      });
    }

    test('a malformed token returns null', () async {
      expect(await verifier.verify('not-a-jwt'), isNull);
      expect(await verifier.verify('abc.def.ghi'), isNull);
    });

    test('an empty token returns null', () async {
      expect(await verifier.verify(''), isNull);
    });
  });

  group('JwtVerifier.jwks', () {
    late JwksServer jwks;

    setUp(() async {
      jwks = await JwksServer.start();
    });

    tearDown(() async {
      await jwks.close();
    });

    JwtVerifier verifier() {
      return JwtVerifier.jwks(
        Uri.parse(jwks.jwksUrl),
        issuer: Hs256Tokens.defaultIssuer,
        audience: Hs256Tokens.defaultAudience,
      );
    }

    /// Same as [verifier] but reading the user id from [subjectClaims]
    /// (CR-0001: the setting applies to key-set mode too).
    JwtVerifier verifierWithClaims(List<String> subjectClaims) {
      return JwtVerifier.jwks(
        Uri.parse(jwks.jwksUrl),
        issuer: Hs256Tokens.defaultIssuer,
        audience: Hs256Tokens.defaultAudience,
        subjectClaims: subjectClaims,
      );
    }

    test('reads the id from nameid when sub is absent', () async {
      final token = jwks.mint(
        includeSubject: false,
        extraClaims: const {'nameid': 'u-42'},
      );

      expect(
        await verifierWithClaims(const ['nameid']).verify(token),
        predicate<VerifiedUser?>((user) => user?.id == 'u-42'),
      );
    });

    test('nameid wins over sub when both are present', () async {
      final token = jwks.mint(
        subject: 's-9',
        extraClaims: const {'nameid': 'u-42'},
      );

      expect(
        await verifierWithClaims(const ['nameid']).verify(token),
        predicate<VerifiedUser?>((user) => user?.id == 'u-42'),
      );
    });

    test('skips an empty claim and falls through the list', () async {
      final token = jwks.mint(
        includeSubject: false,
        extraClaims: const {'nameid': '', 'unique_name': 'u-42'},
      );

      expect(
        await verifierWithClaims(const ['nameid', 'unique_name']).verify(token),
        predicate<VerifiedUser?>((user) => user?.id == 'u-42'),
      );
    });

    test('sub is used when it is in the list and nameid is empty', () async {
      final token = jwks.mint(
        subject: 'u-1',
        extraClaims: const {'nameid': ''},
      );

      expect(
        await verifierWithClaims(const ['nameid', 'sub']).verify(token),
        predicate<VerifiedUser?>((user) => user?.id == 'u-1'),
      );
    });

    test('with no subjectClaims argument the default is still sub', () async {
      final token = jwks.mint(subject: 'u-1');

      expect(
        await verifier().verify(token),
        predicate<VerifiedUser?>((user) => user?.id == 'u-1'),
      );
    });

    test(
      'with no subjectClaims argument a nameid-only token is not a user',
      () async {
        final token = jwks.mint(
          includeSubject: false,
          extraClaims: const {'nameid': 'u-42'},
        );

        expect(await verifier().verify(token), isNull);
      },
    );

    test('a sub-only token is not a user when only nameid is configured', () {
      final token = jwks.mint(subject: 'u-1');

      expect(
        verifierWithClaims(const ['nameid']).verify(token),
        completion(isNull),
      );
    });

    test(
      'an empty nameid with sub present is not a user (no sub fallback)',
      () {
        final token = jwks.mint(
          subject: 's-9',
          extraClaims: const {'nameid': ''},
        );

        expect(
          verifierWithClaims(const ['nameid']).verify(token),
          completion(isNull),
        );
      },
    );

    test('a numeric nameid is not a user', () {
      final token = jwks.mint(
        includeSubject: false,
        extraClaims: const {'nameid': 42},
      );

      expect(
        verifierWithClaims(const ['nameid']).verify(token),
        completion(isNull),
      );
    });

    /// Tokens that fail one mode check each while carrying a usable
    /// `nameid='u-42'`: the claims must never override the checks. Built
    /// lazily because [jwks] exists only after `setUp` has run.
    final modeCheckFailures = <String, String Function()>{
      'a wrong issuer': () => jwks.mint(
        issuer: '${Hs256Tokens.defaultIssuer}.wrong',
        extraClaims: const {'nameid': 'u-42'},
      ),
      'a wrong audience': () => jwks.mint(
        audience: '${Hs256Tokens.defaultAudience}-wrong',
        extraClaims: const {'nameid': 'u-42'},
      ),
      'an expired token': () => jwks.mint(
        expiresAt: DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
        extraClaims: const {'nameid': 'u-42'},
      ),
      'a signature from another key': () => Rs256KeyPair.generate(
        kid: 'kid-other',
      ).mint(extraClaims: const {'nameid': 'u-42'}),
    };

    for (final entry in modeCheckFailures.entries) {
      test('claims never override the mode checks: ${entry.key}', () async {
        expect(
          await verifierWithClaims(const ['nameid']).verify(entry.value()),
          isNull,
        );
      });
    }

    test('a valid RS256 token with kid verifies', () async {
      final user = await verifier().verify(jwks.mint(subject: 'user-rs'));

      expect(user?.id, 'user-rs');
      expect(jwks.requestCount, 1);
    });

    test('the key set is cached between calls', () async {
      final first = verifier();
      expect((await first.verify(jwks.mint()))?.id, Hs256Tokens.defaultSubject);
      final afterWarm = jwks.requestCount;

      expect((await first.verify(jwks.mint()))?.id, Hs256Tokens.defaultSubject);
      expect(jwks.requestCount, afterWarm);
    });

    test('an unknown kid refetches once and then returns null', () async {
      final checker = verifier();
      expect(await checker.verify(jwks.mint()), isNotNull);
      final afterWarm = jwks.requestCount;
      final unknown = Rs256KeyPair.generate(kid: 'kid-unknown').mint();

      expect(await checker.verify(unknown), isNull);
      expect(jwks.requestCount, afterWarm + 1);
    });

    test('a rotated key set verifies after one refetch', () async {
      final checker = verifier();
      expect(await checker.verify(jwks.mint(subject: 'before')), isNotNull);
      final afterWarm = jwks.requestCount;

      jwks.rotate();
      final user = await checker.verify(jwks.mint(subject: 'after'));

      expect(user?.id, 'after');
      expect(jwks.requestCount, afterWarm + 1);
    });

    test('a JWKS status failure throws and is not unauthenticated', () async {
      jwks.failWithStatus(500);

      await _expectVerifierFailure(verifier(), jwks.mint());
    });

    test(
      'a JWKS connection refusal throws and is not unauthenticated',
      () async {
        final token = jwks.mint();
        await jwks.refuseConnections();

        await _expectVerifierFailure(verifier(), token);
      },
    );
  });

  // FR-004: the same token claims resolve to the same user id (or to no
  // user) in both JWT modes, whatever the configured claim list.
  group('subject claims parity (hs256 vs jwks)', () {
    late JwksServer jwks;
    late Hs256Tokens hs;

    setUp(() async {
      jwks = await JwksServer.start();
      hs = Hs256Tokens();
    });

    tearDown(() => jwks.close());

    final cases = <_ParityCase>[
      (
        name: 'nameid only',
        subjectClaims: const ['nameid'],
        includeSubject: false,
        subject: Hs256Tokens.defaultSubject,
        extraClaims: const {'nameid': 'u-42'},
        expectedId: 'u-42',
      ),
      (
        name: 'nameid plus sub',
        subjectClaims: const ['nameid'],
        includeSubject: true,
        subject: 's-9',
        extraClaims: const {'nameid': 'u-42'},
        expectedId: 'u-42',
      ),
      (
        name: 'empty nameid falls through to unique_name',
        subjectClaims: const ['nameid', 'unique_name'],
        includeSubject: false,
        subject: Hs256Tokens.defaultSubject,
        extraClaims: const {'nameid': '', 'unique_name': 'u-42'},
        expectedId: 'u-42',
      ),
      (
        name: 'sub only with [nameid] is not a user',
        subjectClaims: const ['nameid'],
        includeSubject: true,
        subject: 'u-1',
        extraClaims: const {},
        expectedId: null,
      ),
      (
        name: 'unset claims default to sub',
        subjectClaims: null,
        includeSubject: true,
        subject: 'u-1',
        extraClaims: const {},
        expectedId: 'u-1',
      ),
      (
        name: 'numeric nameid is not a user',
        subjectClaims: const ['nameid'],
        includeSubject: false,
        subject: Hs256Tokens.defaultSubject,
        extraClaims: const {'nameid': 42},
        expectedId: null,
      ),
    ];

    for (final c in cases) {
      test('${c.name}: both modes resolve identically', () async {
        final claims = c.subjectClaims ?? const ['sub'];
        final sharedSecret = JwtVerifier.hs256(
          hs.secret,
          issuer: hs.issuer,
          audience: hs.audience,
          subjectClaims: claims,
        );
        final keySet = JwtVerifier.jwks(
          Uri.parse(jwks.jwksUrl),
          issuer: Hs256Tokens.defaultIssuer,
          audience: Hs256Tokens.defaultAudience,
          subjectClaims: claims,
        );
        final hsToken = hs.mint(
          subject: c.subject,
          includeSubject: c.includeSubject,
          extraClaims: c.extraClaims,
        );
        final rsToken = jwks.mint(
          subject: c.subject,
          includeSubject: c.includeSubject,
          extraClaims: c.extraClaims,
        );

        expect((await sharedSecret.verify(hsToken))?.id, c.expectedId);
        expect((await keySet.verify(rsToken))?.id, c.expectedId);
      });
    }
  });

  group('StaticTokenVerifier', () {
    test('accepts only its configured tokens', () async {
      final verifier = StaticTokenVerifier(
        tokens: const {'alpha-token': 'user-alpha', 'beta-token': 'user-beta'},
        environment: 'development',
      );

      expect((await verifier.verify('alpha-token'))?.id, 'user-alpha');
      expect((await verifier.verify('beta-token'))?.id, 'user-beta');
      expect(await verifier.verify('other-token'), isNull);
      expect(await verifier.verify(''), isNull);
    });

    test('construction throws in production', () {
      expect(
        () => StaticTokenVerifier(
          tokens: const {'alpha-token': 'user-alpha'},
          environment: 'production',
        ),
        throwsStateError,
      );
    });
  });
}

Future<void> _expectVerifierFailure(JwtVerifier verifier, String token) async {
  Object? thrown;
  Object? result;
  try {
    result = await verifier.verify(token);
  } catch (error) {
    thrown = error;
  }

  expect(result, isNull);
  expect(thrown, isNotNull);
  expect(thrown.toString().toLowerCase().contains('unauthenticated'), isFalse);
}
