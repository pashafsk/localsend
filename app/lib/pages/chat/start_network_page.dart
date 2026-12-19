import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/pages/chat/chat_style.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channel = MethodChannel('org.localsend.localsend_app/localsend');
const _ssidKey = 'offgrid.hotspot.ssid';
const _passKey = 'offgrid.hotspot.password';

/// Guides someone through turning a phone (or router) into a private chat network,
/// and shows a QR code others scan to join the Wi-Fi.
class StartNetworkPage extends StatefulWidget {
  const StartNetworkPage({super.key});

  @override
  State<StartNetworkPage> createState() => _StartNetworkPageState();
}

class _StartNetworkPageState extends State<StartNetworkPage> {
  final _ssid = TextEditingController();
  final _password = TextEditingController();
  bool _showQr = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) {
        return;
      }
      setState(() {
        _ssid.text = prefs.getString(_ssidKey) ?? '';
        _password.text = prefs.getString(_passKey) ?? '';
        _showQr = _ssid.text.isNotEmpty;
      });
    });
  }

  @override
  void dispose() {
    _ssid.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _openHotspotSettings() async {
    var opened = false;
    if (Platform.isAndroid) {
      try {
        opened = await _channel.invokeMethod<bool>('openHotspotSettings') ?? false;
      } catch (_) {}
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Open Settings → Network → Hotspot & tethering on this phone.')),
      );
    }
  }

  Future<void> _makeQr() async {
    if (_ssid.text.trim().isEmpty) {
      return;
    }
    // Stored only on this device, so the QR can be shown again later.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ssidKey, _ssid.text.trim());
    await prefs.setString(_passKey, _password.text);
    setState(() => _showQr = true);
    FocusScope.of(context).unfocus();
  }

  /// Standard Wi-Fi QR format understood by Android and iPhone cameras.
  String get _wifiQr {
    String esc(String v) => v.replaceAllMapped(RegExp(r'([\\;,:"])'), (m) => '\\${m[1]}');
    final ssid = esc(_ssid.text.trim());
    final pass = _password.text;
    if (pass.isEmpty) {
      return 'WIFI:T:nopass;S:$ssid;;';
    }
    return 'WIFI:T:WPA;S:$ssid;P:${esc(pass)};;';
  }

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);

    Widget step(int n, String title, String body) => ListTile(
      leading: CircleAvatar(
        radius: 14,
        backgroundColor: ChatStyle.brand,
        child: Text('$n', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(body, style: const TextStyle(height: 1.35)),
    );

    Widget tip(IconData icon, String text) => ListTile(
      dense: true,
      leading: Icon(icon, color: style.meta),
      title: Text(text, style: const TextStyle(height: 1.35)),
    );

    return Scaffold(
      appBar: AppBar(backgroundColor: style.appBar, foregroundColor: style.onAppBar, title: const Text('Start a network')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              'No Wi-Fi around? Turn any phone into a private network. It works without a SIM card or mobile data, '
              'and messages stay on your network.',
              style: TextStyle(color: style.meta, height: 1.4),
            ),
          ),
          step(1, 'Turn on the hotspot', 'On one phone (a spare phone works great), switch on Mobile hotspot.'),
          Padding(
            padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _openHotspotSettings,
                icon: const Icon(Icons.wifi_tethering),
                label: const Text('Open hotspot settings'),
              ),
            ),
          ),
          step(2, 'Let everyone join', 'Others connect to that Wi-Fi. Make a QR code below so they can just scan it with their camera.'),
          step(3, 'Open Offgrid', 'Tap the + button: everyone on the network appears there. That\'s it.'),
          const Divider(height: 32),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('QR code to join the Wi-Fi', style: TextStyle(color: ChatStyle.brand, fontWeight: FontWeight.w600)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              controller: _ssid,
              decoration: const InputDecoration(labelText: 'Hotspot name', border: OutlineInputBorder(), prefixIcon: Icon(Icons.wifi)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Hotspot password (leave empty if none)',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.key),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: ChatStyle.brand, foregroundColor: Colors.white),
              onPressed: _makeQr,
              icon: const Icon(Icons.qr_code),
              label: const Text('Show QR code'),
            ),
          ),
          if (_showQr && _ssid.text.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                    child: SizedBox(
                      width: 220,
                      height: 220,
                      child: PrettyQrView.data(
                        data: _wifiQr,
                        errorCorrectLevel: QrErrorCorrectLevel.M,
                        decoration: PrettyQrDecoration(shape: PrettyQrSmoothSymbol(roundFactor: 0, color: Colors.black)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text('Scan with the phone camera to join "${_ssid.text.trim()}"', textAlign: TextAlign.center),
                ],
              ),
            ),
          const Divider(height: 32),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('Tips', style: TextStyle(color: ChatStyle.brand, fontWeight: FontWeight.w600)),
          ),
          tip(Icons.signal_wifi_statusbar_connected_no_internet_4, 'If a phone says "No internet", tap Stay connected / Keep Wi-Fi.'),
          tip(Icons.swap_horiz, 'Turn off "Switch to mobile data" so phones don\'t leave the hotspot.'),
          tip(Icons.timer_off_outlined, 'On the hotspot phone, turn off "Turn off hotspot automatically".'),
          tip(Icons.battery_charging_full, 'Keep the hotspot phone on a charger or power bank.'),
          tip(Icons.router_outlined, 'Bigger area (campground, hotel floor, job site)? A battery travel router reaches further.'),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
