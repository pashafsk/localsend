import 'package:flutter/material.dart';
import 'package:localsend_app/chat/chat_provider.dart';
import 'package:localsend_app/pages/chat/chat_page.dart';
import 'package:localsend_app/pages/chat/chat_style.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Shows why two devices can't find each other, and lets the user connect by IP.
class ConnectionHelpPage extends StatefulWidget {
  const ConnectionHelpPage({super.key});

  @override
  State<ConnectionHelpPage> createState() => _ConnectionHelpPageState();
}

class _ConnectionHelpPageState extends State<ConnectionHelpPage> with Refena {
  final _ipController = TextEditingController();
  final _results = <String, String>{}; // peer id -> result
  List<String> _myIps = const [];
  bool _checking = false;
  bool _connecting = false;
  String? _connectError;

  @override
  void initState() {
    super.initState();
    ensureRef((ref) => _check());
  }

  @override
  void dispose() {
    _ipController.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking) {
      return;
    }
    setState(() {
      _checking = true;
      _results.clear();
    });
    await ref.notifier(chatProvider).start();
    final ips = await ref.notifier(chatProvider).localAddresses();
    if (mounted) {
      setState(() => _myIps = ips);
    }
    await ref.notifier(chatProvider).discover();
    // Re-check everyone we know about and record why any of them fail.
    final peers = ref.read(chatProvider).nearby.values.toList();
    await Future.wait(
      peers.map((p) async {
        final problem = await ref.notifier(chatProvider).probe(p.host);
        if (mounted) {
          setState(() => _results[p.id] = problem ?? 'OK');
        }
      }),
    );
    if (mounted) {
      setState(() => _checking = false);
    }
  }

  Future<void> _connect() async {
    final host = _ipController.text.trim();
    if (host.isEmpty) {
      return;
    }
    setState(() {
      _connecting = true;
      _connectError = null;
    });
    try {
      final peer = await ref.notifier(chatProvider).connectByAddress(host);
      if (!mounted) {
        return;
      }
      await Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChatPage(peerId: peer.id)));
    } catch (e) {
      if (mounted) {
        setState(() => _connectError = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _connecting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    final chat = context.watch(chatProvider);
    final myIps = _myIps;
    final startError = ref.notifier(chatProvider).startError;
    final found = chat.nearby.values.toList()..sort((a, b) => a.alias.compareTo(b.alias));

    Widget status(bool ok, String title, String subtitle) => ListTile(
      leading: Icon(ok ? Icons.check_circle : Icons.error, color: ok ? ChatStyle.brand : Theme.of(context).colorScheme.error),
      title: Text(title),
      subtitle: Text(subtitle),
    );

    return Scaffold(
      appBar: AppBar(
        backgroundColor: style.appBar,
        foregroundColor: style.onAppBar,
        title: const Text('Connection help'),
        actions: [
          IconButton(
            tooltip: 'Check again',
            onPressed: _checking ? null : _check,
            icon: _checking
                ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: style.onAppBar))
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          const _Section('This device'),
          status(
            chat.serverRunning,
            chat.serverRunning ? 'Ready to receive messages' : 'Not receiving messages',
            chat.serverRunning ? 'Listening on port $familyChatPort' : (startError ?? 'Starting…'),
          ),
          ListTile(
            leading: const Icon(Icons.wifi),
            title: Text(myIps.isEmpty ? 'No Wi-Fi address found' : 'IP address: ${myIps.join(', ')}'),
            subtitle: const Text('Type this on the other device under "Connect by IP address" if they can\'t find each other.'),
          ),
          const _Section('Family Chat devices found'),
          if (found.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                _checking
                    ? 'Looking…'
                    : 'None found yet. Check that both are on the same Wi-Fi (not a guest network), that Family Chat is open on both, '
                          'and that "Nearby devices" permission is allowed in Android Settings → Apps → Family Chat → Permissions. '
                          'You can also connect by IP address below.',
                style: TextStyle(color: style.meta, height: 1.4),
              ),
            ),
          for (final d in found)
            Builder(
              builder: (context) {
                final host = d.host;
                final result = _results[d.id] ?? (chat.isOnline(d.id) ? 'OK' : null);
                final ok = result == 'OK';
                return ListTile(
                  leading: Icon(
                    result == null ? Icons.hourglass_empty : (ok ? Icons.check_circle : Icons.error),
                    color: result == null ? style.meta : (ok ? ChatStyle.brand : Theme.of(context).colorScheme.error),
                  ),
                  title: Text('${d.alias}  ($host)'),
                  subtitle: Text(result == null ? 'Checking…' : (ok ? 'Family Chat is reachable' : result)),
                );
              },
            ),
          const _Section('Connect by IP address'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'On the other device, open this screen and read its IP address, then type it here.',
              style: TextStyle(color: style.meta),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ipController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(hintText: 'e.g. 192.168.1.23', border: OutlineInputBorder()),
                    onSubmitted: (_) => _connect(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: ChatStyle.brand, foregroundColor: Colors.white),
                  onPressed: _connecting ? null : _connect,
                  child: _connecting
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('Connect'),
                ),
              ],
            ),
          ),
          if (_connectError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(_connectError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String text;

  const _Section(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(text, style: const TextStyle(color: ChatStyle.brand, fontWeight: FontWeight.w600)),
    );
  }
}
