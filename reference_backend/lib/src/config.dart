import 'dart:convert';

/// Operator settings for the reference backend, read from the environment.
final class BackendConfig {
  BackendConfig._({
    required this.providerApiKey,
    required this.upstreamBaseUrl,
    required this.model,
    required this.authMode,
    required this.jwksUrl,
    required this.jwtIssuer,
    required this.jwtAudience,
    required this.jwtHs256Secret,
    required this.jwtSubjectClaims,
    required this.allowlist,
    required this.maxRequestBytes,
    required this.maxOutputTokens,
    required this.reasoningEffort,
    required this.outputLimitField,
    required this.maxInputTokens,
    required this.limitTokens,
    required this.window,
    required this.maxConcurrentPerUser,
    required this.turnGraceCalls,
    required this.turnGraceWindow,
    required this.upstreamTimeout,
    required this.idleTimeout,
    required this.usageStore,
    required this.usageStorePath,
    required this.environment,
    required this.logMessages,
    required this.logActionContent,
    required this.port,
    required this.basePath,
    required Set<String> corsAllowedOrigins,
    required Set<String> actionsOff,
    required List<String> validationErrors,
  }) : _validationErrors = List.unmodifiable(validationErrors),
       corsAllowedOrigins = Set.unmodifiable(corsAllowedOrigins),
       actionsOff = Set.unmodifiable(actionsOff);

  /// Reads [env] without throwing. Call [validate] for startup failures.
  factory BackendConfig.fromEnvironment(Map<String, String> env) {
    final errors = <String>[];

    final providerApiKey = env['PROVIDER_API_KEY'] ?? '';
    if (providerApiKey.isEmpty) {
      errors.add('PROVIDER_API_KEY is required.');
    }

    final model = env['MODEL'] ?? '';
    if (model.isEmpty) {
      errors.add('MODEL is required.');
    }

    final authMode = env['AUTH_MODE'] ?? '';
    if (authMode.isEmpty) {
      errors.add('AUTH_MODE is required.');
    } else {
      switch (authMode) {
        case 'jwks':
          _require(env, 'JWKS_URL', errors);
          _require(env, 'JWT_ISSUER', errors);
          _require(env, 'JWT_AUDIENCE', errors);
        case 'hs256':
          _require(env, 'JWT_HS256_SECRET', errors);
          // CR-0015: the fixed jose refuses short secrets at verification
          // time; refuse at start-up instead, without echoing the value.
          final secret = env['JWT_HS256_SECRET'];
          if (secret != null &&
              secret.isNotEmpty &&
              utf8.encode(secret).length < 32) {
            errors.add('JWT_HS256_SECRET must be at least 32 bytes.');
          }
        case 'custom':
          break;
        case 'static':
          final environment = _environmentOf(env);
          if (environment == 'production') {
            errors.add(
              'AUTH_MODE static is not allowed when ENVIRONMENT is production.',
            );
          }
        default:
          errors.add('AUTH_MODE is invalid.');
      }
    }

    final environment = _environmentOf(env);
    final usageStore = env['USAGE_STORE'] ?? 'memory';
    String? usageStorePath;
    if (usageStore == 'file') {
      final path = env['USAGE_STORE_PATH'] ?? '';
      if (path.isEmpty) {
        errors.add('USAGE_STORE_PATH is required.');
      } else {
        usageStorePath = path;
      }
    } else if (usageStore != 'memory') {
      errors.add('USAGE_STORE is invalid.');
    }

    final upstreamRaw = env['UPSTREAM_BASE_URL'];
    var upstreamBaseUrl = Uri.parse('https://api.openai.com/v1');
    if (upstreamRaw != null && upstreamRaw.isNotEmpty) {
      final parsed = Uri.tryParse(upstreamRaw);
      if (parsed == null || !parsed.hasScheme) {
        errors.add('UPSTREAM_BASE_URL is invalid.');
      } else {
        upstreamBaseUrl = parsed;
      }
    }

    return BackendConfig._(
      providerApiKey: providerApiKey,
      upstreamBaseUrl: upstreamBaseUrl,
      model: model,
      authMode: authMode,
      jwksUrl: _optional(env, 'JWKS_URL'),
      jwtIssuer: _optional(env, 'JWT_ISSUER'),
      jwtAudience: _optional(env, 'JWT_AUDIENCE'),
      jwtHs256Secret: _optional(env, 'JWT_HS256_SECRET'),
      jwtSubjectClaims: _subjectClaims(env),
      allowlist: _allowlist(env),
      maxRequestBytes: _positive(env, 'MAX_REQUEST_BYTES', 262144, errors),
      maxOutputTokens: _positive(env, 'MAX_OUTPUT_TOKENS', 4096, errors),
      reasoningEffort: _oneOf<String?>(
        env,
        'REASONING_EFFORT',
        _reasoningEfforts,
        null,
        errors,
      ),
      outputLimitField: _oneOf<String>(
        env,
        'OUTPUT_LIMIT_FIELD',
        _outputLimitFields,
        'max_tokens',
        errors,
      ),
      maxInputTokens: _positive(env, 'MAX_INPUT_TOKENS', 16000, errors),
      limitTokens: _requiredPositive(env, 'LIMIT_TOKENS', errors),
      window: Duration(hours: _positive(env, 'LIMIT_WINDOW_HOURS', 24, errors)),
      maxConcurrentPerUser: _positive(
        env,
        'MAX_CONCURRENT_PER_USER',
        2,
        errors,
      ),
      turnGraceCalls: _nonNegative(env, 'TURN_GRACE_CALLS', 4, errors),
      turnGraceWindow: Duration(
        seconds: _positive(env, 'TURN_GRACE_SECONDS', 120, errors),
      ),
      upstreamTimeout: Duration(
        seconds: _positive(env, 'UPSTREAM_TIMEOUT_SECONDS', 45, errors),
      ),
      idleTimeout: Duration(
        seconds: _positive(env, 'STREAM_IDLE_TIMEOUT_SECONDS', 30, errors),
      ),
      usageStore: usageStore,
      usageStorePath: usageStorePath,
      environment: environment,
      logMessages: _onOff(env, 'LOG_MESSAGES', errors),
      logActionContent: _onOff(env, 'LOG_ACTION_CONTENT', errors),
      port: _positive(env, 'PORT', 8080, errors),
      basePath: _basePath(env, errors),
      corsAllowedOrigins: _corsAllowedOrigins(env, errors),
      actionsOff: _actionsOff(env, errors),
      validationErrors: errors,
    );
  }

