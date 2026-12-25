import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:jose/jose.dart';

import 'token_verifier.dart';

/// JWT bearer verifier. Null means the token is not a user; a throw means
/// the verifier could not reach its key source.
final class JwtVerifier implements TokenVerifier {
  JwtVerifier._(this._check);

  /// HS256 with a shared [secret]. [issuer] and [audience] are checked when set.
  ///
  /// A correctly signed token is accepted whatever `kid` its header names:
  /// the verification key is built from [secret] alone, tagged with the
  /// token's own key id.
  ///
  /// [subjectClaims] names the claims the user id is read from, first
  /// non-empty match wins. Defaults to `sub`. Issuers whose tokens carry the
  /// stable id in another claim (for example `nameid`) pass their own list —
  /// `sub` stays a valid fallback anywhere in the list.
  factory JwtVerifier.hs256(
    String secret, {
    String? issuer,
    String? audience,
    List<String> subjectClaims = const ['sub'],
  }) {
    return JwtVerifier._(
      (token) => _verifyHs256(
        token,
        secret: secret,
        issuer: issuer,
        audience: audience,
        subjectClaims: subjectClaims,
      ),
    );
  }

  /// RS256/ES256 via a cached JWKS document at [url].
  ///
  /// An unknown `kid` refetches the set once. A failed fetch throws, and so
  /// does a document whose `keys` is present but not a list. A key in the
  /// set that cannot be parsed is skipped.
  ///
  /// A fetch that has not answered 10 seconds after it was sent is given
  /// up: the fetch fails, keys held from an earlier fetch stay in use, and
  /// the next request that needs a fetch tries again.
  ///
  /// [subjectClaims] names the claims the user id is read from, first
  /// non-empty match wins. Defaults to `sub`. Issuers whose tokens carry the
  /// stable id in another claim (for example `nameid`) pass their own list —
  /// `sub` stays a valid fallback anywhere in the list.
  factory JwtVerifier.jwks(
    Uri url, {
    required String issuer,
    required String audience,
    List<String> subjectClaims = const ['sub'],
  }) {
    final keys = _JwksVerifier(
      url,
      issuer: issuer,
      audience: audience,
      subjectClaims: subjectClaims,
    );
    return JwtVerifier._(keys.call);
  }

  final Future<VerifiedUser?> Function(String token) _check;

  @override
  Future<VerifiedUser?> verify(String bearerToken) => _check(bearerToken);
}

Future<VerifiedUser?> _verifyHs256(
  String token, {
  required String secret,
  required String? issuer,
  required String? audience,
  required List<String> subjectClaims,
}) async {
  if (token.isEmpty) return null;
  final JsonWebToken jwt;
  final String? algorithm;
  final String? kid;
  try {
    jwt = JsonWebToken.unverified(token);
    final header = JsonWebSignature.fromCompactSerialization(
      token,
    ).commonProtectedHeader;
    algorithm = header.algorithm;
    kid = header.keyId;
  } catch (_) {
    return null;
  }
  if (algorithm != 'HS256') return null;
  // Key material comes only from the configured secret; the token's key id
  // is copied onto it so the library's store offers it to the token.
  final key = JsonWebKey.fromJson({
    'kty': 'oct',
    'k': base64Url.encode(utf8.encode(secret)).replaceAll('=', ''),
    'alg': 'HS256',
    'kid': ?kid,
  });
  final store = JsonWebKeyStore()..addKey(key);
  final bool signed;
  try {
    signed = await jwt.verify(store, allowedArguments: const ['HS256']);
  } catch (_) {
    return null;
  }
  if (!signed) return null;
  return _userFromClaims(
    jwt.claims,
    issuer: issuer,
    audience: audience,
    subjectClaims: subjectClaims,
  );
}

/// How far ahead of the relay's clock a token's `nbf` may be. Exactly this
/// many seconds ahead is still accepted; `exp` gets no tolerance.
const int _notBeforeToleranceSeconds = 60;

