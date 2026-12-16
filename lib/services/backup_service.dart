import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/gym_store.dart';
import 'security_service.dart';

class BackupService {
  static Future<void> export(GymStore store, String password) async {
    final data = await store.backupData();
    final encoded = await SecurityService.encryptBackup(
      utf8.encode(jsonEncode(data)),
      password,
    );
    final fileName =
        'GymPulse-${DateTime.now().toIso8601String().substring(0, 10)}.gpbak';
    if (kIsWeb) {
      await FilePicker.saveFile(
        fileName: fileName,
        bytes: encoded,
        mimeType: 'application/octet-stream',
        dialogTitle: 'Save encrypted GymPulse backup',
      );
      return;
    }
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(encoded, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        text: 'GymPulse encrypted local backup',
        files: [XFile(file.path)],
      ),
    );
  }

  static Future<void> import(GymStore store, String password) async {
    final pick = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['gpbak'],
    );
    if (pick == null) return;
    final bytes = await pick.readAsBytes();
    if (bytes.length > 256 * 1024 * 1024)
      throw const FormatException('Backup exceeds the 256 MB safety limit.');
    final plain = await SecurityService.decryptBackup(bytes, password);
    final data = jsonDecode(utf8.decode(plain)) as Map<String, Object?>;
    if (data['schemaVersion'] != 1 &&
        data['schemaVersion'] != 2 &&
        data['schemaVersion'] != 3)
      throw const FormatException('This backup version is not supported.');
    final rows = (data['members'] as List<Object?>)
        .cast<Map<String, Object?>>();
    for (final row in rows) {
      // Ignore legacy photo paths/media in older backups. Member photos have
      // been removed from the app and are no longer part of backup data.
      row['photo_path'] = '';
      row['photo_url'] = '';
    }
    data.remove('media');
    await store.restoreData(data);
  }
}
