import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:localsend_app/chat/chat_models.dart';
import 'package:localsend_app/chat/chat_provider.dart';
import 'package:localsend_app/pages/chat/chat_style.dart';
import 'package:localsend_app/pages/chat/chat_tab.dart' show StatusTicks;
import 'package:localsend_app/pages/chat/contact_info_page.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// One conversation, laid out like a WhatsApp chat.
class ChatPage extends StatefulWidget {
  final String peerId;

  const ChatPage({required this.peerId, super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with Refena {
  final _controller = TextEditingController();
  bool _hasText = false;
  int _lastReceivedCount = -1;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final has = _controller.text.trim().isNotEmpty;
      if (has != _hasText) {
        setState(() => _hasText = has);
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text;
    if (text.trim().isEmpty) {
      return;
    }
    _controller.clear();
    await ref.notifier(chatProvider).sendText(widget.peerId, text);
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final file = await ImagePicker().pickImage(source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 80);
      if (file == null) {
        return;
      }
      final bytes = await file.readAsBytes();
      await ref.notifier(chatProvider).sendImage(widget.peerId, bytes, caption: _controller.text);
      _controller.clear();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not attach photo: $e')));
      }
    }
  }

  void _showAttachMenu() {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const CircleAvatar(backgroundColor: Color(0xFFBF59CF), child: Icon(Icons.photo, color: Colors.white)),
              title: const Text('Gallery'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _pickPhoto(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const CircleAvatar(backgroundColor: Color(0xFFFF2E74), child: Icon(Icons.photo_camera, color: Colors.white)),
              title: const Text('Camera'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _pickPhoto(ImageSource.camera);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _openInfo() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ContactInfoPage(peerId: widget.peerId)));
  }

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    final chat = context.watch(chatProvider);
    final conversation = chat.conversations[widget.peerId];

    if (conversation == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('This chat was deleted.')));
    }

    final online = chat.isOnline(widget.peerId);
    final messages = conversation.messages;

    // Send blue ticks for messages we can now see.
    final receivedCount = messages.where((m) => !m.fromMe).length;
    if (receivedCount != _lastReceivedCount || conversation.unread > 0) {
      _lastReceivedCount = receivedCount;
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.notifier(chatProvider).sendReadReceipts(widget.peerId));
    }

    // Newest first, because the list is reversed (sticks to the bottom).
    final items = <Object>[];
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      items.add(m);
      final older = i > 0 ? messages[i - 1] : null;
      if (older == null || !_sameDay(older.sentAt, m.sentAt)) {
        items.add(_DayMarker(m.sentAt));
      }
    }
    items.add(const _EncryptionNoticeMarker());

    return Scaffold(
      backgroundColor: style.wallpaper,
      appBar: AppBar(
        backgroundColor: style.appBar,
        foregroundColor: style.onAppBar,
        titleSpacing: 0,
        title: InkWell(
          onTap: _openInfo,
          child: Row(
            children: [
              ContactAvatar(id: conversation.peerId, name: conversation.peerAlias, radius: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(conversation.peerAlias, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)),
                    Text(
                      online ? 'online' : 'not on this Wi-Fi',
                      style: TextStyle(fontSize: 12.5, color: style.onAppBar.withValues(alpha: 0.8)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [IconButton(tooltip: 'Contact info', onPressed: _openInfo, icon: const Icon(Icons.info_outline))],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView.builder(
                reverse: true,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  if (item is _DayMarker) {
                    return _DayChip(label: dayLabel(item.day));
                  }
                  if (item is _EncryptionNoticeMarker) {
                    return _EncryptionNotice(onTap: _openInfo);
                  }
                  final message = item as ChatMessage;
                  return _Bubble(
                    message: message,
                    onRetry: () => ref.notifier(chatProvider).retry(widget.peerId, message.id),
                  );
                },
              ),
            ),
            if (!online && messages.any((m) => m.status == ChatMessageStatus.failed))
              Container(
                width: double.infinity,
                color: style.notice,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Text(
                  '${conversation.peerAlias} isn\'t on this Wi-Fi right now. Waiting messages send automatically when they\'re back.',
                  style: TextStyle(fontSize: 12.5, color: style.noticeText),
                ),
              ),
            _InputBar(controller: _controller, hasText: _hasText, onSend: _send, onAttach: _showAttachMenu, style: style),
          ],
        ),
      ),
    );
  }
}

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

class _DayMarker {
  final DateTime day;

  const _DayMarker(this.day);
}

class _EncryptionNoticeMarker {
  const _EncryptionNoticeMarker();
}

