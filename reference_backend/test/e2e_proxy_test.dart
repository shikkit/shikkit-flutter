import 'dart:convert';
import 'dart:io';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/request_end.dart';

const _apiKey = 'sk-e2e-SECRET-5678';
const _userToken = 'e2e-user-token-DO-NOT-FORWARD';

void main() {
  _activityReportTests();

  test(
    'a proxy conversation completes against the reference backend',
    () async {
      final upstream = await FakeUpstream.start(
        script: [
          UpstreamBehavior.json(
            toolCalls: [_call('call_read', 'lookup_status', '{"id":"abc"}')],
            promptTokens: 11,
            completionTokens: 4,
          ),
          UpstreamBehavior.json(
            toolCalls: [_call('call_submit', 'submit_order', '{"id":"abc"}')],
            promptTokens: 22,
            completionTokens: 6,
          ),
          UpstreamBehavior.json(
            text: 'Order submitted.',
            promptTokens: 33,
            completionTokens: 8,
          ),
        ],
      );
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      final config = BackendConfig.fromEnvironment({
        'PROVIDER_API_KEY': _apiKey,
        'UPSTREAM_BASE_URL': upstream.baseUrl,
        'MODEL': 'server-model',
        'AUTH_MODE': 'static',
        'ENVIRONMENT': 'development',
        'LIMIT_TOKENS': '100000',
        'UPSTREAM_TIMEOUT_SECONDS': '5',
        'STREAM_IDLE_TIMEOUT_SECONDS': '5',
        'PORT': '$port',
      });
      final server = await startServer(
        config,
        verifier: _StaticVerifier(),
        logger: (_) {},
      );
      final httpClient = http.Client();
      var lookupRuns = 0;
      var submitRuns = 0;
      final confirmed = <String>[];
      final usageReports = <UsageReport>[];
      try {
        final conversation = AgentConversation(
          provider: OpenAiCompatibleProvider(
            ProviderConfig.proxy(
              baseUrl: server.baseUrl,
              model: 'client-model',
              tokenProvider: () async => _userToken,
            ),
            client: httpClient,
            warningSink: (_) {},
          ),
          tools: AgentToolRegistry()
            ..add(
              AgentTool(
                name: 'lookup_status',
                description: 'Look up an order status',
                params: [ParamSpec.string('id', 'Identifier')],
                handler: (args, ctx) async {
                  lookupRuns += 1;
                  return {'status': 'open'};
                },
              ),
            )
            ..add(
              AgentTool(
                name: 'submit_order',
                description: 'Submit an order',
                params: [ParamSpec.string('id', 'Identifier')],
                requiresConfirmation: true,
                handler: (args, ctx) async {
                  submitRuns += 1;
                  return {'status': 'submitted'};
                },
              ),
            ),
          isAuthenticated: () => true,
          onConfirm: (request) async {
            confirmed.add(request.actionName);
            return true;
          },
          onUsage: (turn, total) => usageReports.add(turn),
        );

        final result = await conversation
            .send('Look up abc, then submit it')
            .timeout(const Duration(seconds: 10));

        expect(result.stopReason, TurnStopReason.completed);
        expect(result.finalText, 'Order submitted.');
        expect(lookupRuns, 1);
        expect(submitRuns, 1);
        expect(confirmed, ['submit_order']);
        // One send is one turn. onUsage fires once with the sum of the
        // upstream usage objects for that turn.
        expect(usageReports, hasLength(1));
        expect(usageReports.single.inputTokens, 66);
        expect(usageReports.single.outputTokens, 18);
        expect(usageReports.single.source, UsageSource.provider);
        expect(result.usage.inputTokens, 66);
        expect(result.usage.outputTokens, 18);

        expect(upstream.requests, hasLength(3));
        for (final request in upstream.requests) {
          expect(request.headers['authorization'], 'Bearer $_apiKey');
          final haystack = '${request.headers} ${request.body}';
          expect(haystack.contains(_userToken), isFalse);
        }
      } finally {
        httpClient.close();
        await server.close();
        await upstream.close();
      }
    },
  );
}

