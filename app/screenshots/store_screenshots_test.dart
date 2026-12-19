// Renders Offgrid's real screens with demo data for the App Store and Google Play.
//
// Run (CI does this):  flutter test screenshots/store_screenshots_test.dart --update-goldens
// Output:              screenshots/goldens/<device>/<nn_screen>.png
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:localsend_app/chat/chat_models.dart';
import 'package:localsend_app/chat/chat_provider.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/model/persistence/color_mode.dart';
import 'package:localsend_app/model/state/settings_state.dart';
import 'package:localsend_app/pages/chat/chat_page.dart';
import 'package:localsend_app/pages/chat/chat_style.dart';
import 'package:localsend_app/pages/chat/chat_tab.dart';
import 'package:localsend_app/pages/chat/contact_info_page.dart';
import 'package:localsend_app/pages/chat/profile_page.dart';
import 'package:localsend_app/pages/chat/start_network_page.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_isolates/isolate.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/model/discovery_event.dart';
import 'package:mockito/mockito.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/mocks.mocks.dart';

// ---------------------------------------------------------------------------
// Devices (logical size x pixel ratio = store pixel size)
// ---------------------------------------------------------------------------

class _Device {
  final String name;
  final Size size;
  final double ratio;
  final bool ios;

  const _Device(this.name, this.size, this.ratio, {required this.ios});
}

const _devices = [
  _Device('ios_6.9in_1320x2868', Size(440, 956), 3, ios: true),
  _Device('ios_ipad_13in_2064x2752', Size(1032, 1376), 2, ios: true),
  _Device('android_phone_1080x2400', Size(1080 / 2.625, 2400 / 2.625), 2.625, ios: false),
  _Device('android_tablet_1600x2560', Size(800, 1280), 2, ios: false),
];

// ---------------------------------------------------------------------------
// Demo data
// ---------------------------------------------------------------------------

const _me = 'me0000000000000000';
const _momId = '7a3f9c21e4b8d05f6a12';
final _myKey = base64Encode(List.filled(32, 7));
String _key(int n) => base64Encode(List.filled(32, n));

DateTime _today(int h, int m) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day, h, m);
}

DateTime _yesterday(int h, int m) => _today(h, m).subtract(const Duration(days: 1));

ChatMessage _in(String id, String text, DateTime at, {String? from, String? fromName, String? image}) => ChatMessage(
  id: id,
  fromMe: false,
  text: text,
  imagePath: image,
  sentAt: at,
  status: ChatMessageStatus.received,
  readAcked: true,
  senderId: from,
  senderAlias: fromName,
);

ChatMessage _out(String id, String text, DateTime at, {ChatMessageStatus status = ChatMessageStatus.read, String? image}) =>
    ChatMessage(id: id, fromMe: true, text: text, imagePath: image, sentAt: at, status: status);

GroupMember _member(String id, int key, String name) => GroupMember(id: id, publicKey: _key(key), alias: name);

