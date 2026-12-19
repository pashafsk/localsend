import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:localsend_app/chat/chat_provider.dart';
import 'package:localsend_app/pages/chat/chat_style.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Name, photo and "about": shown on first launch ([firstRun]) and from the menu later.
class ProfilePage extends StatefulWidget {
  final bool firstRun;

  const ProfilePage({this.firstRun = false, super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> with Refena {
  final _name = TextEditingController();
  final _about = TextEditingController();
  Uint8List? _newPhoto;
  bool _removePhoto = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    ensureRef((ref) {
      final alias = ref.read(settingsProvider).alias;
      final chat = ref.read(chatProvider);
      // On first run the device has a random LocalSend-style name; start empty so people type their own.
      _name.text = widget.firstRun && !chat.profileDone ? '' : alias;
      _about.text = chat.myAbout;
      setState(() {});
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final file = await ImagePicker().pickImage(source: source, maxWidth: 400, maxHeight: 400, imageQuality: 80);
      if (file == null) {
        return;
      }
      final bytes = await file.readAsBytes();
      setState(() {
        _newPhoto = bytes;
        _removePhoto = false;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not get photo: $e')));
      }
    }
  }

  void _photoMenu(bool hasPhoto) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose from gallery'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _pick(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('Take a photo'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _pick(ImageSource.camera);
              },
            ),
            if (hasPhoto)
              ListTile(
                leading: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
                title: Text('Remove photo', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  setState(() {
                    _newPhoto = null;
                    _removePhoto = true;
                  });
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Please enter your name');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    await ref
        .notifier(chatProvider)
        .saveProfile(name: name, about: _about.text, photoBytes: _newPhoto, removePhoto: _removePhoto && _newPhoto == null);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = ChatStyle.of(context);
    final chat = context.watch(chatProvider);
    final existing = _removePhoto ? null : chat.myAvatarPath;
    final hasPhoto = _newPhoto != null || existing != null;

    ImageProvider? image;
    if (_newPhoto != null) {
      image = MemoryImage(_newPhoto!);
    } else if (existing != null) {
      image = FileImage(File(existing));
    }

    return PopScope(
      canPop: !widget.firstRun,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: style.appBar,
          foregroundColor: style.onAppBar,
          automaticallyImplyLeading: !widget.firstRun,
          title: Text(widget.firstRun ? 'Welcome to Offgrid' : 'Profile'),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          children: [
            if (widget.firstRun) ...[
              Text(
                'Set up your profile so people know who\'s messaging them. No phone number or account needed.',
                textAlign: TextAlign.center,
                style: TextStyle(color: style.meta, height: 1.4),
              ),
              const SizedBox(height: 24),
            ],
            Center(
              child: GestureDetector(
                onTap: () => _photoMenu(hasPhoto),
                child: Stack(
                  children: [
                    CircleAvatar(
                      radius: 64,
                      backgroundColor: style.meta.withValues(alpha: 0.25),
                      backgroundImage: image,
                      child: image == null ? Icon(Icons.person, size: 72, color: style.meta) : null,
                    ),
                    Positioned(
                      right: 4,
                      bottom: 4,
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: ChatStyle.brand,
                          shape: BoxShape.circle,
                          border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 3),
                        ),
                        child: const Icon(Icons.photo_camera, color: Colors.white, size: 20),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Center(child: Text(hasPhoto ? 'Tap to change photo' : 'Add a photo (optional)', style: TextStyle(color: style.meta))),
            const SizedBox(height: 28),
            TextField(
              controller: _name,
              autofocus: widget.firstRun,
              textCapitalization: TextCapitalization.words,
              maxLength: 32,
              decoration: InputDecoration(
                labelText: 'Your name',
                hintText: 'e.g. Mom, Sara, Front desk',
                prefixIcon: const Icon(Icons.person_outline),
                border: const OutlineInputBorder(),
                errorText: _error,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _about,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'About (optional)',
                hintText: 'e.g. Housekeeping, 2nd floor',
                prefixIcon: Icon(Icons.info_outline),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: ChatStyle.brand,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Text(widget.firstRun ? 'Continue' : 'Save', style: const TextStyle(fontSize: 16)),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.lock, size: 13, color: style.meta),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    'Your name and photo are only shared with devices on your network.',
                    style: TextStyle(fontSize: 12, color: style.meta),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
