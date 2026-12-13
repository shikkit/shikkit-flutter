import 'dart:io';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'support/proxy_fixtures.dart';

// The fences ```dart migration-before and ```dart migration-after in
// docs/proxy-mode.md must equal the source between the matching markers
// below. This file executes those statements against a MockClient. The
// string comparison is what stops the documented snippets from drifting.

// <migration-before>
// import 'package:shikkit_core/shikkit_core.dart';
// import 'package:http/http.dart' as http;

Future<ModelResponse> runDirect(http.Client client) {
  final config = ProviderConfig.direct(
    baseUrl: Uri.parse('https://api.openai.com/v1'),
    model: 'demo-model',
    apiKey: 'sk-example-do-not-use',
  );
  final provider = OpenAiCompatibleProvider(
    config,
    client: client,
    warningSink: (_) {},
  );
  return provider.complete(const ModelRequest(maxTokens: 32));
}

// </migration-before>

// <migration-after>
// import 'package:shikkit_core/shikkit_core.dart';
// import 'package:http/http.dart' as http;

Future<String> readSessionToken() async => 'user-session-token';

Future<String> refreshSessionToken() async => 'refreshed-session-token';

Future<ModelResponse> runProxy(http.Client client) {
  final config = ProviderConfig.proxy(
    baseUrl: Uri.parse('https://proxy.example/v1'),
    model: 'demo-model',
    tokenProvider: readSessionToken,
    refreshToken: refreshSessionToken,
  );
  final provider = OpenAiCompatibleProvider(
    config,
    client: client,
    warningSink: (_) {},
  );
  return provider.complete(const ModelRequest(maxTokens: 32));
}

// </migration-after>

void main() {
  test('migration fences match the executable snippets', () {
    final doc = _readRepoFile('docs/proxy-mode.md');
    final source = _readRepoFile(
      'packages/shikkit_core/test/docs_snippet_test.dart',
    );
    expect(
      _fenced(doc, 'dart migration-before'),
      _marked(source, 'migration-before'),
    );
    expect(
      _fenced(doc, 'dart migration-after'),
      _marked(source, 'migration-after'),
    );
  });

  test('direct snippet sends the example key', () async {
    final seen = <http.Request>[];
    final client = MockClient((request) async {
      seen.add(request);
      return okCompletion(text: 'Hello', promptTokens: 3, completionTokens: 1);
    });

    final response = await runDirect(client);

    expect(response.content, 'Hello');
    expect(seen, hasLength(1));
    expect(seen.single.url.path, '/v1/chat/completions');
    expect(
      _header(seen.single, 'authorization'),
      'Bearer sk-example-do-not-use',
    );
  });

  test('proxy snippet retries once with refreshToken', () async {
    final seen = <http.Request>[];
    final responses = <http.Response>[
      proxyError(
        status: 401,
        code: 'unauthenticated',
        message: 'Authentication required.',
      ),
      okCompletion(text: 'Hello', promptTokens: 3, completionTokens: 1),
    ];
    final client = MockClient((request) async {
      seen.add(request);
      return responses.removeAt(0);
    });

    final response = await runProxy(client);

    expect(response.content, 'Hello');
    expect(seen, hasLength(2));
    expect(seen.first.url.path, '/v1/chat/completions');
    expect(_header(seen[0], 'authorization'), 'Bearer user-session-token');
    expect(_header(seen[1], 'authorization'), 'Bearer refreshed-session-token');
  });
}

String _header(http.Request request, String name) {
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == name) return entry.value;
  }
  fail('Missing header $name');
}

/// Body of a fenced block whose info string is [info], without the fences.
String _fenced(String markdown, String info) {
  final opener = '```$info\n';
  final start = markdown.indexOf(opener);
  if (start < 0) fail('Missing fence $info');
  final bodyStart = start + opener.length;
  final end = markdown.indexOf('\n```', bodyStart);
  if (end < 0) fail('Unclosed fence $info');
  return markdown.substring(bodyStart, end).trim();
}

/// Source between `// <name>` and `// </name>`, excluding the markers.
String _marked(String source, String name) {
  final startMark = '// <$name>\n';
  final endMark = '\n// </$name>';
  final start = source.indexOf(startMark);
  if (start < 0) fail('Missing marker $name');
  final bodyStart = start + startMark.length;
  final end = source.indexOf(endMark, bodyStart);
  if (end < 0) fail('Unclosed marker $name');
  return source.substring(bodyStart, end).trim();
}

String _readRepoFile(String relative) {
  var dir = Directory.current;
  while (true) {
    final file = File('${dir.path}/$relative');
    if (file.existsSync()) return file.readAsStringSync();
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('Could not find $relative from ${Directory.current.path}.');
    }
    dir = parent;
  }
}