ChatState _demoState(String photoPath) {
  final mom = Conversation(
    peerId: _momId,
    peerPublicKey: _key(1),
    peerAlias: 'Mom',
    lastHost: '192.168.43.12',
    verified: true,
    unread: 0,
    messages: [
      _in('m1', 'Are you two back from the lake yet?', _yesterday(18, 40)),
      _out('m2', 'Almost! Leo found a frog', _yesterday(18, 42)),
      _in('m3', 'Morning! Pancakes at the campfire in 20 minutes', _today(8, 5)),
      _out('m4', 'On our way. Look at this view from the ridge', _today(8, 9)),
      _out('m5', '', _today(8, 10), image: photoPath),
      _in('m6', 'Beautiful! No signal up there but this still works', _today(8, 12)),
      _out('m7', 'That\'s the point. Offgrid!', _today(8, 13)),
    ],
  );

  final camp = Conversation(
    peerId: 'g:campsite4',
    peerPublicKey: '',
    peerAlias: 'Campsite 4',
    lastHost: null,
    verified: false,
    unread: 3,
    isGroup: true,
    members: [
      _member(_me, 7, 'Sara'),
      _member('dad', 2, 'Dad'),
      _member('leo', 3, 'Leo'),
      _member('mia', 4, 'Aunt Mia'),
    ],
    messages: [
      _in('c0a', 'Tents are up! We\'re at the spot by the creek', _yesterday(17, 5), from: 'mia', fromName: 'Aunt Mia'),
      _out('c0b', 'Found it. Parking next to the blue van', _yesterday(17, 20), status: ChatMessageStatus.delivered),
      _in('c0c', 'Stars are amazing tonight', _yesterday(22, 48), from: 'leo', fromName: 'Leo'),
      _in('c1', 'Firewood run at 6. Who\'s in?', _today(16, 30), from: 'dad', fromName: 'Dad'),
      _out('c2', 'Me! I\'ll bring the wagon', _today(16, 32), status: ChatMessageStatus.delivered),
      _in('c3', 'Count me in too', _today(16, 33), from: 'leo', fromName: 'Leo'),
      _in('c4', 'I\'ll start the fire. Marshmallows are in the blue cooler', _today(16, 41), from: 'mia', fromName: 'Aunt Mia'),
      _in('c5', 'Meet at the trailhead sign', _today(16, 44), from: 'dad', fromName: 'Dad'),
    ],
  );

  final dad = Conversation(
    peerId: 'dad',
    peerPublicKey: _key(2),
    peerAlias: 'Dad',
    lastHost: '192.168.43.20',
    verified: true,
    unread: 1,
    messages: [_in('d1', 'Can you grab the lantern from the car?', _today(15, 2))],
  );

  final family = Conversation(
    peerId: 'g:family',
    peerPublicKey: '',
    peerAlias: 'Family',
    lastHost: null,
    verified: false,
    unread: 0,
    isGroup: true,
    members: [_member(_me, 7, 'Sara'), _member(_momId, 1, 'Mom'), _member('dad', 2, 'Dad'), _member('leo', 3, 'Leo')],
    messages: [_in('f1', 'Movie night tomorrow?', _yesterday(20, 15), from: 'leo', fromName: 'Leo')],
  );

  final desk = Conversation(
    peerId: 'desk',
    peerPublicKey: _key(5),
    peerAlias: 'Front Desk',
    lastHost: '10.0.0.4',
    verified: false,
    unread: 0,
    messages: [_out('h1', 'Room 214 checked out, ready for housekeeping', _yesterday(11, 20))],
  );

  final now = DateTime.now();
  NearbyPeer peer(String id, int key, String name) =>
      NearbyPeer(id: id, publicKey: _key(key), alias: name, host: '192.168.43.$key', isMobile: true, seenAt: now);

  return ChatState(
    conversations: {for (final c in [mom, camp, dad, family, desk]) c.peerId: c},
    nearby: {_momId: peer(_momId, 1, 'Mom'), 'dad': peer('dad', 2, 'Dad'), 'leo': peer('leo', 3, 'Leo')},
    myId: _me,
    myPublicKey: _myKey,
    serverRunning: true,
    abouts: const {_momId: 'Camp kitchen manager'},
    myAbout: 'Trail scout',
    profileDone: true,
  );
}

/// A chat service with demo data that never touches the network.
class _DemoChatService extends ChatService {
  final ChatState demo;

  _DemoChatService(this.demo);

  @override
  ChatState init() => demo;

  @override
  Future<void> start() async {}

  @override
  Future<void> discover({bool full = true}) async {}

  @override
  Future<void> resolveDevices(Iterable<Device> devices) async {}

  @override
  Future<void> sendReadReceipts(String peerId) async {}

  @override
  Future<String?> safetyNumberWith(String peerId) async => '3051 7742 0918 6623 4410 9087 2236 5174';
}

class _Settings extends Fake implements SettingsState {
  @override
  String get alias => 'Sara';

  @override
  bool get https => false;
}

class _TestSettingsService extends SettingsService {
  _TestSettingsService(super.persistence);

  @override
  SettingsState init() => _Settings();
}

class _SyncState extends Fake implements SyncState {}

// ---------------------------------------------------------------------------
// Fonts and demo photo
// ---------------------------------------------------------------------------

Future<void> _loadFonts() async {
  Future<ByteData> bytes(String path) async => ByteData.view(Uint8List.fromList(await File(path).readAsBytes()).buffer);

  final candidates = <String>[];
  for (final dir in ['/usr/share/fonts', '/usr/local/share/fonts']) {
    final d = Directory(dir);
    if (d.existsSync()) {
      candidates.addAll(d.listSync(recursive: true).whereType<File>().map((f) => f.path));
    }
  }
  String? find(String name) => candidates.where((p) => p.endsWith('/$name')).firstOrNull;

  final roboto = FontLoader('Roboto');
  var any = false;
  for (final name in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']) {
    final path = find(name);
    if (path != null) {
      roboto.addFont(bytes(path));
      any = true;
    }
  }
  if (!any) {
    final fallback = find('DejaVuSans.ttf');
    if (fallback != null) {
      roboto.addFont(bytes(fallback));
    }
  }
  await roboto.load();

  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) {
    final icons = File('$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) {
      final loader = FontLoader('MaterialIcons')..addFont(bytes(icons.path));
      await loader.load();
    }
  }
}

