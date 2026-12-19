import 'package:flutter/material.dart';
import 'package:localsend_app/chat/chat_provider.dart';
import 'package:localsend_app/pages/chat/chat_style.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Contact details and encryption verification ("safety number").
class ContactInfoPage extends StatefulWidget {
  final String peerId;

  const ContactInfoPage({required this.peerId, super.key});

  @override
  State<ContactInfoPage> createState() => _ContactInfoPageState();
}

class _ContactInfoPageState extends State<ContactInfoPage> with Refena {
  String? _safetyNumber;

  @override
  void initState() {
    super.initState();
    ensureRef((ref) async {
      final number = await ref.notifier(chatProvider).safetyNumberWith(widget.peerId);
      if (mounted) {
        setState(() => _safetyNumber = number);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    final chat = context.watch(chatProvider);
    final c = chat.conversations[widget.peerId];
    if (c == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('This chat was deleted.')));
    }
    final online = chat.isOnline(c.peerId);
    final groups = _safetyNumber?.split(' ') ?? const <String>[];

    return Scaffold(
      appBar: AppBar(backgroundColor: style.appBar, foregroundColor: style.onAppBar, title: const Text('Contact info')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 24),
        children: [
          Center(child: ContactAvatar(id: c.peerId, name: c.peerAlias, radius: 52)),
          const SizedBox(height: 14),
          Center(child: Text(c.peerAlias, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600))),
          const SizedBox(height: 4),
          if ((chat.abouts[c.peerId] ?? '').isNotEmpty) ...[
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(chat.abouts[c.peerId]!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
              ),
            ),
            const SizedBox(height: 4),
          ],
          Center(child: Text(online ? 'On this network now' : 'Not on this network right now', style: TextStyle(color: style.meta))),
          const SizedBox(height: 28),
          const Divider(),
          ListTile(
            leading: Icon(c.verified ? Icons.verified_user : Icons.lock_outline, color: ChatStyle.brand),
            title: Text(c.verified ? 'Verified' : 'Encrypted, not yet verified'),
            subtitle: const Text(
              'Messages and photos are end-to-end encrypted with keys that never leave your devices.',
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(
              'To be sure nobody is pretending to be ${c.peerAlias}, open this screen on both devices side by side. '
              'If the numbers match, tap "Mark as verified".',
              style: TextStyle(color: style.meta, height: 1.4),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 12),
            child: groups.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : GridView.count(
                    crossAxisCount: 4,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    childAspectRatio: 2.2,
                    children: [
                      for (final g in groups)
                        Center(
                          child: Text(
                            g,
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500, letterSpacing: 1, fontFeatures: [FontFeature.tabularFigures()]),
                          ),
                        ),
                    ],
                  ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: c.verified
                ? OutlinedButton.icon(
                    onPressed: () => ref.notifier(chatProvider).setVerified(c.peerId, false),
                    icon: const Icon(Icons.close),
                    label: const Text('Clear verification'),
                  )
                : FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: ChatStyle.brand, foregroundColor: Colors.white),
                    onPressed: () => ref.notifier(chatProvider).setVerified(c.peerId, true),
                    icon: const Icon(Icons.verified_user),
                    label: const Text('Mark as verified'),
                  ),
          ),
          const SizedBox(height: 24),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.fingerprint),
            title: const Text('Device key'),
            subtitle: Text(c.peerId, style: const TextStyle(letterSpacing: 0.5, fontFeatures: [FontFeature.tabularFigures()])),
          ),
        ],
      ),
    );
  }
}
