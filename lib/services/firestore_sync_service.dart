import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/gym_store.dart';
import '../core/branding.dart' show setCustomGymLogoBytes;
import 'r2_asset_service.dart';
import 'firebase_callable.dart';

/// Offline-first, tenant-scoped replication between SQLite and Firestore.
/// SQLite triggers persist changes in a queue; credentials are never queued.
class FirestoreSyncService {
  FirestoreSyncService(this.store);

  final GymStore store;
  final ValueNotifier<String> status = ValueNotifier('Waiting for sign-in');
  final ValueNotifier<int> revision = ValueNotifier(0);
  final List<StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
  _listeners = [];
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _subscriptionListener;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _gymControlListener;
  Timer? _flushTimer;
  Timer? _retentionTimer;
  Future<void> _remoteWrites = Future<void>.value();
  bool _connected = false;
  bool get isConnected => _connected;
  final ValueNotifier<Map<String, dynamic>?> pendingAdminNotification =
      ValueNotifier<Map<String, dynamic>?>(null);
  Completer<void>? _workspacePreparation;
  bool _flushing = false;
  String? tenantId;
  DocumentReference<Map<String, dynamic>>? _gymOwnerWorkspace;
  String? _connectedUid;
  String? _localRole;
  String? _connectedWorkspaceId;
  Future<void> Function()? onWorkspaceConnected;
  String _requestedRole = 'ADMIN';
  String _requestedName = '';
  String? _requestedStaffUid;

  bool get isWorkspacePrepared {
    final uid = Firebase.apps.isEmpty
        ? null
        : FirebaseAuth.instance.currentUser?.uid;
    return tenantId != null &&
        uid != null &&
        _connectedUid == uid &&
        _connectedWorkspaceId == store.tenantId;
  }

  static String tenantPreferenceKey(String localId) =>
      'firebase.billing.tenant.$localId';

  static String _readableGymDocId(String gymName, String ownerUid) {
    final slug = gymName
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final base = slug.isEmpty
        ? 'gym'
        : (slug.length > 28 ? slug.substring(0, 28) : slug);
    final cleanUid = ownerUid.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
    final suffix = cleanUid.length >= 4
        ? cleanUid.substring(0, 4).toLowerCase()
        : DateTime.now().millisecondsSinceEpoch
              .toRadixString(36)
              .substring(0, 4);
    return '$base-$suffix';
  }

  static DocumentReference<Map<String, dynamic>> _gymReference(
    FirebaseFirestore firestore,
    String gymId,
  ) => firestore.collection('gyms').doc(gymId);

  static DocumentReference<Map<String, dynamic>> _ownerReference(
    DocumentReference<Map<String, dynamic>> gym,
    String ownerUid,
  ) => gym.collection('gym_owners').doc(ownerUid);