  /// Provider key. Held by the upstream client only; never logged.
  final String providerApiKey;

  /// OpenAI-compatible origin, including any path prefix.
  final Uri upstreamBaseUrl;

  /// Model sent upstream. The client's `model` is ignored.
  final String model;

  /// `jwks`, `hs256`, `custom`, or `static`.
  final String authMode;

  /// JWKS document URL when [authMode] is `jwks`.
  final String? jwksUrl;

  /// Expected `iss` claim, when configured.
  final String? jwtIssuer;

  /// Expected `aud` claim, when configured.
  final String? jwtAudience;

  /// HS256 shared secret when [authMode] is `hs256`.
  final String? jwtHs256Secret;

  /// Claims the user id is read from (first non-empty match), from
  /// `JWT_SUBJECT_CLAIMS` (comma-separated). Null means the default `sub`.
  final List<String>? jwtSubjectClaims;

  /// Pilot buyer ids from `ALLOWLIST` (comma-separated). Empty means every
  /// verified buyer is admitted.
  final Set<String> allowlist;

  /// Body size cap, in bytes.
  final int maxRequestBytes;

  /// Ceiling for the reply limit, under either name.
  final int maxOutputTokens;

  /// How much the model thinks, sent upstream as `reasoning_effort`. Null
  /// means it is not sent.
  final String? reasoningEffort;

  /// Name under which the clamped reply limit is sent upstream:
  /// `max_tokens` or `max_completion_tokens`.
  final String outputLimitField;

  /// Estimated input ceiling (characters ÷ 4).
  final int maxInputTokens;

  /// Tokens per user per window.
  final int limitTokens;

  /// UTC-aligned usage window.
  final Duration window;

  /// In-flight requests allowed per user.
  final int maxConcurrentPerUser;

  /// Follow-up requests accepted past the limit after an accepted user
  /// message. `0` turns turn grace off.
  final int turnGraceCalls;

  /// How long after that user message the follow-ups are accepted.
  final Duration turnGraceWindow;

  /// Budget for one upstream call.
  final Duration upstreamTimeout;

  /// Gap allowed between upstream stream frames.
  final Duration idleTimeout;

  /// `memory` or `file`.
  final String usageStore;

  /// Persistent file location when [usageStore] is `file`.
  final String? usageStorePath;

  /// `production` or `development`.
  final String environment;

  /// Whether message text may be written to the log when the app allows it
  /// for the request. Off by default. The text is personal data.
  final bool logMessages;

