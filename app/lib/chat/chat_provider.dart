import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:localsend_app/chat/chat_models.dart';
import 'package:localsend_app/provider/security_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:logging/logging.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

final _logger = Logger('FamilyChat');

/// Port of the Family Chat server. LocalSend itself uses 53317.
const familyChatPort = 53320;

const _messagePath = '/familychat/v1/message';
const _storageKey = 'familychat.v1.conversations';
const _uuid = Uuid();

/// PROTOTYPE: messages travel as plain JSON over HTTP on the local network.
/// The sender's fingerprint is self-reported, not verified. End-to-end
/// encryption and verified pairing are the next milestones.
final chatProvider = NotifierProvider<ChatService, ChatState>((ref) => ChatService());

class ChatService extends Notifier<ChatState> {
  HttpServer? _server;
  bool _loaded = false;

  @override
  ChatState init() => const ChatState(conversations: {}, serverRunning: false);

  String get _myFingerprint => ref.read(securityProvider).certificateHash;

  String get _myAlias {
    final alias = ref.read(settingsProvider).alias.trim();
    return alias.isEmpty ? 'Family member' : alias;
  }

  /// Loads history and starts the chat server. Safe to call more than once.
  Future<void> start() async {
    await _load();
    if (_server != null) {
      return;
    }
    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, familyChatPort, shared: true);
      _server = server;
      state = state.copyWith(serverRunning: true);
      _logger.info('Family Chat server listening on port $familyChatPort');
      server.listen(_handleRequest, onError: (Object e) => _logger.warning('Chat server error: $e'));
    } catch (e) {
      _logger.severe('Could not start Family Chat server: $e');
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      if (request.method != 'POST' || request.uri.path != _messagePath) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }

      final body = await utf8.decoder.bind(request).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      final id = json['id'] as String;
      final fromFingerprint = json['fromFingerprint'] as String;
      final fromAlias = (json['fromAlias'] as String?) ?? 'Unknown';
      final text = (json['text'] as String?) ?? '';
      final sentAt = DateTime.tryParse(json['sentAt'] as String? ?? '') ?? DateTime.now();
      final host = request.connectionInfo?.remoteAddress.address;

      if (text.isNotEmpty && fromFingerprint != _myFingerprint) {
        _addMessage(
          peerFingerprint: fromFingerprint,
          peerAlias: fromAlias,
          host: host,
          message: ChatMessage(id: id, fromMe: false, text: text, sentAt: sentAt, status: ChatMessageStatus.received),
          countUnread: true,
        );
      }

      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'ok': true}));
      await request.response.close();
    } catch (e) {
      _logger.warning('Bad chat request: $e');
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
    }
  }

  /// Sends [text] to [device], found by LocalSend's discovery.
  Future<void> sendToDevice(Device device, String text) {
    return send(
      peerFingerprint: device.fingerprint,
      peerAlias: device.alias,
      host: hostOf(device),
      text: text,
    );
  }

  /// Sends [text] to a peer. Uses [host] if given, else the last known address.
  Future<void> send({
    required String peerFingerprint,
    required String peerAlias,
    String? host,
    required String text,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return;
    }

    final message = ChatMessage(
      id: _uuid.v4(),
      fromMe: true,
      text: trimmed,
      sentAt: DateTime.now(),
      status: ChatMessageStatus.sending,
    );
    _addMessage(peerFingerprint: peerFingerprint, peerAlias: peerAlias, host: host, message: message, countUnread: false);

    final target = host ?? state.conversations[peerFingerprint]?.lastHost;
    final ok = target != null && await _post(target, message);
    _setStatus(peerFingerprint, message.id, ok ? ChatMessageStatus.sent : ChatMessageStatus.failed);
  }

  /// Retries a message that failed to send.
  Future<void> retry(String peerFingerprint, String messageId, {String? host}) async {
    final conversation = state.conversations[peerFingerprint];
    if (conversation == null) {
      return;
    }
    final message = conversation.messages.where((m) => m.id == messageId).firstOrNull;
    if (message == null) {
      return;
    }
    _setStatus(peerFingerprint, messageId, ChatMessageStatus.sending);
    final target = host ?? conversation.lastHost;
    final ok = target != null && await _post(target, message);
    _setStatus(peerFingerprint, messageId, ok ? ChatMessageStatus.sent : ChatMessageStatus.failed);
  }

  Future<bool> _post(String host, ChatMessage message) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final uri = Uri(scheme: 'http', host: host, port: familyChatPort, path: _messagePath);
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      request.write(
        jsonEncode({
          'id': message.id,
          'fromFingerprint': _myFingerprint,
          'fromAlias': _myAlias,
          'text': message.text,
          'sentAt': message.sentAt.toIso8601String(),
        }),
      );
      final response = await request.close().timeout(const Duration(seconds: 6));
      await response.drain<void>();
      return response.statusCode == HttpStatus.ok;
    } catch (e) {
      _logger.info('Sending chat message to $host failed: $e');
      return false;
    } finally {
      client.close(force: true);
    }
  }

  void markRead(String peerFingerprint) {
    final conversation = state.conversations[peerFingerprint];
    if (conversation == null || conversation.unread == 0) {
      return;
    }
    _update(conversation.copyWith(unread: 0));
  }

  void _addMessage({
    required String peerFingerprint,
    required String peerAlias,
    required String? host,
    required ChatMessage message,
    required bool countUnread,
  }) {
    final existing = state.conversations[peerFingerprint];
    if (existing != null && existing.messages.any((m) => m.id == message.id)) {
      return; // duplicate delivery
    }
    final base =
        existing ?? Conversation(peerFingerprint: peerFingerprint, peerAlias: peerAlias, lastHost: host, messages: const [], unread: 0);
    _update(
      base.copyWith(
        peerAlias: peerAlias,
        lastHost: host,
        messages: [...base.messages, message],
        unread: countUnread ? base.unread + 1 : base.unread,
      ),
    );
  }

  void _setStatus(String peerFingerprint, String messageId, ChatMessageStatus status) {
    final conversation = state.conversations[peerFingerprint];
    if (conversation == null) {
      return;
    }
    _update(
      conversation.copyWith(
        messages: [
          for (final m in conversation.messages) m.id == messageId ? m.copyWith(status: status) : m,
        ],
      ),
    );
  }

  void _update(Conversation conversation) {
    state = state.copyWith(conversations: {...state.conversations, conversation.peerFingerprint: conversation});
    unawaited(_save());
  }

  Future<void> _load() async {
    if (_loaded) {
      return;
    }
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null) {
        return;
      }
      final list = (jsonDecode(raw) as List).map((c) => Conversation.fromJson(Map<String, dynamic>.from(c as Map)));
      // Messages that were mid-send when the app closed count as failed.
      final loaded = {
        for (final c in list)
          c.peerFingerprint: c.copyWith(
            messages: [
              for (final m in c.messages) m.status == ChatMessageStatus.sending ? m.copyWith(status: ChatMessageStatus.failed) : m,
            ],
          ),
      };
      state = state.copyWith(conversations: {...loaded, ...state.conversations});
    } catch (e) {
      _logger.warning('Could not load chat history: $e');
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, jsonEncode(state.conversations.values.map((c) => c.toJson()).toList()));
    } catch (e) {
      _logger.warning('Could not save chat history: $e');
    }
  }
}

/// Picks an IPv4 address to reach [device] on, if it has one.
String? hostOf(Device device) {
  final hosts = <String>[
    if (device.ip != null) device.ip!,
    for (final channel in device.channels)
      if (channel is HttpChannel) channel.host,
  ];
  return hosts.where((h) => !h.contains(':')).firstOrNull ?? hosts.firstOrNull;
}