  /// Prepares only the owner/workspace records required by the billing review
  /// flow. This deliberately avoids waiting on the full local database sync.
  Future<String> prepareBillingWorkspace({
    required String ownerUid,
    required String ownerName,
  }) async {
    if (Firebase.apps.isEmpty) {
      throw StateError('Firebase is not configured for this app.');
    }

    final prefs = store.prefs;
    final workspaceKey = tenantPreferenceKey(store.tenantId);
    // A process may still hold a tenant ID from a previous anonymous or
    // email-auth session. Prefer the mapping for the current local workspace;
    // only reuse the in-memory value when it belongs to this exact UID.
    var resolvedTenantId = prefs.getString(workspaceKey);
    if ((resolvedTenantId == null || resolvedTenantId.trim().isEmpty) &&
        _connectedUid == ownerUid &&
        _connectedWorkspaceId == store.tenantId) {
      resolvedTenantId = tenantId;
    }
    var hasExistingOwnedGym = false;
    if (resolvedTenantId != null && resolvedTenantId.trim().isNotEmpty) {
      try {
        final existingGym = await _gymReference(
          FirebaseFirestore.instance,
          resolvedTenantId,
        ).get().timeout(const Duration(seconds: 6));
        hasExistingOwnedGym =
            existingGym.exists && existingGym.data()?['ownerUid'] == ownerUid;
      } on FirebaseException catch (error) {
        if (error.code != 'permission-denied') rethrow;
      }
      if (!hasExistingOwnedGym) {
        resolvedTenantId = await _findOwnedGym(ownerUid, store.tenantId);
      }
    }
    if (resolvedTenantId == null || resolvedTenantId.trim().isEmpty) {
      try {
        final existing = await FirebaseFirestore.instance
            .collection('users')
            .doc(ownerUid)
            .collection('gyms')
            .where('workspaceId', isEqualTo: store.tenantId)
            .limit(1)
            .get()
            .timeout(const Duration(seconds: 8));
        if (existing.docs.isNotEmpty) {
          resolvedTenantId = existing.docs.first.data()['tenantId'] as String?;
        }
      } on TimeoutException {
        throw StateError(
          'Firebase could not find this gym workspace yet. Check internet access and retry.',
        );
      }
    }

    if (resolvedTenantId != null &&
        resolvedTenantId.trim().isNotEmpty &&
        !hasExistingOwnedGym) {
      try {
        final candidate = await _gymReference(
          FirebaseFirestore.instance,
          resolvedTenantId,
        ).get().timeout(const Duration(seconds: 6));
        hasExistingOwnedGym =
            candidate.exists && candidate.data()?['ownerUid'] == ownerUid;
      } on FirebaseException catch (error) {
        if (error.code != 'permission-denied') rethrow;
      }
      if (!hasExistingOwnedGym) resolvedTenantId = null;
    }

    final isNewWorkspace = !hasExistingOwnedGym;
    final profile = await store.gymProfile();
    final rawGymName = (profile['name'] as String? ?? '').trim();
    final gymName = rawGymName.length < 2 ? 'My gym' : rawGymName;
    resolvedTenantId ??= _readableGymDocId(gymName, ownerUid);
    await prefs.setString(workspaceKey, resolvedTenantId);
    tenantId = resolvedTenantId;

    final safeOwnerName = ownerName.trim().isEmpty ? gymName : ownerName.trim();
    final ownerEmail = FirebaseAuth.instance.currentUser?.email?.trim();
    final firestore = FirebaseFirestore.instance;
    final gym = _gymReference(firestore, resolvedTenantId);
    final owner = _ownerReference(gym, ownerUid);
    final batch = firestore.batch();
    batch.set(gym, {
      'gymId': resolvedTenantId,
      'name': gymName,
      'ownerUid': ownerUid,
      'ownerName': safeOwnerName,
      if (ownerEmail != null && ownerEmail.isNotEmpty) 'ownerEmail': ownerEmail,
      'schemaVersion': 2,
      'updatedAt': FieldValue.serverTimestamp(),
      if (isNewWorkspace) ...{
        'createdAt': FieldValue.serverTimestamp(),
        'trialStartedAt': Timestamp.fromDate(store.trialStartedAt.toUtc()),
        'trialEndsAt': Timestamp.fromDate(store.trialEndsAt.toUtc()),
        'subscription': {'status': 'trial', 'package': store.selectedPackage},
      },
    }, SetOptions(merge: true));
    batch.set(owner, {
      'role': 'OWNER',
      'active': true,
      'name': safeOwnerName,
      if (ownerEmail != null && ownerEmail.isNotEmpty) 'email': ownerEmail,
      'joinedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    batch.set(
      firestore
          .collection('users')
          .doc(ownerUid)
          .collection('gyms')
          .doc(resolvedTenantId),
      {
        'tenantId': resolvedTenantId,
        'workspaceId': store.tenantId,
        'name': gymName,
        'userName': safeOwnerName,
        if (ownerEmail != null && ownerEmail.isNotEmpty) 'email': ownerEmail,
        'role': 'OWNER',
        'joinedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );

    try {
      await batch.commit().timeout(const Duration(seconds: 8));
      _gymOwnerWorkspace = owner;
    } on TimeoutException {
      // Firestore keeps the batch in its local write queue and sends it when
      // connectivity returns. The subsequent submission is queued behind it.
      status.value = 'Workspace setup queued for cloud sync';
    }
    return resolvedTenantId;
  }

  Future<void> connect({
    String localRole = 'ADMIN',
    String ownerName = '',
    String? expectedStaffUid,
    bool force = false,
    bool syncData = true,
  }) async {
    _requestedRole = localRole;
    _requestedName = ownerName;
    _requestedStaffUid = expectedStaffUid;
    final currentUid = Firebase.apps.isEmpty
        ? null
        : FirebaseAuth.instance.currentUser?.uid;
    if (!force &&
        _connected &&
        _connectedUid == currentUid &&
        _localRole == localRole &&
        _connectedWorkspaceId == store.tenantId) {
      return;
    }
    final pendingPreparation = _workspacePreparation;
    if (pendingPreparation != null && !pendingPreparation.isCompleted) {
      await pendingPreparation.future.timeout(const Duration(seconds: 20));
      if (!syncData && isWorkspacePrepared) return;
    }
    final preparation = Completer<void>();
    _workspacePreparation = preparation;
    if (_connected ||
        _gymControlListener != null ||
        _subscriptionListener != null ||
        _listeners.isNotEmpty) {
      await _stopListeners();
    }
    if (Firebase.apps.isEmpty) {
      status.value = 'Firebase is not configured';
      if (!preparation.isCompleted) preparation.complete();
      return;
    }
    if (localRole == 'STAFF' &&
        (expectedStaffUid == null ||
            expectedStaffUid.isEmpty ||
            expectedStaffUid != currentUid)) {
      status.value = 'Sign in with this staff email on this device';
      if (!preparation.isCompleted) preparation.complete();
      return;
    }
    status.value = 'Connecting to Firebase...';
    try {
      final auth = FirebaseAuth.instance;
      if (auth.currentUser == null) {
        if (localRole != 'ADMIN') {
          status.value =
              'Staff PIN is device-only · sign in with a cloud staff account to sync';
          if (!preparation.isCompleted) preparation.complete();
          return;
        }
        try {
          await auth.signInAnonymously();
        } on FirebaseAuthException catch (e) {
          if (e.code == 'admin-restricted-operation' ||
              e.code == 'operation-not-allowed') {
            status.value = 'Enable Anonymous (or Email) in Firebase Console';
            if (!preparation.isCompleted) preparation.complete();
            return;
          }
          rethrow;
        }
      }
      final uid = auth.currentUser!.uid;
      final prefs = await SharedPreferences.getInstance();
      tenantId = prefs.getString(tenantPreferenceKey(store.tenantId));

      final profile = await store.gymProfile();
      final gymName = (profile['name'] as String? ?? 'My gym').trim();
      final safeName = gymName.length < 2 ? 'My gym' : gymName;
      final safeOwner = ownerName.trim().isEmpty ? safeName : ownerName.trim();

      // Device installs can carry a tenant ID from a different Firebase
      // project or from an account that no longer owns that gym. Never keep
      // syncing that stale ID just because it is cached in preferences.
      if (localRole == 'ADMIN' && tenantId != null && tenantId!.isNotEmpty) {
        final selectedGym = _gymReference(
          FirebaseFirestore.instance,
          tenantId!,
        );
        var belongsToCurrentOwner = false;
        try {
          final snapshot = await selectedGym.get().timeout(
            const Duration(seconds: 6),
          );
          belongsToCurrentOwner =
              snapshot.exists && snapshot.data()?['ownerUid'] == uid;
        } on FirebaseException catch (error) {
          if (error.code != 'permission-denied') rethrow;
        }
        if (!belongsToCurrentOwner) {
          final resolved = await _findOwnedGym(uid, store.tenantId);
          if (resolved != null) {
            tenantId = resolved;
            await prefs.setString(
              tenantPreferenceKey(store.tenantId),
              resolved,
            );
          } else {
            if (auth.currentUser!.isAnonymous != true) {
              throw StateError(
                'This email is not an active owner of the selected gym. Sign in with the gym owner account or ask the owner to link this device.',
              );
            }
            tenantId = null;
            await prefs.remove(tenantPreferenceKey(store.tenantId));
          }
        }
      }

      if (tenantId == null || tenantId!.isEmpty) {
        if (localRole != 'ADMIN') {
          status.value = 'Sign in with your cloud staff account to sync';
          if (!preparation.isCompleted) preparation.complete();
          return;
        }
        final existingGym = await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .collection('gyms')
            .where('workspaceId', isEqualTo: store.tenantId)
            .limit(1)
            .get();
        if (existingGym.docs.isNotEmpty) {
          tenantId = existingGym.docs.first.data()['tenantId'] as String?;
        }
        tenantId ??= await _createSparkTenant(
          name: safeName,
          ownerName: safeOwner,
          ownerUid: uid,
        );
        await prefs.setString(tenantPreferenceKey(store.tenantId), tenantId!);
      }

      final firestore = FirebaseFirestore.instance;
      final gym = _gymReference(firestore, tenantId!);
      DocumentReference<Map<String, dynamic>> ownerWorkspace;

      status.value = 'Syncing data to cloud...';
      late final DocumentSnapshot<Map<String, dynamic>> gymSnapshot;
      try {
        gymSnapshot = await gym.get().timeout(const Duration(seconds: 5));
      } on FirebaseException catch (error) {
        if (error.code == 'permission-denied') {
          throw StateError(
            'This Firebase account cannot access the selected gym. It may be linked to a different owner account, or the Firestore rules are not active for this project.',
          );
        }
        rethrow;
      }
      _localRole = localRole;
      _connectedUid = uid;
      _connectedWorkspaceId = store.tenantId;
      _listenToGymControl(gym);
      await _applyCloudTrialData(gymSnapshot.data());
      final initialControl = gymSnapshot.data()?['adminControl'];
      final control = initialControl is Map
          ? Map<String, dynamic>.from(initialControl)
          : <String, dynamic>{};
      final initialStatus = control['status']?.toString().toLowerCase();
      if (initialStatus == 'paused' || initialStatus == 'stopped') {
        await store.applyCloudAdminControl(
          status: initialStatus!,
          message: control['message']?.toString() ?? '',
        );
        revision.value++;
        status.value = initialStatus == 'stopped'
            ? 'Access stopped by platform admin'
            : 'Access paused by platform admin';
        if (!preparation.isCompleted) preparation.complete();
        return;
      }

      if (localRole == 'ADMIN') {
        final legacyGym = firestore.collection('tenants').doc(tenantId);
        DocumentSnapshot<Map<String, dynamic>>? legacySnapshot;
        try {
          legacySnapshot = await legacyGym.get().timeout(
            const Duration(seconds: 8),
          );
        } on FirebaseException catch (error) {
          // A fresh project has no legacy tenant document. Its absence is
          // expected and must not block the canonical gym bootstrap.
          if (error.code != 'permission-denied') rethrow;
        }
        final hasLegacyGym = legacySnapshot?.exists == true;
        await _applyCloudTrialData(
          gymSnapshot.data() ?? legacySnapshot?.data(),
        );
        final isNewGym = !gymSnapshot.exists;
        if (isNewGym && hasLegacyGym) {
          final legacyOwnerUid = legacySnapshot?.data()?['ownerUid'] as String?;
          if (legacyOwnerUid != null && legacyOwnerUid != uid) {
            throw StateError(
              'This legacy gym belongs to another cloud owner. Sign in with its owner account to migrate it.',
            );
          }
          final legacyData = Map<String, dynamic>.from(
            legacySnapshot?.data() ?? const <String, dynamic>{},
          )..remove('subscription');
          legacyData['ownerUid'] = uid;
          legacyData['schemaVersion'] = 2;
          await gym.set(legacyData, SetOptions(merge: true));
        }
        await gym.set({
          'name': safeName,
          'ownerUid': uid,
          'ownerName': safeOwner,
          if (auth.currentUser?.email != null)
            'ownerEmail': auth.currentUser!.email,
          'workspaceId': store.tenantId,
          'schemaVersion': 2,
          if (isNewGym && !hasLegacyGym) ...{
            'createdAt': FieldValue.serverTimestamp(),
            'trialStartedAt': Timestamp.fromDate(store.trialStartedAt.toUtc()),
            'trialEndsAt': Timestamp.fromDate(store.trialEndsAt.toUtc()),
            'subscription': {
              'status': 'trial',
              'package': store.selectedPackage,
            },
          },
        }, SetOptions(merge: true));

        ownerWorkspace = _ownerReference(gym, uid);
        await ownerWorkspace.set({
          'role': 'OWNER',
          'active': true,
          'name': safeOwner,
          if (auth.currentUser?.email != null) 'email': auth.currentUser!.email,
          'joinedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        if (hasLegacyGym) {
          await _migrateLegacyGym(
            legacyGym: legacyGym,
            gym: gym,
            ownerWorkspace: ownerWorkspace,
            ownerUid: uid,
            fallbackOwnerName: safeOwner,
          );
        }
        await firestore
            .collection('users')
            .doc(uid)
            .collection('gyms')
            .doc(gym.id)
            .set({
              'tenantId': gym.id,
              'workspaceId': store.tenantId,
              'name': safeName,
              'userName': safeOwner,
              if (auth.currentUser?.email != null)
                'email': auth.currentUser!.email,
              'role': 'OWNER',
              'joinedAt': FieldValue.serverTimestamp(),
            }, SetOptions(merge: true));
      } else {
        if (!gymSnapshot.exists) {
          throw StateError(
            'Ask the gym owner to open the app once to migrate this gym to the new cloud structure.',
          );
        }
        await _applyCloudTrialData(gymSnapshot.data());
        final ownerUid = gymSnapshot.data()?['ownerUid'] as String?;
        if (ownerUid == null || ownerUid.isEmpty) {
          throw StateError('This gym does not have an owner record yet.');
        }
        ownerWorkspace = _ownerReference(gym, ownerUid);
        final staff = await ownerWorkspace.collection('staffs').doc(uid).get();
        if (staff.data()?['role'] != 'STAFF' ||
            staff.data()?['active'] != true) {
          final legacyMembership = await firestore
              .doc('tenants/${gym.id}/memberships/$uid')
              .get();
          if (legacyMembership.data()?['role'] != 'STAFF' ||
              legacyMembership.data()?['active'] != true) {
            throw StateError(
              'This account does not have active staff access to this gym.',
            );
          }
        }
      }

      _gymOwnerWorkspace = ownerWorkspace;

      _connectedUid = uid;
      _connectedWorkspaceId = store.tenantId;
      if (!preparation.isCompleted) preparation.complete();

      // Subscription payment review only needs a tenant identity and an
      // active owner membership. Let the payment flow proceed without waiting
      // for the entire offline database to upload or download first.
      if (!syncData) {
        _localRole = localRole;
        _connected = true;
        _connectedUid = uid;
        _connectedWorkspaceId = store.tenantId;
        status.value = 'Cloud workspace ready';
        _listenToSubscription(ownerWorkspace);
        await _notifyWorkspaceConnected();
        return;
      }

      _localRole = localRole;
      if (localRole == 'ADMIN') {
        await _migrateLegacyRootCollections(
          gymId: gym.id,
          ownerWorkspace: ownerWorkspace,
        );
      }
      final marker = await ownerWorkspace.collection('_meta').doc('sync').get();
      final markerInitialized = marker.data()?['initialized'] == true;
      var hasCloudRows = false;
      if (!markerInitialized) {
        for (final name in [
          ...GymStore.cloudTables,
          'reports',
          'payment_reports',
        ]) {
          final sample = await ownerWorkspace.collection(name).limit(1).get();
          if (sample.docs.isNotEmpty) {
            hasCloudRows = true;
            break;
          }
        }
      }
      final cloudIsSource = markerInitialized || hasCloudRows;
      if (cloudIsSource || localRole == 'STAFF') {
        await _downloadInitialDatabase(ownerWorkspace);
      } else {
        await _uploadInitialDatabase(ownerWorkspace);
        await ownerWorkspace.collection('_meta').doc('sync').set({
          'initialized': true,
          'schema': 3,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }

      final initialQueueSynced = await _flushQueue(ownerWorkspace, gym);
      await store.pruneLocalActivityCache();

      _connected = true;
      _connectedUid = uid;
      _localRole = localRole;
      _connectedWorkspaceId = store.tenantId;
      _listenToRemoteChanges(ownerWorkspace);
      await _notifyWorkspaceConnected();
      if (localRole == 'ADMIN') {
        unawaited(_compactLegacyCloudData(gym.id, prefs));
      }
      _flushTimer?.cancel();
      _flushTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        if (_connected) {
          unawaited(_flushQueue(ownerWorkspace, gym).then<void>((_) {}));
        } else {
          unawaited(
            connect(
              localRole: _requestedRole,
              ownerName: _requestedName,
              expectedStaffUid: _requestedStaffUid,
            ),
          );
        }
      });
      _retentionTimer?.cancel();
      _retentionTimer = Timer.periodic(const Duration(hours: 12), (_) {
        if (_connected) unawaited(store.pruneLocalActivityCache());
      });
      status.value = initialQueueSynced
          ? 'Synced'
          : 'Offline · changes saved on this device';
    } catch (error) {
      if (!preparation.isCompleted) preparation.complete();
      _connected = false;
      final message = error.toString();
      debugPrint('GymPulse Firestore sync error: $message');
      String friendlyStatus;
      if (store.adminAccessBlocked) {
        friendlyStatus = store.adminAccessStatus == 'stopped'
            ? 'Access stopped by platform admin'
            : 'Access paused by platform admin';
      } else if (message.contains('permission-denied') ||
          message.contains('PERMISSION_DENIED')) {
        friendlyStatus =
            'This cloud account cannot access this gym. Sign in as its active owner or staff member.';
      } else if (message.contains('CONFIGURATION_NOT_FOUND') ||
          message.contains('configuration-not-found')) {
        friendlyStatus = 'Enable Anonymous Auth in Firebase Console';
      } else if (message.contains('UNAUTHENTICATED') ||
          message.contains('unauthenticated')) {
        friendlyStatus = 'Enable Anonymous Auth in Firebase Console';
      } else if (message.contains('NOT_FOUND') ||
          message.contains('not-found')) {
        friendlyStatus = 'Database not found in Firebase Console';
      } else {
        friendlyStatus = 'Offline · $message';
      }
      status.value = friendlyStatus;
      _flushTimer ??= Timer.periodic(const Duration(seconds: 30), (_) {
        unawaited(
          connect(
            localRole: _requestedRole,
            ownerName: _requestedName,
            expectedStaffUid: _requestedStaffUid,
          ),
        );
      });
    }
  }

  Future<void> _notifyWorkspaceConnected() async {
    try {
      await onWorkspaceConnected?.call();
    } catch (error) {
      debugPrint('GymPulse web push token refresh deferred: $error');
    }
  }

  Future<String?> _findOwnedGym(String uid, String localWorkspaceId) async {
    final firestore = FirebaseFirestore.instance;
    final userGyms = await firestore
        .collection('users')
        .doc(uid)
        .collection('gyms')
        .get()
        .timeout(const Duration(seconds: 8));
    final ownerMappings = userGyms.docs
        .where((doc) => doc.data()['role'] == 'OWNER')
        .toList();
    final localMappings = ownerMappings
        .where((doc) => doc.data()['workspaceId'] == localWorkspaceId)
        .toList();
    final mappings = localMappings.length == 1
        ? localMappings
        : ownerMappings.length == 1
        ? ownerMappings
        : const [];
    for (final mapping in mappings) {
      try {
        final gym = await _gymReference(firestore, mapping.id).get();
        if (gym.exists && gym.data()?['ownerUid'] == uid) return mapping.id;
      } on FirebaseException catch (error) {
        if (error.code != 'permission-denied') rethrow;
      }
    }

    final owned = await firestore
        .collection('gyms')
        .where('ownerUid', isEqualTo: uid)
        .limit(2)
        .get()
        .timeout(const Duration(seconds: 8));
    if (owned.docs.length == 1) return owned.docs.single.id;
    if (owned.docs.length > 1) {
      final matchingName = owned.docs.where(
        (doc) => doc.data()['workspaceId'] == localWorkspaceId,
      );
      if (matchingName.length == 1) return matchingName.single.id;
    }
    return null;
  }

  Future<void> _compactLegacyCloudData(
    String tenantId,
    SharedPreferences prefs,
  ) async {
    final key = 'cloud.data_minimized_v1.$tenantId';
    if (prefs.getBool(key) == true) return;
    final lastAttempt = prefs.getInt('$key.attemptedAt') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - lastAttempt < const Duration(days: 1).inMilliseconds) return;
    await prefs.setInt('$key.attemptedAt', now);
    try {
      await callGymFunction('compactGymCloudData', {'tenantId': tenantId});
      await prefs.setBool(key, true);
    } catch (error) {
      debugPrint('GymPulse legacy cloud cleanup deferred: $error');
    }
  }

  Future<void> _migrateLegacyGym({
    required DocumentReference<Map<String, dynamic>> legacyGym,
    required DocumentReference<Map<String, dynamic>> gym,
    required DocumentReference<Map<String, dynamic>> ownerWorkspace,
    required String ownerUid,
    required String fallbackOwnerName,
  }) async {
    final marker = ownerWorkspace.collection('_meta').doc('migration');
    if ((await marker.get()).data()?['completed'] == true) return;

    final source = await legacyGym.get();
    if (!source.exists) return;
    final legacyOwnerUid = source.data()?['ownerUid'] as String?;
    if (legacyOwnerUid != null && legacyOwnerUid != ownerUid) {
      throw StateError(
        'Only this gym’s owner can move its data into the new Firestore structure.',
      );
    }

    final firestore = FirebaseFirestore.instance;
    final gymId = gym.id;
    final legacyOwner = await legacyGym
        .collection('memberships')
        .doc(ownerUid)
        .get();
    final legacyOwnerData = Map<String, dynamic>.from(
      legacyOwner.data() ?? const <String, dynamic>{},
    );
    legacyOwnerData.addAll({
      'role': 'OWNER',
      'active': true,
      'name': legacyOwnerData['name'] ?? fallbackOwnerName,
    });
    await ownerWorkspace.set(legacyOwnerData, SetOptions(merge: true));

    final legacyGymData = Map<String, dynamic>.from(
      source.data() ?? const <String, dynamic>{},
    )..remove('subscription');
    legacyGymData['ownerUid'] = ownerUid;
    legacyGymData['ownerName'] = legacyOwnerData['name'];
    legacyGymData['schemaVersion'] = 2;
    await gym.set(legacyGymData, SetOptions(merge: true));

    Future<void> copyCollection(String name) async {
      final snapshot = await legacyGym.collection(name).get();
      WriteBatch batch = firestore.batch();
      var pending = 0;
      for (final document in snapshot.docs) {
        batch.set(
          ownerWorkspace.collection(name).doc(document.id),
          document.data(),
          SetOptions(merge: true),
        );
        pending++;
        if (pending == 400) {
          await batch.commit();
          batch = firestore.batch();
          pending = 0;
        }
      }
      if (pending > 0) await batch.commit();
    }

    for (final name in [
      ...GymStore.cloudTables,
      'reports',
      'payment_reports',
    ]) {
      await copyCollection(name);
    }

    final oldStaffAccounts = await legacyGym.collection('staff_accounts').get();
    final oldMemberships = await legacyGym.collection('memberships').get();
    final staffByUid = <String, Map<String, dynamic>>{};
    for (final row in oldStaffAccounts.docs) {
      staffByUid[row.id] = Map<String, dynamic>.from(row.data());
    }
    for (final row in oldMemberships.docs) {
      final data = Map<String, dynamic>.from(row.data());
      if (data['role'] != 'STAFF') continue;
      staffByUid.putIfAbsent(row.id, () => {}).addAll(data);
    }
    WriteBatch staffBatch = firestore.batch();
    var staffPending = 0;
    final gymName = legacyGymData['name']?.toString() ?? 'GymPulse gym';
    for (final entry in staffByUid.entries) {
      final staffData = Map<String, dynamic>.from(entry.value)
        ..['uid'] = entry.key
        ..['role'] = 'STAFF'
        ..['active'] =
            entry.value['active'] ?? entry.value['is_active'] ?? true;
      final staffEmail = staffData['email']?.toString().trim().toLowerCase();
      if (staffEmail != null && staffEmail.isNotEmpty) {
        staffData['email'] = staffEmail;
      }
      staffBatch.set(
        ownerWorkspace.collection('staffs').doc(entry.key),
        staffData,
        SetOptions(merge: true),
      );
      staffPending++;
      if (staffData['active'] == true &&
          staffEmail != null &&
          staffEmail.isNotEmpty) {
        staffBatch.set(
          firestore
              .collection('users')
              .doc(entry.key)
              .collection('gyms')
              .doc(gymId),
          {
            'tenantId': gymId,
            'workspaceId': gymId,
            'name': gymName,
            'userName': staffData['name']?.toString() ?? staffEmail,
            'email': staffEmail,
            'role': 'STAFF',
            'staffUid': entry.key,
            'joinedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
        staffPending++;
      }
      if (staffPending == 400) {
        await staffBatch.commit();
        staffBatch = firestore.batch();
        staffPending = 0;
      }
    }
    if (staffPending > 0) await staffBatch.commit();

    final oldSubscriptions = await legacyGym.collection('subscription').get();
    final subscriptions = ownerWorkspace.collection('subscriptions');
    for (final oldSubscription in oldSubscriptions.docs) {
      final target = subscriptions.doc(oldSubscription.id);
      if (!(await target.get()).exists) {
        await target.set(oldSubscription.data(), SetOptions(merge: true));
      }
    }
    final currentSubscription = await subscriptions.doc('current').get();
    final currentData = currentSubscription.data();
    if (currentData != null && currentData['status'] == 'active') {
      await gym.set({
        'subscription': {
          'status': 'active',
          'package': currentData['package'] ?? 'Growth',
          'cycle': currentData['cycle'],
          'packageEndsAt': currentData['packageEndsAt'],
        },
      }, SetOptions(merge: true));
    }

    await gym.set({'schemaVersion': 2}, SetOptions(merge: true));
    await marker.set({
      'completed': true,
      'source': 'tenants',
      'completedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> _migrateLegacyRootCollections({
    required String gymId,
    required DocumentReference<Map<String, dynamic>> ownerWorkspace,
  }) async {
    final marker = ownerWorkspace
        .collection('_meta')
        .doc('root_collection_migration_v1');
    if ((await marker.get()).data()?['completed'] == true) return;

    const sourceTargets = <String, String>{
      'members': 'members',
      'attendance': 'attendance',
      'payments': 'payments',
      'payment_report': 'payment_reports',
      'attendance_report': 'reports',
      'staff_accounts': 'staffs',
      'memberships': 'membership_history',
    };
    const gymFields = ['tenantId', 'tenant_id', 'gymId', 'gym_id'];
    final firestore = FirebaseFirestore.instance;
    var imported = 0;
    final skipped = <String, int>{};

    for (final entry in sourceTargets.entries) {
      final sourceById =
          <String, QueryDocumentSnapshot<Map<String, dynamic>>>{};
      for (final field in gymFields) {
        final snapshot = await firestore
            .collection(entry.key)
            .where(field, isEqualTo: gymId)
            .get();
        for (final document in snapshot.docs) {
          sourceById[document.id] = document;
        }
      }

      for (final sourceDocument in sourceById.values) {
        final data = Map<String, dynamic>.from(sourceDocument.data());
        final role = (data['role'] ?? '').toString().toUpperCase();
        final hasMemberReference =
            data.containsKey('memberId') || data.containsKey('member_id');
        var targetCollection = entry.value;
        if (entry.key == 'memberships') {
          if (role == 'STAFF') {
            targetCollection = 'staffs';
          } else if (!hasMemberReference) {
            skipped[entry.key] = (skipped[entry.key] ?? 0) + 1;
            continue;
          }
        }
        if (entry.key == 'staff_accounts' &&
            role.isNotEmpty &&
            role != 'STAFF') {
          skipped[entry.key] = (skipped[entry.key] ?? 0) + 1;
          continue;
        }

        for (final field in gymFields) {
          data.remove(field);
        }
        if (targetCollection == 'members') {
          data.remove('photo_path');
          if (!(data['photo_url'] as String? ?? '').startsWith('r2:')) {
            data.remove('photo_url');
          }
        }
        if (targetCollection == 'staffs') {
          data['role'] = 'STAFF';
          data['active'] ??= data.remove('is_active') ?? true;
        }

        final target = ownerWorkspace
            .collection(targetCollection)
            .doc(sourceDocument.id);
        if ((await target.get()).exists) {
          skipped[entry.key] = (skipped[entry.key] ?? 0) + 1;
          continue;
        }
        await target.set(data);
        imported++;
      }
    }

    await marker.set({
      'completed': true,
      'source': 'tenant-tagged-root-collections',
      'importedDocuments': imported,
      'skippedDocuments': skipped.values.fold<int>(
        0,
        (total, value) => total + value,
      ),
      'completedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<String> _createSparkTenant({
    required String name,
    required String ownerName,
    required String ownerUid,
  }) async {
    final firestore = FirebaseFirestore.instance;
    final safeName = name.trim().length < 2 ? 'My gym' : name.trim();
    final tenantId = _readableGymDocId(safeName, ownerUid);
    final tenant = firestore.collection('gyms').doc(tenantId);
    final owner = tenant.collection('gym_owners').doc(ownerUid);
    final userGym = firestore
        .collection('users')
        .doc(ownerUid)
        .collection('gyms')
        .doc(tenant.id);
    final safeOwner = ownerName.trim().isEmpty ? safeName : ownerName.trim();
    final ownerEmail = FirebaseAuth.instance.currentUser?.email;
    final batch = firestore.batch();
    batch.set(tenant, {
      'gymId': tenant.id,
      'name': safeName,
      'ownerUid': ownerUid,
      'ownerName': safeOwner,
      if (ownerEmail != null && ownerEmail.isNotEmpty) 'ownerEmail': ownerEmail,
      'schemaVersion': 2,
      'createdAt': Timestamp.fromDate(store.trialStartedAt.toUtc()),
      'updatedAt': FieldValue.serverTimestamp(),
      'trialStartedAt': Timestamp.fromDate(store.trialStartedAt.toUtc()),
      'trialEndsAt': Timestamp.fromDate(store.trialEndsAt.toUtc()),
      'subscription': {'status': 'trial', 'package': store.selectedPackage},
    });
    batch.set(owner, {
      'role': 'OWNER',
      'active': true,
      'name': safeOwner,
      if (ownerEmail != null) 'email': ownerEmail,
      'joinedAt': FieldValue.serverTimestamp(),
    });
    batch.set(userGym, {
      'tenantId': tenant.id,
      'workspaceId': store.tenantId,
      'name': safeName,
      'userName': safeOwner,
      if (ownerEmail != null) 'email': ownerEmail,
      'role': 'OWNER',
      'joinedAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
    return tenant.id;
  }

  Future<void> _stopListeners() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    _retentionTimer?.cancel();
    _retentionTimer = null;
    for (final listener in _listeners) {
      await listener.cancel();
    }
    _listeners.clear();
    await _subscriptionListener?.cancel();
    _subscriptionListener = null;
    await _gymControlListener?.cancel();
    _gymControlListener = null;
    _connected = false;
    _connectedUid = null;
    _localRole = null;
    _connectedWorkspaceId = null;
    _gymOwnerWorkspace = null;
  }

  Future<void> _uploadInitialDatabase(
    DocumentReference<Map<String, dynamic>> tenant,
  ) async {
    final firestore = FirebaseFirestore.instance;
    var batch = firestore.batch();
    var pending = 0;
    for (final collection in _tablesForRole) {
      final rows = await store.allCloudRows(collection);
      for (final row in rows) {
        final id = _documentId(collection, row);
        if (id == null) continue;
        batch.set(
          tenant.collection(collection).doc(id),
          await _prepareCloudRow(collection, row),
          SetOptions(merge: true),
        );
        pending++;
        if (pending == 450) {
          await batch.commit();
          batch = firestore.batch();
          pending = 0;
        }
      }
    }
    if (pending > 0) await batch.commit();
  }

  Future<void> _downloadInitialDatabase(
    DocumentReference<Map<String, dynamic>> tenant,
  ) async {
    // Parent collections precede records that refer to them.
    for (final collection in _tablesForRole) {
      final query = _retainedActivityQuery(tenant, collection);
      final snapshot = await query.get();
      for (final doc in snapshot.docs) {
        if (await store.hasPendingSyncChange(collection, doc.id)) continue;
        final data = await _materializeCloudRow(
          collection,
          doc.id,
          _decode(doc.data()),
        );
        await store.applyCloudDocument(collection, doc.id, data);
        await _refreshCustomGymLogo(collection, doc.id, data);
      }
    }
    await _refreshCustomGymLogo('settings', 'gym.logo_image.v1', {
      'value': await store.setting('gym.logo_image.v1', ''),
    });
    revision.value++;
  }

  void _listenToRemoteChanges(DocumentReference<Map<String, dynamic>> tenant) {
    for (final collection in _tablesForRole) {
      final subscription = _retainedActivityQuery(tenant, collection)
          .snapshots()
          .listen(
            (snapshot) {
              _remoteWrites = _remoteWrites
                  .then((_) async {
                    for (final change in snapshot.docChanges) {
                      if (await store.hasPendingSyncChange(
                        collection,
                        change.doc.id,
                      )) {
                        continue;
                      }
                      final remote = change.type == DocumentChangeType.removed
                          ? null
                          : await _materializeCloudRow(
                              collection,
                              change.doc.id,
                              _decode(change.doc.data()),
                            );
                      await store.applyCloudDocument(
                        collection,
                        change.doc.id,
                        remote,
                      );
                      await _refreshCustomGymLogo(
                        collection,
                        change.doc.id,
                        remote,
                      );
                      revision.value++;
                    }
                    status.value = 'Synced';
                  })
                  .catchError((Object error) {
                    status.value = 'Sync needs attention';
                    debugPrint('GymPulse remote update failed: $error');
                  });
            },
            onError: (Object error) {
              status.value = 'Offline · changes saved on this device';
              debugPrint('GymPulse Firestore listener paused: $error');
            },
          );
      _listeners.add(subscription);
    }
    _listenToSubscription(tenant);
    _listenToPublicCheckins(tenant);
  }

  void _listenToPublicCheckins(DocumentReference<Map<String, dynamic>> tenant) {
    final gymDocRef = tenant.parent.parent;
    if (gymDocRef == null) return;
    final sub = gymDocRef
        .collection('public_checkins')
        .where('processed', isEqualTo: false)
        .snapshots()
        .listen(
          (snapshot) {
            _remoteWrites = _remoteWrites.then((_) async {
              for (final doc in snapshot.docs) {
                await _applyPublicCheckin(doc);
              }
            });
          },
          onError: (Object error) {
            debugPrint('GymPulse public_checkins listener error: $error');
          },
        );
    _listeners.add(sub);
  }

  Future<void> _applyPublicCheckin(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final data = doc.data();
    if (data['processed'] == true) return;
    final identifier = (data['identifier']?.toString() ?? '').trim();
    final action = (data['action']?.toString() ?? 'checkin').toLowerCase();
    final dateStr = (data['date']?.toString() ?? '').trim();
    final timeStr = (data['time']?.toString() ?? '').trim();

    final parsedDate = DateTime.tryParse(dateStr) ?? DateTime.now();
    final timeParts = timeStr.split(':');
    final stamp = DateTime(
      parsedDate.year,
      parsedDate.month,
      parsedDate.day,
      timeParts.isNotEmpty ? (int.tryParse(timeParts[0]) ?? 9) : 9,
      timeParts.length > 1 ? (int.tryParse(timeParts[1]) ?? 0) : 0,
      timeParts.length > 2 ? (int.tryParse(timeParts[2]) ?? 0) : 0,
    );

    final members = await store.members(filter: 'All');
    final cleanLower = identifier.toLowerCase();
    final digitsOnly = identifier.replaceAll(RegExp(r'\D'), '');
    Map<String, Object?>? matched;
    for (final m in members) {
      if (m['status'] == 'INACTIVE') continue;
      final code = (m['member_code'] as String? ?? '').trim().toLowerCase();
      final phone = (m['phone'] as String? ?? '').trim();
      final phoneDigits = phone.replaceAll(RegExp(r'\D'), '');
      final qr = (m['qr_payload'] as String? ?? '').trim().toLowerCase();
      if ((code.isNotEmpty && code == cleanLower) ||
          (qr.isNotEmpty && qr == cleanLower) ||
          (digitsOnly.length >= 6 && phoneDigits == digitsOnly) ||
          phone == identifier) {
        matched = m;
        break;
      }
    }

    if (matched == null) {
      await doc.reference.set({
        'processed': true,
        'resultStatus': 'ERROR',
        'resultMessage': 'Invalid member. Member ID or phone not found.',
      }, SetOptions(merge: true));
      return;
    }

    final memberId = (matched['id'] as num).toInt();
    final memberName = matched['name'] as String? ?? 'Member';
    final memberCode = matched['member_code'] as String? ?? '';
    final memberStatus = (matched['status'] as String? ?? 'ACTIVE')
        .toUpperCase();
    final dueDate = (matched['due_date'] as String? ?? '').trim();

    try {
      final dayKey = DateTime(
        parsedDate.year,
        parsedDate.month,
        parsedDate.day,
      ).toIso8601String().substring(0, 10);

      if (action == 'checkin') {
        if (memberStatus == 'FROZEN') {
          await doc.reference.set({
            'processed': true,
            'memberName': memberName,
            'memberCode': memberCode,
            'resultStatus': 'ERROR',
            'resultMessage':
                'Membership is frozen. Please contact the gym desk.',
          }, SetOptions(merge: true));
          return;
        }
        if (dueDate.isNotEmpty && dueDate.compareTo(dayKey) < 0) {
          await doc.reference.set({
            'processed': true,
            'memberName': memberName,
            'memberCode': memberCode,
            'resultStatus': 'ERROR',
            'resultMessage':
                'Membership expired on $dueDate. Please renew at the gym desk.',
          }, SetOptions(merge: true));
          return;
        }
      }
      final existing = await store.db.query(
        'attendance',
        where: 'member_id=? AND substr(check_in,1,10)=?',
        whereArgs: [memberId, dayKey],
        orderBy: 'check_in DESC',
        limit: 1,
      );

      if (action == 'checkout') {
        if (existing.isEmpty ||
            (existing.first['status'] as String? ?? '') == 'ABSENT' ||
            (existing.first['check_out'] as String? ?? '').isNotEmpty) {
          await doc.reference.set({
            'processed': true,
            'memberName': memberName,
            'memberCode': memberCode,
            'resultStatus': 'ERROR',
            'resultMessage':
                'No active check-in found for $dayKey. Check in first.',
          }, SetOptions(merge: true));
          return;
        }
        await store.db.update(
          'attendance',
          {'check_out': stamp.toIso8601String(), 'status': 'CHECKED_OUT'},
          where: 'id=?',
          whereArgs: [existing.first['id']],
        );
        await doc.reference.set({
          'processed': true,
          'memberName': memberName,
          'memberCode': memberCode,
          'resultStatus': 'OK',
          'resultMessage': 'Checked out successfully!',
        }, SetOptions(merge: true));
      } else {
        await store.recordAttendanceWithTimes(
          memberId: memberId,
          date: parsedDate,
          checkIn: stamp,
          source: 'qr',
          handledBy: 'Gym Wall QR',
          handledByRole: 'MEMBER',
        );
        await doc.reference.set({
          'processed': true,
          'memberName': memberName,
          'memberCode': memberCode,
          'resultStatus': 'OK',
          'resultMessage': 'Checked in successfully!',
        }, SetOptions(merge: true));
      }
      revision.value++;
    } catch (e) {
      await doc.reference.set({
        'processed': true,
        'memberName': memberName,
        'memberCode': memberCode,
        'resultStatus': 'ERROR',
        'resultMessage': e.toString(),
      }, SetOptions(merge: true));
    }
  }

  void _listenToSubscription(DocumentReference<Map<String, dynamic>> tenant) {
    _subscriptionListener?.cancel();
    _subscriptionListener = tenant
        .collection('subscriptions')
        .doc('current')
        .snapshots()
        .listen(
          (snapshot) => unawaited(_applyCloudSubscription(snapshot)),
          onError: (Object error) {
            debugPrint('GymPulse subscription listener error: $error');
          },
        );
  }

  void _listenToGymControl(DocumentReference<Map<String, dynamic>> gym) {
    _gymControlListener?.cancel();
    _gymControlListener = gym.snapshots().listen(
      (snapshot) => unawaited(_applyCloudAdminControl(snapshot)),
      onError: (Object error) {
        debugPrint('GymPulse admin access listener error: $error');
      },
    );
  }

  Future<void> _applyCloudAdminControl(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) async {
    if (!snapshot.exists) return;
    final docData = snapshot.data() ?? <String, dynamic>{};
    final rawControl = docData['adminControl'];
    final control = rawControl is Map
        ? Map<String, dynamic>.from(rawControl)
        : <String, dynamic>{};
    final rawStatus = control['status']?.toString().toLowerCase();
    final nextStatus = {'paused', 'stopped'}.contains(rawStatus)
        ? rawStatus!
        : 'active';
    final previousStatus = store.adminAccessStatus;
    final message = control['message']?.toString() ?? '';
    final changed =
        previousStatus != nextStatus || store.adminAccessMessage != message;
    if (changed) {
      await store.applyCloudAdminControl(status: nextStatus, message: message);
    }

    // Sync live subscription / trial date edits from admin web
    final rawSub = docData['subscription'];
    if (rawSub is Map) {
      final sub = Map<String, dynamic>.from(rawSub);
      final subStatus = sub['status']?.toString().toLowerCase() ?? '';
      final pkg = sub['package']?.toString().trim() ?? 'Growth';
      final cycle = sub['cycle']?.toString().trim() ?? 'yearly';
      final rawEnd = sub['packageEndsAt'] ?? docData['trialEndsAt'];
      final DateTime? endAt = rawEnd is Timestamp
          ? rawEnd.toDate()
          : (rawEnd is String ? DateTime.tryParse(rawEnd) : null);
      if (subStatus == 'active' && endAt != null) {
        await store.applyCloudPackageEntitlement(
          package: pkg.isEmpty ? 'Growth' : pkg,
          cycle: {'monthly', 'yearly'}.contains(cycle) ? cycle : 'yearly',
          endsAt: endAt,
        );
      } else if (subStatus == 'trial') {
        await _applyCloudTrialData({
          ...docData,
          if (endAt != null) 'trialEndsAt': Timestamp.fromDate(endAt),
        });
      }
    } else if (docData['trialEndsAt'] != null) {
      await _applyCloudTrialData(docData);
    }

    // Surface unread admin subscription notifications
    final rawNotif = docData['adminNotification'];
    if (rawNotif is Map) {
      final notif = Map<String, dynamic>.from(rawNotif);
      final isRead = notif['read'] == true;
      final notifMsg = notif['message']?.toString().trim() ?? '';
      final notifTitle =
          notif['title']?.toString().trim() ?? 'Subscription Notice';
      final rawSentAt = notif['sentAt'];
      final sentKey = rawSentAt is Timestamp
          ? '${rawSentAt.seconds}_${rawSentAt.nanoseconds}'
          : (rawSentAt?.toString() ?? notifMsg.hashCode.toString());
      final seenKey = store.prefs.getString(
        'gympulse.last_admin_notif.${store.tenantId}',
      );
      if (!isRead && notifMsg.isNotEmpty && seenKey != sentKey) {
        pendingAdminNotification.value = {
          'title': notifTitle.isEmpty ? 'Subscription Notice' : notifTitle,
          'message': notifMsg,
          'package': notif['package']?.toString() ?? '',
          'sentKey': sentKey,
        };
      }
    }

    revision.value++;
    if (changed &&
        (previousStatus == 'paused' || previousStatus == 'stopped') &&
        nextStatus == 'active') {
      unawaited(
        Future<void>.delayed(
          const Duration(milliseconds: 250),
          () => connect(
            localRole: _requestedRole,
            ownerName: _requestedName,
            expectedStaffUid: _requestedStaffUid,
            force: true,
          ),
        ),
      );
    }
  }

  Future<void> acknowledgeAdminNotification(String sentKey) async {
    pendingAdminNotification.value = null;
    if (sentKey.isNotEmpty) {
      await store.prefs.setString(
        'gympulse.last_admin_notif.${store.tenantId}',
        sentKey,
      );
    }
    final workspace = tenantId;
    if (workspace == null || workspace.isEmpty || workspace == 'local') return;
    try {
      await FirebaseFirestore.instance.collection('gyms').doc(workspace).update(
        {'adminNotification.read': true},
      );
    } catch (_) {
      // Staff or offline sessions still persist acknowledgement locally.
    }
  }

  Future<void> _applyCloudSubscription(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) async {
    if (!snapshot.exists) return;
    final rawData = snapshot.data();
    if (rawData == null) return;
    final data = _decode(rawData);
    final status = data['status']?.toString().toLowerCase();
    final package = data['package']?.toString().trim() ?? 'Growth';
    if (status != 'active' || package.isEmpty) return;
    final rawEnd =
        rawData['packageEndsAt'] ??
        rawData['currentPeriodEndsAt'] ??
        data['packageEndsAt'] ??
        data['currentPeriodEndsAt'] ??
        data['package_ends_at'];
    final DateTime? endAt = rawEnd is Timestamp
        ? rawEnd.toDate()
        : (rawEnd is String ? DateTime.tryParse(rawEnd) : null);
    final cycle = (data['cycle'] ?? data['billingCycle'])?.toString();
    if (endAt == null ||
        cycle == null ||
        !{'monthly', 'yearly'}.contains(cycle)) {
      return;
    }
    await store.applyCloudPackageEntitlement(
      package: package,
      cycle: cycle,
      endsAt: endAt,
    );
    revision.value++;
  }

  Future<void> _applyCloudTrialData(Map<String, dynamic>? data) async {
    if (data == null) return;
    DateTime? date(Object? value) {
      if (value is Timestamp) return value.toDate().toUtc();
      if (value is DateTime) return value.toUtc();
      if (value is String) return DateTime.tryParse(value)?.toUtc();
      return null;
    }

    final startedAt = date(data['trialStartedAt']) ?? date(data['createdAt']);
    final endsAt =
        date(data['trialEndsAt']) ?? startedAt?.add(const Duration(days: 7));
    if (startedAt == null || endsAt == null) return;
    await store.applyCloudTrialEntitlement(
      startedAt: startedAt,
      endsAt: endsAt,
    );
    revision.value++;
  }

  Query<Map<String, dynamic>> _retainedActivityQuery(
    DocumentReference<Map<String, dynamic>> tenant,
    String collection,
  ) {
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 30))
        .toIso8601String();
    final activityDateField = switch (collection) {
      'payments' => 'paid_at',
      'attendance' => 'check_in',
      'membership_history' => 'created_at',
      'notification_log' => 'scheduled_at',
      _ => null,
    };
    final ref = tenant.collection(collection);
    if (activityDateField == null) return ref;
    return ref.where(activityDateField, isGreaterThanOrEqualTo: cutoff);
  }

  Future<bool> _flushQueue(
    DocumentReference<Map<String, dynamic>> tenant,
    DocumentReference<Map<String, dynamic>> gym,
  ) async {
    if (_flushing) return false;
    if (store.adminAccessBlocked) {
      status.value = 'Access paused/stopped by platform admin';
      return false;
    }
    _flushing = true;
    try {
      final allowedCollections = _localRole == 'STAFF'
          ? const ['attendance', 'members']
          : _tablesForRole;
      while (true) {
        final changes = await store.pendingSyncChanges(
          collections: allowedCollections,
        );
        if (changes.isEmpty) break;
        final latestByDocument = <String, Map<String, Object?>>{};
        final idsByDocument = <String, List<int>>{};
        for (final change in changes) {
          final collection = change['collection']! as String;
          final documentId = change['document_id']! as String;
          final id = change['id']! as int;
          final key = '$collection\u0000$documentId';
          latestByDocument[key] = change;
          idsByDocument.putIfAbsent(key, () => []).add(id);
        }
        if (latestByDocument.isEmpty) break;

        final batch = FirebaseFirestore.instance.batch();
        final acknowledged = <int>[];
        var batchWriteCount = 0;
        for (final entry in latestByDocument.entries) {
          final change = entry.value;
          final collection = change['collection']! as String;
          final documentId = change['document_id']! as String;
          final document = tenant.collection(collection).doc(documentId);
          if (_localRole == 'STAFF' && collection == 'members') {
            final queuedIds = idsByDocument[entry.key] ?? const <int>[];
            if (change['action'] == 'delete' || (await document.get()).exists) {
              // Staff can create member records, but cannot edit or remove
              // members that already exist in the shared gym workspace.
              acknowledged.addAll(queuedIds);
              continue;
            }
          }
          if (change['action'] == 'delete') {
            batch.delete(document);
            batchWriteCount++;
          } else {
            final row = await store.cloudRow(collection, documentId);
            if (row == null) {
              batch.delete(document);
              batchWriteCount++;
            } else {
              final cloudData = await _prepareCloudRow(collection, row);
              batch.set(document, cloudData, SetOptions(merge: true));
              batchWriteCount++;
              if (_localRole == 'ADMIN' &&
                  collection == 'gym_profile' &&
                  documentId == '1' &&
                  row['name'] is String) {
                batch.set(gym, {'name': row['name']}, SetOptions(merge: true));
              }
            }
          }
          acknowledged.addAll(idsByDocument[entry.key] ?? const []);
        }
        if (batchWriteCount > 0) await batch.commit();
        await store.acknowledgeSyncChanges(acknowledged);
      }
      status.value = 'Synced';
      return true;
    } catch (error) {
      status.value = 'Offline · changes saved on this device';
      debugPrint('GymPulse Firestore upload deferred: $error');
      return false;
    } finally {
      _flushing = false;
    }
  }

  Future<void> deleteCloudMember(int memberId) async {
    final ownerDoc = _gymOwnerWorkspace;
    if (ownerDoc != null) {
      try {
        await ownerDoc.collection('members').doc(memberId.toString()).delete();
      } catch (e) {
        debugPrint(
          'GymPulse could not delete owner cloud member $memberId: $e',
        );
      }
    }
    final workspace = tenantId;
    if (workspace == null || workspace.isEmpty || workspace == 'local') return;
    try {
      await FirebaseFirestore.instance
          .collection('gyms')
          .doc(workspace)
          .collection('members')
          .doc(memberId.toString())
          .delete();
    } catch (e) {
      debugPrint('GymPulse could not delete legacy cloud member $memberId: $e');
    }
  }

  Future<void> deleteCloudMembersBatch(Iterable<int> memberIds) async {
    final ids = memberIds.toList();
    if (ids.isEmpty) return;
    final ownerDoc = _gymOwnerWorkspace;
    final workspace = tenantId;
    final hasLegacy =
        workspace != null && workspace.isNotEmpty && workspace != 'local';
    if (ownerDoc == null && !hasLegacy) return;

    for (var start = 0; start < ids.length; start += 400) {
      final chunk = ids.sublist(
        start,
        start + 400 > ids.length ? ids.length : start + 400,
      );
      if (ownerDoc != null) {
        try {
          final batch = FirebaseFirestore.instance.batch();
          for (final id in chunk) {
            batch.delete(ownerDoc.collection('members').doc(id.toString()));
          }
          await batch.commit();
        } catch (e) {
          debugPrint('GymPulse could not batch-delete owner cloud members: $e');
        }
      }
      if (hasLegacy) {
        try {
          final batch = FirebaseFirestore.instance.batch();
          final legacyMembers = FirebaseFirestore.instance
              .collection('gyms')
              .doc(workspace)
              .collection('members');
          for (final id in chunk) {
            batch.delete(legacyMembers.doc(id.toString()));
          }
          await batch.commit();
        } catch (e) {
          debugPrint(
            'GymPulse could not batch-delete legacy cloud members: $e',
          );
        }
      }
    }
  }

  Future<void> deleteCloudPayment(int paymentId) async {
    final ownerDoc = _gymOwnerWorkspace;
    if (ownerDoc != null) {
      try {
        await ownerDoc
            .collection('payments')
            .doc(paymentId.toString())
            .delete();
      } catch (e) {
        debugPrint(
          'GymPulse could not delete owner cloud payment $paymentId: $e',
        );
      }
    }
    final workspace = tenantId;
    if (workspace == null || workspace.isEmpty || workspace == 'local') return;
    try {
      await FirebaseFirestore.instance
          .collection('gyms')
          .doc(workspace)
          .collection('payments')
          .doc(paymentId.toString())
          .delete();
    } catch (e) {
      debugPrint('GymPulse could not delete cloud payment $paymentId: $e');
    }
  }

  Future<Map<String, Object?>> _prepareCloudRow(
    String collection,
    Map<String, Object?> row,
  ) async {
    final data = Map<String, Object?>.from(row);
    data.remove('logo_path');
    data.remove('photo_path');
    if (collection == 'gym_profile') data['logo_path'] = FieldValue.delete();
    if (collection == 'members') {
      data['photo_path'] = FieldValue.delete();
      final photoReference = data['photo_url'] as String? ?? '';
      data['photo_url'] = photoReference.startsWith('r2:')
          ? photoReference
          : '';
    }
    return data;
  }

  Future<Map<String, Object?>?> _materializeCloudRow(
    String collection,
    String documentId,
    Map<String, Object?>? data,
  ) async {
    if (data == null) return data;
    // Retain gym logo paths locally for backward compatibility.
    final local = await store.cloudRow(collection, documentId);
    data.remove('photo_path');
    if (collection == 'members') {
      final photoReference = data['photo_url'] as String? ?? '';
      data['photo_url'] = photoReference.startsWith('r2:')
          ? photoReference
          : '';
    }
    if (collection == 'gym_profile' && local != null) {
      data['logo_path'] = local['logo_path'] ?? '';
    }
    return data;
  }

  Future<void> _refreshCustomGymLogo(
    String collection,
    String documentId,
    Map<String, Object?>? data,
  ) async {
    if (collection != 'settings' || documentId != 'gym.logo_image.v1') return;
    final reference = data?['value'] as String? ?? '';
    try {
      final bytes = await R2AssetService().loadImage(reference);
      setCustomGymLogoBytes(bytes);
    } catch (error) {
      setCustomGymLogoBytes(null);
      debugPrint('GymPulse could not download the gym logo: $error');
    }
  }

  // Staff need the same current gym records on their own devices. Write
  // permissions remain restricted in _flushQueue; staff changes upload only
  // attendance while every signed-in role can download and listen to the
  // complete gym workspace.
  List<String> get _tablesForRole => GymStore.cloudTables;

  Future<List<Map<String, Object?>>> paymentHistoryRows() async {
    final local = await store.db.rawQuery(
      'SELECT p.*,m.name AS member_name,m.phone AS member_phone,m.member_code FROM payments p JOIN members m ON m.id=p.member_id ORDER BY p.paid_at DESC LIMIT 1000',
    );
    final workspace = _gymOwnerWorkspace;
    if (workspace == null || Firebase.apps.isEmpty) return local;
    try {
      final snapshot = await workspace
          .collection('payments')
          .orderBy('paid_at', descending: true)
          .limit(1000)
          .get();
      final result = <Map<String, Object?>>[];
      for (final doc in snapshot.docs) {
        final raw = _decode(doc.data());
        final row = <String, Object?>{
          ...raw,
          'id': raw['id'] ?? int.tryParse(doc.id),
        };
        final memberId = (row['member_id'] as num?)?.toInt();
        final member = memberId == null ? null : await store.member(memberId);
        row['member_name'] ??= member?['name'] ?? '';
        row['member_phone'] ??= member?['phone'] ?? '';
        row['member_code'] ??= member?['member_code'] ?? '';
        result.add(row);
      }
      return result.isEmpty ? local : result;
    } catch (error) {
      debugPrint('GymPulse cloud payment history unavailable: $error');
      return local;
    }
  }

  Future<List<Map<String, Object?>>> allPaymentHistory() async {
    final workspace = _gymOwnerWorkspace;
    if (workspace == null || Firebase.apps.isEmpty) {
      return store.allPaymentsWithDetails();
    }
    try {
      final snapshot = await workspace
          .collection('payments')
          .orderBy('paid_at', descending: true)
          .limit(10000)
          .get();
      final rows = <Map<String, Object?>>[];
      for (final doc in snapshot.docs) {
        final row = _decode(doc.data());
        final memberId = (row['member_id'] as num?)?.toInt();
        final member = memberId == null ? null : await store.member(memberId);
        rows.add({
          ...row,
          'id': row['id'] ?? int.tryParse(doc.id),
          'member_name': row['member_name'] ?? member?['name'] ?? '',
          'member_phone': row['member_phone'] ?? member?['phone'] ?? '',
          'member_code': row['member_code'] ?? member?['member_code'] ?? '',
          'plan_name': row['plan_name'] ?? member?['plan_name'] ?? '',
        });
      }
      return rows;
    } catch (error) {
      debugPrint('GymPulse all cloud payments unavailable: $error');
      return store.allPaymentsWithDetails();
    }
  }

  Future<List<Map<String, Object?>>> allAttendanceHistory() async {
    final workspace = _gymOwnerWorkspace;
    if (workspace == null || Firebase.apps.isEmpty) {
      return store.allAttendanceRecords();
    }
    try {
      final snapshot = await workspace
          .collection('attendance')
          .orderBy('check_in', descending: true)
          .limit(10000)
          .get();
      final rows = <Map<String, Object?>>[];
      for (final doc in snapshot.docs) {
        final row = _decode(doc.data());
        final memberId = (row['member_id'] as num?)?.toInt();
        final member = memberId == null ? null : await store.member(memberId);
        rows.add({
          ...row,
          'id': row['id'] ?? int.tryParse(doc.id),
          'member_name': row['member_name'] ?? member?['name'] ?? '',
          'member_phone': row['member_phone'] ?? member?['phone'] ?? '',
          'member_code': row['member_code'] ?? member?['member_code'] ?? '',
          'status': row['status'] ?? 'PRESENT',
        });
      }
      return rows;
    } catch (error) {
      debugPrint('GymPulse all cloud attendance unavailable: $error');
      return store.allAttendanceRecords();
    }
  }

  Future<List<Map<String, Object?>>> attendanceForDate(
    DateTime selectedDate, {
    String query = '',
  }) async {
    final rows = await store.attendanceForDate(selectedDate, query: query);
    final workspace = _gymOwnerWorkspace;
    if (workspace == null || Firebase.apps.isEmpty) return rows;
    final from = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
    );
    final until = from.add(const Duration(days: 1));
    try {
      final snapshot = await workspace
          .collection('attendance')
          .where('check_in', isGreaterThanOrEqualTo: from.toIso8601String())
          .where('check_in', isLessThan: until.toIso8601String())
          .get();
      final byMember = {for (final row in rows) row['id']: row};
      for (final doc in snapshot.docs) {
        final record = _decode(doc.data());
        final memberId = (record['member_id'] as num?)?.toInt();
        final base = byMember[memberId];
        if (base == null) continue;
        base['attendance_id'] = record['id'] ?? int.tryParse(doc.id);
        base['check_in'] = record['check_in'];
        base['check_out'] = record['check_out'] ?? '';
        base['handled_by'] = record['handled_by'] ?? '';
        base['handled_by_role'] = record['handled_by_role'] ?? '';
        base['attendance_status'] = record['status'] ?? 'PRESENT';
      }
    } catch (error) {
      debugPrint('GymPulse cloud attendance date unavailable: $error');
    }
    return rows;
  }

  Future<Set<String>> attendanceDatesForMember(
    int memberId,
    DateTime month,
  ) async {
    final local = await store.attendanceDatesForMember(memberId, month);
    final workspace = _gymOwnerWorkspace;
    if (workspace == null || Firebase.apps.isEmpty) return local;
    final from = DateTime(month.year, month.month, 1);
    final until = DateTime(month.year, month.month + 1, 1);
    try {
      final snapshot = await workspace
          .collection('attendance')
          .where('check_in', isGreaterThanOrEqualTo: from.toIso8601String())
          .where('check_in', isLessThan: until.toIso8601String())
          .get();
      return {
        ...local,
        for (final doc in snapshot.docs)
          if ((doc.data()['member_id'] as num?)?.toInt() == memberId)
            (doc.data()['check_in'] as String).substring(0, 10),
      };
    } catch (error) {
      debugPrint('GymPulse cloud attendance calendar unavailable: $error');
      return local;
    }
  }

  Future<List<Map<String, Object?>>> memberAttendanceForDate(
    int memberId,
    DateTime date,
  ) async {
    final local = await store.memberAttendanceForDate(memberId, date);
    final workspace = _gymOwnerWorkspace;
    if (workspace == null || Firebase.apps.isEmpty) return local;
    final from = DateTime(date.year, date.month, date.day);
    final until = from.add(const Duration(days: 1));
    try {
      final snapshot = await workspace
          .collection('attendance')
          .where('check_in', isGreaterThanOrEqualTo: from.toIso8601String())
          .where('check_in', isLessThan: until.toIso8601String())
          .get();
      final matches = snapshot.docs
          .where(
            (doc) => (doc.data()['member_id'] as num?)?.toInt() == memberId,
          )
          .map(
            (doc) => <String, Object?>{
              ..._decode(doc.data()),
              'id': doc.data()['id'] ?? int.tryParse(doc.id),
            },
          )
          .toList();
      return matches.isEmpty ? local : matches;
    } catch (error) {
      debugPrint('GymPulse cloud member attendance unavailable: $error');
      return local;
    }
  }

  Future<List<Map<String, Object?>>> memberAttendanceLedger(
    int memberId,
    DateTime throughDate, {
    int days = 30,
  }) async {
    final member = await store.member(memberId);
    final joinDate = DateTime.tryParse(member?['join_date'] as String? ?? '');
    final today = DateUtils.dateOnly(DateTime.now());
    final requestedEnd = DateTime(
      throughDate.year,
      throughDate.month,
      throughDate.day,
    );
    final end = requestedEnd.isAfter(today) ? today : requestedEnd;
    var start = end.subtract(Duration(days: days - 1));
    if (joinDate != null && joinDate.isAfter(start)) {
      start = DateTime(joinDate.year, joinDate.month, joinDate.day);
    }
    final attendanceByDate = <String, List<Map<String, Object?>>>{};
    final local = await store.attendanceHistory(memberId);
    for (final row in local) {
      final checkIn = row['check_in'] as String? ?? '';
      if (checkIn.length >= 10) {
        attendanceByDate
            .putIfAbsent(checkIn.substring(0, 10), () => [])
            .add(row);
      }
    }

    final workspace = _gymOwnerWorkspace;
    if (workspace != null && Firebase.apps.isNotEmpty) {
      try {
        final until = end.add(const Duration(days: 1));
        final snapshot = await workspace
            .collection('attendance')
            .where('check_in', isGreaterThanOrEqualTo: start.toIso8601String())
            .where('check_in', isLessThan: until.toIso8601String())
            .get();
        for (final doc in snapshot.docs) {
          final data = doc.data();
          if ((data['member_id'] as num?)?.toInt() != memberId) continue;
          final row = <String, Object?>{
            ..._decode(data),
            'id': data['id'] ?? int.tryParse(doc.id),
          };
          final checkIn = row['check_in'] as String? ?? '';
          if (checkIn.length >= 10) {
            attendanceByDate
                .putIfAbsent(checkIn.substring(0, 10), () => [])
                .add(row);
          }
        }
      } catch (error) {
        debugPrint('GymPulse attendance ledger cloud read unavailable: $error');
      }
    }

    return [
      for (
        var day = start;
        !day.isAfter(end);
        day = day.add(const Duration(days: 1))
      )
        {
          'date': day.toIso8601String().substring(0, 10),
          'visits':
              attendanceByDate[day.toIso8601String().substring(0, 10)] ??
              const [],
          'present':
              (attendanceByDate[day.toIso8601String().substring(0, 10)] ??
                      const [])
                  .any((visit) => visit['status'] != 'ABSENT'),
        },
    ].reversed.toList();
  }

  static String? _documentId(String collection, Map<String, Object?> row) {
    final value = row[collection == 'settings' ? 'key' : 'id'];
    return value?.toString();
  }

  static Map<String, Object?> _decode(Map<String, dynamic>? value) => {
    if (value != null)
      for (final entry in value.entries)
        entry.key: entry.value is Timestamp
            ? (entry.value as Timestamp).toDate().toIso8601String()
            : entry.value,
  };

  /// Exports full Firestore / Cloud data (all dates attendance, payments, members, staff)
  /// directly to a CSV file from within the app.
  Future<void> exportCloudData(BuildContext context) async {
    try {
      final profile = await store.gymProfile();
      final gymName = profile['name'] as String? ?? 'GymPulse';
      final members = await store.members(filter: 'All');
      final attendance = await allAttendanceHistory();
      final payments = await allPaymentHistory();
      final staff = await store.staff();

      final lines = <String>[];
      lines.add('=== GYMPULSE FIRESTORE CLOUD EXPORT ===');
      lines.add('Gym: $gymName');
      lines.add('Export Date: ${DateTime.now().toLocal()}');
      lines.add(
        'Active Plan: ${store.selectedPackage} (7-Day Free Trial Included)',
      );
      lines.add('');

      lines.add('=== ATTENDANCE (ALL DATES & STAFF ATTRIBUTION) ===');
      lines.add(
        [
          'Date',
          'Member Code',
          'Member Name',
          'Phone',
          'Status',
          'Check In',
          'Check Out',
          'Handled By',
          'Role',
          'Source',
        ].map(_csvEscape).join(','),
      );
      for (final a in attendance) {
        final inTime = a['check_in'] as String? ?? '';
        final date = inTime.length >= 10 ? inTime.substring(0, 10) : '';
        lines.add(
          [
            date,
            a['member_code'] ?? '',
            a['member_name'] ?? '',
            a['member_phone'] ?? '',
            a['status'] ?? 'PRESENT',
            inTime,
            a['check_out'] ?? '',
            a['handled_by'] ?? '',
            a['handled_by_role'] ?? '',
            a['source'] ?? 'manual',
          ].map((v) => _csvEscape(v.toString())).join(','),
        );
      }
      lines.add('');

      lines.add('=== PAYMENTS (ALL DATES) ===');
      lines.add(
        [
          'Receipt No',
          'Date',
          'Member Code',
          'Member Name',
          'Plan',
          'Amount (INR)',
          'Payment Mode',
          'Notes',
        ].map(_csvEscape).join(','),
      );
      for (final p in payments) {
        final paidAt = p['paid_at'] as String? ?? '';
        final date = paidAt.length >= 10 ? paidAt.substring(0, 10) : '';
        final rupees = ((p['amount_minor'] as int? ?? 0) / 100.0)
            .toStringAsFixed(2);
        lines.add(
          [
            p['receipt_no'] ?? '',
            date,
            p['member_code'] ?? '',
            p['member_name'] ?? '',
            p['plan_name'] ?? '',
            rupees,
            p['mode'] ?? '',
            p['note'] ?? '',
          ].map((v) => _csvEscape(v.toString())).join(','),
        );
      }
      lines.add('');

      lines.add('=== MEMBERS ===');
      lines.add(
        [
          'Member Code',
          'Name',
          'Phone',
          'Email',
          'Plan',
          'Join Date',
          'Due Date',
          'Status',
        ].map(_csvEscape).join(','),
      );
      for (final m in members) {
        lines.add(
          [
            m['member_code'] ?? '',
            m['name'] ?? '',
            m['phone'] ?? '',
            m['email'] ?? '',
            m['plan_name'] ?? '',
            m['join_date'] ?? '',
            m['due_date'] ?? '',
            m['status'] ?? '',
          ].map((v) => _csvEscape(v.toString())).join(','),
        );
      }
      lines.add('');

      lines.add('=== STAFF ACCOUNTS ===');
      lines.add(
        [
          'Name',
          'Email',
          'Role',
          'Status',
          'Cloud UID',
        ].map(_csvEscape).join(','),
      );
      for (final s in staff) {
        lines.add(
          [
            s['name'] ?? '',
            s['email'] ?? '',
            'STAFF',
            (s['enabled'] ?? 1) == 1 ? 'Active' : 'Disabled',
            s['cloud_uid'] ?? '',
          ].map((v) => _csvEscape(v.toString())).join(','),
        );
      }

      final csvContent = lines.join('\r\n');
      final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(csvContent)];
      final dateStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final fileName = 'GymPulse-Cloud-Data-$dateStr.csv';

      final savedPath = await FilePicker.saveFile(
        fileName: fileName,
        bytes: Uint8List.fromList(bytes),
        mimeType: 'text/csv',
        dialogTitle: 'Export Firestore Data',
      );

      if (savedPath != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('✅ Exported all dates cloud data to $fileName'),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      } else if (kIsWeb) {
        await SharePlus.instance.share(
          ShareParams(
            text: 'GymPulse Firestore Cloud Data Export · $dateStr',
            files: [
              XFile.fromData(
                Uint8List.fromList(bytes),
                name: fileName,
                mimeType: 'text/csv',
              ),
            ],
          ),
        );
      } else {
        final dir = await getApplicationSupportDirectory();
        final file = File(p.join(dir.path, fileName));
        await file.writeAsBytes(bytes, flush: true);
        await SharePlus.instance.share(
          ShareParams(
            text: 'GymPulse Firestore Cloud Data Export · $dateStr',
            files: [XFile(file.path)],
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Export error: $e')));
      }
    }
  }

  static String _csvEscape(String value) {
    if (value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }

  Future<void> dispose() async {
    await _stopListeners();
    status.dispose();
    revision.dispose();
  }
}
