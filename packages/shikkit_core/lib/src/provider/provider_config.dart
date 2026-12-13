/// Where the model credential lives.
enum ProviderMode {
  /// The app holds the provider API key.
  direct,

  /// The app sends the user's token to a backend. The backend holds the key.
  proxy,
}

/// Connection settings for an OpenAI-compatible chat endpoint.
class ProviderConfig {
  /// Creates a provider configuration.
  ///
  /// Direct mode sets [apiKey]. Proxy mode sets [tokenProvider], or neither
  /// when the proxy does not need an `Authorization` header. An empty
  /// [apiKey] is a configuration error.
  ///
  /// In proxy mode ([apiKey] null) the address rule of
  /// [ProviderConfig.proxy] applies: [baseUrl] must use HTTPS, or HTTP on a
  /// local host, unless [allowInsecureHttp] is true. Its scheme must be
  /// `http` or `https`; any other scheme is refused. A proxy configuration
  /// with neither a token provider nor a key describes an open relay: it is
  /// used at the operator's own risk and is outside the relay contract. It
  /// is still accepted.
  ProviderConfig({
    required this.baseUrl,
    required this.model,
    this.apiKey,
    this.tokenProvider,
    this.refreshToken,
    this.allowInsecureHttp = false,
    this.headers,
  }) {
    if (apiKey != null && apiKey!.isEmpty) {
      throw ArgumentError.value(
        apiKey,
        'apiKey',
        'must not be empty in direct mode',
      );
    }
    if (apiKey != null && tokenProvider != null) {
      throw ArgumentError(
        'Use ProviderConfig.direct with apiKey for development, or '
        'ProviderConfig.proxy with tokenProvider for production — set apiKey '
        'or tokenProvider, not both.',
      );
    }
    if (apiKey == null) {
      _requireProxyBaseUrl(baseUrl, allowInsecureHttp: allowInsecureHttp);
    }
  }

  /// Development configuration. The app sends [apiKey] on each request.
  ///
  /// An empty [apiKey] is a configuration error.
  factory ProviderConfig.direct({
    required Uri baseUrl,
    required String model,
    required String apiKey,
    Map<String, String>? headers,
  }) {
    return ProviderConfig(
      baseUrl: baseUrl,
      model: model,
      apiKey: apiKey,
      headers: headers,
    );
  }

  /// Production configuration. No provider key is stored.
  ///
  /// [tokenProvider] is required. [baseUrl] must include a host and use
  /// HTTPS, unless the host is local (`localhost`, `127.0.0.1`, `::1`,
  /// `10.0.2.2`) or [allowInsecureHttp] is true. Its scheme must be `http`
  /// or `https`; any other scheme is refused.
  factory ProviderConfig.proxy({
    required Uri baseUrl,
    required String model,
    Future<String> Function()? tokenProvider,
    Future<String> Function()? refreshToken,
    bool allowInsecureHttp = false,
    Map<String, String>? headers,
  }) {
    if (tokenProvider == null) {
      throw ArgumentError.notNull('tokenProvider');
    }
    return ProviderConfig(
      baseUrl: baseUrl,
      model: model,
      tokenProvider: tokenProvider,
      refreshToken: refreshToken,
      allowInsecureHttp: allowInsecureHttp,
      headers: headers,
    );
  }

  /// Endpoint root. Requests go to `{baseUrl}/chat/completions`.
  final Uri baseUrl;

  /// Model name sent on every request.
  final String model;

  /// Direct-mode credential. When set, the provider warns once.
  final String? apiKey;

  /// Proxy-mode credential callback.
  final Future<String> Function()? tokenProvider;

  /// Called to obtain a fresh token after the backend rejects the current one.
  ///
  /// Null means a rejected token is not refreshed here.
  final Future<String> Function()? refreshToken;

  /// When true, a proxy-mode configuration may use a non-HTTPS [baseUrl].
  ///
  /// Applies to both [ProviderConfig] in proxy mode and
  /// [ProviderConfig.proxy]. Local hosts are allowed over HTTP without this
  /// flag.
  final bool allowInsecureHttp;

  /// Extra HTTP headers merged into each request.
  final Map<String, String>? headers;

  /// True when [apiKey] is set.
  bool get isDirectMode => apiKey != null;

  /// [ProviderMode.direct] when [apiKey] is set, otherwise [ProviderMode.proxy].
  ProviderMode get mode =>
      apiKey != null ? ProviderMode.direct : ProviderMode.proxy;
}

const Set<String> _cleartextHosts = {
  'localhost',
  '127.0.0.1',
  '::1',
  '10.0.2.2',
};

void _requireProxyBaseUrl(Uri baseUrl, {required bool allowInsecureHttp}) {
  if (baseUrl.host.isEmpty) {
    throw ArgumentError.value(baseUrl, 'baseUrl', 'must include a host');
  }
  // CR-0006: before the exits below, which would let any scheme through on
  // a local host or with the opt-in.
  if (baseUrl.scheme != 'http' && baseUrl.scheme != 'https') {
    throw ArgumentError.value(
      baseUrl,
      'baseUrl',
      'must use the scheme http or https',
    );
  }
  if (baseUrl.scheme == 'https') return;
  if (allowInsecureHttp || _cleartextHosts.contains(baseUrl.host)) return;
  throw ArgumentError.value(
    baseUrl,
    'baseUrl',
    'must use https, or http on a local host, unless allowInsecureHttp is '
        'true. To keep an http address on a trusted network, pass '
        'allowInsecureHttp: true.',
  );
}
