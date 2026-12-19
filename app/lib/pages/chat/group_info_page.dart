import 'package:flutter/material.dart';
import 'package:localsend_app/chat/chat_provider.dart';
import 'package:localsend_app/pages/chat/chat_style.dart';
import 'package:localsend_app/pages/chat/new_group_page.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Group details: members, add people, leave.
class GroupInfoPage extends StatelessWidget {
  final String groupKey;

  const GroupInfoPage({required this.groupKey, super.key});

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    final chat = context.watch(chatProvider);
    final g = chat.conversations[groupKey];
    if (g == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('You left this group.')));
    }
    final members = [...g.members]..sort((a, b) => a.alias.compareTo(b.alias));

    return Scaffold(
      appBar: AppBar(backgroundColor: style.appBar, foregroundColor: style.onAppBar, title: const Text('Group info')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 24),
        children: [
          Center(
            child: CircleAvatar(
              radius: 52,
              backgroundColor: avatarColor(g.peerId),
              child: const Icon(Icons.group, size: 52, color: Colors.white),
            ),
          ),
          const SizedBox(height: 14),
          Center(child: Text(g.peerAlias, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600))),
          const SizedBox(height: 4),
          Center(child: Text('Group · ${g.members.length} members', style: TextStyle(color: style.meta))),
          const SizedBox(height: 20),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.lock_outline, color: ChatStyle.brand),
            title: const Text('End-to-end encrypted'),
            subtitle: const Text('Each message is encrypted separately for every member.'),
          ),
          const Divider(),
          ListTile(
            leading: const CircleAvatar(backgroundColor: ChatStyle.brand, child: Icon(Icons.person_add, color: Colors.white)),
            title: const Text('Add members'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NewGroupPage(addToGroup: groupKey))),
          ),
          for (final m in members)
            ListTile(
              leading: ContactAvatar(id: m.id, name: m.alias, online: m.id != chat.myId && chat.isOnline(m.id)),
              title: Text(m.id == chat.myId ? 'You' : m.alias, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(m.id == chat.myId ? 'This device' : (chat.isOnline(m.id) ? 'On this Wi-Fi' : 'Not nearby right now')),
            ),
          const Divider(),
          ListTile(
            leading: Icon(Icons.exit_to_app, color: Theme.of(context).colorScheme.error),
            title: Text('Leave group', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text('Leave "${g.peerAlias}"?'),
                  content: const Text('The group and its messages are removed from this device.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
                    FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Leave')),
                  ],
                ),
              );
              if (ok == true && context.mounted) {
                await context.ref.notifier(chatProvider).leaveGroup(groupKey);
                if (context.mounted) {
                  Navigator.of(context).popUntil((r) => r.isFirst);
                }
              }
            },
          ),
        ],
      ),
    );
  }
}
