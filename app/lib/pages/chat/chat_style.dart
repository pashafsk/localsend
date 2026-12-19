import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localsend_app/chat/chat_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Colors and small helpers shared by the Offgrid screens.
class ChatStyle {
  final bool dark;

  ChatStyle.of(BuildContext context) : dark = Theme.of(context).brightness == Brightness.dark;

  static const brand = Color(0xFF00A884);
  static const brandDark = Color(0xFF008069);
  static const readTick = Color(0xFF53BDEB);

  Color get appBar => dark ? const Color(0xFF1F2C34) : brandDark;
  Color get onAppBar => dark ? const Color(0xFFE9EDEF) : Colors.white;
  Color get wallpaper => dark ? const Color(0xFF0B141A) : const Color(0xFFEFEAE2);
  Color get outgoing => dark ? const Color(0xFF005C4B) : const Color(0xFFD9FDD3);
  Color get incoming => dark ? const Color(0xFF202C33) : Colors.white;
  Color get bubbleText => dark ? const Color(0xFFE9EDEF) : const Color(0xFF111B21);
  Color get meta => dark ? const Color(0xFF8696A0) : const Color(0xFF667781);
  Color get notice => dark ? const Color(0xFF182229) : const Color(0xFFFFEECD);
  Color get noticeText => dark ? const Color(0xFFFFD279) : const Color(0xFF54656F);
  Color get inputBar => dark ? const Color(0xFF1F2C34) : Colors.white;
}

/// A stable color per contact, like WhatsApp group member colors.
Color avatarColor(String id) {
  const palette = [
    Color(0xFF00A884),
    Color(0xFF53BDEB),
    Color(0xFFFF7A59),
    Color(0xFFA57AE8),
    Color(0xFFFFBC38),
    Color(0xFFE26AB6),
    Color(0xFF34B7F1),
    Color(0xFF7DAA3A),
  ];
  final hash = id.codeUnits.fold<int>(0, (h, c) => (h * 31 + c) & 0x7fffffff);
  return palette[hash % palette.length];
}

String initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) {
    return '?';
  }
  if (parts.length == 1) {
    return parts.first.characters.first.toUpperCase();
  }
  return (parts[0].characters.first + parts[1].characters.first).toUpperCase();
}

class ContactAvatar extends StatelessWidget {
  final String id;
  final String name;
  final double radius;
  final bool online;

  const ContactAvatar({required this.id, required this.name, this.radius = 24, this.online = false, super.key});

  @override
  Widget build(BuildContext context) {
    final chat = context.watch(chatProvider);
    final photo = id == chat.myId ? chat.myAvatarPath : chat.avatars[id];
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CircleAvatar(
          radius: radius,
          backgroundColor: avatarColor(id),
          backgroundImage: photo != null ? FileImage(File(photo)) : null,
          child: photo != null
              ? null
              : Text(
                  initialsOf(name),
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: radius * 0.75),
                ),
        ),
        if (online)
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: radius * 0.55,
              height: radius * 0.55,
              decoration: BoxDecoration(
                color: ChatStyle.brand,
                shape: BoxShape.circle,
                border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2),
              ),
            ),
          ),
      ],
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// "14:05" today, "Yesterday", weekday this week, else "18/12/26".
String chatListTime(DateTime t) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) {
    return '${_two(t.hour)}:${_two(t.minute)}';
  }
  if (diff == 1) {
    return 'Yesterday';
  }
  if (diff < 7) {
    const names = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    return names[t.weekday - 1];
  }
  return '${_two(t.day)}/${_two(t.month)}/${_two(t.year % 100)}';
}

String bubbleTime(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

/// Day separator label inside a chat: "Today", "Yesterday", or a date.
String dayLabel(DateTime t) {
  final now = DateTime.now();
  final diff = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (diff == 0) {
    return 'Today';
  }
  if (diff == 1) {
    return 'Yesterday';
  }
  const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  return '${t.day} ${months[t.month - 1]} ${t.year}';
}