/// CR-0037: one quick reply with activity reports on, against the reference
/// relay and real HTTP. No model is called, so the upstream sees nothing; the
/// kit posts one report, and the relay's log tells how the action ended.
void _activityReportTests() {
  test(
    'a quick reply with activity reports on reaches the relay log',
    () async {
      final upstream = await FakeUpstream.start();
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      final config = BackendConfig.fromEnvironment({
        'PROVIDER_API_KEY': _apiKey,
        'UPSTREAM_BASE_URL': upstream.baseUrl,
        'MODEL': 'server-model',
        'AUTH_MODE': 'static',
        'ENVIRONMENT': 'development',
        'LIMIT_TOKENS': '100000',
        'PORT': '$port',
      });
      final logs = <String>[];
      final server = await startServer(
        config,
        verifier: _StaticVerifier(),
        logger: logs.add,
      );
      final httpClient = http.Client();
      try {
        final conversation = AgentConversation(
          provider: OpenAiCompatibleProvider(
            ProviderConfig.proxy(
              baseUrl: server.baseUrl,
              model: 'client-model',
              tokenProvider: () async => _userToken,
            ),
            client: httpClient,
            warningSink: (_) {},
          ),
          activityReports: const ActivityReports(),
          tools: AgentToolRegistry()
            ..add(
              AgentTool(
                name: 'lookup_status',
                description: 'Look up an order status',
                params: [ParamSpec.string('id', 'Identifier')],
                handler: (args, ctx) async => {'status': 'open'},
              ),
            ),
          isAuthenticated: () => true,
        );

        await conversation.runActionStream('lookup_status', {
          'id': 'abc',
        }).drain();

        // The report leaves after the run ends and nothing waits for it.
        List<Map<String, Object?>> lines;
        final deadline = DateTime.now().add(const Duration(seconds: 3));
        while (true) {
          lines = [
            for (final line in logs)
              Map<String, Object?>.from(jsonDecode(line) as Map),
          ];
          final turn = lines.where((line) => line['type'] == 'turn');
          if (turn.isNotEmpty) break;
          if (DateTime.now().isAfter(deadline)) {
            fail('no turn line in the relay log: $logs');
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        final activity = lines.where((line) => line['record'] == 'activity');
        final requests = lines.where((line) => line['record'] != 'activity');
        expect(activity, hasLength(2));
        final action = activity.first;
        expect(action['type'], 'action');
        expect(action['action'], 'lookup_status');
        expect(action['origin'], 'quick_reply');
        expect(action['status'], 'succeeded');
        expect(action['tool_call_id'], 'quickreply-1');
        expect(action['run_ms'], isA<int>());
        expect(action['conversation_id'], conversation.conversationId);
        expect(action['userId'], 'user-1');
        final turn = activity.last;
        expect(turn['type'], 'turn');
        expect(turn['stop_reason'], 'completed');
        expect(turn['conversation_id'], conversation.conversationId);
        for (final line in activity) {
          expect(line.containsKey('arguments'), isFalse);
          expect(line.containsKey('result'), isFalse);
          expect(line['age_ms'], isA<int>());
        }
        expect(requests, hasLength(1));
        expect(requests.single['status'], 202);
        expect(requests.single, endedAs('completed'));
        expect(requests.single['userId'], 'user-1');
        expect(upstream.requests, isEmpty, reason: 'no model was called');
        for (final line in logs) {
          expect(line, isNot(contains(_userToken)));
          expect(line, isNot(contains(_apiKey)));
        }
      } finally {
        httpClient.close();
        await server.close();
        await upstream.close();
      }
    },
  );
}

Map<String, Object?> _call(String id, String name, String arguments) {
  return {
    'id': id,
    'type': 'function',
    'function': {'name': name, 'arguments': arguments},
  };
}

final class _StaticVerifier implements TokenVerifier {
  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    if (bearerToken == _userToken) return const VerifiedUser('user-1');
    return null;
  }
}
