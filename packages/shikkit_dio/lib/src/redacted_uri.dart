/// URI redaction shared by [ShikKitDioException] and [ShikKitDioCause].
///
/// Not exported by the package's public library; the public entry point is
/// `ShikKitDioException.redactUri`.
library;

/// Returns [uri] with userinfo removed and secret query-parameter values
/// replaced with `<redacted>`.
///
/// Redaction rule: any query parameter whose name is one of `api_key`,
/// `key`, `token`, `access_token`, `secret`, `password`, `sig` or
/// `signature` (case-insensitive) has its entire value replaced with the
/// literal placeholder `<redacted>`; a `scheme://user:pass@host` authority
/// keeps host and port but loses `user:pass`. Non-secret query parameters
/// are preserved so the redacted URI stays useful for debugging.
Uri redactUriImpl(Uri uri) {
  final stripped = uri.hasAuthority && uri.userInfo.isNotEmpty
      ? uri.replace(userInfo: '')
      : uri;
  final query = stripped.queryParameters;
  if (query.isEmpty) return stripped;
  var changed = false;
  final redacted = <String, String>{};
  for (final entry in query.entries) {
    if (_secretQueryKeys.contains(entry.key.toLowerCase())) {
      redacted[entry.key] = '<redacted>';
      changed = true;
    } else {
      redacted[entry.key] = entry.value;
    }
  }
  return changed ? stripped.replace(queryParameters: redacted) : stripped;
}

const Set<String> _secretQueryKeys = {
  'api_key',
  'key',
  'token',
  'access_token',
  'secret',
  'password',
  'sig',
  'signature',
};

/// Scrubs [text] of the raw [uri]: every occurrence of the raw URI string
/// is replaced with its redacted form.
///
/// Underlying transport errors (for example `HttpException`) can embed the
/// full request URI — userinfo and secret query values included — in their
/// `toString()`. Sanitized cause messages must not carry that, so the raw
/// form is swapped for the redacted one.
String scrubUri(String text, Uri? uri) {
  if (uri == null) return text;
  return text.replaceAll(uri.toString(), redactUriImpl(uri).toString());
}