class _DayChip extends StatelessWidget {
  final String label;

  const _DayChip({required this.label});

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(color: style.incoming, borderRadius: BorderRadius.circular(8)),
        child: Text(label, style: TextStyle(fontSize: 12.5, color: style.meta)),
      ),
    );
  }
}

class _EncryptionNotice extends StatelessWidget {
  final VoidCallback onTap;

  const _EncryptionNotice({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    return Center(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.fromLTRB(24, 8, 24, 12),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(color: style.notice, borderRadius: BorderRadius.circular(8)),
          child: Text.rich(
            TextSpan(
              children: [
                WidgetSpan(child: Icon(Icons.lock, size: 13, color: style.noticeText)),
                TextSpan(
                  text: ' Messages are end-to-end encrypted. No one outside this chat, not even other devices on your Wi-Fi, can read them. Tap to verify.',
                  style: TextStyle(color: style.noticeText, fontSize: 12.5, height: 1.35),
                ),
              ],
            ),
            textAlign: TextAlign.center,
          ),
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
    final style = ChatStyle.of(context);
    final mine = message.fromMe;
    final failed = message.status == ChatMessageStatus.failed;

    final meta = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(bubbleTime(message.sentAt), style: TextStyle(fontSize: 11, color: style.meta)),
        if (mine) ...[const SizedBox(width: 3), StatusTicks(status: message.status, size: 15)],
      ],
    );

    final content = <Widget>[
      if (message.imagePath != null)
        GestureDetector(
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _PhotoViewer(path: message.imagePath!))),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(
              File(message.imagePath!),
              width: 240,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                width: 240,
                height: 120,
                color: style.meta.withValues(alpha: 0.2),
                child: const Icon(Icons.broken_image),
              ),
            ),
          ),
        ),
      if (message.text.isNotEmpty)
        Padding(
          padding: EdgeInsets.only(top: message.imagePath != null ? 6 : 0),
          child: Text(message.text, style: TextStyle(fontSize: 15.5, color: style.bubbleText, height: 1.3)),
        ),
      const SizedBox(height: 2),
      Align(alignment: Alignment.bottomRight, widthFactor: 1, child: meta),
    ];

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onTap: failed ? onRetry : null,
        child: Column(
          crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Container(
              constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
              margin: EdgeInsets.only(top: 2, bottom: 2, left: mine ? 48 : 0, right: mine ? 0 : 48),
              padding: EdgeInsets.fromLTRB(message.imagePath != null ? 4 : 9, message.imagePath != null ? 4 : 6, 9, 5),
              decoration: BoxDecoration(
                color: mine ? style.outgoing : style.incoming,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(mine ? 10 : 2),
                  topRight: Radius.circular(mine ? 2 : 10),
                  bottomLeft: const Radius.circular(10),
                  bottomRight: const Radius.circular(10),
                ),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 1, offset: const Offset(0, 1))],
              ),
              child: IntrinsicWidth(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: content),
              ),
            ),
            if (failed)
              Padding(
                padding: const EdgeInsets.only(bottom: 4, right: 4),
                child: Text('Not delivered · tap to retry', style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
      ),
    );
  }
}

class _InputBar extends StatelessWidget {
  final TextEditingController controller;
  final bool hasText;
  final VoidCallback onSend;
  final VoidCallback onAttach;
  final ChatStyle style;

  const _InputBar({required this.controller, required this.hasText, required this.onSend, required this.onAttach, required this.style});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(color: style.inputBar, borderRadius: BorderRadius.circular(24)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const SizedBox(width: 14),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      minLines: 1,
                      maxLines: 6,
                      textCapitalization: TextCapitalization.sentences,
                      style: TextStyle(color: style.bubbleText, fontSize: 16),
                      decoration: InputDecoration(
                        hintText: 'Message',
                        hintStyle: TextStyle(color: style.meta),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        contentPadding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                  IconButton(tooltip: 'Attach photo', onPressed: onAttach, icon: Icon(Icons.attach_file, color: style.meta)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 48,
            height: 48,
            child: FloatingActionButton(
              heroTag: null,
              elevation: 0,
              backgroundColor: ChatStyle.brand,
              foregroundColor: Colors.white,
              onPressed: hasText ? onSend : onAttach,
              child: Icon(hasText ? Icons.send : Icons.photo_camera),
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoViewer extends StatelessWidget {
  final String path;

  const _PhotoViewer({required this.path});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
      body: Center(child: InteractiveViewer(child: Image.file(File(path)))),
    );
  }
}