/// A simple illustrated "view from the ridge" so the chat shows a photo message.
String _makeDemoPhoto() {
  const w = 900;
  const h = 640;
  final image = img.Image(width: w, height: h);
  for (var y = 0; y < h; y++) {
    final t = y / h;
    img.fillRect(
      image,
      x1: 0,
      y1: y,
      x2: w - 1,
      y2: y,
      color: img.ColorRgb8((255 - 90 * t).round(), (176 + 40 * t).round(), (120 + 110 * t).round()),
    );
  }
  img.fillCircle(image, x: 640, y: 230, radius: 70, color: img.ColorRgb8(255, 236, 170));
  img.fillPolygon(
    image,
    vertices: [img.Point(0, 460), img.Point(220, 250), img.Point(420, 430), img.Point(600, 300), img.Point(900, 480), img.Point(900, 640), img.Point(0, 640)],
    color: img.ColorRgb8(64, 92, 110),
  );
  img.fillPolygon(
    image,
    vertices: [img.Point(0, 540), img.Point(300, 430), img.Point(560, 520), img.Point(900, 440), img.Point(900, 640), img.Point(0, 640)],
    color: img.ColorRgb8(34, 102, 72),
  );
  img.fillPolygon(
    image,
    vertices: [img.Point(120, 600), img.Point(180, 520), img.Point(240, 600)],
    color: img.ColorRgb8(230, 120, 40),
  );
  final file = File('${Directory.systemTemp.createTempSync('offgrid').path}/ridge.jpg');
  file.writeAsBytesSync(img.encodeJpg(image, quality: 90));
  return file.path;
}

// ---------------------------------------------------------------------------
// Frame: status bar + screen, like a real phone
// ---------------------------------------------------------------------------

class _StatusBar extends StatelessWidget {
  final bool ios;

  const _StatusBar({required this.ios});

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    return Container(
      color: style.appBar,
      height: ios ? 50 : 30,
      padding: EdgeInsets.fromLTRB(ios ? 34 : 16, ios ? 14 : 4, ios ? 28 : 12, 0),
      child: Row(
        children: [
          Text(ios ? '9:41' : '9:41', style: TextStyle(color: style.onAppBar, fontSize: ios ? 16 : 14, fontWeight: FontWeight.w600)),
          const Spacer(),
          Icon(Icons.wifi, size: ios ? 18 : 16, color: style.onAppBar),
          const SizedBox(width: 6),
          Icon(Icons.battery_full, size: ios ? 18 : 16, color: style.onAppBar),
        ],
      ),
    );
  }
}

/// The app's bottom navigation, as on the home screen.
class _HomeNav extends StatelessWidget {
  const _HomeNav();

  @override
  Widget build(BuildContext context) {
    return NavigationBar(
      selectedIndex: 0,
      destinations: const [
        NavigationDestination(icon: Icon(Icons.chat), label: 'Chats'),
        NavigationDestination(icon: Icon(Icons.send), label: 'Send'),
        NavigationDestination(icon: Icon(Icons.wifi), label: 'Receive'),
        NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
      ],
    );
  }
}

/// The app's side navigation on tablets (screens 800+ wide), as on the home screen.
class _HomeRail extends StatelessWidget {
  const _HomeRail();

