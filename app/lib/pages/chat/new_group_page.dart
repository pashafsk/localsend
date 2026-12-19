import 'package:flutter/material.dart';
import 'package:localsend_app/chat/chat_provider.dart';
import 'package:localsend_app/pages/chat/chat_page.dart';
import 'package:localsend_app/pages/chat/chat_style.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Creates a group, or with [addToGroup] adds people to an existing one.
class NewGroupPage extends StatefulWidget {
  final String? addToGroup;

  const NewGroupPage({this.addToGroup, super.key});

  @override
  State<NewGroupPage> createState() => _NewGroupPageState();
}

class _NewGroupPageState extends State<NewGroupPage> with Refena {
  final _name = TextEditingController();
  final _picked = <String>{};
  bool _busy = false;

  bool get _adding => widget.addToGroup != null;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _done() async {
    if (_picked.isEmpty || _busy) {
      return;
    }
    setState(() => _busy = true);
    final service = ref.notifier(chatProvider);
    if (_adding) {
      await service.addGroupMembers(widget.addToGroup!, _picked);
      if (mounted) {
        Navigator.of(context).pop();
      }
      return;
    }
    final key = await service.createGroup(_name.text, _picked);
    if (!mounted) {
      return;
    }
    if (key == null) {
      setState(() => _busy = false);
      return;
    }
    await Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChatPage(peerId: key)));
  }

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    final chat = context.watch(chatProvider);
    final existing = _adding ? (chat.conversations[widget.addToGroup!]?.members.map((m) => m.id).toSet() ?? <String>{}) : <String>{};
    final candidates = ref.notifier(chatProvider).groupCandidates.where((m) => !existing.contains(m.id)).toList();

    return Scaffold(
      appBar: AppBar(
        backgroundColor: style.appBar,
        foregroundColor: style.onAppBar,
        title: Text(_adding ? 'Add members' : 'New group'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _picked.isEmpty ? style.meta : ChatStyle.brand,
        foregroundColor: Colors.white,
        onPressed: _picked.isEmpty ? null : _done,
        icon: _busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.check),
        label: Text(_adding ? 'Add (${_picked.length})' : 'Create (${_picked.length})'),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 96),
        children: [
          if (!_adding)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Group name',
                  hintText: 'e.g. Family, Night shift, Campsite 4',
                  prefixIcon: Icon(Icons.group),
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('Choose people', style: TextStyle(color: ChatStyle.brand, fontWeight: FontWeight.w600)),
          ),
          if (candidates.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'No one to add yet. People appear here once you have chatted with them or they are on this Wi-Fi.',
                style: TextStyle(color: style.meta, height: 1.4),
              ),
            ),
          for (final m in candidates)
            CheckboxListTile(
              value: _picked.contains(m.id),
              activeColor: ChatStyle.brand,
              onChanged: (v) => setState(() => v == true ? _picked.add(m.id) : _picked.remove(m.id)),
              secondary: ContactAvatar(id: m.id, name: m.alias, online: chat.isOnline(m.id)),
              title: Text(m.alias, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(chat.isOnline(m.id) ? 'On this Wi-Fi' : 'Not nearby right now'),
            ),
        ],
      ),
    );
  }
}
