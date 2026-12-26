import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

/// CR-0004: the executable writes one JSON request record per request to
/// stdout, with the same `requestId` as the `X-ShikKit-Request-Id` header.
void main() {
  const providerKey = 'sk-process-test-SECRET';
  const chatBody = '{"model":"m","messages":[{"role":"user","content":"hi"}]}';

  late Process process;
  late Uri baseUrl;
  late http.Client client;
  final stdoutLines = <String>[];
  final stderrText = StringBuffer();
  final stdoutText = StringBuffer();
  int consumed = 0;
  late final StreamSubscription<String> stdoutSub;
  late final StreamSubscription<String> stderrSub;

  setUpAll(() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    process = await Process.start(
      Platform.resolvedExecutable,
      ['run', 'bin/server.dart'],
      workingDirectory: Directory.current.path,
      environment: {
        ...Platform.environment,
        'AUTH_MODE': 'hs256',
        'JWT_HS256_SECRET': '0123456789abcdef0123456789abcdef',
        'PROVIDER_API_KEY': providerKey,
        'MODEL': 'm',
        'LIMIT_TOKENS': '1000',
        'UPSTREAM_BASE_URL': 'http://127.0.0.1:1',
        'PORT': '$port',
      },
    );
    stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          stdoutLines.add(line);
          stdoutText.writeln(line);
        });
    stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(stderrText.writeln);
    baseUrl = Uri.parse('http://127.0.0.1:$port');
    client = http.Client();
    // A cold `dart run` compiles first; the banner can take a while.
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (!stdoutLines.any(
      (line) => line.startsWith('Reference backend on port'),
    )) {
      if (DateTime.now().isAfter(deadline)) {
        fail('timed out waiting for the startup banner on stdout');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  });

  tearDownAll(() async {
    client.close();
    process.kill(ProcessSignal.sigterm);
    final exitCode = await process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    await stdoutSub.cancel();
    await stderrSub.cancel();
    expect(exitCode, anyOf(0, -1));
  });

  Future<Map<String, Object?>> nextOutcomeLine() async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (true) {
      while (consumed < stdoutLines.length) {
        final line = stdoutLines[consumed++];
        if (!line.startsWith('{')) continue;
        final decoded = jsonDecode(line);
        expect(decoded, isA<Map>(), reason: line);
        return Map<String, Object?>.from(decoded as Map);
      }
      if (DateTime.now().isAfter(deadline)) {
        fail('timed out waiting for the next stdout request line');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  test('GET /healthz: the stdout line carries the response id', () async {
    final response = await client
        .get(baseUrl.replace(path: '/healthz'))
        .timeout(const Duration(seconds: 5));
    expect(response.statusCode, 200);
    final outcome = await nextOutcomeLine();
    expect(outcome['requestId'], response.headers['x-shikkit-request-id']);
    expect(outcome['status'], 200);
  });

  test('token-less POST /chat/completions: 401 on stdout too', () async {
    final response = await client
        .post(
          baseUrl.replace(path: '/chat/completions'),
          headers: {'content-type': 'application/json'},
          body: chatBody,
        )
        .timeout(const Duration(seconds: 5));
    expect(response.statusCode, 401);
    final outcome = await nextOutcomeLine();
    expect(outcome['requestId'], response.headers['x-shikkit-request-id']);
    expect(outcome['status'], 401);
    expect(outcome['outcome'], 'refused');
    expect(outcome['reason'], 'unauthenticated');
  });

  test('each stdout record has exactly the keys of its request', () async {
    // The health check completed: the keys that are always there, and
    // `request: other` because it is not a chat request. The chat request
    // was refused before its body was read: the always-there keys and the
    // reason of the refusal, nothing else.
    const always = {
      'requestId',
      'time',
      'userId',
      'status',
      'outcome',
      'promptTokens',
      'completionTokens',
      'estimated',
      'latencyMs',
    };
    var records = 0;
    for (final line in stdoutLines) {
      if (!line.startsWith('{')) continue;
      final decoded = jsonDecode(line);
      if (decoded is! Map) continue;
      records++;
      final refused = decoded['status'] == 401;
      expect(
        decoded['outcome'],
        refused ? 'refused' : 'completed',
        reason: line,
      );
      expect(
        Map<String, Object?>.from(decoded).keys.toSet(),
        refused ? {...always, 'reason'} : {...always, 'request'},
        reason: line,
      );
      if (!refused) expect(decoded['request'], 'other', reason: line);
    }
    expect(records, 2);
  });

  test('neither stdout nor stderr ever contains the provider key', () async {
    expect(stdoutText.toString().contains(providerKey), isFalse);
    expect(stderrText.toString().contains(providerKey), isFalse);
  });
}
