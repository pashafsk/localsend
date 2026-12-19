import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localsend_app/chat/chat_models.dart';
import 'package:localsend_app/chat/chat_provider.dart';
import 'package:localsend_app/pages/chat/chat_page.dart';
import 'package:localsend_app/pages/chat/chat_style.dart';
import 'package:localsend_app/pages/chat/connection_help_page.dart';
import 'package:localsend_app/pages/chat/new_group_page.dart';
import 'package:localsend_app/pages/chat/profile_page.dart';
import 'package:localsend_app/pages/chat/start_network_page.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The home screen: the list of chats, like WhatsApp's "Chats" tab.
class ChatTab extends StatefulWidget {
  const ChatTab({super.key});

  @override
  State<ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends State<ChatTab> with Refena {
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  bool _scanning = false;
  bool _showIosNotice = false;
  int _lastDeviceCount = -1;

  @override
  void initState() {
    super.initState();
    ensureRef((ref) async {
      await ref.notifier(chatProvider).start();
      if (mounted && !ref.read(chatProvider).profileDone) {
        // First launch: pick a name and photo before anything else.
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfilePage(firstRun: true), fullscreenDialog: true));
      }
      await _refresh();
    });
    // Coming back to the app: look for people again so waiting messages go out right away.
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    if (Platform.isIOS) {
      SharedPreferences.getInstance().then((prefs) {
        if (mounted && prefs.getBool('offgrid.iosNoticeDismissed') != true) {
          setState(() => _showIosNotice = true);
        }
      });
    }
    // Presence is kept fresh by the chat service; re-run the LocalSend hint now and then.
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => _resolve());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }

  Future<void> _dismissIosNotice() async {
    setState(() => _showIosNotice = false);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('offgrid.iosNoticeDismissed', true);
  }

  Future<void> _refresh() async {
    if (_scanning || !mounted) {
      return;
    }
    setState(() => _scanning = true);
    // Offgrid's own discovery; LocalSend's device list is used as an extra hint.
    await Future.wait([ref.notifier(chatProvider).discover(), _resolve()]);
    if (mounted) {
      setState(() => _scanning = false);
    }
  }

  Future<void> _resolve() async {
    final devices = ref.read(nearbyDevicesProvider).allDevices.values;
    await ref.notifier(chatProvider).resolveDevices(devices);
  }

  void _openChat(String peerId) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(peerId: peerId)));
  }

  void _newGroup() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewGroupPage()));
  }

  void _startNetwork() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const StartNetworkPage()));
  }

  void _openHelp() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConnectionHelpPage()));
  }

  void _startChatWith(NearbyPeer peer) {
    ref.notifier(chatProvider).ensureConversation(peer);
    _openChat(peer.id);
  }

  Future<void> _editName() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfilePage()));
  }

  void _showNewChat() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => _NewChatSheet(
        onPick: (peer) {
          Navigator.of(sheetContext).pop();
          _startChatWith(peer);
        },
        onRefresh: _refresh,
        onHelp: () {
          Navigator.of(sheetContext).pop();
          _openHelp();
        },
        onNewGroup: () {
          Navigator.of(sheetContext).pop();
          _newGroup();
        },
      ),
    );
  }

  Future<void> _confirmDelete(Conversation c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete chat with ${c.peerAlias}?'),
        content: const Text('Messages are removed from this device only.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) {
      ref.notifier(chatProvider).deleteConversation(c.peerId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    final chat = context.watch(chatProvider);
    final deviceCount = context.watch(nearbyDevicesProvider).allDevices.length;

    // New devices discovered by LocalSend: check which ones run Offgrid.
    if (deviceCount != _lastDeviceCount) {
      _lastDeviceCount = deviceCount;
      WidgetsBinding.instance.addPostFrameCallback((_) => _resolve());
    }

    final conversations = chat.conversations.values.toList()
      ..sort((a, b) => (b.lastActivity ?? DateTime(2000)).compareTo(a.lastActivity ?? DateTime(2000)));

    return Stack(
      children: [
        Column(
          children: [
            if (_showIosNotice) _IosNotice(onDismiss: _dismissIosNotice),
            _Header(style: style, scanning: _scanning, onRefresh: _refresh, onEditName: _editName, onHelp: _openHelp, onNewGroup: _newGroup, onStartNetwork: _startNetwork),
            Expanded(
              child: RefreshIndicator(
                color: ChatStyle.brand,
                onRefresh: _refresh,
                child: conversations.isEmpty
                    ? _EmptyState(nearbyCount: chat.nearby.length, onStart: _showNewChat, onHelp: _openHelp, onStartNetwork: _startNetwork)
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 96),
                        itemCount: conversations.length + 1,
                        itemBuilder: (context, index) {
                          if (index == conversations.length) {
                            return const _EncryptionFooter();
                          }
                          final c = conversations[index];
                          return _ConversationTile(
                            conversation: c,
                            online: !c.isGroup && chat.isOnline(c.peerId),
                            onTap: () => _openChat(c.peerId),
                            onLongPress: () => _confirmDelete(c),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton(
            heroTag: 'offgrid-new',
            backgroundColor: ChatStyle.brand,
            foregroundColor: Colors.white,
            tooltip: 'New chat',
            onPressed: _showNewChat,
            child: const Icon(Icons.add_comment),
          ),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  final ChatStyle style;
  final bool scanning;
  final VoidCallback onRefresh;
  final VoidCallback onEditName;
  final VoidCallback onHelp;
  final VoidCallback onNewGroup;
  final VoidCallback onStartNetwork;

  const _Header({
    required this.onStartNetwork,
    required this.style,
    required this.scanning,
    required this.onRefresh,
    required this.onEditName,
    required this.onHelp,
    required this.onNewGroup,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: style.appBar,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
        child: Row(
          children: [
            Expanded(
              child: Text('Offgrid', style: TextStyle(color: style.onAppBar, fontSize: 22, fontWeight: FontWeight.w600)),
            ),
            IconButton(
              tooltip: 'Look for people nearby',
              onPressed: scanning ? null : onRefresh,
              icon: scanning
                  ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: style.onAppBar))
                  : Icon(Icons.refresh, color: style.onAppBar),
            ),
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert, color: style.onAppBar),
              onSelected: (v) {
                if (v == 'name') {
                  onEditName();
                } else if (v == 'help') {
                  onHelp();
                } else if (v == 'group') {
                  onNewGroup();
                } else if (v == 'network') {
                  onStartNetwork();
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'group', child: Text('New group')),
                PopupMenuItem(value: 'network', child: Text('Start a network')),
                PopupMenuItem(value: 'name', child: Text('Profile')),
                PopupMenuItem(value: 'help', child: Text('Connection help')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  final Conversation conversation;
  final bool online;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _ConversationTile({required this.conversation, required this.online, required this.onTap, required this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    final last = conversation.messages.isEmpty ? null : conversation.messages.last;
    final unread = conversation.unread;

    final Widget preview;
    if (last != null) {
      final body = last.isImage ? (last.text.isEmpty ? 'Photo' : last.text) : last.text;
      final text = conversation.isGroup && !last.fromMe ? '${last.senderAlias ?? 'Member'}: $body' : body;
      preview = Row(
        children: [
          if (last.fromMe) ...[StatusTicks(status: last.status, size: 16), const SizedBox(width: 3)],
          if (last.isImage) ...[Icon(Icons.photo_camera, size: 16, color: style.meta), const SizedBox(width: 3)],
          Expanded(
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: style.meta)),
          ),
        ],
      );
    } else {
      preview = Text(
        conversation.isGroup ? '${conversation.members.length} members · say hi' : (online ? 'On this Wi-Fi · say hi' : 'No messages yet'),
        style: TextStyle(color: style.meta),
      );
    }

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            conversation.isGroup
                ? CircleAvatar(radius: 26, backgroundColor: avatarColor(conversation.peerId), child: const Icon(Icons.group, color: Colors.white))
                : ContactAvatar(id: conversation.peerId, name: conversation.peerAlias, radius: 26, online: online),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          conversation.peerAlias,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (conversation.verified) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.verified_user, size: 15, color: ChatStyle.brand),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  preview,
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (last != null)
                  Text(
                    chatListTime(last.sentAt),
                    style: TextStyle(
                      fontSize: 12,
                      color: unread > 0 ? ChatStyle.brand : style.meta,
                      fontWeight: unread > 0 ? FontWeight.w600 : null,
                    ),
                  ),
                const SizedBox(height: 6),
                if (unread > 0)
                  Container(
                    constraints: const BoxConstraints(minWidth: 20),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: ChatStyle.brand, borderRadius: BorderRadius.circular(10)),
                    child: Text(
                      '$unread',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  )
                else
                  const SizedBox(height: 18),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Clock while sending, double grey when delivered, double blue when read.
class StatusTicks extends StatelessWidget {
  final ChatMessageStatus status;
  final double size;

  const StatusTicks({required this.status, this.size = 16, super.key});

  @override
  Widget build(BuildContext context) {
    final meta = ChatStyle.of(context).meta;
    return switch (status) {
      ChatMessageStatus.sending => Icon(Icons.schedule, size: size - 2, color: meta),
      ChatMessageStatus.delivered => Icon(Icons.done_all, size: size, color: meta),
      ChatMessageStatus.read => Icon(Icons.done_all, size: size, color: ChatStyle.readTick),
      ChatMessageStatus.failed => Icon(Icons.error_outline, size: size - 2, color: Theme.of(context).colorScheme.error),
      ChatMessageStatus.received => const SizedBox.shrink(),
    };
  }
}

class _EmptyState extends StatelessWidget {
  final int nearbyCount;
  final VoidCallback onStart;
  final VoidCallback onHelp;
  final VoidCallback onStartNetwork;

  const _EmptyState({required this.nearbyCount, required this.onStart, required this.onHelp, required this.onStartNetwork});

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 64, 32, 32),
      children: [
        const Icon(Icons.forum_outlined, size: 88, color: ChatStyle.brand),
        const SizedBox(height: 20),
        const Text('Chat without internet', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
        const SizedBox(height: 10),
        Text(
          'Install Offgrid on each phone and connect them to the same Wi-Fi or router. No internet, SIM card, '
          'phone number or account needed. Works at home, at camp, on a job site or around the hotel.',
          textAlign: TextAlign.center,
          style: TextStyle(color: style.meta, height: 1.4),
        ),
        const SizedBox(height: 24),
        Center(
          child: FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: ChatStyle.brand, foregroundColor: Colors.white),
            onPressed: onStart,
            icon: const Icon(Icons.add_comment),
            label: Text(nearbyCount == 0 ? 'Start a chat' : 'Start a chat ($nearbyCount nearby)'),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: OutlinedButton.icon(
            onPressed: onStartNetwork,
            icon: const Icon(Icons.wifi_tethering),
            label: const Text('No Wi-Fi? Start a network'),
          ),
        ),
        Center(
          child: TextButton.icon(onPressed: onHelp, icon: const Icon(Icons.help_outline), label: const Text('Can\'t find each other?')),
        ),
        const SizedBox(height: 24),
        const _EncryptionFooter(),
      ],
    );
  }
}

class _EncryptionFooter extends StatelessWidget {
  const _EncryptionFooter();

  @override
  Widget build(BuildContext context) {
    final meta = ChatStyle.of(context).meta;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.lock, size: 13, color: meta),
          const SizedBox(width: 4),
          Flexible(child: Text('Your messages are end-to-end encrypted', style: TextStyle(fontSize: 12, color: meta))),
        ],
      ),
    );
  }
}

class _NewChatSheet extends StatelessWidget {
  final void Function(NearbyPeer) onPick;
  final Future<void> Function() onRefresh;
  final VoidCallback onHelp;
  final VoidCallback onNewGroup;

  const _NewChatSheet({required this.onPick, required this.onRefresh, required this.onHelp, required this.onNewGroup});

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    final chat = context.watch(chatProvider);
    final peers = chat.nearby.values.where((p) => chat.isOnline(p.id)).toList()..sort((a, b) => a.alias.compareTo(b.alias));

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
              child: Row(
                children: [
                  const Expanded(child: Text('New chat', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600))),
                  IconButton(tooltip: 'Look again', onPressed: onRefresh, icon: const Icon(Icons.refresh)),
                ],
              ),
            ),
            ListTile(
              leading: const CircleAvatar(backgroundColor: ChatStyle.brand, child: Icon(Icons.group_add, color: Colors.white)),
              title: const Text('New group', style: TextStyle(fontWeight: FontWeight.w600)),
              onTap: onNewGroup,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: Text('People on this network', style: TextStyle(color: style.meta)),
            ),
            if (peers.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                child: Text(
                  'Nobody found yet. Open Offgrid on the other device, make sure it\'s on the same Wi-Fi, then tap refresh.',
                  style: TextStyle(color: style.meta, height: 1.4),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final p in peers)
                      ListTile(
                        leading: ContactAvatar(id: p.id, name: p.alias, online: true),
                        title: Text(p.alias, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(p.isMobile ? 'Phone or tablet' : 'Computer'),
                        onTap: () => onPick(p),
                      ),
                  ],
                ),
              ),
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.lan_outlined)),
              title: const Text('Connect by IP address'),
              subtitle: const Text('If a device doesn\'t show up here'),
              onTap: onHelp,
            ),
          ],
        ),
      ),
    );
  }
}


/// iPhone apps can't receive in the background, so say so plainly (App Review expects this to be clear).
class _IosNotice extends StatelessWidget {
  final VoidCallback onDismiss;

  const _IosNotice({required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    return Material(
      color: style.notice,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
        child: Row(
          children: [
            Icon(Icons.info_outline, size: 18, color: style.noticeText),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'On iPhone, Offgrid receives messages while it\'s open. Messages sent while it was closed arrive when you open it.',
                style: TextStyle(fontSize: 12.5, color: style.noticeText, height: 1.3),
              ),
            ),
            IconButton(tooltip: 'Got it', onPressed: onDismiss, icon: Icon(Icons.close, size: 18, color: style.noticeText)),
          ],
        ),
      ),
    );
  }
}
