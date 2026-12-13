import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:jose/jose.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

/// HS256 tokens for one verifier configuration.
///
/// [now] is the clock the claims are minted against. [valid] expires at
/// [expiresAt], or [ttl] after [now]. [expired] expires at [expiredAt], or
/// five minutes before [now]. The other variants differ from [valid] in
/// exactly one way.
class Hs256Tokens {
  /// Captures the secret and the claims every minted token starts from.
  Hs256Tokens({
    this.secret = defaultSecret,
    this.issuer = defaultIssuer,
    this.audience = defaultAudience,
    this.subject = defaultSubject,
    DateTime? now,
    this.ttl = const Duration(hours: 1),
    DateTime? expiresAt,
    DateTime? expiredAt,
  }) : now = (now ?? DateTime.now()).toUtc(),
       expiresAt = expiresAt?.toUtc(),
       expiredAt = expiredAt?.toUtc();

  /// 32-byte secret that satisfies the HS256 minimum key length.
  static const defaultSecret = '0123456789abcdef0123456789abcdef';

  /// Issuer claim used when a caller does not pass one.
  static const defaultIssuer = 'https://issuer.test';

  /// Audience claim used when a caller does not pass one.
  static const defaultAudience = 'shikkit';

  /// Subject claim used when a caller does not pass one.
  static const defaultSubject = 'user-1';

  /// HMAC secret. The same string is the verifier's shared secret.
  final String secret;

  /// `iss` claim.
  final String issuer;

  /// `aud` claim.
  final String audience;

  /// `sub` claim.
  final String subject;

  /// Clock used for `iat` and the default expiry.
  final DateTime now;

  /// Lifetime of [valid] when [expiresAt] is null.
  final Duration ttl;

  /// Expiry of [valid]. Null means [now] plus [ttl].
  final DateTime? expiresAt;

  /// Expiry of [expired]. Null means five minutes before [now].
  final DateTime? expiredAt;

  /// Signed with [secret] and the configured claims. Not yet expired.
  String get valid => mint();

  /// Same claims as [valid], with `exp` in the past.
  String get expired =>
      mint(expiresAt: expiredAt ?? now.subtract(const Duration(minutes: 5)));

  /// Same claims as [valid], signed with a different secret.
  String get wrongSecret => mint(secret: _otherSecret(secret));

  /// Same signature inputs as [valid], with a different `iss`.
  String get wrongIssuer => mint(issuer: '$issuer.wrong');

  /// Same signature inputs as [valid], with a different `aud`.
  String get wrongAudience => mint(audience: '$audience-wrong');

  /// Same signature inputs as [valid], without a `sub` claim.
  String get missingSub => mint(includeSubject: false);

  /// Same claims as [valid], with protected header `alg` of `none` and an
  /// empty signature.
  String get algNone => mint(algorithmNone: true);

  /// Mints one HS256 compact JWT, or an unsigned `alg: none` token.
  ///
  /// [keyId], when not null (an empty string counts), is written to the
  /// protected header as `kid` before the recipient is added. It has no
  /// effect on the unsigned token, and without it the token is unchanged.
  String mint({
    String? secret,
    String? keyId,
    String? issuer,
    String? audience,
    String? subject,
    DateTime? expiresAt,
    DateTime? issuedAt,
    bool includeSubject = true,
    bool algorithmNone = false,
    Map<String, Object?> extraClaims = const {},
  }) {
    final claims = _claims(
      issuer: issuer ?? this.issuer,
      audience: audience ?? this.audience,
      subject: subject ?? this.subject,
      includeSubject: includeSubject,
      issuedAt: (issuedAt ?? now).toUtc(),
      expiresAt: (expiresAt ?? this.expiresAt ?? now.add(ttl)).toUtc(),
    )..addAll(extraClaims);
    if (algorithmNone) return _unsigned(claims);
    final key = _hs256Key(secret ?? this.secret);
    final builder = JsonWebSignatureBuilder()
      ..jsonContent = claims
      ..setProtectedHeader('typ', 'JWT');
    if (keyId != null) builder.setProtectedHeader('kid', keyId);
    builder.addRecipient(key, algorithm: 'HS256');
    return builder.build().toCompactSerialization();
  }
}

