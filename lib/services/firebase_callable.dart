import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:http/http.dart' as http;

/// Calls Firebase callable functions over HTTPS on Windows, where the
/// cloud_functions Flutter plugin has no native implementation.
Future<Map<String, dynamic>> callGymFunction(
  String name,
  Map<String, Object?> data,
) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) throw StateError('Sign in to continue.');
  final token = await user.getIdToken();
  if (token == null || token.isEmpty) throw StateError('Sign in to continue.');
  final projectId = Firebase.app().options.projectId;
  final uri = Uri.https('us-central1-$projectId.cloudfunctions.net', '/$name');
  final response = await http
      .post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'data': data}),
      )
      .timeout(const Duration(seconds: 25));
  final decoded = jsonDecode(response.body);
  if (decoded is! Map<String, dynamic>)
    throw StateError('Invalid response from $name.');
  final error = decoded['error'];
  if (error is Map) {
    throw StateError(
      error['message']?.toString() ?? 'Could not complete $name.',
    );
  }
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw StateError('Could not complete $name (${response.statusCode}).');
  }
  final result = decoded['result'] ?? decoded['data'];
  return result is Map
      ? Map<String, dynamic>.from(result)
      : <String, dynamic>{};
}
