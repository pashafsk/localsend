import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:localsend_app/chat/chat_crypto.dart';
import 'package:localsend_app/chat/chat_models.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

final _logger = Logger('FamilyChat');

/// Port of the Family Chat server. LocalSend file transfer uses 53317.
const familyChatPort = 53320;

const _identityPath = '/familychat/v2/identity';
const _envelopePath = '/familychat/v2/envelope';
const _storageKey = 'familychat.v2.conversations';
const _maxBodyBytes = 12 * 1024 * 1024;
const _uuid = Uuid();

/// Family Chat: end-to-end encrypted messaging between devices on the same
/// network. LocalSend's discovery finds the devices; everything after that
/// (identity, messages, receipts, photos) is this service's own protocol.
final chatProvider = NotifierProvider<ChatService, ChatState>((ref) => ChatService());

class ChatService extends Notifier<ChatState> {
  HttpServer? _server;
  ChatCrypto? _crypto;
  Future<void>? _starting;
  final _resendingTo = <String>{};

  @override
  ChatState init() => const ChatState(conversations: {}, nearby: {}, myId: null, myPublicKey: null, serverRunning: false);

  String get _myAlias {
    final alias = ref.read(settingsProvider).alias.trim();
    return alias.isEmpty ? 'Family member' : alias;
  }

  /// Why the chat server is not running, for the Connection help screen.
  String? startError;

  /// Loads keys and history and starts the chat server. Safe to call repeatedly;
  /// a failed start is retried on the next call.
  Future<void> start() => _starting ??= _start();

