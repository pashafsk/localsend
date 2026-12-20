import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:localsend_app/chat/chat_crypto.dart';
import 'package:localsend_app/chat/chat_models.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/util/foreground_service.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

final _logger = Logger('FamilyChat');

/// Port of the Offgrid server. LocalSend file transfer uses 53317.
const familyChatPort = 53320;

const _identityPath = '/familychat/v2/identity';
const _avatarPath = '/familychat/v2/avatar';
const _profileKey = 'offgrid.profile';
const _peerProfilesKey = 'offgrid.peerProfiles';
const _knownHostsKey = 'offgrid.knownHosts';
const _envelopePath = '/familychat/v2/envelope';
const _storageKey = 'familychat.v2.conversations';
const _maxBodyBytes = 12 * 1024 * 1024;

/// UDP port and multicast group for Offgrid's own "I'm here" announcements.
const _announcePort = 53321;
final _announceGroup = InternetAddress('224.0.0.169');
const _uuid = Uuid();
const _nativeChannel = MethodChannel('org.localsend.localsend_app/localsend');

/// Offgrid: end-to-end encrypted messaging between devices on the same
/// network. LocalSend's discovery finds the devices; everything after that
/// (identity, messages, receipts, photos) is this service's own protocol.
final chatProvider = NotifierProvider<ChatService, ChatState>((ref) => ChatService());

class ChatService extends Notifier<ChatState> {
  HttpServer? _server;
  ChatCrypto? _crypto;
  Future<void>? _starting;
  final _resendingTo = <String>{};
  RawDatagramSocket? _udp;
  Timer? _presenceTimer;
  AppLifecycleListener? _lifecycle;
  bool _sweeping = false;

  /// The chat currently on screen, so it does not also raise a notification.
  String? openChatId;

  /// Every address each peer was reached at (home Wi-Fi, hotspot, Tailscale...).
  final _knownHosts = <String, Set<String>>{};

  @override
  ChatState init() => const ChatState(conversations: {}, nearby: {}, myId: null, myPublicKey: null, serverRunning: false);

