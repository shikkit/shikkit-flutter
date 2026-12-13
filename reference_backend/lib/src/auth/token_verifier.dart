/// A user the backend will admit. [id] is the only limit key.
final class VerifiedUser {
  /// [id] must be non-empty. [claims] are for custom verifiers.
  const VerifiedUser(this.id, {this.claims = const {}})
    : assert(id != '', 'VerifiedUser id must be non-empty');

  /// Stable user id. Two requests with the same id share one allowance.
  final String id;

  /// Verifier-specific claims. Limits do not read this map.
  final Map<String, Object?> claims;
}

/// Checks a bearer token.
///
/// Returning null means the caller is not authenticated. Throwing means the
/// verifier itself failed and the request is `auth_unavailable`.
abstract interface class TokenVerifier {
  /// Verifies [bearerToken] without the `Bearer ` prefix.
  Future<VerifiedUser?> verify(String bearerToken);
}

/// Fixed token-to-user map for local development and tests.
///
/// Refuses to construct when [environment] is `production`.
final class StaticTokenVerifier implements TokenVerifier {
  /// [tokens] maps the raw bearer token to a user id.
  StaticTokenVerifier({
    required Map<String, String> tokens,
    required String environment,
  }) : _tokens = Map.unmodifiable(tokens) {
    if (environment == 'production') {
      throw StateError(
        'StaticTokenVerifier cannot be used when ENVIRONMENT is production.',
      );
    }
  }

  final Map<String, String> _tokens;

  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    final id = _tokens[bearerToken];
    if (id == null || id.isEmpty) return null;
    return VerifiedUser(id);
  }
}
