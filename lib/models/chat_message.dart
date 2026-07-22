enum MessageSender { user, agent }

class ChatMessage {
  const ChatMessage({
    required this.text,
    required this.sender,
    required this.timestamp,
  });

  final String text;
  final MessageSender sender;
  final DateTime timestamp;

  bool get isUser => sender == MessageSender.user;
}
