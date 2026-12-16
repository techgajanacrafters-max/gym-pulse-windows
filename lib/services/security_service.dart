import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

class PinHash {
  const PinHash(this.salt, this.hash);
  final String salt;
  final String hash;
}

class SecurityService {
  static const _iterations = 260000;
  static final _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: _iterations,
    bits: 256,
  );
  static final _secure = Random.secure();
  static Future<PinHash> hashPin(String pin, {List<int>? salt}) async {
    final nonce = salt ?? List<int>.generate(16, (_) => _secure.nextInt(256));
    final key = await _pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(pin)),
      nonce: nonce,
    );
    return PinHash(base64Encode(nonce), base64Encode(await key.extractBytes()));
  }

  static Future<Uint8List> encryptBackup(
    List<int> clear,
    String password,
  ) async {
    if (password.length < 12)
      throw ArgumentError('Use a backup password with at least 12 characters.');
    final salt = List<int>.generate(16, (_) => _secure.nextInt(256));
    final derive = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 310000,
      bits: 256,
    );
    final key = await derive.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    final box = await AesGcm.with256bits().encrypt(clear, secretKey: key);
    final envelope = jsonEncode({
      'format': 'GYMPULSE-BACKUP-1',
      'kdf': 'PBKDF2-HMAC-SHA256-310000',
      'salt': base64Encode(salt),
      'nonce': base64Encode(box.nonce),
      'mac': base64Encode(box.mac.bytes),
      'data': base64Encode(box.cipherText),
    });
    return Uint8List.fromList(utf8.encode(envelope));
  }

  static Future<Uint8List> decryptBackup(
    List<int> encrypted,
    String password,
  ) async {
    final e = jsonDecode(utf8.decode(encrypted)) as Map<String, Object?>;
    if (e['format'] != 'GYMPULSE-BACKUP-1' ||
        e['kdf'] != 'PBKDF2-HMAC-SHA256-310000')
      throw const FormatException('Unsupported backup file.');
    final kdf = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 310000,
      bits: 256,
    );
    final key = await kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: base64Decode(e['salt']! as String),
    );
    final box = SecretBox(
      base64Decode(e['data']! as String),
      nonce: base64Decode(e['nonce']! as String),
      mac: Mac(base64Decode(e['mac']! as String)),
    );
    try {
      return Uint8List.fromList(
        await AesGcm.with256bits().decrypt(box, secretKey: key),
      );
    } on SecretBoxAuthenticationError {
      throw const FormatException(
        'The password is incorrect or this backup was damaged.',
      );
    }
  }
}