  @override
  Widget build(BuildContext context) {
    return NavigationRail(
      selectedIndex: 0,
      extended: true,
      backgroundColor: Theme.of(context).cardColorWithElevation,
      leading: const Column(
        children: [
          SizedBox(height: 20),
          Text('Offgrid', style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
          SizedBox(height: 20),
        ],
      ),
      destinations: const [
        NavigationRailDestination(icon: Icon(Icons.chat), label: Text('Chats')),
        NavigationRailDestination(icon: Icon(Icons.send), label: Text('Send')),
        NavigationRailDestination(icon: Icon(Icons.wifi), label: Text('Receive')),
        NavigationRailDestination(icon: Icon(Icons.settings), label: Text('Settings')),
      ],
    );
  }
}

Future<void> _shoot(WidgetTester tester, _Device device, String name, Widget screen, ChatState demo) async {
  SharedPreferences.setMockInitialValues({
    'offgrid.hotspot.ssid': 'Campsite-4',
    'offgrid.hotspot.password': 'trailmix2026',
  });

  tester.view.physicalSize = device.size * device.ratio;
  tester.view.devicePixelRatio = device.ratio;
  addTearDown(tester.view.reset);

  // Tests draw shadows as solid black outlines; real shadows for the screenshots (reset at the end).
  debugDisableShadows = false;
  // Phones are touch devices: no keyboard focus rings.
  FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
  final photoPath = demo.conversations[_momId]!.messages.firstWhere((m) => m.imagePath != null).imagePath!;
  imageCache.putIfAbsent(
    FileImage(File(photoPath)),
    () => OneFrameImageStreamCompleter(SynchronousFuture(ImageInfo(image: _photoImage.clone()))),
  );

  const shotKey = ValueKey('shot');
  await tester.pumpWidget(
    RefenaScope(
      overrides: [
        persistenceProvider.overrideWithValue(MockPersistenceService()),
        parentIsolateProvider.overrideWithReducer(
          notifier: (_) => IsolateController(initialState: ParentIsolateState.initial(_SyncState())),
          reducer: {
            IsolateDiscoveryListenAction: (state) => (state, const Stream<DiscoveryEvent>.empty()),
          },
        ),
        settingsProvider.overrideWithNotifier((ref) => _TestSettingsService(ref.read(persistenceProvider))),
        chatProvider.overrideWithNotifier((ref) => _DemoChatService(demo)),
      ],
      child: RepaintBoundary(
        key: shotKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: getTheme(ColorMode.system, Colors.green, Brightness.light, null, isTv: false),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(padding: EdgeInsets.zero, viewPadding: EdgeInsets.zero),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                children: [
                  _StatusBar(ios: device.ios),
                  Expanded(child: screen),
                ],
              ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  // Let initState work and futures finish.
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }

  // Put the cursor away (a real phone shows no text cursor until you tap a field).
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 300));

  // Capture at the device's real pixel density (store sizes).
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(shotKey));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: device.ratio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('screenshots/goldens/${device.name}/$name.png')..createSync(recursive: true);
    file.writeAsBytesSync(data!.buffer.asUint8List());
    // ignore: avoid_print
    print('Saved ${file.path} (${image.width}x${image.height})');
  });

  debugDisableShadows = true;

  // Dispose screens so their timers stop.
  await tester.pumpWidget(const SizedBox());
}

late ui.Image _photoImage;

void main() {
  late String photo;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await _loadFonts();
    photo = _makeDemoPhoto();
    // Decode the photo outside fake time, so the chat can show it instantly.
    final codec = await ui.instantiateImageCodec(File(photo).readAsBytesSync());
    _photoImage = (await codec.getNextFrame()).image;
  });

  for (final device in _devices) {
    group(device.name, () {
      testWidgets('01 chats', timeout: const Timeout(Duration(minutes: 2)), (tester) async {
        final demo = _demoState(photo);
        await _shoot(
          tester,
          device,
          '01_chats',
          device.size.width >= 800
              ? const Scaffold(
                  body: Row(children: [_HomeRail(), Expanded(child: ChatTab())]),
                )
              : const Scaffold(body: ChatTab(), bottomNavigationBar: _HomeNav()),
          demo,
        );
      });

      testWidgets('02 chat', timeout: const Timeout(Duration(minutes: 2)), (tester) async {
        await _shoot(tester, device, '02_chat', const ChatPage(peerId: _momId), _demoState(photo));
      });

      testWidgets('03 group', timeout: const Timeout(Duration(minutes: 2)), (tester) async {
        await _shoot(tester, device, '03_group', const ChatPage(peerId: 'g:campsite4'), _demoState(photo));
      });

      testWidgets('04 verify', timeout: const Timeout(Duration(minutes: 2)), (tester) async {
        await _shoot(tester, device, '04_verify', const ContactInfoPage(peerId: _momId), _demoState(photo));
      });

      testWidgets('05 start network', timeout: const Timeout(Duration(minutes: 2)), (tester) async {
        await _shoot(tester, device, '05_start_network', const StartNetworkPage(), _demoState(photo));
      });

      testWidgets('06 profile', timeout: const Timeout(Duration(minutes: 2)), (tester) async {
        await _shoot(tester, device, '06_profile', const ProfilePage(firstRun: true), _demoState(photo));
      });
    });
  }
}