/// RSA key pair used to mint RS256 tokens and to publish a public JWK.
class Rs256KeyPair {
  Rs256KeyPair._({
    required this.kid,
    required this.privateKey,
    required this.publicKey,
  });

  /// Generates a 2048-bit RSA key and a public JWK tagged with [kid].
  factory Rs256KeyPair.generate({required String kid}) {
    final generated = JsonWebKey.generate('RS256');
    final privateJson = Map<String, dynamic>.from(generated.toJson());
    privateJson['kid'] = kid;
    final privateKey = JsonWebKey.fromJson(privateJson);
    final public = JsonWebKey.fromCryptoKeys(
      publicKey: privateKey.cryptoKeyPair.publicKey,
      keyId: kid,
    );
    final publicJson = Map<String, dynamic>.from(public.toJson());
    publicJson['kid'] = kid;
    publicJson['alg'] = 'RS256';
    publicJson['use'] = 'sig';
    return Rs256KeyPair._(
      kid: kid,
      privateKey: privateKey,
      publicKey: JsonWebKey.fromJson(publicJson),
    );
  }

  /// Key id placed in the JWS header and in the published JWK.
  final String kid;

  /// Private key. Present only in the test process.
  final JsonWebKey privateKey;

  /// Public key published by [JwksServer].
  final JsonWebKey publicKey;

  /// Public JWK map (`kty`, `n`, `e`, `kid`, `alg`, `use`).
  Map<String, dynamic> get publicJwk =>
      Map<String, dynamic>.from(publicKey.toJson());

  /// Mints an RS256 compact JWT signed by [privateKey].
  String mint({
    String subject = Hs256Tokens.defaultSubject,
    String issuer = Hs256Tokens.defaultIssuer,
    String audience = Hs256Tokens.defaultAudience,
    DateTime? expiresAt,
    DateTime? now,
    Duration ttl = const Duration(hours: 1),
    bool includeSubject = true,
    Map<String, Object?> extraClaims = const {},
  }) {
    final clock = (now ?? DateTime.now()).toUtc();
    final claims = _claims(
      issuer: issuer,
      audience: audience,
      subject: subject,
      includeSubject: includeSubject,
      issuedAt: clock,
      expiresAt: (expiresAt ?? clock.add(ttl)).toUtc(),
    )..addAll(extraClaims);
    final builder = JsonWebSignatureBuilder()
      ..jsonContent = claims
      ..setProtectedHeader('typ', 'JWT')
      ..setProtectedHeader('kid', kid)
      ..addRecipient(privateKey, algorithm: 'RS256');
    return builder.build().toCompactSerialization();
  }
}

/// In-process JWKS endpoint whose key set can be rotated or failed.
///
/// [jwksUrl] returns `{"keys":[<public JWK>, ...<extra keys>]}` for every
/// path until a fault is armed. The [extraKeys] given to [start] are
/// published unchanged beside the current key; [rotate] swaps only the RSA
/// key pair and keeps them. [failWithStatus] answers 404 or 500.
/// [refuseConnections] closes the port so clients see a connection
/// refusal. [restore] clears the fault and binds the same port again.
class JwksServer {
  JwksServer._(this._key, this.extraKeys);

  /// Entries published beside the current key, exactly as given to [start].
  final List<Object?> extraKeys;

  HttpServer? _server;
  Rs256KeyPair _key;
  var _port = 0;
  int? _failureStatus;
  var _closed = false;
  var _generation = 1;

  /// JWKS HTTP requests handled since [start], including status faults.
  ///
  /// A connection refusal ([refuseConnections]) never reaches the handler, so
  /// it does not increment this counter.
  int requestCount = 0;

  /// Key currently published, including while the endpoint is faulted.
  Rs256KeyPair get current => _key;

  /// Origin with no trailing slash.
  String get baseUrl => 'http://127.0.0.1:$_port';

  /// URL a verifier can put in `JWKS_URL`.
  String get jwksUrl => '$baseUrl/.well-known/jwks.json';

  /// Binds an ephemeral port and publishes [key], or a generated `kid-1`,
  /// followed by any [extraKeys].
  static Future<JwksServer> start({
    String kid = 'kid-1',
    Rs256KeyPair? key,
    List<Object?> extraKeys = const [],
  }) async {
    final server = JwksServer._(
      key ?? Rs256KeyPair.generate(kid: kid),
      extraKeys,
    );
    await server._listen(0);
    return server;
  }