  Future<void> _start() async {
    try {
      if (_crypto == null) {
        _crypto = await ChatCrypto.loadOrCreate();
        state = state.copyWith(myId: _crypto!.id, myPublicKey: _crypto!.publicKey);
        await _load();
      }
    } catch (e) {
      startError = 'Could not create encryption key: $e';
      _logger.severe(startError);
      _starting = null;
      return;
    }
    if (_server != null) {
      return;
    }
    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, familyChatPort, shared: true);
      _server = server;
      startError = null;
      state = state.copyWith(serverRunning: true);
      _logger.info('Family Chat listening on $familyChatPort as ${_crypto!.id}');
      server.listen(
        _handleRequest,
        onError: (Object e) => _logger.warning('Chat server error: $e'),
        onDone: () {
          // The OS closed the socket (e.g. network change): allow a restart.
          _server = null;
          _starting = null;
          state = state.copyWith(serverRunning: false);
        },
      );
    } catch (e) {
      startError = 'Could not open chat port $familyChatPort: $e';
      _logger.severe(startError);
      _starting = null;
    }
  }

  /// Checks whether a Family Chat device answers at [host].
  /// Returns null on success, else a short reason.
  Future<String?> probe(String host) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final request = await client.getUrl(Uri(scheme: 'http', host: host, port: familyChatPort, path: _identityPath));
      final response = await request.close().timeout(const Duration(seconds: 5));
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode != HttpStatus.ok) {
        return 'Answered with error ${response.statusCode}';
      }
      final key = (jsonDecode(body) as Map<String, dynamic>)['publicKey'];
      return key is String ? null : 'Answered, but not as Family Chat';
    } on SocketException catch (e) {
      final msg = e.osError?.message ?? e.message;
      if (msg.toLowerCase().contains('refused')) {
        return 'Device found, but Family Chat isn\'t running on it (connection refused)';
      }
      if (msg.toLowerCase().contains('permission') || msg.toLowerCase().contains('not permitted')) {
        return 'Blocked: allow "Nearby devices / Local network" permission for Family Chat';
      }
      return 'Could not connect: $msg';
    } on TimeoutException {
      return 'No answer (timed out). A firewall, guest Wi-Fi or "client isolation" on the router may block devices from talking.';
    } catch (e) {
      return 'Failed: $e';
    } finally {
      client.close(force: true);
    }
  }

  /// Connects to a Family Chat device by IP address, bypassing discovery.
  /// Returns the peer on success; throws a readable message on failure.
  Future<NearbyPeer> connectByAddress(String host) async {
    await start();
    final trimmed = host.trim();
    final problem = await probe(trimmed);
    if (problem != null) {
      throw problem;
    }
    final identity = await _fetchIdentity(trimmed);
    if (identity == null) {
      throw 'Could not read the device\'s key';
    }
    final id = await ChatCrypto.idForPublicKey(identity.$1);
    if (id == state.myId) {
      throw 'That address is this device';
    }
    final peer = NearbyPeer(
      id: id,
      publicKey: identity.$1,
      alias: identity.$2.isEmpty ? trimmed : identity.$2,
      host: trimmed,
      isMobile: true,
      seenAt: DateTime.now(),
    );
    _markNearby(peer);
    ensureConversation(peer);
    return peer;
  }

  // ---------------------------------------------------------------------------
  // Server
  // ---------------------------------------------------------------------------

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    try {
      final crypto = _crypto;
      if (crypto == null) {
        response.statusCode = HttpStatus.serviceUnavailable;
        await response.close();
        return;
      }

      if (request.method == 'GET' && request.uri.path == _identityPath) {
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode({'publicKey': crypto.publicKey, 'alias': _myAlias, 'app': 'familychat', 'v': 2}));
        await response.close();
        return;
      }

      if (request.method == 'POST' && request.uri.path == _envelopePath) {
        if (request.contentLength > _maxBodyBytes) {
          response.statusCode = HttpStatus.requestEntityTooLarge;
          await response.close();
          return;
        }
        final body = await _readBody(request);
        final opened = await crypto.open(jsonDecode(body) as Map<String, dynamic>);
        final payload = jsonDecode(utf8.decode(opened.plaintext)) as Map<String, dynamic>;
        final host = request.connectionInfo?.remoteAddress.address;
        await _handlePayload(opened, payload, host);
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode({'ok': true}));
        await response.close();
        return;
      }

      response.statusCode = HttpStatus.notFound;
      await response.close();
    } catch (e) {
      // Wrong key, tampering, or garbage: reject without details.
      _logger.warning('Rejected chat request: $e');
      response.statusCode = HttpStatus.badRequest;
      await response.close();
    }
  }

  Future<String> _readBody(HttpRequest request) async {
    final bytes = <int>[];
    await for (final chunk in request) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBodyBytes) {
        throw const FormatException('Body too large');
      }
    }
    return utf8.decode(bytes);
  }

  Future<void> _handlePayload(OpenedEnvelope opened, Map<String, dynamic> payload, String? host) async {
    final alias = (payload['alias'] as String?)?.trim();
    final type = payload['type'];

    if (host != null) {
      _markNearby(
        NearbyPeer(
          id: opened.senderId,
          publicKey: opened.senderPublicKey,
          alias: alias?.isNotEmpty == true ? alias! : (state.conversations[opened.senderId]?.peerAlias ?? 'Family member'),
          host: host,
          isMobile: state.nearby[opened.senderId]?.isMobile ?? true,
          seenAt: DateTime.now(),
        ),
      );
    }

    if (type == 'msg') {
      final id = payload['id'] as String;
      final text = (payload['text'] as String?) ?? '';
      final sentAt = DateTime.tryParse(payload['sentAt'] as String? ?? '') ?? DateTime.now();
      String? imagePath;
      final imageB64 = payload['image'] as String?;
      if (imageB64 != null) {
        imagePath = await _saveImage(id, base64Decode(imageB64));
      }
      if (text.isEmpty && imagePath == null) {
        return;
      }
      _addMessage(
        peerId: opened.senderId,
        peerPublicKey: opened.senderPublicKey,
        peerAlias: alias,
        host: host,
        message: ChatMessage(id: id, fromMe: false, text: text, imagePath: imagePath, sentAt: sentAt, status: ChatMessageStatus.received),
        countUnread: true,
      );
    } else if (type == 'read') {
      final ids = ((payload['ids'] as List?) ?? const []).cast<String>().toSet();
      _updateMessages(opened.senderId, (m) => m.fromMe && ids.contains(m.id) ? m.copyWith(status: ChatMessageStatus.read) : m);
    }
  }

  // ---------------------------------------------------------------------------
  // Discovery: find which LocalSend-discovered devices run Family Chat
  // ---------------------------------------------------------------------------

  /// Asks each discovered device for its chat identity.
  Future<void> resolveDevices(Iterable<Device> devices) async {
    await start();
    final myId = state.myId;
    await Future.wait(
      devices.map((device) async {
        final host = hostOf(device);
        if (host == null) {
          return;
        }
        final identity = await _fetchIdentity(host);
        if (identity == null) {
          return;
        }
        final id = await ChatCrypto.idForPublicKey(identity.$1);
        if (id == myId) {
          return;
        }
        _markNearby(
          NearbyPeer(
            id: id,
            publicKey: identity.$1,
            alias: identity.$2.isEmpty ? device.alias : identity.$2,
            host: host,
            isMobile: device.deviceType == DeviceType.mobile,
            seenAt: DateTime.now(),
          ),
        );
      }),
    );
  }

  Future<(String, String)?> _fetchIdentity(String host) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.getUrl(Uri(scheme: 'http', host: host, port: familyChatPort, path: _identityPath));
      final response = await request.close().timeout(const Duration(seconds: 4));
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return null;
      }
      final json = jsonDecode(await utf8.decoder.bind(response).join()) as Map<String, dynamic>;
      final key = json['publicKey'] as String?;
      if (key == null || base64Decode(key).length != 32) {
        return null;
      }
      return (key, (json['alias'] as String?)?.trim() ?? '');
    } catch (_) {
      return null; // Not a Family Chat device, or not reachable.
    } finally {
      client.close(force: true);
    }
  }

  void _markNearby(NearbyPeer peer) {
    final wasOnline = state.isOnline(peer.id);
    state = state.copyWith(nearby: {...state.nearby, peer.id: peer});

    final conversation = state.conversations[peer.id];
    if (conversation != null && (conversation.lastHost != peer.host || conversation.peerAlias != peer.alias)) {
      _put(conversation.copyWith(lastHost: peer.host, peerAlias: peer.alias));
    }
    if (!wasOnline) {
      unawaited(_resendPending(peer.id));
    }
  }

  // ---------------------------------------------------------------------------
  // Sending
  // ---------------------------------------------------------------------------

  /// Starts (or reopens) a chat with a nearby device.
  void ensureConversation(NearbyPeer peer) {
    if (state.conversations.containsKey(peer.id)) {
      return;
    }
    _put(
      Conversation(
        peerId: peer.id,
        peerPublicKey: peer.publicKey,
        peerAlias: peer.alias,
        lastHost: peer.host,
        messages: const [],
        unread: 0,
        verified: false,
      ),
    );
  }

  Future<void> sendText(String peerId, String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return;
    }
    await _sendNew(peerId, ChatMessage(id: _uuid.v4(), fromMe: true, text: trimmed, sentAt: DateTime.now(), status: ChatMessageStatus.sending));
  }

  /// Sends a photo. [bytes] should already be resized (the picker does this).
  Future<void> sendImage(String peerId, List<int> bytes, {String caption = ''}) async {
    final id = _uuid.v4();
    final path = await _saveImage(id, bytes);
    await _sendNew(
      peerId,
      ChatMessage(id: id, fromMe: true, text: caption.trim(), imagePath: path, sentAt: DateTime.now(), status: ChatMessageStatus.sending),
    );
  }

  Future<void> _sendNew(String peerId, ChatMessage message) async {
    final conversation = state.conversations[peerId];
    if (conversation == null) {
      return;
    }
    _put(conversation.copyWith(messages: [...conversation.messages, message]));
    await _deliver(peerId, message);
  }

  Future<void> retry(String peerId, String messageId) async {
    final message = state.conversations[peerId]?.messages.where((m) => m.id == messageId).firstOrNull;
    if (message != null) {
      await _deliver(peerId, message);
    }
  }

  Future<void> _deliver(String peerId, ChatMessage message) async {
    _setStatus(peerId, message.id, ChatMessageStatus.sending);
    final payload = <String, dynamic>{
      'type': 'msg',
      'id': message.id,
      'text': message.text,
      'sentAt': message.sentAt.toIso8601String(),
      'alias': _myAlias,
    };
    if (message.imagePath != null) {
      try {
        payload['image'] = base64Encode(await File(message.imagePath!).readAsBytes());
      } catch (e) {
        _logger.warning('Photo missing: $e');
      }
    }
    final ok = await _sendPayload(peerId, payload);
    _setStatus(peerId, message.id, ok ? ChatMessageStatus.delivered : ChatMessageStatus.failed);
  }

  /// Delivers messages that failed while the peer was away.
  Future<void> _resendPending(String peerId) async {
    if (!_resendingTo.add(peerId)) {
      return;
    }
    try {
      final pending = state.conversations[peerId]?.messages.where((m) => m.fromMe && m.status == ChatMessageStatus.failed).toList() ?? const [];
      for (final message in pending) {
        await _deliver(peerId, message);
      }
      await sendReadReceipts(peerId);
    } finally {
      _resendingTo.remove(peerId);
    }
  }

  /// Marks their messages read here and tells them (blue ticks).
  Future<void> sendReadReceipts(String peerId) async {
    final conversation = state.conversations[peerId];
    if (conversation == null) {
      return;
    }
    if (conversation.unread > 0) {
      _put(conversation.copyWith(unread: 0));
    }
    final ids = conversation.messages.where((m) => !m.fromMe && !m.readAcked).map((m) => m.id).toList();
    if (ids.isEmpty) {
      return;
    }
    final ok = await _sendPayload(peerId, {'type': 'read', 'ids': ids, 'alias': _myAlias});
    if (ok) {
      final acked = ids.toSet();
      _updateMessages(peerId, (m) => acked.contains(m.id) ? m.copyWith(readAcked: true) : m);
    }
  }

  Future<bool> _sendPayload(String peerId, Map<String, dynamic> payload) async {
    final crypto = _crypto;
    final conversation = state.conversations[peerId];
    if (crypto == null || conversation == null) {
      return false;
    }
    final host = state.nearby[peerId]?.host ?? conversation.lastHost;
    if (host == null) {
      return false;
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final envelope = await crypto.seal(conversation.peerPublicKey, utf8.encode(jsonEncode(payload)));
      final request = await client.postUrl(Uri(scheme: 'http', host: host, port: familyChatPort, path: _envelopePath));
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(envelope));
      final response = await request.close().timeout(const Duration(seconds: 15));
      await response.drain<void>();
      return response.statusCode == HttpStatus.ok;
    } catch (e) {
      _logger.info('Could not reach $peerId at $host: $e');
      return false;
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Verification
  // ---------------------------------------------------------------------------

  Future<String?> safetyNumberWith(String peerId) async {
    final mine = state.myPublicKey;
    final theirs = state.conversations[peerId]?.peerPublicKey;
    if (mine == null || theirs == null) {
      return null;
    }
    return ChatCrypto.safetyNumber(mine, theirs);
  }

  void setVerified(String peerId, bool verified) {
    final conversation = state.conversations[peerId];
    if (conversation != null) {
      _put(conversation.copyWith(verified: verified));
    }
  }

  void deleteConversation(String peerId) {
    final conversations = {...state.conversations}..remove(peerId);
    state = state.copyWith(conversations: conversations);
    unawaited(_save());
  }

  // ---------------------------------------------------------------------------
  // State helpers and storage
  // ---------------------------------------------------------------------------

  void _addMessage({
    required String peerId,
    required String peerPublicKey,
    required String? peerAlias,
    required String? host,
    required ChatMessage message,
    required bool countUnread,
  }) {
    final existing = state.conversations[peerId];
    if (existing != null && existing.messages.any((m) => m.id == message.id)) {
      return; // duplicate delivery
    }
    final base =
        existing ??
        Conversation(
          peerId: peerId,
          peerPublicKey: peerPublicKey,
          peerAlias: peerAlias ?? 'Family member',
          lastHost: host,
          messages: const [],
          unread: 0,
          verified: false,
        );
    _put(
      base.copyWith(
        peerAlias: peerAlias,
        lastHost: host,
        messages: [...base.messages, message]..sort((a, b) => a.sentAt.compareTo(b.sentAt)),
        unread: countUnread ? base.unread + 1 : base.unread,
      ),
    );
  }

  void _setStatus(String peerId, String messageId, ChatMessageStatus status) {
    _updateMessages(peerId, (m) {
      if (m.id != messageId) {
        return m;
      }
      // Never downgrade a read message, e.g. when a slow retry finishes late.
      if (m.status == ChatMessageStatus.read && status != ChatMessageStatus.read) {
        return m;
      }
      return m.copyWith(status: status);
    });
  }

  void _updateMessages(String peerId, ChatMessage Function(ChatMessage) update) {
    final conversation = state.conversations[peerId];
    if (conversation == null) {
      return;
    }
    _put(conversation.copyWith(messages: conversation.messages.map(update).toList()));
  }

  void _put(Conversation conversation) {
    state = state.copyWith(conversations: {...state.conversations, conversation.peerId: conversation});
    unawaited(_save());
  }

  Future<String> _saveImage(String id, List<int> bytes) async {
    final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/familychat_media');
    await dir.create(recursive: true);
    final file = File('${dir.path}/$id.jpg');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null) {
        return;
      }
      final list = (jsonDecode(raw) as List).map((c) => Conversation.fromJson(Map<String, dynamic>.from(c as Map)));
      final loaded = {
        for (final c in list)
          c.peerId: c.copyWith(
            // Messages that were mid-send when the app closed are retried later.
            messages: [for (final m in c.messages) m.status == ChatMessageStatus.sending ? m.copyWith(status: ChatMessageStatus.failed) : m],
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

/// Picks an address to reach [device] on, preferring IPv4.
String? hostOf(Device device) {
  final hosts = <String>[
    if (device.ip != null) device.ip!,
    for (final channel in device.channels)
      if (channel is HttpChannel) channel.host,
  ];
  return hosts.where((h) => !h.contains(':')).firstOrNull ?? hosts.firstOrNull;
}
