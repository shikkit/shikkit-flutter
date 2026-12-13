import 'dart:async';

import 'package:shikkit_reference_backend/src/auth/token_verifier.dart'
    show TokenVerifier;
import 'package:shikkit_reference_backend/src/config.dart';
import 'package:shikkit_reference_backend/src/handler.dart';
import 'package:shikkit_reference_backend/src/limits/allowlist.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:shikkit_reference_backend/src/upstream/upstream_client.dart';
import 'package:shelf/shelf.dart';

import 'fake_upstream.dart';
import 'relay_session.dart';

/// A request-body source that records how the handler consumed it.
///
/// Build it from a fixed list of chunks, from a [BodyProbe.endless]
/// generator for bodies that would never end on their own, or from
/// [BodyProbe.gated] for a body that waits before starting to arrive. The
/// [stream] getter can be handed to a shelf `Request` as its body.
final class BodyProbe {
  /// A body made of exactly [chunks], in order.
  BodyProbe(List<List<int>> chunks)
    : _gate = null,
      _chunks = List.of(chunks),
      _generator = null;

  /// A body whose chunk `i` comes from [generator], forever.
  BodyProbe.endless(FutureOr<List<int>> Function(int index) generator)
    : _gate = null,
      _chunks = null,
      _generator = generator;

  /// A body that sends [chunks] only after [gate] completes, so a test can
  /// observe the handler while the body is still arriving.
  BodyProbe.gated(Future<void> gate, List<List<int>> chunks)
    : _gate = gate,
      _chunks = List.of(chunks),
      _generator = null;

  /// True once anything listened to [stream].
  bool listened = false;

  /// Chunks delivered to the listener so far.
  int chunksPulled = 0;

  /// Bytes delivered to the listener so far.
  int bytesPulled = 0;

  final Future<void>? _gate;
  final List<List<int>>? _chunks;
  final FutureOr<List<int>> Function(int index)? _generator;

  /// The body stream. Records [listened], [chunksPulled] and [bytesPulled],
  /// and stops producing as soon as its subscription is cancelled.
  Stream<List<int>> get stream async* {
    listened = true;
    final gate = _gate;
    if (gate != null) await gate;
    final chunks = _chunks;
    if (chunks != null) {
      for (final chunk in chunks) {
        chunksPulled += 1;
        bytesPulled += chunk.length;
        yield chunk;
      }
      return;
    }
    var index = 0;
    while (true) {
      final chunk = await _generator!(index);
      index += 1;
      chunksPulled += 1;
      bytesPulled += chunk.length;
      yield chunk;
    }
  }
}

/// A small valid chat-completions body, with [overrides] merged on top.
Map<String, Object?> jsonBody([Map<String, Object?> overrides = const {}]) => {
  'model': 'client-model',
  'stream': false,
  'messages': [
    {'role': 'user', 'content': 'hello'},
  ],
  ...overrides,
};

/// An allow-list whose refusals the test flips at runtime.
final class SettableAllowlist implements Allowlist {
  /// User ids that are refused. Everyone else is admitted.
  final Set<String> refused = {};

  @override
  bool admits(String userId) => !refused.contains(userId);
}

/// Handler-level harness: [createHandler] wired like `RelaySession._open`,
/// but called directly with hand-built shelf requests (no socket, so a
/// test `Request` is never hijackable and [send] always returns a normal
/// `Response`).
final class HandlerRig {
  HandlerRig._({
    required this.upstream,
    required UpstreamClient upstreamClient,
    required this.config,
    required this.allowlist,
    required this.killSwitch,
    required this.spy,
    required this.verifierCalls,
    required this.logs,
    required Handler handler,
  }) : _upstreamClient = upstreamClient,
       _handler = handler;

  /// The fake upstream the handler forwards to.
  final FakeUpstream upstream;

  final UpstreamClient _upstreamClient;
  final Handler _handler;

  /// The config the handler was built with.
  final BackendConfig config;

  /// Allow-list probe; add to [SettableAllowlist.refused] to refuse a user.
  final SettableAllowlist allowlist;

  /// Kill switch probe; flip [KillSwitchProbe.active] to simulate downtime.
  final KillSwitchProbe killSwitch;

  /// Spy usage store counting `admit`, `record` and `release`.
  final SpyUsageStore spy;

  /// How many times the token verifier was called.
  final VerifierCounter verifierCalls;

  /// Captured `logger` lines (one JSON object per request).
  final List<String> logs;

  /// Starts the rig on a fake upstream serving [script].
  static Future<HandlerRig> start({
    List<UpstreamBehavior> script = const [],
    int maxRequestBytes = 262144,
    int maxConcurrent = 2,
    int maxOutputTokens = 64,
    String? corsAllowedOrigins,
    TokenVerifier? verifier,
  }) async {
    final upstream = await FakeUpstream.start(script: script);
    final config = BackendConfig.fromEnvironment({
      'PROVIDER_API_KEY': 'sk-relay-session-test',
      'UPSTREAM_BASE_URL': upstream.baseUrl,
      'MODEL': 'server-model',
      'AUTH_MODE': 'static',
      'ENVIRONMENT': 'development',
      'LIMIT_TOKENS': '100000',
      'MAX_CONCURRENT_PER_USER': '$maxConcurrent',
      'MAX_REQUEST_BYTES': '$maxRequestBytes',
      'MAX_OUTPUT_TOKENS': '$maxOutputTokens',
      'UPSTREAM_TIMEOUT_SECONDS': '3',
      'STREAM_IDLE_TIMEOUT_SECONDS': '3',
      'PORT': '8080',
      if (corsAllowedOrigins != null)
        'CORS_ALLOWED_ORIGINS': corsAllowedOrigins,
    });
    final upstreamClient = UpstreamClient(
      apiKey: config.providerApiKey,
      baseUrl: Uri.parse(upstream.baseUrl),
      timeout: config.upstreamTimeout,
      idleTimeout: config.idleTimeout,
    );
    final logs = <String>[];
    final spy = SpyUsageStore(MemoryUsageStore());
    final killSwitch = KillSwitchProbe();
    final counter = VerifierCounter();
    final allowlist = SettableAllowlist();
    final handler = createHandler(
      config: config,
      verifier: counter.wrap(verifier ?? const StaticTokenVerifier()),
      store: spy,
      killSwitch: killSwitch,
      allowlist: allowlist,
      upstream: upstreamClient,
      logger: logs.add,
    );
    return HandlerRig._(
      upstream: upstream,
      upstreamClient: upstreamClient,
      config: config,
      allowlist: allowlist,
      killSwitch: killSwitch,
      spy: spy,
      verifierCalls: counter,
      logs: logs,
      handler: handler,
    );
  }

  /// Sends a request to `/chat/completions` with [headers] and, when a
  /// [probe] is given, its recording stream as the body.
  Future<Response> send(
    String method, {
    Map<String, String> headers = const {},
    BodyProbe? probe,
  }) async {
    final request = Request(
      method,
      Uri.parse('http://relay.test/chat/completions'),
      body: probe?.stream ?? const <int>[],
      headers: headers,
    );
    return _handler(request);
  }

  /// Stops the upstream client and the fake upstream.
  Future<void> close() async {
    await _upstreamClient.close();
    await upstream.close();
  }
}
