import 'package:flutter/material.dart';

/// Offgrid logo (the class keeps its original name so existing screens need no changes).
class LocalSendLogo extends StatelessWidget {
  final bool withText;

  const LocalSendLogo({required this.withText});

  @override
  Widget build(BuildContext context) {
    final logo = Container(
      width: 160,
      height: 160,
      decoration: const BoxDecoration(color: Color(0xFF00A884), shape: BoxShape.circle),
      child: const Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.chat_bubble, size: 84, color: Colors.white),
          Positioned(top: 30, right: 30, child: Icon(Icons.wifi_tethering, size: 34, color: Colors.white)),
        ],
      ),
    );

    if (!withText) {
      return logo;
    }
    return Column(
      children: [
        logo,
        const SizedBox(height: 12),
        const Text('Offgrid', style: TextStyle(fontSize: 36, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
        const SizedBox(height: 4),
        Text(
          'Based on LocalSend (Apache 2.0)',
          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
