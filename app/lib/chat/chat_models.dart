/// Data models for Offgrid.
///
/// Serialized by hand (no code generation) so the chat feature stays
/// independent of LocalSend's build_runner setup.
library;

enum ChatMessageStatus {
  /// Mine, on its way.
  sending,

  /// Mine, accepted by the other device.
  delivered,

  /// Mine, opened by the other person.
  read,

  /// Mine, could not be delivered yet. Retried when they are nearby again.
  failed,

  /// Theirs.
  received,
}

class ChatMessage {
  final String id;
  final bool fromMe;
  final String text;

  /// Local path of an attached photo, if any.
  final String? imagePath;
  final DateTime sentAt;
  final ChatMessageStatus status;

  /// For received messages: whether we already told the sender it was read.
  final bool readAcked;

  /// Group chats: who wrote a received message.
  final String? senderId;
  final String? senderAlias;

  /// Group chats: member ids this message of mine still has to reach.
  final List<String> pendingFor;

  const ChatMessage({
    required this.id,
    required this.fromMe,
    required this.text,
    this.imagePath,
    required this.sentAt,
    required this.status,
    this.readAcked = false,
    this.senderId,
    this.senderAlias,
    this.pendingFor = const [],
  });

  bool get isImage => imagePath != null;

  ChatMessage copyWith({ChatMessageStatus? status, bool? readAcked, List<String>? pendingFor}) {
    return ChatMessage(
      id: id,
      fromMe: fromMe,
      text: text,
      imagePath: imagePath,
      sentAt: sentAt,
      status: status ?? this.status,
      readAcked: readAcked ?? this.readAcked,
      senderId: senderId,
      senderAlias: senderAlias,
      pendingFor: pendingFor ?? this.pendingFor,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'fromMe': fromMe,
    'text': text,
    'imagePath': imagePath,
    'sentAt': sentAt.toIso8601String(),
    'status': status.name,
    'readAcked': readAcked,
    'senderId': senderId,
    'senderAlias': senderAlias,
    'pendingFor': pendingFor,
  };

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      id: json['id'] as String,
      fromMe: json['fromMe'] as bool,
      text: json['text'] as String? ?? '',
      imagePath: json['imagePath'] as String?,
      sentAt: DateTime.tryParse(json['sentAt'] as String? ?? '') ?? DateTime.now(),
      status: ChatMessageStatus.values.firstWhere((s) => s.name == json['status'], orElse: () => ChatMessageStatus.delivered),
      readAcked: json['readAcked'] as bool? ?? false,
      senderId: json['senderId'] as String?,
      senderAlias: json['senderAlias'] as String?,
      pendingFor: ((json['pendingFor'] as List?) ?? const []).cast<String>(),
    );
  }
}

/// A member of a group chat.
class GroupMember {
  final String id;
  final String publicKey;
  final String alias;

  const GroupMember({required this.id, required this.publicKey, required this.alias});

  Map<String, dynamic> toJson() => {'id': id, 'publicKey': publicKey, 'alias': alias};

  factory GroupMember.fromJson(Map<String, dynamic> json) =>
      GroupMember(id: json['id'] as String, publicKey: json['publicKey'] as String, alias: json['alias'] as String? ?? 'Member');
}

/// One chat with one other device, keyed by that device's chat id
/// (derived from its public identity key).
class Conversation {
  final String peerId;
  final String peerPublicKey;
  final String peerAlias;

  /// The last address the peer was reachable at.
  final String? lastHost;
  final List<ChatMessage> messages;
  final int unread;

  /// Whether the user compared safety numbers with this person.
  final bool verified;

  /// Group chats: [peerId] is "g:<group id>", [peerAlias] the group name,
  /// and [members] everyone in it, this device included.
  final bool isGroup;
  final List<GroupMember> members;

  const Conversation({
    required this.peerId,
    required this.peerPublicKey,
    required this.peerAlias,
    required this.lastHost,
    required this.messages,
    required this.unread,
    required this.verified,
    this.isGroup = false,
    this.members = const [],
  });

  DateTime? get lastActivity => messages.isEmpty ? null : messages.last.sentAt;

