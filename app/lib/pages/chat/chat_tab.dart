import 'package:flutter/material.dart';
import 'package:localsend_app/chat/chat_models.dart';
import 'package:localsend_app/chat/chat_provider.dart';
import 'package:localsend_app/pages/chat/chat_page.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/scan_facade.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Lists family devices on this Wi-Fi and existing chats.
class ChatTab extends StatefulWidget {
  const ChatTab({super.key});

  @override
  State<ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends State<ChatTab> with Refena {
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    ensureRef((ref) async {
      await ref.notifier(chatProvider).start();
      await _scan();
    });
  }

  Future<void> _scan() async {
    if (_scanning) {
      return;
    }
    setState(() => _scanning = true);
    try {
      await context.global.dispatchAsync(StartSmartScan());
    } catch (_) {
      // Scan errors are shown in LocalSend's discovery logs.
    }
    if (mounted) {
      setState(() => _scanning = false);
    }
  }

  void _open({required String fingerprint, required String alias, Device? device}) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ChatPage(peerFingerprint: fingerprint, peerAlias: alias, device: device)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch(chatProvider);
    final nearby = context.watch(nearbyDevicesProvider).allDevices.values.toList();
    final nearbyFingerprints = nearby.map((d) => d.fingerprint).toSet();

    final conversations = chat.conversations.values.toList()
      ..sort((a, b) => (b.lastActivity ?? DateTime(2000)).compareTo(a.lastActivity ?? DateTime(2000)));

    // Nearby devices without a chat yet, so they can be started from here.
    final newNearby = nearby.where((d) => !chat.conversations.containsKey(d.fingerprint)).toList();

    return RefreshIndicator(
      onRefresh: _scan,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(child: Text('Family Chat', style: Theme.of(context).textTheme.headlineSmall)),
                IconButton(
                  tooltip: 'Look for devices',
                  onPressed: _scanning ? null : _scan,
                  icon: _scanning
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
          if (!chat.serverRunning)
            const ListTile(
              leading: Icon(Icons.warning_amber),
              title: Text('Chat is not listening yet'),
              subtitle: Text('Others can\'t message this device until it starts. Try reopening the app.'),
            ),
          if (conversations.isNotEmpty) ...[
            const _SectionHeader('Chats'),
            for (final c in conversations)
              _ConversationTile(
                conversation: c,
                online: nearbyFingerprints.contains(c.peerFingerprint),
                onTap: () => _open(
                  fingerprint: c.peerFingerprint,
                  alias: c.peerAlias,
                  device: nearby.where((d) => d.fingerprint == c.peerFingerprint).firstOrNull,
                ),
              ),
          ],
          const _SectionHeader('On this Wi-Fi'),
          if (newNearby.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                conversations.isEmpty
                    ? 'No devices found yet. Open Family Chat on another phone or computer on the same Wi-Fi, then pull down to refresh.'
                    : 'Everyone nearby is already in your chats.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          for (final d in newNearby)
            ListTile(
              leading: CircleAvatar(child: Icon(d.deviceType == DeviceType.mobile ? Icons.smartphone : Icons.computer)),
              title: Text(d.alias),
              subtitle: Text(d.deviceModel ?? 'Nearby'),
              trailing: const Icon(Icons.chat_bubble_outline),
              onTap: () => _open(fingerprint: d.fingerprint, alias: d.alias, device: d),
            ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String text;

  const _SectionHeader(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  final Conversation conversation;
  final bool online;
  final VoidCallback onTap;

  const _ConversationTile({required this.conversation, required this.online, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final last = conversation.messages.isEmpty ? null : conversation.messages.last;
    return ListTile(
      leading: Stack(
        children: [
          CircleAvatar(child: Text(conversation.peerAlias.isEmpty ? '?' : conversation.peerAlias.characters.first.toUpperCase())),
          if (online)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: Colors.green,
                  shape: BoxShape.circle,
                  border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2),
                ),
              ),
            ),
        ],
      ),
      title: Text(conversation.peerAlias),
      subtitle: last == null ? null : Text('${last.fromMe ? 'You: ' : ''}${last.text}', maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: conversation.unread > 0 ? Badge(label: Text('${conversation.unread}')) : null,
      onTap: onTap,
    );
  }
}
