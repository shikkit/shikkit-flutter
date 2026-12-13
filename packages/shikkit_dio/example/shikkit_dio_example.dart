/// Example: wiring shikkit_core onto an app's existing Dio stack with
/// [ShikKitDioClient].
///
/// Run with `dart run example/shikkit_dio_example.dart` after setting a
/// relay or provider base URL. The Dio keeps its interceptors, base options
/// and certificate setup; the kit's requests and responses pass through
/// untouched.
library;

import 'package:dio/dio.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_dio/shikkit_dio.dart';

Future<void> main() async {
  final myDio = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        // Observability interceptors are fine; see docs/networking-stacks.md
        // for the dedicated-Dio rule (no Authorization/Content-Type writes,
        // no body mutation) and the 401/onError caveat.
        onRequest: (options, handler) {
          print('-> ${options.method} ${options.uri}');
          handler.next(options);
        },
      ),
    );

  final provider = OpenAiCompatibleProvider(
    ProviderConfig.proxy(
      baseUrl: Uri.parse('https://relay.example.com'),
      model: 'demo-model',
      tokenProvider: () async => 'session-token',
    ),
    // The adapter never closes myDio and adds no timeout of its own:
    // core owns every timeout.
    client: ShikKitDioClient(myDio),
  );

  final conversation = AgentConversation(
    provider: provider,
    tools: AgentToolRegistry(),
    isAuthenticated: () => true,
  );
  await for (final event in conversation.sendStream('Hello!')) {
    print(event);
  }
}
