/// Data models for Family Chat.
///
/// Serialized by hand (no code generation) so the chat feature stays
/// independent of LocalSend's build_runner setup.
library;

enum ChatMessageStatus { sending, sent, failed, received }

class ChatMessage {
  final String id;
  final bool fromMe;
  final String text;
  final DateTime sentAt;
  final ChatMessageStatus status;

  const ChatMessage({
    required this.id,
    required this.fromMe,
    required this.text,
    required this.sentAt,
    required this.status,
  });

  ChatMessage copyWith({ChatMessageStatus? status}) {
    return ChatMessage(id: id, fromMe: fromMe, text: text, sentAt: sentAt, status: status ?? this.status);
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'fromMe': fromMe,
    'text': text,
    'sentAt': sentAt.toIso8601String(),
    'status': status.name,
  };

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      id: json['id'] as String,
      fromMe: json['fromMe'] as bool,
      text: json['text'] as String,
      sentAt: DateTime.tryParse(json['sentAt'] as String? ?? '') ?? DateTime.now(),
      status: ChatMessageStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => ChatMessageStatus.sent,
      ),
    );
  }
}

/// One chat thread with one other device, keyed by that device's fingerprint.
class Conversation {
  final String peerFingerprint;
  final String peerAlias;

  /// The last address the peer was seen at (from discovery or an incoming message).
  final String? lastHost;
  final List<ChatMessage> messages;
  final int unread;

  const Conversation({
    required this.peerFingerprint,
    required this.peerAlias,
    required this.lastHost,
    required this.messages,
    required this.unread,
  });

  DateTime? get lastActivity => messages.isEmpty ? null : messages.last.sentAt;

  Conversation copyWith({
    String? peerAlias,
    String? lastHost,
    List<ChatMessage>? messages,
    int? unread,
  }) {
    return Conversation(
      peerFingerprint: peerFingerprint,
      peerAlias: peerAlias ?? this.peerAlias,
      lastHost: lastHost ?? this.lastHost,
      messages: messages ?? this.messages,
      unread: unread ?? this.unread,
    );
  }

  Map<String, dynamic> toJson() => {
    'peerFingerprint': peerFingerprint,
    'peerAlias': peerAlias,
    'lastHost': lastHost,
    'messages': messages.map((m) => m.toJson()).toList(),
    'unread': unread,
  };

  factory Conversation.fromJson(Map<String, dynamic> json) {
    return Conversation(
      peerFingerprint: json['peerFingerprint'] as String,
      peerAlias: json['peerAlias'] as String? ?? 'Unknown',
      lastHost: json['lastHost'] as String?,
      messages: ((json['messages'] as List?) ?? const [])
          .map((m) => ChatMessage.fromJson(Map<String, dynamic>.from(m as Map)))
          .toList(),
      unread: json['unread'] as int? ?? 0,
    );
  }
}

class ChatState {
  /// fingerprint -> conversation
  final Map<String, Conversation> conversations;

  /// Whether the chat server is listening.
  final bool serverRunning;

  const ChatState({required this.conversations, required this.serverRunning});

  int get totalUnread => conversations.values.fold(0, (sum, c) => sum + c.unread);

  ChatState copyWith({Map<String, Conversation>? conversations, bool? serverRunning}) {
    return ChatState(
      conversations: conversations ?? this.conversations,
      serverRunning: serverRunning ?? this.serverRunning,
    );
  }
}