  /// Whether the arguments and results of actions may be written to the log
  /// when the app reports them. Off by default. The content is personal data.
  final bool logActionContent;

  /// Listen port.
  final int port;

  /// Normalized path prefix from `BASE_PATH`, for example `/prefix/v1`.
  ///
  /// Empty when no prefix is configured: paths are served at the root.
  final String basePath;

  /// Normalized allowed browser origins from `CORS_ALLOWED_ORIGINS`, each
  /// `scheme://host[:port]`. Empty when no browser origin is allowed.
  final Set<String> corsAllowedOrigins;

  /// Ordered action names from `ACTIONS_OFF`, published at `/allowances`.
  /// Empty when no action is switched off.
  final Set<String> actionsOff;

  final List<String> _validationErrors;

  /// Startup problems. Each message names the setting and no secret value.
  ///
  /// Empty when the process may start.
  List<String> validate() => List<String>.from(_validationErrors);

  /// Operator-facing startup text. Never includes [providerApiKey] or other
  /// secrets. Memory stores state that limits reset on restart and are per
  /// instance.
  String startupBanner() {
    final lines = <String>[
      'Reference backend on port $port.',
      'Auth mode $authMode, model $model, usage store $usageStore.',
    ];
    if (usageStore == 'memory') {
      lines.add(
        'Memory usage store: limits reset on restart and are per instance.',
      );
    }
    if (environment == 'development') {
      lines.add('Development environment.');
    }
    if (basePath.isNotEmpty) {
      lines.add('Base path $basePath.');
    }
    if (corsAllowedOrigins.isNotEmpty) {
      lines.add('Allowed origins: ${corsAllowedOrigins.length}.');
    }
    if (logMessages) {
      lines.add('Message text is logged (LOG_MESSAGES=on).');
    }
    if (logActionContent) {
      lines.add('Action content is logged (LOG_ACTION_CONTENT=on).');
    }
    if (reasoningEffort != null) {
      lines.add('Reasoning effort $reasoningEffort (REASONING_EFFORT).');
    }
    return lines.join('\n');
  }
}

final RegExp _basePathSegment = RegExp(r'^[A-Za-z0-9._~-]+$');

String _basePath(Map<String, String> env, List<String> errors) {
  final raw = env['BASE_PATH']?.trim() ?? '';
  if (raw.isEmpty || raw == '/') return '';
  var value = raw.startsWith('/') ? raw : '/$raw';
  while (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  if (value.isEmpty) return '';
  final segments = value.substring(1).split('/');
  final valid = segments.every(
    (segment) =>
        segment != '.' && segment != '..' && _basePathSegment.hasMatch(segment),
  );
  if (!valid) {
    errors.add('BASE_PATH must be a plain path such as /prefix/v1.');
    return '';
  }
  return value;
}

/// Action names from `ACTIONS_OFF` in configured order.
final RegExp _actionName = RegExp(r'^[a-zA-Z0-9_]{1,64}$');

Set<String> _actionsOff(Map<String, String> env, List<String> errors) {
  final raw = env['ACTIONS_OFF'];
  if (raw == null || raw.trim().isEmpty) return const {};
  final names = <String>{};
  for (final entry in raw.split(',')) {
    final trimmed = entry.trim();
    if (trimmed.isEmpty) continue;
    if (!_actionName.hasMatch(trimmed)) {
      var echo = trimmed;
      if (echo.length > 100) echo = echo.substring(0, 100);
      errors.add(
        'ACTIONS_OFF has an invalid entry: '
        'use action names 1 to 64 letters, digits or "_". Entry: $echo',
      );
      continue;
    }
    names.add(trimmed);
  }
  return names;
}

Set<String> _corsAllowedOrigins(Map<String, String> env, List<String> errors) {
  final raw = env['CORS_ALLOWED_ORIGINS'];
  if (raw == null || raw.trim().isEmpty) return const {};
  final origins = <String>{};
  for (final entry in raw.split(',')) {
    final trimmed = entry.trim();
    if (trimmed.isEmpty) continue;
    final origin = _normalizeOrigin(trimmed);
    if (origin == null) {
      var echo = trimmed;
      if (echo.length > 100) echo = echo.substring(0, 100);
      errors.add(
        'CORS_ALLOWED_ORIGINS has an invalid entry: '
        'use http(s)://host[:port], no wildcard. Entry: $echo',
      );
      continue;
    }
    origins.add(origin);
  }
  return origins;
}

/// Normalizes one origin entry to `scheme://host[:port]`, or null when the
/// entry grants nothing (a `*` in the host or a bare `*`, no scheme or host,
/// a path, query, fragment or userinfo). An IPv6 host is written in square
/// brackets, the form a browser sends.
String? _normalizeOrigin(String entry) {
  final uri = Uri.tryParse(entry);
  if (uri == null) return null;
  final scheme = uri.scheme;
  if (scheme != 'http' && scheme != 'https') return null;
  final host = uri.host;
  if (host.isEmpty) return null;
  // CR-0006: a wildcard host parses and normalizes, then matches no origin
  // a browser can send. Refuse it at startup instead of starting silently.
  if (host.contains('*')) return null;
  final path = uri.path;
  if (path.isNotEmpty && path != '/') return null;
  if (uri.hasQuery || uri.hasFragment) return null;
  if (uri.userInfo.isNotEmpty) return null;
  final defaultPort = scheme == 'https' ? 443 : 80;
  final port = uri.hasPort && uri.port != defaultPort ? ':${uri.port}' : '';
  // `Uri.host` returns an IPv6 address without its brackets.
  final authority = host.contains(':') ? '[$host]' : host;
  return '$scheme://$authority$port';
}

String _environmentOf(Map<String, String> env) {
  final value = env['ENVIRONMENT'];
  if (value == null || value.isEmpty) return 'production';
  return value;
}

String? _optional(Map<String, String> env, String name) {
  final value = env[name];
  if (value == null || value.isEmpty) return null;
  return value;
}

List<String>? _subjectClaims(Map<String, String> env) {
  final raw = env['JWT_SUBJECT_CLAIMS'];
  if (raw == null || raw.trim().isEmpty) return null;
  final names = raw
      .split(',')
      .map((entry) => entry.trim())
      .where((entry) => entry.isNotEmpty)
      .toList();
  return names.isEmpty ? null : List.unmodifiable(names);
}

Set<String> _allowlist(Map<String, String> env) {
  final raw = env['ALLOWLIST'];
  if (raw == null || raw.trim().isEmpty) return const {};
  return Set.unmodifiable(
    raw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty),
  );
}

