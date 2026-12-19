import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:localsend_app/chat/chat_models.dart';
import 'package:localsend_app/chat/chat_provider.dart';
import 'package:localsend_app/pages/chat/chat_style.dart';
import 'package:localsend_app/pages/chat/chat_tab.dart' show StatusTicks;
import 'package:localsend_app/pages/chat/contact_info_page.dart';
import 'package:localsend_app/pages/chat/group_info_page.dart';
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

  /// Ids of messages selected with a long-press.
  final _selected = <String>{};

  void _toggleSelect(String id) {
    setState(() {
      if (!_selected.remove(id)) {
        _selected.add(id);
      }
    });
  }

  Future<void> _copySelected(List<ChatMessage> messages) async {
    final text = messages.where((m) => _selected.contains(m.id) && m.text.isNotEmpty).map((m) => m.text).join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    setState(_selected.clear);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
    }
  }

  Future<void> _deleteSelected(List<ChatMessage> messages) async {
    final chosen = messages.where((m) => _selected.contains(m.id)).toList();
    if (chosen.isEmpty) {
      return;
    }
    // Like WhatsApp: "for everyone" only for your own messages that reached them.
    final canForEveryone = chosen.every((m) => m.fromMe && m.status != ChatMessageStatus.failed && m.status != ChatMessageStatus.sending);
    final count = chosen.length;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(count == 1 ? 'Delete message?' : 'Delete $count messages?'),
        actions: [
          if (canForEveryone) TextButton(onPressed: () => Navigator.of(context).pop('everyone'), child: const Text('Delete for everyone')),
          TextButton(onPressed: () => Navigator.of(context).pop('me'), child: const Text('Delete for me')),
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ],
      ),
    );
    if (choice == null) {
      return;
    }
    final ids = chosen.map((m) => m.id).toSet();
    setState(_selected.clear);
    final ok = await ref.notifier(chatProvider).deleteMessages(widget.peerId, ids, forEveryone: choice == 'everyone');
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Deleted here. The other device isn\'t reachable right now, so it still has the message.')),
      );
    }
  }

  Future<void> _clearChat() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear this chat?'),
        content: const Text('All messages and photos in this chat are removed from this device.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Clear chat')),
        ],
      ),
    );
    if (ok == true) {
      ref.notifier(chatProvider).clearChat(widget.peerId);
    }
  }

  ChatService? _service;

  @override
  void initState() {
    super.initState();
    ensureRef((ref) {
      _service = ref.notifier(chatProvider);
      _service!.openChatId = widget.peerId;
      _service!.cancelNotification(widget.peerId);
    });
    _controller.addListener(() {
      final has = _controller.text.trim().isNotEmpty;
      if (has != _hasText) {
        setState(() => _hasText = has);
      }
    });
  }

  @override
  void dispose() {
    if (_service?.openChatId == widget.peerId) {
      _service?.openChatId = null;
    }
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
    final isGroup = ref.read(chatProvider).conversations[widget.peerId]?.isGroup ?? false;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => isGroup ? GroupInfoPage(groupKey: widget.peerId) : ContactInfoPage(peerId: widget.peerId)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    final chat = context.watch(chatProvider);
    final conversation = chat.conversations[widget.peerId];

    if (conversation == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('This chat was deleted.')));
    }

    final isGroup = conversation.isGroup;
    final online = isGroup ? conversation.members.any((m) => m.id != chat.myId && chat.isOnline(m.id)) : chat.isOnline(widget.peerId);
    final messages = conversation.messages;
    final subtitle = isGroup
        ? conversation.members.map((m) => m.id == chat.myId ? 'You' : m.alias).join(', ')
        : (online ? 'online' : 'not on this Wi-Fi');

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

    final selecting = _selected.isNotEmpty;
    final selectionBar = AppBar(
      backgroundColor: style.appBar,
      foregroundColor: style.onAppBar,
      leading: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(_selected.clear)),
      title: Text('${_selected.length}'),
      actions: [
        if (messages.any((m) => _selected.contains(m.id) && m.text.isNotEmpty))
          IconButton(tooltip: 'Copy', icon: const Icon(Icons.copy), onPressed: () => _copySelected(messages)),
        IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline), onPressed: () => _deleteSelected(messages)),
      ],
    );

    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selecting) {
          setState(_selected.clear);
        }
      },
      child: Scaffold(
      backgroundColor: style.wallpaper,
      appBar: selecting ? selectionBar : AppBar(
        backgroundColor: style.appBar,
        foregroundColor: style.onAppBar,
        titleSpacing: 0,
        title: InkWell(
          onTap: _openInfo,
          child: Row(
            children: [
              isGroup
                  ? CircleAvatar(radius: 18, backgroundColor: avatarColor(conversation.peerId), child: const Icon(Icons.group, color: Colors.white, size: 20))
                  : ContactAvatar(id: conversation.peerId, name: conversation.peerAlias, radius: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(conversation.peerAlias, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: style.onAppBar.withValues(alpha: 0.8)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'info') {
                _openInfo();
              } else if (v == 'clear') {
                _clearChat();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'info', child: Text('Info')),
              PopupMenuItem(value: 'clear', child: Text('Clear chat')),
            ],
          ),
        ],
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
                    selected: _selected.contains(message.id),
                    onLongPress: () => _toggleSelect(message.id),
                    onTap: selecting
                        ? () => _toggleSelect(message.id)
                        : (message.status == ChatMessageStatus.failed ? () => ref.notifier(chatProvider).retry(widget.peerId, message.id) : null),
                    openPhotoOnTap: !selecting,
                    showSender: isGroup && !message.fromMe,
                  );
                },
              ),
            ),
            if (messages.any((m) => m.status == ChatMessageStatus.failed) && (isGroup || !online))
              Container(
                width: double.infinity,
                color: style.notice,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Text(
                  isGroup
                      ? 'Some members aren\'t on this Wi-Fi right now. Waiting messages send automatically when they\'re back.'
                      : '${conversation.peerAlias} isn\'t on this Wi-Fi right now. Waiting messages send automatically when they\'re back.',
                  style: TextStyle(fontSize: 12.5, color: style.noticeText),
                ),
              ),
            _InputBar(controller: _controller, hasText: _hasText, onSend: _send, onAttach: _showAttachMenu, style: style),
          ],
        ),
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
  final bool selected;
  final VoidCallback onLongPress;
  final VoidCallback? onTap;
  final bool openPhotoOnTap;
  final bool showSender;

  const _Bubble({
    required this.message,
    required this.selected,
    required this.onLongPress,
    required this.onTap,
    required this.openPhotoOnTap,
    required this.showSender,
  });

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
      if (showSender)
        Padding(
          padding: EdgeInsets.only(bottom: 2, left: message.imagePath != null ? 4 : 0),
          child: Text(
            message.senderAlias ?? 'Member',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: avatarColor(message.senderId ?? '')),
          ),
        ),
      if (message.imagePath != null)
        GestureDetector(
          onTap: openPhotoOnTap ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _PhotoViewer(path: message.imagePath!))) : onTap,
          onLongPress: onLongPress,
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

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        color: selected ? ChatStyle.brand.withValues(alpha: 0.22) : Colors.transparent,
        child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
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
                child: Text(message.pendingFor.isNotEmpty ? 'Not delivered to everyone yet · tap to retry' : 'Not delivered · tap to retry', style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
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