  String get _myAlias {
    final alias = ref.read(settingsProvider).alias.trim();
    return alias.isEmpty ? 'Someone' : alias;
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
        await _loadProfiles();
        await _loadKnownHosts();
      }
    } catch (e) {
      startError = 'Could not create encryption key: $e';
      _logger.severe(startError);
      _starting = null;
      return;
    }
    // iOS takes the listening sockets away while the app is in the background, without telling Dart.
    // Outgoing messages keep working but nothing can reach us, so reopen them every time we come back.
    _lifecycle ??= AppLifecycleListener(onResume: () => unawaited(_onResume()));
    if (_server != null) {
      return;
    }
    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, familyChatPort, shared: true);
      _server = server;
      startError = null;
      state = state.copyWith(serverRunning: true);
      _logger.info('Offgrid listening on $familyChatPort as ${_crypto!.id}');
      await _startAnnouncer();
      if (Platform.isAndroid) {
        // Keeps the app alive with the screen off so messages keep arriving.
        ForegroundService.keepAlive(channelName: 'Offgrid running', title: 'Offgrid', text: 'Ready to receive messages');
      }
      _presenceTimer ??= Timer.periodic(const Duration(seconds: 40), (_) => unawaited(discover(full: false)));
      unawaited(discover());
      server.listen(
        _handleRequest,
        onError: (Object e) => _logger.warning('Chat server error: $e'),
        onDone: () {
          // The OS closed the socket (e.g. network change): allow a restart.
          if (!identical(_server, server)) {
            return; // An old server closing after we already reopened.
          }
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

  Future<void> _onResume() async {
    if (Platform.isIOS) {
      await _reopenSockets();
    } else if (_server == null) {
      _starting = null;
      await start();
    }
    unawaited(discover(full: false));
  }

  /// Closes and reopens the chat server and the announcement socket.
  Future<void> _reopenSockets() async {
    final oldServer = _server;
    final oldUdp = _udp;
    _server = null;
    _udp = null;
    _starting = null;
    try {
      await oldServer?.close(force: true);
    } catch (_) {}
    try {
      oldUdp?.close();
    } catch (_) {}
    state = state.copyWith(serverRunning: false);
    _logger.info('Reopening chat sockets after resume');
    await start();
  }

  /// Checks whether a Offgrid device answers at [host].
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
      return key is String ? null : 'Answered, but not as Offgrid';
    } on SocketException catch (e) {
      final msg = e.osError?.message ?? e.message;
      if (msg.toLowerCase().contains('refused')) {
        return 'Device found, but Offgrid isn\'t running on it (connection refused)';
      }
      if (msg.toLowerCase().contains('permission') || msg.toLowerCase().contains('not permitted')) {
        return 'Blocked: allow "Nearby devices / Local network" permission for Offgrid';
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

  /// Connects to a Offgrid device by IP address, bypassing discovery.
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
        // A Offgrid device looking for us says who it is, so we see it right away too.
        final callerKey = request.uri.queryParameters['pub'];
        final callerHost = request.connectionInfo?.remoteAddress.address;
        if (callerKey != null && callerHost != null) {
          unawaited(_notePeer(callerKey, request.uri.queryParameters['alias'] ?? '', callerHost));
        }
        response.headers.contentType = ContentType.json;
        response.write(
          jsonEncode({
            'publicKey': crypto.publicKey,
            'alias': _myAlias,
            'about': state.myAbout,
            'avatar': _myAvatarHash,
            'app': 'familychat',
            'v': 2,
          }),
        );
        await response.close();
        return;
      }

      if (request.method == 'GET' && request.uri.path == _avatarPath) {
        final path = state.myAvatarPath;
        if (path == null || !File(path).existsSync()) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        response.headers.contentType = ContentType('image', 'jpeg');
        await response.addStream(File(path).openRead());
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
    if (host != null && payload.containsKey('avatar')) {
      unawaited(_noteProfile(opened.senderId, host, payload['avatar'] as String?, payload['about'] as String?));
    }

    if (host != null) {
      _markNearby(
        NearbyPeer(
          id: opened.senderId,
          publicKey: opened.senderPublicKey,
          alias: alias?.isNotEmpty == true ? alias! : (state.conversations[opened.senderId]?.peerAlias ?? 'Someone'),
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
      _notify(opened.senderId, alias ?? 'Offgrid', imagePath != null && text.isEmpty ? '📷 Photo' : text);
    } else if (type == 'gupdate') {
      await _acceptGroup(payload['group'] as Map<String, dynamic>?, opened.senderId);
    } else if (type == 'gmsg') {
      final key = await _acceptGroup(payload['group'] as Map<String, dynamic>?, opened.senderId);
      if (key == null) {
        return;
      }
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
      final senderName = alias ?? 'Member';
      _appendMessage(
        key,
        ChatMessage(
          id: id,
          fromMe: false,
          text: text,
          imagePath: imagePath,
          sentAt: sentAt,
          status: ChatMessageStatus.received,
          senderId: opened.senderId,
          senderAlias: senderName,
        ),
        countUnread: true,
      );
      final groupName = state.conversations[key]?.peerAlias ?? 'Group';
      _notify(key, groupName, '$senderName: ${imagePath != null && text.isEmpty ? '📷 Photo' : text}');
    } else if (type == 'gleave') {
      final key = 'g:${payload['group']}';
      final g = state.conversations[key];
      if (g != null && g.members.any((m) => m.id == opened.senderId)) {
        _put(g.copyWith(members: g.members.where((m) => m.id != opened.senderId).toList()));
      }
    } else if (type == 'gdelete') {
      final key = 'g:${payload['group']}';
      final ids = ((payload['ids'] as List?) ?? const []).cast<String>().toSet();
      _removeMessages(key, (m) => !m.fromMe && m.senderId == opened.senderId && ids.contains(m.id));
    } else if (type == 'delete') {
      // "Delete for everyone": only messages the sender wrote can be removed.
      final ids = ((payload['ids'] as List?) ?? const []).cast<String>().toSet();
      _removeMessages(opened.senderId, (m) => !m.fromMe && ids.contains(m.id));
    } else if (type == 'read') {
      final ids = ((payload['ids'] as List?) ?? const []).cast<String>().toSet();
      _updateMessages(opened.senderId, (m) => m.fromMe && ids.contains(m.id) ? m.copyWith(status: ChatMessageStatus.read) : m);
    }
  }

  // ---------------------------------------------------------------------------
  // Profiles (name, photo, about)
  // ---------------------------------------------------------------------------

  /// Short hash of this device's photo, taken from its file name ("me_<hash>.jpg").
  String? get _myAvatarHash => _hashFromPath(state.myAvatarPath);

  static String? _hashFromPath(String? path) {
    if (path == null) {
      return null;
    }
    final name = path.split(Platform.pathSeparator).last;
    final match = RegExp(r'_([0-9a-f]{16})\.jpg$').firstMatch(name);
    return match?.group(1);
  }

  Future<Directory> _profileDir() async {
    final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/offgrid_profiles');
    await dir.create(recursive: true);
    return dir;
  }

  Future<String> _shortHash(List<int> bytes) async {
    final digest = await ChatCrypto.sha256Hex(bytes);
    return digest.substring(0, 16);
  }

  /// Saves this device's profile. [photoBytes] replaces the photo; [removePhoto] clears it.
  Future<void> saveProfile({required String name, String about = '', List<int>? photoBytes, bool removePhoto = false}) async {
    final trimmed = name.trim();
    if (trimmed.isNotEmpty && trimmed != ref.read(settingsProvider).alias) {
      await ref.notifier(settingsProvider).setAlias(trimmed);
      // The Send and Receive tabs (file transfer) announce this name too; restart so they pick it up.
      if (ref.read(serverProvider) != null) {
        try {
          await ref.notifier(serverProvider).restartServerFromSettings();
        } catch (e) {
          _logger.warning('Could not restart file transfer with the new name: $e');
        }
      }
    }
    String? newPath = state.myAvatarPath;
    if (removePhoto || photoBytes != null) {
      if (state.myAvatarPath != null) {
        try {
          await File(state.myAvatarPath!).delete();
        } catch (_) {}
      }
      newPath = null;
    }
    if (photoBytes != null) {
      final hash = await _shortHash(photoBytes);
      final file = File('${(await _profileDir()).path}/me_$hash.jpg');
      await file.writeAsBytes(photoBytes, flush: true);
      newPath = file.path;
    }
    state = state.copyWith(myAvatarPath: newPath, clearMyAvatar: newPath == null, myAbout: about.trim(), profileDone: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_profileKey, jsonEncode({'done': true, 'about': state.myAbout, 'avatar': newPath}));

    // Tell people we chat with, so they see the new name and photo right away.
    for (final c in state.conversations.values.where((c) => !c.isGroup).toList()) {
      unawaited(_sendPayload(c.peerId, {'type': 'profile', 'alias': _myAlias}));
    }
  }

  /// Records someone's "about" and downloads their photo if it changed.
  Future<void> _noteProfile(String id, String host, String? avatarHash, String? about) async {
    if (id == state.myId) {
      return;
    }
    var changed = false;
    final abouts = {...state.abouts};
    final avatars = {...state.avatars};
    if (about != null && abouts[id] != about.trim()) {
      abouts[id] = about.trim();
      changed = true;
    }
    final currentHash = _hashFromPath(avatars[id]);
    if (avatarHash == null && avatars.containsKey(id)) {
      try {
        await File(avatars[id]!).delete();
      } catch (_) {}
      avatars.remove(id);
      changed = true;
    } else if (avatarHash != null && avatarHash != currentHash && RegExp(r'^[0-9a-f]{16}$').hasMatch(avatarHash)) {
      final bytes = await _downloadAvatar(host);
      if (bytes != null && await _shortHash(bytes) == avatarHash) {
        final file = File('${(await _profileDir()).path}/${id}_$avatarHash.jpg');
        await file.writeAsBytes(bytes, flush: true);
        if (avatars[id] != null) {
          try {
            await File(avatars[id]!).delete();
          } catch (_) {}
        }
        avatars[id] = file.path;
        changed = true;
      }
    }
    if (changed) {
      state = state.copyWith(avatars: avatars, abouts: abouts);
      unawaited(_saveProfiles());
    }
  }

  Future<List<int>?> _downloadAvatar(String host) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.getUrl(Uri(scheme: 'http', host: host, port: familyChatPort, path: _avatarPath));
      final response = await request.close().timeout(const Duration(seconds: 8));
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return null;
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > 2 * 1024 * 1024) {
          return null; // Profile photos are small; refuse anything big.
        }
      }
      return bytes;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _loadProfiles() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final mine = prefs.getString(_profileKey);
      if (mine == null) {
        state = state.copyWith(profileDone: false);
      } else {
        final json = jsonDecode(mine) as Map<String, dynamic>;
        final avatar = json['avatar'] as String?;
        state = state.copyWith(
          profileDone: json['done'] as bool? ?? true,
          myAbout: json['about'] as String? ?? '',
          myAvatarPath: avatar != null && File(avatar).existsSync() ? avatar : null,
        );
      }
      final peers = prefs.getString(_peerProfilesKey);
      if (peers != null) {
        final json = jsonDecode(peers) as Map<String, dynamic>;
        final avatars = <String, String>{};
        final abouts = <String, String>{};
        for (final e in json.entries) {
          final v = Map<String, dynamic>.from(e.value as Map);
          final path = v['avatar'] as String?;
          if (path != null && File(path).existsSync()) {
            avatars[e.key] = path;
          }
          final about = v['about'] as String?;
          if (about != null) {
            abouts[e.key] = about;
          }
        }
        state = state.copyWith(avatars: avatars, abouts: abouts);
      }
    } catch (e) {
      _logger.warning('Could not load profiles: $e');
    }
  }

  Future<void> _saveProfiles() async {
    try {
      final ids = {...state.avatars.keys, ...state.abouts.keys};
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _peerProfilesKey,
        jsonEncode({
          for (final id in ids) id: {'avatar': state.avatars[id], 'about': state.abouts[id]},
        }),
      );
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Groups
  // ---------------------------------------------------------------------------

  /// Validates a group description from [senderId] and stores it.
  /// Returns the conversation key ("g:<id>"), or null if it is not acceptable.
  Future<String?> _acceptGroup(Map<String, dynamic>? info, String senderId) async {
    if (info == null) {
      return null;
    }
    final gid = info['id'] as String?;
    final name = ((info['name'] as String?) ?? 'Group').trim();
    if (gid == null || gid.isEmpty) {
      return null;
    }
    final members = <GroupMember>[];
    for (final raw in (info['members'] as List?) ?? const []) {
      final m = Map<String, dynamic>.from(raw as Map);
      final pub = m['publicKey'] as String?;
      if (pub == null) {
        continue;
      }
      try {
        if (base64Decode(pub).length != 32) {
          continue;
        }
      } catch (_) {
        continue;
      }
      // Ids are always derived from the key, never taken from the message.
      members.add(GroupMember(id: await ChatCrypto.idForPublicKey(pub), publicKey: pub, alias: (m['alias'] as String?) ?? 'Member'));
    }
    final ids = members.map((m) => m.id).toSet();
    if (!ids.contains(state.myId) || !ids.contains(senderId)) {
      return null;
    }
    final key = 'g:$gid';
    final existing = state.conversations[key];
    if (existing != null) {
      // Only existing members may change a group.
      if (!existing.members.any((m) => m.id == senderId)) {
        return null;
      }
      _put(existing.copyWith(peerAlias: name.isEmpty ? existing.peerAlias : name, members: members));
    } else {
      _put(
        Conversation(
          peerId: key,
          peerPublicKey: '',
          peerAlias: name.isEmpty ? 'Group' : name,
          lastHost: null,
          messages: const [],
          unread: 0,
          verified: false,
          isGroup: true,
          members: members,
        ),
      );
    }
    return key;
  }

  Map<String, dynamic> _groupInfo(Conversation g) => {
    'id': g.peerId.substring(2),
    'name': g.peerAlias,
    'members': g.members.map((m) => m.toJson()).toList(),
  };

  GroupMember? _memberFor(String id) {
    final c = state.conversations[id];
    if (c != null && !c.isGroup) {
      return GroupMember(id: id, publicKey: c.peerPublicKey, alias: c.peerAlias);
    }
    final p = state.nearby[id];
    if (p != null) {
      return GroupMember(id: id, publicKey: p.publicKey, alias: p.alias);
    }
    return null;
  }

  /// People who can be added to a group: everyone we chat with or see nearby.
  List<GroupMember> get groupCandidates {
    final byId = <String, GroupMember>{};
    for (final c in state.conversations.values) {
      if (!c.isGroup) {
        byId[c.peerId] = GroupMember(id: c.peerId, publicKey: c.peerPublicKey, alias: c.peerAlias);
      }
    }
    for (final p in state.nearby.values) {
      byId.putIfAbsent(p.id, () => GroupMember(id: p.id, publicKey: p.publicKey, alias: p.alias));
    }
    return byId.values.toList()..sort((a, b) => a.alias.compareTo(b.alias));
  }

  /// Creates a group with [memberIds] (plus this device) and tells everyone.
  Future<String?> createGroup(String name, Iterable<String> memberIds) async {
    final myId = state.myId;
    final myKey = state.myPublicKey;
    if (myId == null || myKey == null) {
      return null;
    }
    final members = <GroupMember>[
      GroupMember(id: myId, publicKey: myKey, alias: _myAlias),
      for (final id in memberIds) ?_memberFor(id),
    ];
    final key = 'g:${_uuid.v4()}';
    final group = Conversation(
      peerId: key,
      peerPublicKey: '',
      peerAlias: name.trim().isEmpty ? 'Group' : name.trim(),
      lastHost: null,
      messages: const [],
      unread: 0,
      verified: false,
      isGroup: true,
      members: members,
    );
    _put(group);
    unawaited(_broadcastGroupUpdate(group));
    return key;
  }

  /// Adds people to a group and tells everyone (new members get the group too).
  Future<void> addGroupMembers(String key, Iterable<String> memberIds) async {
    final g = state.conversations[key];
    if (g == null || !g.isGroup) {
      return;
    }
    final existing = g.members.map((m) => m.id).toSet();
    final added = [for (final id in memberIds) if (!existing.contains(id)) ?_memberFor(id)];
    if (added.isEmpty) {
      return;
    }
    final updated = g.copyWith(members: [...g.members, ...added]);
    _put(updated);
    await _broadcastGroupUpdate(updated);
  }

  /// Leaves a group: removes it here and tells the others to drop this device.
  Future<void> leaveGroup(String key) async {
    final g = state.conversations[key];
    if (g == null || !g.isGroup) {
      return;
    }
    final payload = {'type': 'gleave', 'group': key.substring(2), 'alias': _myAlias};
    for (final m in g.members.where((m) => m.id != state.myId)) {
      unawaited(_sendToPeer(m.id, m.publicKey, payload));
    }
    deleteConversation(key);
  }

  Future<void> _broadcastGroupUpdate(Conversation g) async {
    final payload = {'type': 'gupdate', 'group': _groupInfo(g), 'alias': _myAlias};
    await Future.wait([
      for (final m in g.members)
        if (m.id != state.myId) _sendToPeer(m.id, m.publicKey, payload),
    ]);
  }

  Future<void> _deliverGroup(String key, ChatMessage message) async {
    final g = state.conversations[key];
    if (g == null) {
      return;
    }
    final others = g.members.where((m) => m.id != state.myId).toList();
    final targets = message.pendingFor.isNotEmpty ? others.where((m) => message.pendingFor.contains(m.id)).toList() : others;
    _setStatus(key, message.id, ChatMessageStatus.sending);

    final payload = <String, dynamic>{
      'type': 'gmsg',
      'group': _groupInfo(g),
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

    final results = await Future.wait(targets.map((m) async => (m.id, await _sendToPeer(m.id, m.publicKey, payload))));
    final still = [for (final r in results) if (!r.$2) r.$1];
    _updateMessages(key, (m) {
      if (m.id != message.id) {
        return m;
      }
      return m.copyWith(pendingFor: still, status: still.isEmpty ? ChatMessageStatus.delivered : ChatMessageStatus.failed);
    });
  }

  // ---------------------------------------------------------------------------
  // Notifications
  // ---------------------------------------------------------------------------

  void _notify(String chatKey, String title, String body) {
    if (!Platform.isAndroid) {
      return;
    }
    final visible = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (visible && openChatId == chatKey) {
      return; // They are looking at it.
    }
    unawaited(
      _nativeChannel
          .invokeMethod<void>('showChatNotification', {'tag': chatKey, 'title': title, 'body': body})
          .catchError((Object e) => _logger.info('Notification failed: $e')),
    );
  }

  void cancelNotification(String chatKey) {
    if (!Platform.isAndroid) {
      return;
    }
    unawaited(_nativeChannel.invokeMethod<void>('cancelChatNotification', {'tag': chatKey}).catchError((Object _) {}));
  }

  // ---------------------------------------------------------------------------
  // Discovery: find which LocalSend-discovered devices run Offgrid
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

  Uri _identityUri(String host) => Uri(
    scheme: 'http',
    host: host,
    port: familyChatPort,
    path: _identityPath,
    queryParameters: {if (_crypto != null) 'pub': _crypto!.publicKey, 'alias': _myAlias},
  );

  Future<(String, String, String?, String?)?> _fetchIdentity(String host, {Duration timeout = const Duration(seconds: 3)}) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(_identityUri(host));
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
      return (key, (json['alias'] as String?)?.trim() ?? '', json['avatar'] as String?, json['about'] as String?);
    } catch (_) {
      return null; // Not a Offgrid device, or not reachable.
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Offgrid's own discovery (does not depend on LocalSend's scan)
  // ---------------------------------------------------------------------------

  /// Finds Offgrid devices on this network:
  /// 1. re-checks devices we already chat with (fast),
  /// 2. broadcasts an "I'm here" message that others answer,
  /// 3. with [full], checks every address on the local subnet directly,
  ///    which works even where routers or phones drop broadcast traffic.
  Future<void> discover({bool full = true}) async {
    await start();
    if (_crypto == null) {
      return;
    }
    final known = {
      for (final c in state.conversations.values)
        if (c.lastHost != null) c.lastHost!,
      for (final p in state.nearby.values) p.host,
      for (final hosts in _knownHosts.values) ...hosts,
    };
    await Future.wait(known.map((h) => _probeHost(h)));
    _announce();
    if (full) {
      await _sweepSubnets();
    }
  }

  Future<void> _probeHost(String host, {Duration timeout = const Duration(seconds: 3)}) async {
    final identity = await _fetchIdentity(host, timeout: timeout);
    if (identity != null) {
      await _notePeer(identity.$1, identity.$2, host);
      final id = await ChatCrypto.idForPublicKey(identity.$1);
      unawaited(_noteProfile(id, host, identity.$3, identity.$4));
    }
  }

  Future<void> _notePeer(String publicKey, String alias, String host) async {
    try {
      if (base64Decode(publicKey).length != 32) {
        return;
      }
    } catch (_) {
      return;
    }
    final id = await ChatCrypto.idForPublicKey(publicKey);
    if (id == state.myId) {
      return;
    }
    _markNearby(
      NearbyPeer(
        id: id,
        publicKey: publicKey,
        alias: alias.trim().isEmpty ? (state.conversations[id]?.peerAlias ?? state.nearby[id]?.alias ?? host) : alias.trim(),
        host: host,
        isMobile: state.nearby[id]?.isMobile ?? true,
        seenAt: DateTime.now(),
      ),
    );
  }

  /// Checks every host of each local /24 network for Offgrid.
  Future<void> _sweepSubnets() async {
    if (_sweeping) {
      return;
    }
    _sweeping = true;
    try {
      final myAddresses = await _localIPv4s();
      final targets = <String>{};
      for (final ip in myAddresses) {
        final prefix = ip.substring(0, ip.lastIndexOf('.'));
        for (var i = 1; i < 255; i++) {
          final candidate = '$prefix.$i';
          if (candidate != ip) {
            targets.add(candidate);
          }
        }
      }
      // Probe in batches so a phone isn't flooded with hundreds of sockets.
      final list = targets.toList();
      const batch = 48;
      for (var i = 0; i < list.length; i += batch) {
        final chunk = list.sublist(i, i + batch > list.length ? list.length : i + batch);
        await Future.wait(chunk.map((h) => _probeHost(h, timeout: const Duration(milliseconds: 1200))));
      }
    } catch (e) {
      _logger.warning('Subnet sweep failed: $e');
    } finally {
      _sweeping = false;
    }
  }

  Future<List<String>> _localIPv4s() async {
    final result = <String>[];
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final i in interfaces) {
        final name = i.name.toLowerCase();
        // Skip mobile data and VPN tunnels; keep Wi-Fi and Ethernet.
        if (name.startsWith('rmnet') || name.startsWith('tun') || name.startsWith('ccmni') || name.startsWith('pdp')) {
          continue;
        }
        for (final a in i.addresses) {
          final ip = a.address;
          if (ip.startsWith('192.168.') || ip.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip)) {
            result.add(ip);
          }
        }
      }
    } catch (e) {
      _logger.warning('Could not list network interfaces: $e');
    }
    return result.take(3).toList();
  }

  /// This device's addresses for the Connection help screen, including Tailscale (100.64.0.0/10).
  Future<List<String>> localAddresses() async {
    final result = [...await _localIPv4s()];
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          final parts = a.address.split('.');
          final second = parts.length == 4 ? int.tryParse(parts[1]) ?? 0 : 0;
          if (parts.first == '100' && second >= 64 && second <= 127 && !result.contains(a.address)) {
            result.add('${a.address} (Tailscale/VPN)');
          }
        }
      }
    } catch (_) {}
    return result;
  }

  Future<void> _startAnnouncer() async {
    if (_udp != null) {
      return;
    }
    try {
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, _announcePort, reuseAddress: true);
      socket.broadcastEnabled = true;
      try {
        socket.joinMulticast(_announceGroup);
      } catch (e) {
        _logger.info('Multicast join failed (broadcast still used): $e');
      }
      socket.listen((event) {
        if (event != RawSocketEvent.read) {
          return;
        }
        final datagram = socket.receive();
        if (datagram == null) {
          return;
        }
        unawaited(_onAnnouncement(datagram));
      });
      _udp = socket;
    } catch (e) {
      _logger.warning('Could not open announcement socket: $e');
    }
  }

  Future<void> _onAnnouncement(Datagram datagram) async {
    try {
      final json = jsonDecode(utf8.decode(datagram.data)) as Map<String, dynamic>;
      if (json['app'] != 'familychat') {
        return;
      }
      final key = json['pub'] as String;
      if (key == _crypto?.publicKey) {
        return;
      }
      final host = datagram.address.address;
      // Confirm over HTTP before trusting the address, then answer so they see us too.
      await _probeHost(host);
      if (json['reply'] != true) {
        _sendAnnouncement(datagram.address, reply: true);
      }
    } catch (_) {
      // Not ours.
    }
  }

  void _announce() {
    _sendAnnouncement(InternetAddress('255.255.255.255'));
    _sendAnnouncement(_announceGroup);
  }

  void _sendAnnouncement(InternetAddress to, {bool reply = false}) {
    final socket = _udp;
    final crypto = _crypto;
    if (socket == null || crypto == null) {
      return;
    }
    try {
      final data = utf8.encode(jsonEncode({'app': 'familychat', 'v': 2, 'pub': crypto.publicKey, 'alias': _myAlias, 'reply': reply}));
      socket.send(data, to, _announcePort);
    } catch (e) {
      _logger.info('Announcement to ${to.address} failed: $e');
    }
  }

  void _markNearby(NearbyPeer peer) {
    if ((_knownHosts[peer.id] ??= <String>{}).add(peer.host)) {
      unawaited(_saveKnownHosts());
    }
    final wasOnline = state.isOnline(peer.id);
    state = state.copyWith(nearby: {...state.nearby, peer.id: peer});

    final conversation = state.conversations[peer.id];
    if (conversation != null && (conversation.lastHost != peer.host || conversation.peerAlias != peer.alias)) {
      _put(conversation.copyWith(lastHost: peer.host, peerAlias: peer.alias));
    }
    // Resend when they come back, or whenever they contact us while something is still waiting for them
    // (an iPhone that was closed for a minute is still "online" here but missed the message).
    if (!wasOnline || _hasPendingFor(peer.id)) {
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
    if (conversation.isGroup) {
      await _deliverGroup(peerId, message);
    } else {
      await _deliver(peerId, message);
    }
  }

  Future<void> retry(String peerId, String messageId) async {
    final conversation = state.conversations[peerId];
    final message = conversation?.messages.where((m) => m.id == messageId).firstOrNull;
    if (conversation == null || message == null) {
      return;
    }
    if (conversation.isGroup) {
      await _deliverGroup(peerId, message);
    } else {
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

  bool _hasPendingFor(String peerId) {
    final direct = state.conversations[peerId]?.messages.any((m) => m.fromMe && m.status == ChatMessageStatus.failed) ?? false;
    if (direct) {
      return true;
    }
    return state.conversations.values.any((c) => c.isGroup && c.messages.any((m) => m.fromMe && m.pendingFor.contains(peerId)));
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
      // Group messages still waiting for this member.
      for (final g in state.conversations.values.where((c) => c.isGroup).toList()) {
        for (final m in g.messages.where((m) => m.fromMe && m.pendingFor.contains(peerId)).toList()) {
          await _deliverGroup(g.peerId, m);
        }
      }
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
    cancelNotification(peerId);
    if (conversation.isGroup) {
      return; // Groups show delivery ticks only.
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
    final conversation = state.conversations[peerId];
    if (conversation == null || conversation.isGroup) {
      return false;
    }
    return _sendToPeer(peerId, conversation.peerPublicKey, payload);
  }

  /// Sends to a peer, trying its current address first, then every other address it was seen at.
  Future<bool> _sendToPeer(String peerId, String publicKey, Map<String, dynamic> payload) async {
    final first = _hostFor(peerId);
    final candidates = <String>[
      if (first != null) first,
      for (final h in _knownHosts[peerId] ?? const <String>{})
        if (h != first) h,
    ];
    for (final host in candidates) {
      if (await _sendTo(publicKey, host, payload)) {
        return true;
      }
    }
    return false;
  }

  Future<void> _loadKnownHosts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_knownHostsKey);
      if (raw == null) {
        return;
      }
      final json = jsonDecode(raw) as Map<String, dynamic>;
      for (final e in json.entries) {
        _knownHosts[e.key] = (e.value as List).cast<String>().toSet();
      }
    } catch (_) {}
  }

  Future<void> _saveKnownHosts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Keep the last few addresses per peer.
      await prefs.setString(
        _knownHostsKey,
        jsonEncode({for (final e in _knownHosts.entries) e.key: e.value.toList().reversed.take(5).toList()}),
      );
    } catch (_) {}
  }

  String? _hostFor(String peerId) => state.nearby[peerId]?.host ?? state.conversations[peerId]?.lastHost;

  /// Encrypts [payload] for [publicKey] and posts it to [host].
  Future<bool> _sendTo(String publicKey, String? host, Map<String, dynamic> payload) async {
    final crypto = _crypto;
    if (crypto == null || host == null || publicKey.isEmpty) {
      return false;
    }
    final peerId = host;

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final withProfile = {...payload, 'avatar': _myAvatarHash, 'about': state.myAbout};
      final envelope = await crypto.seal(publicKey, utf8.encode(jsonEncode(withProfile)));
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

  /// Deletes messages on this device; with [forEveryone], also asks the other
  /// device to remove them (only possible for messages this device sent).
  Future<bool> deleteMessages(String peerId, Set<String> ids, {bool forEveryone = false}) async {
    var remoteOk = true;
    final conversation = state.conversations[peerId];
    if (forEveryone && conversation != null && conversation.isGroup) {
      final payload = {'type': 'gdelete', 'group': peerId.substring(2), 'ids': ids.toList(), 'alias': _myAlias};
      final results = await Future.wait([
        for (final m in conversation.members)
          if (m.id != state.myId) _sendToPeer(m.id, m.publicKey, payload),
      ]);
      remoteOk = results.every((ok) => ok);
    } else if (forEveryone) {
      remoteOk = await _sendPayload(peerId, {'type': 'delete', 'ids': ids.toList(), 'alias': _myAlias});
    }
    _removeMessages(peerId, (m) => ids.contains(m.id));
    return remoteOk;
  }

  /// Removes all messages but keeps the contact.
  void clearChat(String peerId) {
    _removeMessages(peerId, (_) => true);
    final c = state.conversations[peerId];
    if (c != null) {
      _put(c.copyWith(unread: 0));
    }
  }

  void _removeMessages(String peerId, bool Function(ChatMessage) test) {
    final c = state.conversations[peerId];
    if (c == null) {
      return;
    }
    final removed = c.messages.where(test).toList();
    if (removed.isEmpty) {
      return;
    }
    for (final m in removed) {
      if (m.imagePath != null) {
        unawaited(File(m.imagePath!).delete().then((_) => null, onError: (_) => null));
      }
    }
    _put(c.copyWith(messages: c.messages.where((m) => !test(m)).toList()));
  }

  void deleteConversation(String peerId) {
    clearChat(peerId);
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
          peerAlias: peerAlias ?? 'Someone',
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

  void _appendMessage(String key, ChatMessage message, {required bool countUnread}) {
    final c = state.conversations[key];
    if (c == null || c.messages.any((m) => m.id == message.id)) {
      return;
    }
    _put(
      c.copyWith(
        messages: [...c.messages, message]..sort((a, b) => a.sentAt.compareTo(b.sentAt)),
        unread: countUnread ? c.unread + 1 : c.unread,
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