VerifiedUser? _userFromClaims(
  JsonWebTokenClaims claims, {
  required String? issuer,
  required String? audience,
  List<String> subjectClaims = const ['sub'],
}) {
  // Parsed outside the guarded block, so an operator configuration error
  // is a failure to answer, not a refusal of the caller.
  final issuerUri = issuer == null ? null : Uri.parse(issuer);
  try {
    final raw = claims.toJson();
    if (raw.containsKey('nbf')) {
      final nbf = raw['nbf'];
      if (nbf is! num) return null;
      // Compared as numbers, so a huge value cannot overflow a DateTime.
      if (nbf - DateTime.now().millisecondsSinceEpoch / 1000 >
          _notBeforeToleranceSeconds) {
        return null;
      }
    }
    if (raw.containsKey('iat') && raw['iat'] is! num) return null;
    final expiry = claims.expiry;
    if (expiry == null || DateTime.now().isAfter(expiry)) return null;
    if (issuerUri != null && claims.issuer != issuerUri) return null;
    if (audience != null) {
      final audiences = claims.audience;
      if (audiences == null || !audiences.contains(audience)) return null;
    }
    final subject = _subjectFrom(claims, subjectClaims);
    if (subject == null || subject.isEmpty) return null;
    return VerifiedUser(
      subject,
      claims: Map<String, Object?>.from(claims.toJson()),
    );
  } catch (_) {
    return null;
  }
}

/// First non-empty claim named by [subjectClaims].
String? _subjectFrom(JsonWebTokenClaims claims, List<String> subjectClaims) {
  final json = claims.toJson();
  for (final name in subjectClaims) {
    final value = json[name];
    if (value is String && value.isNotEmpty) return value;
  }
  return null;
}

final class _JwksVerifier {
  _JwksVerifier(
    this._url, {
    required this.issuer,
    required this.audience,
    required this.subjectClaims,
  }) : _fetchTimeout = switch (Zone.current[#shikkitJwksFetchTimeout]) {
         final Duration limit => limit,
         _ => const Duration(seconds: 10),
       };

  final Uri _url;
  final String issuer;
  final String audience;
  final List<String> subjectClaims;

  /// How long one fetch of the key set may take before it is given up.
  final Duration _fetchTimeout;

  final http.Client _http = http.Client();
  Map<String, JsonWebKey> _keys = {};
  Future<void>? _inflight;

  Future<VerifiedUser?> call(String token) async {
    if (token.isEmpty) return null;
    final JsonWebToken jwt;
    final String? algorithm;
    final String? kid;
    try {
      jwt = JsonWebToken.unverified(token);
      final header = JsonWebSignature.fromCompactSerialization(
        token,
      ).commonProtectedHeader;
      algorithm = header.algorithm;
      kid = header.keyId;
    } catch (_) {
      return null;
    }
    if (algorithm == null || algorithm == 'none') return null;
    var key = kid == null ? null : _keys[kid];
    if (key == null) {
      await _refresh();
      key = kid == null ? null : _keys[kid];
    }
    if (key == null) return null;
    final store = JsonWebKeyStore()..addKey(key);
    final bool signed;
    try {
      signed = await jwt.verify(store, allowedArguments: [algorithm]);
    } catch (_) {
      return null;
    }
    if (!signed) return null;
    return _userFromClaims(
      jwt.claims,
      issuer: issuer,
      audience: audience,
      subjectClaims: subjectClaims,
    );
  }

  Future<void> _refresh() {
    final existing = _inflight;
    if (existing != null) return existing;
    final load = _load();
    _inflight = load;
    return load.whenComplete(() => _inflight = null);
  }

  Future<void> _load() async {
    final http.Response response;
    // Completing [abort] closes the connection of a fetch that is given
    // up, so a key server that never answers holds no socket.
    final abort = Completer<void>();
    try {
      final request = http.AbortableRequest(
        'GET',
        _url,
        abortTrigger: abort.future,
      );
      response = await _http
          .send(request)
          .then(http.Response.fromStream)
          .timeout(_fetchTimeout);
    } catch (_) {
      if (!abort.isCompleted) abort.complete();
      throw StateError('JWKS fetch failed.');
    }
    if (response.statusCode != 200) {
      throw StateError('JWKS fetch failed with status ${response.statusCode}.');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw StateError('JWKS payload is malformed.');
    }
    if (decoded is! Map) {
      throw StateError('JWKS payload is malformed.');
    }
    // Parsed entry by entry, so one key the relay cannot use (for example
    // an Ed25519 key) never stops it using the other keys of the set.
    final entries = decoded['keys'];
    final next = <String, JsonWebKey>{};
    if (entries != null) {
      if (entries is! List) {
        throw StateError('JWKS payload is malformed.');
      }
      for (final entry in entries) {
        if (entry is! Map) continue;
        try {
          final key = JsonWebKey.fromJson(Map<String, dynamic>.from(entry));
          final id = key.keyId;
          if (id != null) next[id] = key;
        } catch (_) {
          // Skip: not a key this relay can use.
        }
      }
    }
    _keys = next;
  }
}
