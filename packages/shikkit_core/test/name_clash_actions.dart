import 'package:shikkit_annotations/shikkit_annotations.dart';

/// Role named like the kit's chat `MessageRole`. The action must receive this
/// app enum, not the kit's.
enum MessageRole { buyer, seller }

/// Reads one clashing enum value and shows it back.
@AgentAction(description: 'Read a message role')
Future<Map<String, Object?>> readRole({
  @Param('Role') required MessageRole role,
}) async => <String, Object?>{'role': role};

/// Reads a list of clashing enum values in order.
@AgentAction(description: 'Read message roles')
Future<Map<String, Object?>> readRoles({
  @Param('Roles') required List<MessageRole> roles,
}) async => <String, Object?>{'roles': roles};

/// Chat message record named like the kit's chat `Message`. The action must
/// receive this app class, not the kit's.
@ActionObject()
class Message {
  const Message({
    @Param('Author role') required this.role,
    @Param('Body') required this.body,
  });

  /// The clashing enum, used here as a record field and above as a parameter.
  final MessageRole role;

  /// Text of the message.
  final String body;
}

/// Reads one chat message record and shows it back.
@AgentAction(description: 'Read a chat message')
Future<Map<String, Object?>> readMessage({
  @Param('Message') required Message message,
}) async => <String, Object?>{'message': message};

/// Reads a list of chat message records in order.
@AgentAction(description: 'Read chat messages')
Future<Map<String, Object?>> readMessages({
  @Param('Messages') required List<Message> messages,
}) async => <String, Object?>{'messages': messages};