  /// Mints an RS256 token with the current key pair.
  String mint({
    String subject = Hs256Tokens.defaultSubject,
    String issuer = Hs256Tokens.defaultIssuer,
    String audience = Hs256Tokens.defaultAudience,
    DateTime? expiresAt,
    DateTime? now,
    Duration ttl = const Duration(hours: 1),
    bool includeSubject = true,
    Map<String, Object?> extraClaims = const {},
  }) {
    return _key.mint(
      subject: subject,
      issuer: issuer,
      audience: audience,
      expiresAt: expiresAt,
      now: now,
      ttl: ttl,
      includeSubject: includeSubject,
      extraClaims: extraClaims,
    );
  }

  /// Swaps in a new RSA key pair. [kid] defaults to `kid-2`, then `kid-3`.
  ///
  /// A fault that is already armed stays armed until [restore].
  Rs256KeyPair rotate({String? kid}) {
    _generation += 1;
    final nextKid = kid ?? 'kid-$_generation';
    _key = Rs256KeyPair.generate(kid: nextKid);
    return _key;
  }

  /// Later fetches return [status] until [restore].
  ///
  /// [status] is 404 or 500. The process keeps listening, so this is not a
  /// connection refusal.
  void failWithStatus(int status) {
    if (status != 404 && status != 500) {
      throw ArgumentError.value(status, 'status', 'Use 404 or 500.');
    }
    _failureStatus = status;
  }

  /// Closes the listening socket. Connects fail until [restore].
  Future<void> refuseConnections() async {
    _ensureOpen();
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  /// Clears a status fault and, if the port was closed, binds it again.
  Future<void> restore() async {
    _ensureOpen();
    _failureStatus = null;
    if (_server == null) await _listen(_port);
  }

  /// Stops the server. Further [restore] calls throw.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  Future<void> _listen(int port) async {
    final server = await shelf_io.serve(
      _handle,
      InternetAddress.loopbackIPv4,
      port,
    );
    _server = server;
    _port = server.port;
  }

  Response _handle(Request request) {
    requestCount++;
    final headers = _uncachedJsonHeaders();
    final status = _failureStatus;
    if (status != null) {
      return Response(
        status,
        body: '{"error":"jwks unavailable"}',
        headers: headers,
      );
    }
    return Response.ok(
      jsonEncode({
        'keys': [_key.publicJwk, ...extraKeys],
      }),
      headers: headers,
    );
  }

  /// `date` and `expires` are equal so jose's JWKS loader does not keep a
  /// stale key set across [rotate].
  Map<String, String> _uncachedJsonHeaders() {
    final stamp = HttpDate.format(DateTime.now().toUtc());
    return {
      'content-type': 'application/json',
      'cache-control': 'no-store',
      'date': stamp,
      'expires': stamp,
    };
  }

  void _ensureOpen() {
    if (_closed) throw StateError('JwksServer is closed.');
  }
}

Map<String, Object?> _claims({
  required String issuer,
  required String audience,
  required String subject,
  required bool includeSubject,
  required DateTime issuedAt,
  required DateTime expiresAt,
}) {
  return {
    'iss': issuer,
    'aud': audience,
    if (includeSubject) 'sub': subject,
    'iat': _seconds(issuedAt),
    'exp': _seconds(expiresAt),
  };
}

int _seconds(DateTime time) => time.toUtc().millisecondsSinceEpoch ~/ 1000;

JsonWebKey _hs256Key(String secret) {
  if (secret.isEmpty) {
    throw ArgumentError.value(secret, 'secret', 'Must not be empty.');
  }
  return JsonWebKey.fromJson({
    'kty': 'oct',
    'k': base64Url.encode(utf8.encode(secret)).replaceAll('=', ''),
    'alg': 'HS256',
  });
}

String _unsigned(Map<String, Object?> claims) {
  final builder = JsonWebSignatureBuilder()
    ..jsonContent = claims
    ..setProtectedHeader('typ', 'JWT')
    ..addRecipient(null, algorithm: 'none');
  return builder.build().toCompactSerialization();
}

String _otherSecret(String secret) {
  final flipped = secret.startsWith('z')
      ? 'a${secret.substring(1)}'
      : 'z${secret.substring(1)}';
  return flipped == secret ? '$secret-wrong' : flipped;
}
