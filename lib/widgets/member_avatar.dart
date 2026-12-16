import 'dart:io' as io;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart' as path_provider;

import '../services/r2_asset_service.dart';

class MemberAvatar extends StatelessWidget {
  const MemberAvatar({
    required this.name,
    required this.photoReference,
    required this.radius,
    required this.backgroundColor,
    required this.foregroundColor,
    this.fontSize = 22,
    this.tenantId,
    this.memberCode,
    super.key,
  });

  final String name;
  final String photoReference;
  final double radius;
  final Color backgroundColor;
  final Color foregroundColor;
  final double fontSize;
  final String? tenantId;
  final String? memberCode;

  Future<Uint8List?> _loadPhoto() async {
    final ref = photoReference.trim();
    if (ref.isNotEmpty) {
      final activeTenant = tenantId ?? '3nAGHZPS6MztDCM7jZOU';
      final objectKey = R2AssetService.normalizeR2ObjectKey(ref, activeTenant);
      final bytes = await R2AssetService().loadImage('r2:$objectKey');
      if (bytes != null && bytes.isNotEmpty) return bytes;
    }
    final code = memberCode?.trim() ?? '';
    if (code.isNotEmpty) {
      try {
        final docsDir = await path_provider.getApplicationDocumentsDirectory();
        final localFile = io.File('${docsDir.path}/member_photos/$code.jpg');
        if (await localFile.exists()) {
          return await localFile.readAsBytes();
        }
      } catch (_) {}
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final reference = photoReference.trim();
    if (reference.isEmpty) return _avatar();

    final activeTenant = tenantId ?? '3nAGHZPS6MztDCM7jZOU';
    final objectKey =
        R2AssetService.normalizeR2ObjectKey(reference, activeTenant);

    if (objectKey.isNotEmpty &&
        !reference.startsWith('data:') &&
        !reference.startsWith('http') &&
        !reference.contains('\\')) {
      final presignedUrl = R2AssetService().getPresignedUrl(objectKey);
      return CircleAvatar(
        radius: radius,
        backgroundColor: backgroundColor,
        child: ClipOval(
          child: Image.network(
            presignedUrl,
            width: radius * 2,
            height: radius * 2,
            fit: BoxFit.cover,
            errorBuilder: (context, _, _) => FutureBuilder<Uint8List?>(
              future: _loadPhoto(),
              builder: (context, snapshot) => snapshot.data == null
                  ? _fallback()
                  : _photo(snapshot.data!),
            ),
          ),
        ),
      );
    }

    final uri = Uri.tryParse(reference);
    if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: backgroundColor,
        child: ClipOval(
          child: Image.network(
            reference,
            width: radius * 2,
            height: radius * 2,
            fit: BoxFit.cover,
            loadingBuilder: (context, child, progress) =>
                progress == null ? child : _fallback(),
            errorBuilder: (_, _, _) => _fallback(),
          ),
        ),
      );
    }
    return FutureBuilder<Uint8List?>(
      future: R2AssetService().loadImage(reference),
      builder: (context, snapshot) => snapshot.data == null
          ? _avatar()
          : _photo(snapshot.data!),
    );
  }

  Widget _photo(Uint8List bytes) => CircleAvatar(
    radius: radius,
    backgroundColor: backgroundColor,
    child: ClipOval(
      child: Image.memory(
        bytes,
        width: radius * 2,
        height: radius * 2,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _fallback(),
      ),
    ),
  );

  Widget _fallback() => SizedBox(
    width: radius * 2,
    height: radius * 2,
    child: Center(
      child: Text(
        name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase(),
        style: TextStyle(
          color: foregroundColor,
          fontWeight: FontWeight.w900,
          fontSize: fontSize,
        ),
      ),
    ),
  );

  Widget _avatar() => CircleAvatar(
    radius: radius,
    backgroundColor: backgroundColor,
    child: _fallback(),
  );
}
