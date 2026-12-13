import 'dart:async';
import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  const base = 'https://example.test/v1';

  Future<http.Response> ok(http.Request request) async {
    return http.Response(
      jsonEncode({
        'choices': [
          {
            'finish_reason': 'stop',
            'message': {'content': 'ok'},
          },
        ],
        'usage': {'prompt_tokens': 3, 'completion_tokens': 1},
      }),
      200,
    );
  }

  OpenAiCompatibleProvider provider(
    ProviderConfig config, {
    void Function(String message)? warningSink,
    bool? isReleaseBuild,
  }) {
    return OpenAiCompatibleProvider(
      config,
      client: MockClient(ok),
      warningSink: warningSink,
      isReleaseBuild: isReleaseBuild,
    );
  }

  const request = ModelRequest(maxTokens: 8);

  test('direct mode warns once with a multi-line banner', () async {
    final warnings = <String>[];
    final direct = provider(
      ProviderConfig.direct(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        apiKey: 'test-key',
      ),
      warningSink: warnings.add,
      isReleaseBuild: false,
    );

    final first = await direct.complete(request);
    await direct.complete(request);

    expect(first.content, 'ok');
    expect(first.finishReason, 'stop');
    expect(warnings, hasLength(1));
    expect(warnings.single, contains('\n'));
    expect(warnings.single, contains('production'));
    expect(warnings.single, contains('ProviderConfig.proxy'));
    expect(warnings.single, contains('docs/proxy-mode.md'));
    expect(warnings.single, isNot(contains('extracted')));
  });

  test('release builds escalate the banner', () async {
    final debug = <String>[];
    final release = <String>[];
    final config = ProviderConfig.direct(
      baseUrl: Uri.parse(base),
      model: 'demo-model',
      apiKey: 'test-key',
    );

    await provider(
      config,
      warningSink: debug.add,
      isReleaseBuild: false,
    ).complete(request);
    await provider(
      config,
      warningSink: release.add,
      isReleaseBuild: true,
    ).complete(request);

    expect(debug.single, isNot(contains('extracted')));
    expect(release.single, contains('extracted'));
    expect(release.single.length, greaterThan(debug.single.length));
    expect(release.single, contains('production'));
    expect(release.single, contains('ProviderConfig.proxy'));
    expect(release.single, contains('docs/proxy-mode.md'));
  });

  test(
    'the default constructor with an api key uses the same banner',
    () async {
      final fromFactory = <String>[];
      final fromDefault = <String>[];

      await provider(
        ProviderConfig.direct(
          baseUrl: Uri.parse(base),
          model: 'demo-model',
          apiKey: 'test-key',
        ),
        warningSink: fromFactory.add,
        isReleaseBuild: false,
      ).complete(request);
      await provider(
        ProviderConfig(
          baseUrl: Uri.parse(base),
          model: 'demo-model',
          apiKey: 'test-key',
        ),
        warningSink: fromDefault.add,
        isReleaseBuild: false,
      ).complete(request);

      expect(fromDefault, fromFactory);
      expect(fromDefault.single, contains('\n'));
    },
  );

  test('proxy mode never warns', () async {
    final proxy = provider(
      ProviderConfig.proxy(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        tokenProvider: () async => 'user-token',
      ),
      warningSink: (_) => fail('proxy mode must not warn'),
      isReleaseBuild: true,
    );

    final response = await proxy.complete(request);
    expect(response.content, 'ok');
  });

  test('without a sink the print fallback fires once per process', () async {
    final prints = <String>[];
    final first = OpenAiCompatibleProvider(
      ProviderConfig.direct(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        apiKey: 'test-key',
      ),
      client: MockClient(ok),
      isReleaseBuild: false,
    );
    final second = OpenAiCompatibleProvider(
      ProviderConfig.direct(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        apiKey: 'test-key',
      ),
      client: MockClient(ok),
      isReleaseBuild: false,
    );

    await runZoned(
      () async {
        final response = await first.complete(request);
        expect(response.content, 'ok');
        await first.complete(request);
        await second.complete(request);
      },
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => prints.add(line),
      ),
    );

    expect(prints, hasLength(1));
    expect(prints.single, contains('\n'));
    expect(prints.single, contains('docs/proxy-mode.md'));
    expect(prints.single, isNot(contains('extracted')));
  });
}