  Conversation copyWith({
    String? peerAlias,
    String? lastHost,
    List<ChatMessage>? messages,
    int? unread,
    bool? verified,
    List<GroupMember>? members,
  }) {
    return Conversation(
      peerId: peerId,
      peerPublicKey: peerPublicKey,
      peerAlias: peerAlias ?? this.peerAlias,
      lastHost: lastHost ?? this.lastHost,
      messages: messages ?? this.messages,
      unread: unread ?? this.unread,
      verified: verified ?? this.verified,
      isGroup: isGroup,
      members: members ?? this.members,
    );
  }

  Map<String, dynamic> toJson() => {
    'peerId': peerId,
    'peerPublicKey': peerPublicKey,
    'peerAlias': peerAlias,
    'lastHost': lastHost,
    'messages': messages.map((m) => m.toJson()).toList(),
    'unread': unread,
    'verified': verified,
    'isGroup': isGroup,
    'members': members.map((m) => m.toJson()).toList(),
  };

  factory Conversation.fromJson(Map<String, dynamic> json) {
    return Conversation(
      peerId: json['peerId'] as String,
      peerPublicKey: json['peerPublicKey'] as String,
      peerAlias: json['peerAlias'] as String? ?? 'Unknown',
      lastHost: json['lastHost'] as String?,
      messages: ((json['messages'] as List?) ?? const []).map((m) => ChatMessage.fromJson(Map<String, dynamic>.from(m as Map))).toList(),
      unread: json['unread'] as int? ?? 0,
      verified: json['verified'] as bool? ?? false,
      isGroup: json['isGroup'] as bool? ?? false,
      members: ((json['members'] as List?) ?? const []).map((m) => GroupMember.fromJson(Map<String, dynamic>.from(m as Map))).toList(),
    );
  }
}

/// A Offgrid device currently reachable on this network.
class NearbyPeer {
  final String id;
  final String publicKey;
  final String alias;
  final String host;
  final bool isMobile;
  final DateTime seenAt;

  const NearbyPeer({
    required this.id,
    required this.publicKey,
    required this.alias,
    required this.host,
    required this.isMobile,
    required this.seenAt,
  });
}

class ChatState {
  /// peer id -> conversation
  final Map<String, Conversation> conversations;

  /// peer id -> Offgrid device seen on this network
  final Map<String, NearbyPeer> nearby;

  /// This device's chat id, once its key is loaded.
  final String? myId;
  final String? myPublicKey;

  /// Whether the chat server is listening.
  final bool serverRunning;

  /// Profile photos of other people: id -> local file path.
  final Map<String, String> avatars;

  /// "About" lines of other people: id -> text.
  final Map<String, String> abouts;

  /// This device's own profile.
  final String? myAvatarPath;
  final String myAbout;

  /// Whether the first-run profile setup was completed.
  final bool profileDone;

  const ChatState({
    required this.conversations,
    required this.nearby,
    required this.myId,
    required this.myPublicKey,
    required this.serverRunning,
    this.avatars = const {},
    this.abouts = const {},
    this.myAvatarPath,
    this.myAbout = '',
    this.profileDone = true,
  });

  int get totalUnread => conversations.values.fold(0, (sum, c) => sum + c.unread);

  bool isOnline(String peerId) {
    final peer = nearby[peerId];
    return peer != null && DateTime.now().difference(peer.seenAt) < const Duration(minutes: 3);
  }

  ChatState copyWith({
    Map<String, Conversation>? conversations,
    Map<String, NearbyPeer>? nearby,
    String? myId,
    String? myPublicKey,
    bool? serverRunning,
    Map<String, String>? avatars,
    Map<String, String>? abouts,
    String? myAvatarPath,
    bool clearMyAvatar = false,
    String? myAbout,
    bool? profileDone,
  }) {
    return ChatState(
      conversations: conversations ?? this.conversations,
      nearby: nearby ?? this.nearby,
      myId: myId ?? this.myId,
      myPublicKey: myPublicKey ?? this.myPublicKey,
      serverRunning: serverRunning ?? this.serverRunning,
      avatars: avatars ?? this.avatars,
      abouts: abouts ?? this.abouts,
      myAvatarPath: clearMyAvatar ? null : (myAvatarPath ?? this.myAvatarPath),
      myAbout: myAbout ?? this.myAbout,
      profileDone: profileDone ?? this.profileDone,
    );
  }
}
