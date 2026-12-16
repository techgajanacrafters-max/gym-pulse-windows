import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Direct S3-compatible Cloudflare R2 Asset Service.
/// Handles image uploads, downloads, and deletions using AWS Signature Version 4.
class R2AssetService {
  R2AssetService();

  static const String accountId = '4252a58b96012fd64ebadbc420cdbe7e';
  static const String bucketName = 'gympulse';
  static const String accessKeyId = 'aa0d360bcd42b89cbc5f518f53044cfe';
  static const String secretAccessKey =
      'c73f343cd47291030d6127d19c62a1654fd9430254befde3f5e20611f63722c7';
  static const String endpoint =
      'https://4252a58b96012fd64ebadbc420cdbe7e.r2.cloudflarestorage.com';

  static const referencePrefix = 'r2:';
  static final Map<String, Uint8List> _imageCache = {};
  static final Map<String, Future<Uint8List?>> _imageLoads = {};
  static final Map<String, ({String url, DateTime expiry})> _presignedUrlCache =
      {};
  static final http.Client _client = http.Client();

  static String normalizeR2ObjectKey(String raw, String tenantId) {
    var clean = raw.trim();
    if (clean.startsWith(referencePrefix)) {
      clean = clean.substring(referencePrefix.length).trim();
    }
    if (clean.isEmpty) return '';

    final currentTenant =
        tenantId.trim().isEmpty ? '3nAGHZPS6MztDCM7jZOU' : tenantId.trim();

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

  List<int> _hmacSha256(List<int> key, List<int> data) {
    final hmac = Hmac(sha256, key);
    return hmac.convert(data).bytes;
  }

  List<int> _getSignatureKey(
    String key,
    String dateStamp,
    String regionName,
    String serviceName,
  ) {
    final kSecret = utf8.encode('AWS4$key');
    final kDate = _hmacSha256(kSecret, utf8.encode(dateStamp));
    final kRegion = _hmacSha256(kDate, utf8.encode(regionName));
    final kService = _hmacSha256(kRegion, utf8.encode(serviceName));
    return _hmacSha256(kService, utf8.encode('aws4_request'));
  }

  String getPresignedUrl(String objectKey, {int expiresSeconds = 86400}) {
    final cached = _presignedUrlCache[objectKey];
    if (cached != null && DateTime.now().isBefore(cached.expiry)) {
      return cached.url;
    }

    final now = DateTime.now().toUtc();
    final amzDate =
        '${now.year}${_twoDigits(now.month)}${_twoDigits(now.day)}T${_twoDigits(now.hour)}${_twoDigits(now.minute)}${_twoDigits(now.second)}Z';
    final dateStamp =
        '${now.year}${_twoDigits(now.month)}${_twoDigits(now.day)}';

    final host = '$accountId.r2.cloudflarestorage.com';
    final credentialScope = '$dateStamp/auto/s3/aws4_request';
    final canonicalPath = '/$bucketName/$objectKey';

    final queryParams = <String, String>{
      'X-Amz-Algorithm': 'AWS4-HMAC-SHA256',
      'X-Amz-Credential': '$accessKeyId/$credentialScope',
      'X-Amz-Date': amzDate,
      'X-Amz-Expires': '$expiresSeconds',
      'X-Amz-SignedHeaders': 'host',
    };

    final canonicalQueryString = queryParams.keys
        .map(
          (k) =>
              '${Uri.encodeComponent(k)}=${Uri.encodeComponent(queryParams[k]!)}',
        )
        .join('&');

    final canonicalHeaders = 'host:$host\n';
    final signedHeaders = 'host';
    final payloadHash = 'UNSIGNED-PAYLOAD';

    final canonicalRequest =
        'GET\n$canonicalPath\n$canonicalQueryString\n$canonicalHeaders\n$signedHeaders\n$payloadHash';
    final canonicalRequestHash =
        sha256.convert(utf8.encode(canonicalRequest)).toString();

    final stringToSign =
        'AWS4-HMAC-SHA256\n$amzDate\n$credentialScope\n$canonicalRequestHash';

    final signingKey =
        _getSignatureKey(secretAccessKey, dateStamp, 'auto', 's3');
    final signature =
        Hmac(sha256, signingKey).convert(utf8.encode(stringToSign)).toString();

    final generatedUrl =
        '$endpoint/$bucketName/$objectKey?$canonicalQueryString&X-Amz-Signature=$signature';

    _presignedUrlCache[objectKey] = (
      url: generatedUrl,
      expiry: DateTime.now().add(const Duration(hours: 12)),
    );

    return generatedUrl;
  }

  Map<String, String> _buildS3AuthHeaders({
    required String method,
    required String objectKey,
    required Uint8List payload,
    required String contentType,
  }) {
    final now = DateTime.now().toUtc();
    final amzDate =
        '${now.year}${_twoDigits(now.month)}${_twoDigits(now.day)}T${_twoDigits(now.hour)}${_twoDigits(now.minute)}${_twoDigits(now.second)}Z';
    final dateStamp =
        '${now.year}${_twoDigits(now.month)}${_twoDigits(now.day)}';

    final host = '$accountId.r2.cloudflarestorage.com';
    final canonicalPath = '/$bucketName/$objectKey';
    final payloadHash = sha256.convert(payload).toString();

    final headersToSign = <String, String>{
      if (contentType.isNotEmpty) 'content-type': contentType,
      'host': host,
      'x-amz-content-sha256': payloadHash,
      'x-amz-date': amzDate,
    };

    final sortedKeys = headersToSign.keys.toList()..sort();
    final canonicalHeaders =
        sortedKeys.map((k) => '$k:${headersToSign[k]}\n').join();
    final signedHeaders = sortedKeys.join(';');

    final canonicalRequest =
        '$method\n$canonicalPath\n\n$canonicalHeaders\n$signedHeaders\n$payloadHash';
    final canonicalRequestHash =
        sha256.convert(utf8.encode(canonicalRequest)).toString();

    final credentialScope = '$dateStamp/auto/s3/aws4_request';
    final stringToSign =
        'AWS4-HMAC-SHA256\n$amzDate\n$credentialScope\n$canonicalRequestHash';

    final signingKey =
        _getSignatureKey(secretAccessKey, dateStamp, 'auto', 's3');
    final signature =
        Hmac(sha256, signingKey).convert(utf8.encode(stringToSign)).toString();

    final authHeader =
        'AWS4-HMAC-SHA256 Credential=$accessKeyId/$credentialScope, SignedHeaders=$signedHeaders, Signature=$signature';

    return {
      if (contentType.isNotEmpty) 'Content-Type': contentType,
      'Host': host,
      'x-amz-date': amzDate,
      'x-amz-content-sha256': payloadHash,
      'Authorization': authHeader,
    };
  }

  static String _twoDigits(int n) => n.toString().padLeft(2, '0');

  Future<String> uploadImage({
    required String tenantId,
    required String type,
    required Uint8List bytes,
    required String contentType,
    int? memberId,
  }) async {
    if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
      throw StateError('Images must be smaller than 5 MB.');
    }
    final normalizedContentType = detectContentType(bytes);
    final ext = normalizedContentType == 'image/png'
        ? 'png'
        : (normalizedContentType == 'image/webp' ? 'webp' : 'jpg');

    final timeStamp = DateTime.now().millisecondsSinceEpoch;
    final objectKey = memberId != null
        ? 'tenants/$tenantId/members/$memberId-$timeStamp.$ext'
        : 'tenants/$tenantId/$type-$timeStamp.$ext';

    final headers = _buildS3AuthHeaders(
      method: 'PUT',
      objectKey: objectKey,
      payload: bytes,
      contentType: normalizedContentType,
    );

    final url = Uri.parse('$endpoint/$bucketName/$objectKey');
    final response = await _client.put(url, headers: headers, body: bytes);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        'Cloudflare R2 image upload failed (${response.statusCode}): ${response.body}',
      );
    }

    _imageCache[objectKey] = Uint8List.fromList(bytes);
    return '$referencePrefix$objectKey';
  }

  Future<Uint8List?> loadImage(String value) async {
    final clean = value.trim();
    if (clean.isEmpty) return null;
    if (!clean.startsWith(referencePrefix)) {
      try {
        final legacy = clean.startsWith('data:')
            ? clean.substring(clean.indexOf(',') + 1)
            : clean;
        return base64Decode(legacy);
      } catch (_) {
        return null;
      }
    }

    final objectKey = clean.substring(referencePrefix.length);
    final cached = _imageCache[objectKey];
    if (cached != null) return Uint8List.fromList(cached);
    final activeLoad = _imageLoads[objectKey];
    if (activeLoad != null) return activeLoad;
    final loading = _downloadR2Image(objectKey);
    _imageLoads[objectKey] = loading;
    try {
      return await loading;
    } finally {
      _imageLoads.remove(objectKey)?.ignore();
    }
  }

  Future<Uint8List?> _downloadR2Image(String objectKey) async {
    final presignedUrl = getPresignedUrl(objectKey);
    final response = await _client.get(Uri.parse(presignedUrl));
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final bytes = Uint8List.fromList(response.bodyBytes);
      _imageCache[objectKey] = bytes;
      return bytes;
    }

    final headers = _buildS3AuthHeaders(
      method: 'GET',
      objectKey: objectKey,
      payload: Uint8List(0),
      contentType: '',
    );
    final url = Uri.parse('$endpoint/$bucketName/$objectKey');
    final fallbackResponse = await _client.get(url, headers: headers);
    if (fallbackResponse.statusCode < 200 ||
        fallbackResponse.statusCode >= 300) {
      return null;
    }
    final bytes = Uint8List.fromList(fallbackResponse.bodyBytes);
    _imageCache[objectKey] = bytes;
    return bytes;
  }

  Future<void> deleteImage(String value) async {
    final clean = value.trim();
    if (!clean.startsWith(referencePrefix)) return;
    final objectKey = clean.substring(referencePrefix.length);
    final headers = _buildS3AuthHeaders(
      method: 'DELETE',
      objectKey: objectKey,
      payload: Uint8List(0),
      contentType: '',
    );
    final url = Uri.parse('$endpoint/$bucketName/$objectKey');
    await _client.delete(url, headers: headers);
    _imageCache.remove(objectKey);
    _presignedUrlCache.remove(objectKey);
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
    _presignedUrlCache.clear();
  }
}
