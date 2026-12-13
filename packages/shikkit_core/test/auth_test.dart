import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

class ScriptedProvider implements AgentProvider {
  ScriptedProvider(this._steps);

  final List<Future<ModelResponse> Function()> _steps;
  final List<ModelRequest> requests = [];

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    requests.add(request);
    return _steps.removeAt(0)();
  }
}

void main() {
  test('refuses a signed-out user before any provider call', () async {
    final provider = ScriptedProvider([
      () async => const ModelResponse(content: 'should not run'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () async => false,
    );

    await expectLater(
      conversation.send('Hello'),
      throwsA(
        isA<AgentUnauthenticatedException>().having(
          (error) => error.message,
          'message',
          'Sign in to use the assistant.',
        ),
      ),
    );
    expect(provider.requests, isEmpty);
  });

  test('checks authentication again on every send', () async {
    var signedIn = true;
    final provider = ScriptedProvider([
      () async => const ModelResponse(content: 'Welcome.'),
      () async => const ModelResponse(content: 'should not run'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => signedIn,
    );

    final first = await conversation.send('Hi');
    expect(first.finalText, 'Welcome.');
    expect(provider.requests, hasLength(1));

    signedIn = false;
    await expectLater(
      conversation.send('Again'),
      throwsA(isA<AgentUnauthenticatedException>()),
    );
    expect(provider.requests, hasLength(1));
  });
}
