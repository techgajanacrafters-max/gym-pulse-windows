import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cryptography/cryptography.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../data/gym_store.dart';
import 'firestore_sync_service.dart';

class SubscriptionSubmissionReceipt {
  const SubscriptionSubmissionReceipt({
    required this.id,
    required this.queuedForSync,
  });

  final String id;
  final bool queuedForSync;
}

class SubscriptionPaymentService {
  SubscriptionPaymentService({required this.store, required this.sync});

  final GymStore store;
  final FirestoreSyncService sync;

  static const _requestTimeout = Duration(seconds: 20);
  static final _transactionIdPattern = RegExp(r'^[A-Za-z0-9._/-]{6,128}$');

  static String? transactionIdError(String value) {
    final id = value.trim();
    if (id.length < 6 || id.length > 128) {
      return 'Enter a transaction ID that is 6–128 characters long.';
    }
    if (!_transactionIdPattern.hasMatch(id)) {
      return 'Use the exact UPI reference with letters, numbers, . _ / or - only.';
    }
    return null;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> submissions() async* {
    if (Firebase.apps.isEmpty) return;
    final auth = FirebaseAuth.instance;
    var uid = auth.currentUser?.uid;
    if (uid == null) {
      try {
        final cred = await auth.signInAnonymously().timeout(
          const Duration(seconds: 5),
        );
        uid = cred.user?.uid;
      } catch (_) {}
    }
    if (uid == null) return;
    yield* FirebaseFirestore.instance
        .collection('subscription_payment_submissions')
        .where('ownerUid', isEqualTo: uid)
        .limit(50)
        .snapshots();
  }

  Future<SubscriptionSubmissionReceipt> submit({
    required String cycle,
    required String transactionId,
    required String ownerName,
    String packageName = 'Growth',
    int? amountMinor,
  }) {
    return _submit(
      cycle: cycle,
      transactionId: transactionId,
      ownerName: ownerName,
      packageName: packageName,
      amountMinor: amountMinor,
    );
  }

  Future<SubscriptionSubmissionReceipt> _submit({
    required String cycle,
    required String transactionId,
    required String ownerName,
    String packageName = 'Growth',
    int? amountMinor,
  }) async {
    if (!{'monthly', 'yearly', 'two_year'}.contains(cycle) &&
        !RegExp(r'^years_\d+$').hasMatch(cycle)) {
      throw ArgumentError.value(cycle, 'cycle');
    }
    final enteredTransactionId = transactionId.trim();
    final validationError = transactionIdError(enteredTransactionId);
    if (validationError != null) throw FormatException(validationError);
    final normalizedTransactionId = enteredTransactionId.toUpperCase();
    if (Firebase.apps.isEmpty) {
      throw StateError('Firebase is not configured for this app.');
    }

    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous || user.email == null) {
      throw StateError(
        'Sign in with the gym owner email from the login screen before sending a subscription for review.',
      );
    }

    late final String tenantId;
    try {
      tenantId = await sync.prepareBillingWorkspace(
        ownerUid: user.uid,
        ownerName: ownerName,
      );
    } on FirebaseException catch (error) {
      throw StateError(_cloudError(error));
    } on TimeoutException {
      throw StateError(
        'Firebase did not confirm the gym workspace. Check internet access and retry.',
      );
    }
    final profile = await store.gymProfile();
    final gymName = (profile['name'] as String? ?? '').trim();
    final resolvedGymName = gymName.isNotEmpty ? gymName : 'My gym';
    final safeOwner = ownerName.trim().isNotEmpty
        ? ownerName.trim()
        : resolvedGymName;

    final digest = await Sha256().hash(utf8.encode(normalizedTransactionId));
    final id = digest.bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    final resolvedAmountMinor =
        amountMinor ?? (cycle == 'monthly' ? 49900 : 499000);
    final submissions = FirebaseFirestore.instance.collection(
      'subscription_payment_submissions',
    );
    final submissionRef = submissions.doc(id);

    final submission = <String, Object?>{
      'tenantId': tenantId,
      'gymName': resolvedGymName,
      'gymPhone': (profile['phone'] as String? ?? '').trim(),
      'ownerUid': user.uid,
      'ownerName': safeOwner,
      'ownerEmail': user.email ?? '',
      'package': packageName,
      'cycle': cycle,
      'amountMinor': resolvedAmountMinor,
      'currency': 'INR',
      'transactionId': normalizedTransactionId,
      'paymentMethod': 'UPI',
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
    };

    try {
      await submissionRef
          .set(submission)
          .timeout(
            _requestTimeout,
            onTimeout: () => throw TimeoutException(
              'Firebase has not confirmed the review request yet.',
            ),
          );
    } on TimeoutException {
      // Firestore persists writes locally and sends them when the connection
      // returns. Confirm from the server if possible; otherwise report the
      // queued state instead of a misleading timeout error.
      try {
        final serverCopy = await submissionRef
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 4));
        if (serverCopy.exists && serverCopy.data()?['ownerUid'] == user.uid) {
          return SubscriptionSubmissionReceipt(id: id, queuedForSync: false);
        }
        throw StateError(
          'Firebase did not accept this review request. Check the owner account and try again.',
        );
      } on TimeoutException {
        return SubscriptionSubmissionReceipt(id: id, queuedForSync: true);
      } on FirebaseException catch (error) {
        if (error.code == 'permission-denied') {
          throw StateError(
            'This transaction reference is already in use or the owner account is not enabled for payment review.',
          );
        }
        throw StateError(_cloudError(error));
      }
    } on FirebaseException catch (error) {
      if (error.code == 'permission-denied') {
        throw StateError(
          'Firebase denied this review request. Confirm the owner account and cloud rules, then retry.',
        );
      }
      throw StateError(_cloudError(error));
    }
    return SubscriptionSubmissionReceipt(id: id, queuedForSync: false);
  }

  static String _cloudError(FirebaseException error) => switch (error.code) {
    'unavailable' || 'network-request-failed' =>
      'Firebase is unreachable right now. Check the device internet or emulator DNS, then retry.',
    'deadline-exceeded' =>
      'Firebase did not respond in time. Check the connection before retrying.',
    'unauthenticated' =>
      'Your gym owner session expired. Sign in with the owner email and retry.',
    'permission-denied' =>
      'Firebase rules blocked this review request. Publish the current Firestore rules and confirm the owner account.',
    _ => error.message ?? error.code,
  };

  static String errorLabel(Object error) =>
      error.toString().replaceFirst('Bad state: ', '');
}
