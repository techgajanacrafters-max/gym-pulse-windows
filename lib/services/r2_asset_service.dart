import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import 'firebase_callable.dart';

/// Accesses R2 through short-lived URLs issued to the signed-in gym account.
class R2AssetService {
  static const referencePrefix = 'r2:';
  static final Map<String, Uint8List> _imageCache = {};
  static final Map<String, Future<Uint8List?>> _imageLoads = {};
  static final http.Client _client = http.Client();

  static String normalizeR2ObjectKey(String raw, String tenantId) {
    var clean = raw.trim();
    if (clean.startsWith(referencePrefix)) {
      clean = clean.substring(referencePrefix.length).trim();
    }
    if (clean.isEmpty) return '';

    final currentTenant = tenantId.trim().isEmpty
        ? '3nAGHZPS6MztDCM7jZOU'
        : tenantId.trim();

    if (clean.startsWith('tenants/')) {
      return clean;
    }
    if (clean.startsWith('members/')) {
      final fileName = clean.substring('members/'.length);
      return 'tenants/$currentTenant/members/$fileName';
    }
    if (!clean.contains('/') &&
        !clean.contains('\\') &&
        !clean.startsWith('data:')) {
      return 'tenants/$currentTenant/members/$clean';
    }
    return clean;
  }

  Future<String> uploadImage({
    required String tenantId,
    required String type,
    required Uint8List bytes,
    required String contentType,
    int? memberId,
  }) async {
    if (bytes.isEmpty || bytes.length > 3 * 1024 * 1024) {
      throw StateError('Images must be smaller than 3 MB.');
    }
    final mime = detectContentType(bytes);
    final signed = await callGymFunction('createGymAssetUploadUrl', {
      'tenantId': tenantId,
      'type': type,
      'contentType': mime,
      'sizeBytes': bytes.length,
      if (memberId != null) 'memberId': memberId,
    });
    final key = signed['key'] as String;
    final response = await _client
        .put(
          Uri.parse(signed['url'] as String),
          headers: {'Content-Type': mime},
          body: bytes,
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Image upload failed (${response.statusCode}).');
    }
    _imageCache[key] = Uint8List.fromList(bytes);
    return '$referencePrefix$key';
  }

  Future<Uint8List?> loadImage(String value) async {
    final clean = value.trim();
    if (clean.isEmpty) return null;
    if (!clean.startsWith(referencePrefix)) {
      try {
        return base64Decode(
          clean.startsWith('data:')
              ? clean.substring(clean.indexOf(',') + 1)
              : clean,
        );
      } catch (_) {
        return null;
      }
    }
    final key = clean.substring(referencePrefix.length);
    final cached = _imageCache[key];
    if (cached != null) return Uint8List.fromList(cached);
    final existing = _imageLoads[key];
    if (existing != null) return existing;
    final loading = _download(key);
    _imageLoads[key] = loading;
    try {
      return await loading;
    } finally {
      _imageLoads.remove(key);
    }
  }

  Future<Uint8List?> _download(String key) async {
    try {
      final signed = await callGymFunction('createGymAssetDownloadUrl', {
        'key': key,
      });
      final response = await _client
          .get(Uri.parse(signed['url'] as String))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final bytes = Uint8List.fromList(response.bodyBytes);
      _imageCache[key] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> deleteImage(String value) async {
    final clean = value.trim();
    if (!clean.startsWith(referencePrefix)) return;
    final key = clean.substring(referencePrefix.length);
    await callGymFunction('deleteGymAsset', {'key': key});
    _imageCache.remove(key);
  }

  static bool isR2Reference(String value) =>
      value.trim().startsWith(referencePrefix);

  static String detectContentType(Uint8List bytes) {
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    return 'image/jpeg';
  }

  @visibleForTesting
  static void clearMemoryCache() {
    _imageCache.clear();
    _imageLoads.clear();
  }
}
