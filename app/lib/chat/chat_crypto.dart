import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// End-to-end encryption for Offgrid.
///
/// Every device has one long-term X25519 identity key. Its public half *is*
/// the device's identity: the chat id is derived from it, so a message that
/// decrypts under a key can only come from the holder of that key.
///
/// Each message is sealed like this:
///   eph      = fresh X25519 key pair (per message)
///   dh1      = X25519(eph.private, recipient.public)
///   dh2      = X25519(sender.private, recipient.public)
///   key      = HKDF-SHA256(dh1 || dh2, salt = eph.pub || sender.pub || recipient.pub, info = "familychat-v2-msg")
///   ciphertext = AES-256-GCM(key, random 96-bit nonce, plaintext, aad = senderId ">" recipientId)
///
/// dh2 authenticates the sender (only they can compute it), dh1 gives every
/// message a fresh key. Relays and anyone on the Wi-Fi only see ciphertext.
///
/// Not yet provided (planned): a ratchet (Signal's Double Ratchet or MLS) for
/// forward secrecy if a device's identity key is later stolen.
class ChatCrypto {
  static const _privKeyStorage = 'familychat.v2.identity.x25519';
  static const _info = 'familychat-v2-msg';

  static final _x25519 = X25519();
  static final _aes = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  final SimpleKeyPair _identity;

  /// Base64 of this device's public identity key.
  final String publicKey;

  /// Short, stable id derived from [publicKey].
  final String id;

  ChatCrypto._(this._identity, this.publicKey, this.id);

  /// Loads this device's identity key, creating one on first run.
  static Future<ChatCrypto> loadOrCreate() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_privKeyStorage);
    SimpleKeyPair keyPair;
    if (stored != null) {
      keyPair = await _x25519.newKeyPairFromSeed(base64Decode(stored));
    } else {
      keyPair = await _x25519.newKeyPair();
      await prefs.setString(_privKeyStorage, base64Encode(await keyPair.extractPrivateKeyBytes()));
    }
    final pub = await keyPair.extractPublicKey();
    final pubB64 = base64Encode(pub.bytes);
    return ChatCrypto._(keyPair, pubB64, await idForPublicKey(pubB64));
  }

  /// The chat id for a public key: first 10 bytes of its SHA-256, as hex.
  static Future<String> idForPublicKey(String publicKeyB64) async {
    final hash = await Sha256().hash(base64Decode(publicKeyB64));
    return hash.bytes.take(10).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Hex SHA-256 of [bytes].
  static Future<String> sha256Hex(List<int> bytes) async {
    final hash = await Sha256().hash(bytes);
    return hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// A number both people can compare to confirm no one swapped keys.
  /// Same result on both devices: the keys are sorted before hashing.
  static Future<String> safetyNumber(String publicKeyA, String publicKeyB) async {
    final keys = [publicKeyA, publicKeyB]..sort();
    final hash = await Sha256().hash(utf8.encode('familychat-safety-v1|${keys[0]}|${keys[1]}'));
    final b = hash.bytes;
    final groups = <String>[];
    for (var i = 0; i < 16; i += 2) {
      groups.add((((b[i] << 8) | b[i + 1]) % 10000).toString().padLeft(4, '0'));
    }
    return groups.join(' ');
  }

  /// Encrypts [plaintext] for the device whose public key is [recipientPublicKey].
  Future<Map<String, dynamic>> seal(String recipientPublicKey, List<int> plaintext) async {
    final recipientPub = SimplePublicKey(base64Decode(recipientPublicKey), type: KeyPairType.x25519);
    final recipientId = await idForPublicKey(recipientPublicKey);

    final eph = await _x25519.newKeyPair();
    final ephPub = (await eph.extractPublicKey()).bytes;

    final dh1 = await (await _x25519.sharedSecretKey(keyPair: eph, remotePublicKey: recipientPub)).extractBytes();
    final dh2 = await (await _x25519.sharedSecretKey(keyPair: _identity, remotePublicKey: recipientPub)).extractBytes();

    final key = await _hkdf.deriveKey(
      secretKey: SecretKey([...dh1, ...dh2]),
      nonce: [...ephPub, ...base64Decode(publicKey), ...recipientPub.bytes],
      info: utf8.encode(_info),
    );

    final nonce = _aes.newNonce();
    final box = await _aes.encrypt(plaintext, secretKey: key, nonce: nonce, aad: utf8.encode('$id>$recipientId'));

    return {
      'v': 2,
      'from': publicKey,
      'to': recipientId,
      'eph': base64Encode(ephPub),
      'nonce': base64Encode(box.nonce),
      'ct': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    };
  }

  /// Decrypts an envelope addressed to this device.
  /// Throws if it is not for us, was tampered with, or the sender key does not match.
  Future<OpenedEnvelope> open(Map<String, dynamic> envelope) async {
    if (envelope['v'] != 2) {
      throw const FormatException('Unsupported envelope version');
    }
    if (envelope['to'] != id) {
      throw const FormatException('Envelope is for another device');
    }
    final senderPubB64 = envelope['from'] as String;
    final senderPub = SimplePublicKey(base64Decode(senderPubB64), type: KeyPairType.x25519);
    final senderId = await idForPublicKey(senderPubB64);
    final ephBytes = base64Decode(envelope['eph'] as String);
    final ephPub = SimplePublicKey(ephBytes, type: KeyPairType.x25519);

    final dh1 = await (await _x25519.sharedSecretKey(keyPair: _identity, remotePublicKey: ephPub)).extractBytes();
    final dh2 = await (await _x25519.sharedSecretKey(keyPair: _identity, remotePublicKey: senderPub)).extractBytes();

    final key = await _hkdf.deriveKey(
      secretKey: SecretKey([...dh1, ...dh2]),
      nonce: [...ephBytes, ...senderPub.bytes, ...base64Decode(publicKey)],
      info: utf8.encode(_info),
    );

    final plaintext = await _aes.decrypt(
      SecretBox(
        base64Decode(envelope['ct'] as String),
        nonce: base64Decode(envelope['nonce'] as String),
        mac: Mac(base64Decode(envelope['mac'] as String)),
      ),
      secretKey: key,
      aad: utf8.encode('$senderId>$id'),
    );

    return OpenedEnvelope(senderId: senderId, senderPublicKey: senderPubB64, plaintext: plaintext);
  }
}

class OpenedEnvelope {
  final String senderId;
  final String senderPublicKey;
  final List<int> plaintext;

  const OpenedEnvelope({required this.senderId, required this.senderPublicKey, required this.plaintext});
}