const _reasoningEfforts = [
  'none',
  'minimal',
  'low',
  'medium',
  'high',
  'xhigh',
  'max',
];

const _outputLimitFields = ['max_tokens', 'max_completion_tokens'];

/// Reads a setting whose value must be one of [allowed], matched exactly.
/// Absent gives [fallback]; any other value, the empty string included, is
/// an error and keeps [fallback].
T _oneOf<T>(
  Map<String, String> env,
  String name,
  List<String> allowed,
  T fallback,
  List<String> errors,
) {
  final raw = env[name];
  if (raw == null) return fallback;
  if (allowed.contains(raw)) return raw as T;
  errors.add('$name must be one of ${allowed.join(', ')}.');
  return fallback;
}

/// Reads an `on` or `off` setting. Absent is off; any other value, the empty
/// string included, is an error and leaves the setting off.
bool _onOff(Map<String, String> env, String name, List<String> errors) {
  final raw = env[name];
  if (raw == null) return false;
  if (raw == 'on') return true;
  if (raw == 'off') return false;
  errors.add('$name must be on or off.');
  return false;
}

void _require(Map<String, String> env, String name, List<String> errors) {
  final value = env[name];
  if (value == null || value.isEmpty) {
    errors.add('$name is required.');
  }
}

int _requiredPositive(
  Map<String, String> env,
  String name,
  List<String> errors,
) {
  if (!env.containsKey(name)) {
    errors.add('$name is required.');
    return 1;
  }
  return _parsePositive(env[name]!, name, errors, fallback: 1);
}

int _nonNegative(
  Map<String, String> env,
  String name,
  int fallback,
  List<String> errors,
) {
  if (!env.containsKey(name)) return fallback;
  final parsed = int.tryParse(env[name]!);
  if (parsed == null || parsed < 0) {
    errors.add('$name must be a non-negative integer.');
    return fallback;
  }
  return parsed;
}

int _positive(
  Map<String, String> env,
  String name,
  int fallback,
  List<String> errors,
) {
  if (!env.containsKey(name)) return fallback;
  return _parsePositive(env[name]!, name, errors, fallback: fallback);
}

int _parsePositive(
  String raw,
  String name,
  List<String> errors, {
  required int fallback,
}) {
  final parsed = int.tryParse(raw);
  if (parsed == null || parsed <= 0) {
    errors.add('$name must be a positive integer.');
    return fallback;
  }
  return parsed;
}
