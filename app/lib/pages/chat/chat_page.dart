import 'package:flutter/material.dart';
import 'package:localsend_app/chat/chat_models.dart';
import 'package:localsend_app/chat/chat_provider.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// One conversation with one family device.
class ChatPage extends StatefulWidget {
  final String peerFingerprint;
  final String peerAlias;

  /// The device as currently discovered, if it is nearby right now.
  final Device? device;

  const ChatPage({required this.peerFingerprint, required this.peerAlias, this.device, super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with Refena {
  final _controller = TextEditingController();
  final _scroll = ScrollController();

  String? get _host => widget.device == null ? null : hostOf(widget.device!);

  @override
  void initState() {
    super.initState();
    ensureRef((ref) => ref.notifier(chatProvider).markRead(widget.peerFingerprint));
  }

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text;
    if (text.trim().isEmpty) {
      return;
    }
    _controller.clear();
    await ref
        .notifier(chatProvider)
        .send(peerFingerprint: widget.peerFingerprint, peerAlias: widget.peerAlias, host: _host, text: text);
  }

  @override
  Widget build(BuildContext context) {
    final conversation = context.watch(chatProvider).conversations[widget.peerFingerprint];
    final messages = conversation?.messages ?? const <ChatMessage>[];

    // Keep the conversation marked as read while it is open.
    if ((conversation?.unread ?? 0) > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.notifier(chatProvider).markRead(widget.peerFingerprint));
    }

    return Scaffold(
      appBar: AppBar(title: Text(conversation?.peerAlias ?? widget.peerAlias)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: messages.isEmpty
                  ? const Center(child: Text('Say hi! Messages stay on your home network.'))
                  : ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.all(12),
                      itemCount: messages.length,
                      itemBuilder: (context, index) {
                        final message = messages[messages.length - 1 - index];
                        return _Bubble(
                          message: message,
                          onRetry: () => ref.notifier(chatProvider).retry(widget.peerFingerprint, message.id, host: _host),
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(hintText: 'Message', border: OutlineInputBorder()),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(onPressed: _send, icon: const Icon(Icons.send)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final ChatMessage message;
  final VoidCallback onRetry;

  const _Bubble({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mine = message.fromMe;
    final time = TimeOfDay.fromDateTime(message.sentAt).format(context);

    final statusText = switch (message.status) {
      ChatMessageStatus.sending => 'Sending…',
      ChatMessageStatus.sent => time,
      ChatMessageStatus.failed => 'Not delivered · tap to retry',
      ChatMessageStatus.received => time,
    };

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onTap: message.status == ChatMessageStatus.failed ? onRetry : null,
        child: Container(
          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: mine ? scheme.primaryContainer : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              Text(message.text, style: TextStyle(color: mine ? scheme.onPrimaryContainer : scheme.onSurface)),
              const SizedBox(height: 2),
              Text(
                statusText,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: message.status == ChatMessageStatus.failed ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
