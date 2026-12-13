// Minimal host wiring for `package:shikkit_ui`.
//
// The host builds the `AgentConversation` (`shikkit_core`) and owns the
// controller; this package draws the chat. The address below is the host's
// own backend placeholder — no key is stored in the app.
import 'package:flutter/material.dart';
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';

Future<String> readSessionToken() async => 'session-token';

bool signedIn() => true;

Future<Map<String, Object?>> getItemStatus(
  String id,
  ActionContext ctx,
) async => {'id': id, 'idempotencyKey': ctx.idempotencyKey};

void main() {
  runApp(const HostApp());
}

class HostApp extends StatelessWidget {
  const HostApp({super.key});

  AgentConversation buildConversation() {
    final registry = AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'getItemStatus',
          description: 'Look up the status of an item',
          params: [ParamSpec.string('id', 'Item id', required: true)],
          risk: Risk.read,
          handler: (args, ctx) => getItemStatus(args['id'] as String, ctx),
        ),
      );

    final provider = OpenAiCompatibleProvider(
      ProviderConfig.proxy(
        baseUrl: Uri.parse('https://proxy.example/v1'),
        model: 'demo-model',
        tokenProvider: readSessionToken,
      ),
    );

    return AgentConversation(
      provider: provider,
      tools: registry,
      isAuthenticated: signedIn,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ShikKit UI example',
      home: ChatPage(conversation: buildConversation()),
    );
  }
}

class ChatPage extends StatefulWidget {
  const ChatPage({required this.conversation, super.key});

  final AgentConversation conversation;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  late final AgentChatController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AgentChatController(conversation: widget.conversation);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Assistant')),
      body: AgentChatView(
        controller: _controller,
        emptyState: const Text('Ask about a record.'),
      ),
    );
  }
}
