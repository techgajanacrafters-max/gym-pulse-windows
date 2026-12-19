import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:uuid/uuid.dart';

import 'security_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firestore_sync_service.dart';
import 'firebase_callable.dart';

class CloudGymAccess {
  const CloudGymAccess({
    required this.uid,
    required this.email,
    required this.tenantId,
    required this.role,
    required this.name,
    required this.gymName,
    this.hasCloudRecords = false,
    this.trialStartedAt,
    this.trialEndsAt,
    this.package,
    this.billingCycle,
    this.packageEndsAt,
    this.adminAccessStatus = 'active',
    this.adminAccessMessage = '',
  });

  final String uid;
  final String email;
  final String tenantId;
  final String role;
  final String name;
  final String gymName;
  final bool hasCloudRecords;
  final DateTime? trialStartedAt;
  final DateTime? trialEndsAt;
  final String? package;
  final String? billingCycle;
  final DateTime? packageEndsAt;
  final String adminAccessStatus;
  final String adminAccessMessage;
}

class FirebaseAccountService {
  Future<void> signOut() => FirebaseAuth.instance.signOut();

  Future<void> sendPasswordReset(String email) =>
      FirebaseAuth.instance.sendPasswordResetEmail(email: email.trim());

  Future<Map<String, Object?>?> resolveUsernameRecord(String username) async {
    final clean = username.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (clean.isEmpty) return null;
    try {
      if (Firebase.apps.isEmpty) return null;
      final doc = await FirebaseFirestore.instance
          .collection('usernames')
          .doc(clean)
          .get()
          .timeout(const Duration(seconds: 5));
      if (doc.exists) return doc.data();
    } catch (_) {}
    return null;
  }

  Future<String?> resolveEmailFromUsername(String username) async {
    final record = await resolveUsernameRecord(username);
    return record?['email'] as String?;
  }

  Future<void> registerUsernameMapping(
    String username,
    String email, {
    String? name,
    String? tenantId,
    String? role,
    String? uid,
    String? pin,
  }) async {
    final cleanUsername = username.trim().toLowerCase().replaceAll(
      RegExp(r'\s+'),
      '',
    );
    final cleanEmail = email.trim().toLowerCase();
    if (cleanUsername.length < 2 || cleanEmail.isEmpty) return;
    try {
      if (Firebase.apps.isEmpty) return;
      final payload = <String, Object?>{
        'email': cleanEmail,
        'username': cleanUsername,
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (name != null && name.trim().isNotEmpty) payload['name'] = name.trim();
      if (tenantId != null &&
          tenantId.trim().isNotEmpty &&
          tenantId != 'local') {
        payload['tenantId'] = tenantId.trim();
      }
      if (role != null && role.trim().isNotEmpty) payload['role'] = role.trim();
      if (uid != null && uid.trim().isNotEmpty) payload['uid'] = uid.trim();
      if (pin != null && RegExp(r'^\d{6}$').hasMatch(pin)) {
        final hashed = await SecurityService.hashPin(pin);
        payload['pinSalt'] = hashed.salt;
        payload['pinHash'] = hashed.hash;
      }
      await FirebaseFirestore.instance
          .collection('usernames')
          .doc(cleanUsername)
          .set(payload, SetOptions(merge: true));
    } catch (_) {}
  }

  Future<void> linkOwnerAccount({
    required String email,
    required String password,
  }) async {
    final auth = FirebaseAuth.instance;
    final normalizedEmail = email.trim();
    final user = auth.currentUser ?? (await auth.signInAnonymously()).user;
    if (user == null) throw StateError('Could not start Firebase sign-in.');
    if (!user.isAnonymous) {
      if (user.email?.toLowerCase() == normalizedEmail.toLowerCase()) {
        await _registerLoginDevice(user, const []);
        return;
      }
      throw StateError('This device already has a cloud account signed in.');
    }
    final credential = EmailAuthProvider.credential(
      email: normalizedEmail,
      password: password,
    );
    try {
      await user
          .linkWithCredential(credential)
          .timeout(const Duration(seconds: 25));
    } on FirebaseAuthException catch (error) {
      if (error.code != 'credential-already-in-use' &&
          error.code != 'email-already-in-use') {
        rethrow;
      }

      // This owner already has a Firebase account. Sign into it so the local
      // gym admin can continue to submit and manage the gym under that UID.
      try {
        await auth
            .signInWithEmailAndPassword(
              email: normalizedEmail,
              password: password,
            )
            .timeout(const Duration(seconds: 25));
      } on FirebaseAuthException catch (signInError) {
        if (signInError.code == 'invalid-credential' ||
            signInError.code == 'wrong-password' ||
            signInError.code == 'user-not-found') {
          throw StateError(
            'This email already has a Firebase account. Check its password and try again.',
          );
        }
        rethrow;
      } on TimeoutException {
        throw StateError(
          'Firebase account connection timed out. Check internet access and retry.',
        );
      }
    } on TimeoutException {
      throw StateError(
        'Firebase account connection timed out. Check internet access and retry.',
      );
    }
    final linkedUser = auth.currentUser;
    if (linkedUser != null && !linkedUser.isAnonymous) {
      await _registerLoginDevice(linkedUser, const []);
    }
  }

  Future<List<CloudGymAccess>> signIn({
    required String email,
    required String password,
    required String localWorkspaceId,
  }) async {
    UserCredential credential;
    try {
      credential = await FirebaseAuth.instance
          .signInWithEmailAndPassword(email: email.trim(), password: password)
          .timeout(const Duration(seconds: 25));
    } on TimeoutException {
      throw StateError(
        'Firebase sign-in timed out. Check this device or emulator internet connection and try again.',
      );
    } on FirebaseAuthException catch (error) {
      final details = (error.message ?? '').toLowerCase();
      if (error.code == 'network-request-failed' ||
          (error.code == 'internal-error' &&
              (details.contains('connect') || details.contains('network')))) {
        throw StateError(
          'Could not reach Google Firebase Authentication. Check the device internet and DNS, then retry.',
        );
      }
      if ({
        'invalid-credential',
        'wrong-password',
        'user-not-found',
      }.contains(error.code)) {
        throw StateError('The email or password is incorrect.');
      }
      rethrow;
    }
    final user = credential.user;
    if (user == null) {
      throw StateError('Firebase sign-in did not return a user.');
    }
    final gyms = await _resolveAccess(
      user: user,
      email: email,
      localWorkspaceId: localWorkspaceId,
    );
    await _registerLoginDevice(
      user,
      gyms.map((gym) => gym.tenantId).toSet().toList(),
    );
    return gyms;
  }

  Future<List<CloudGymAccess>> restoreCurrentUser({
    required String localWorkspaceId,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const [];
    final gyms = await _resolveAccess(
      user: user,
      email: user.email ?? '',
      localWorkspaceId: localWorkspaceId,
    );
    await _registerLoginDevice(
      user,
      gyms.map((gym) => gym.tenantId).toSet().toList(),
    );
    return gyms;
  }

  Future<void> _registerLoginDevice(User user, List<String> tenantIds) async {
    if (user.isAnonymous) return;
    final prefs = await SharedPreferences.getInstance();
    var deviceId = prefs.getString('auth.installation_id.v1');
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = const Uuid().v4();
      await prefs.setString('auth.installation_id.v1', deviceId);
    }
    final platform = kIsWeb ? 'web' : defaultTargetPlatform.name;
    try {
      await callGymFunction('registerLoginDevice', <String, Object?>{
        'deviceId': deviceId,
        'platform': platform,
        'tenantIds': tenantIds,
      }).timeout(const Duration(seconds: 10));
    } catch (error) {
      debugPrint('GymPulse registerLoginDevice notice: $error');
    }
  }

  Future<List<CloudGymAccess>> _resolveAccess({
    required User user,
    required String email,
    required String localWorkspaceId,
  }) async {
    final firestore = FirebaseFirestore.instance;
    final mappings = await firestore
        .collection('users')
        .doc(user.uid)
        .collection('gyms')
        .get();
    final candidates = <String, Map<String, dynamic>>{};
    for (final mapping in mappings.docs) {
      final data = Map<String, dynamic>.from(mapping.data());
      final tenantId = data['tenantId'] as String? ?? mapping.id;
      candidates[tenantId] = data;
    }

    // A staff profile is the source of truth for gym membership. Older app
    // versions sometimes saved the roster entry but missed the per-user gym
    // index, which made a valid login fail on a newly installed phone. Look
    // up only profiles carrying this signed-in email; Firestore rules limit
    // this collection-group query to that same email.
    final signedInEmail = (user.email ?? email).trim().toLowerCase();
    final inactiveStaffGyms = <String>{};
    try {
      final staffProfiles = await firestore
          .collectionGroup('staffs')
          .where('email', isEqualTo: signedInEmail)
          .get();
      for (final profile in staffProfiles.docs) {
        final path = profile.reference.path.split('/');
        final data = profile.data();
        if (path.length != 6 ||
            path[0] != 'gyms' ||
            path[2] != 'gym_owners' ||
            path[4] != 'staffs' ||
            data['role']?.toString().toUpperCase() != 'STAFF') {
          continue;
        }
        final tenantId = path[1];
        if (data['active'] != true) {
          inactiveStaffGyms.add(tenantId);
          continue;
        }
        candidates.putIfAbsent(tenantId, () => <String, dynamic>{});
        candidates[tenantId]!.addAll({
          'tenantId': tenantId,
          'userName': data['name'] ?? user.displayName ?? signedInEmail,
          'email': signedInEmail,
          'role': 'STAFF',
          'uid': user.uid,
          'staffUid': profile.id,
        });
        // Keep a UID-to-roster pointer. This also supports accounts restored
        // from an older Firebase project where the Auth UID changed while the
        // staff profile kept its original document ID.
        await firestore
            .collection('users')
            .doc(user.uid)
            .collection('gyms')
            .doc(tenantId)
            .set({
              'tenantId': tenantId,
              'staffUid': profile.id,
              'email': signedInEmail,
              'role': 'STAFF',
            }, SetOptions(merge: true));
      }
    } on FirebaseException catch (error) {
      // The normal index-based lookup remains available when an older
      // Firestore ruleset is still published. With the current rules, this
      // fallback recovers accounts whose index was never written.
      if (error.code != 'permission-denied') rethrow;
    }

    // Recover owner access if an older installation created the gym before it
    // wrote the users/{uid}/gyms index document.
    for (final query in [
      firestore.collection('gyms').where('ownerUid', isEqualTo: user.uid),
      firestore.collection('tenants').where('ownerUid', isEqualTo: user.uid),
      firestore
          .collection('gyms')
          .where('ownerEmail', isEqualTo: signedInEmail),
      firestore.collection('gyms').where('email', isEqualTo: signedInEmail),
    ]) {
      try {
        final owned = await query.get();
        for (final gym in owned.docs) {
          candidates.putIfAbsent(
            gym.id,
            () => {
              'tenantId': gym.id,
              'name': gym.data()['name'],
              'userName': user.displayName ?? email,
              'role': 'OWNER',
            },
          );
        }
      } on FirebaseException catch (error) {
        if (error.code != 'permission-denied') rethrow;
      }
    }

    // Look up username_mappings for signed-in email or user display name
    try {
      final mappingDocs = <DocumentSnapshot>[];
      final mappingRef = firestore
          .collection('username_mappings')
          .doc(signedInEmail);
      final doc = await mappingRef.get();
      if (doc.exists) mappingDocs.add(doc);

      if (user.displayName != null && user.displayName!.trim().isNotEmpty) {
        final nameDoc = await firestore
            .collection('username_mappings')
            .doc(user.displayName!.trim())
            .get();
        if (nameDoc.exists) mappingDocs.add(nameDoc);
      }

      for (final mDoc in mappingDocs) {
        final mData = mDoc.data() as Map<String, dynamic>?;
        if (mData != null) {
          final tId = mData['tenantId'] as String? ?? mData['gymId'] as String?;
          if (tId != null && tId.isNotEmpty) {
            candidates.putIfAbsent(
              tId,
              () => {
                'tenantId': tId,
                'userName': mData['name'] ?? user.displayName ?? signedInEmail,
                'email': signedInEmail,
                'role': mData['role'] ?? 'OWNER',
                'uid': user.uid,
              },
            );
          }
        }
      }
    } on FirebaseException catch (error) {
      if (error.code != 'permission-denied') rethrow;
    }

    final access = <CloudGymAccess>[];
    for (final entry in candidates.entries) {
      final tenantId = entry.key;
      if (inactiveStaffGyms.contains(tenantId)) continue;
      final values = entry.value;
      final gymRef = firestore.doc('gyms/$tenantId');
      DocumentSnapshot<Map<String, dynamic>>? gym;
      try {
        gym = await gymRef.get();
      } on FirebaseException catch (error) {
        if (error.code != 'permission-denied') rethrow;
      }
      String? role;
      bool active = false;
      String? resolvedOwnerUid;
      DocumentSnapshot<Map<String, dynamic>>? gymDetails = gym;
      if (gym?.exists == true) {
        final ownerUid = gym?.data()?['ownerUid'] as String?;
        if (ownerUid != null && ownerUid.isNotEmpty) {
          resolvedOwnerUid = ownerUid;
          final ownerRef = gymRef.collection('gym_owners').doc(ownerUid);
          final staffUid = values['staffUid'] as String? ?? user.uid;
          var membership = user.uid == ownerUid
              ? await ownerRef.get()
              : await ownerRef.collection('staffs').doc(staffUid).get();
          if (user.uid == ownerUid && !membership.exists) {
            await ownerRef.set({
              'role': 'OWNER',
              'active': true,
              'name': user.displayName ?? values['userName'] ?? email,
              'joinedAt': FieldValue.serverTimestamp(),
            });
            membership = await ownerRef.get();
          }
          role = membership.data()?['role'] as String?;
          active = membership.data()?['active'] == true;
        }
      }
      // Older accounts may still have their role under tenants/{id}. Keep
      // those credentials usable while the owner migrates the workspace.
      if (!active || !{'OWNER', 'STAFF'}.contains(role)) {
        final legacyRef = firestore.doc('tenants/$tenantId');
        try {
          final legacyGym = await legacyRef.get();
          gymDetails = legacyGym;
          var membership = await legacyRef
              .collection('memberships')
              .doc(user.uid)
              .get();
          if (legacyGym.data()?['ownerUid'] == user.uid && !membership.exists) {
            await legacyRef.collection('memberships').doc(user.uid).set({
              'role': 'OWNER',
              'active': true,
              'name': user.displayName ?? values['userName'] ?? email,
              'joinedAt': FieldValue.serverTimestamp(),
            });
            membership = await legacyRef
                .collection('memberships')
                .doc(user.uid)
                .get();
          }
          role = membership.data()?['role'] as String?;
          active = membership.data()?['active'] == true;
        } on FirebaseException catch (error) {
          if (error.code != 'permission-denied') rethrow;
        }
      }
      if (!active || !{'OWNER', 'STAFF'}.contains(role)) continue;
      final primaryData = gym?.data() ?? const <String, dynamic>{};
      final fallbackData = gymDetails?.data() ?? const <String, dynamic>{};
      final trialStartedAt =
          _asDate(
            primaryData['trialStartedAt'] ?? fallbackData['trialStartedAt'],
          ) ??
          _asDate(primaryData['createdAt'] ?? fallbackData['createdAt']);
      final trialEndsAt =
          _asDate(primaryData['trialEndsAt'] ?? fallbackData['trialEndsAt']) ??
          trialStartedAt?.add(const Duration(days: 7));
      final rawSubscription = primaryData['subscription'];
      final subscription = rawSubscription is Map
          ? Map<String, dynamic>.from(rawSubscription)
          : <String, dynamic>{};
      final rawAdminControl = primaryData['adminControl'];
      final adminControl = rawAdminControl is Map
          ? Map<String, dynamic>.from(rawAdminControl)
          : <String, dynamic>{};
      final rawAdminAccessStatus = adminControl['status']
          ?.toString()
          .toLowerCase();
      final adminAccessStatus =
          {'paused', 'stopped'}.contains(rawAdminAccessStatus)
          ? rawAdminAccessStatus!
          : 'active';
      if (resolvedOwnerUid != null) {
        try {
          final currentSubscription = await gymRef
              .collection('gym_owners')
              .doc(resolvedOwnerUid)
              .collection('subscriptions')
              .doc('current')
              .get();
          if (currentSubscription.exists) {
            subscription.addAll(currentSubscription.data() ?? const {});
          }
        } on FirebaseException catch (error) {
          if (error.code != 'permission-denied') rethrow;
        }
      }
      final package = subscription['package']?.toString();
      final cycle = (subscription['cycle'] ?? subscription['billingCycle'])
          ?.toString();
      final packageEndsAt = _asDate(
        subscription['packageEndsAt'] ?? subscription['currentPeriodEndsAt'],
      );
      final validPackage =
          subscription['status']?.toString() == 'active' &&
          package == 'Growth' &&
          {'monthly', 'yearly'}.contains(cycle) &&
          packageEndsAt != null;
      if (role == 'OWNER') {
        await firestore
            .collection('users')
            .doc(user.uid)
            .collection('gyms')
            .doc(tenantId)
            .set({
              'tenantId': tenantId,
              'workspaceId': values['workspaceId'] ?? localWorkspaceId,
              'name':
                  gymDetails?.data()?['name'] ??
                  values['name'] ??
                  'GymPulse gym',
              'userName': values['userName'] ?? user.displayName ?? email,
              'role': 'OWNER',
              'joinedAt': FieldValue.serverTimestamp(),
            }, SetOptions(merge: true));
      } else if (role == 'STAFF') {
        // Self-heal the lookup index after the canonical staff profile has
        // been checked and accepted for this gym.
        await firestore
            .collection('users')
            .doc(user.uid)
            .collection('gyms')
            .doc(tenantId)
            .set({
              'tenantId': tenantId,
              'workspaceId': values['workspaceId'] ?? tenantId,
              'name':
                  gymDetails?.data()?['name'] ??
                  values['name'] ??
                  'GymPulse gym',
              'userName':
                  values['userName'] ?? user.displayName ?? signedInEmail,
              'email': signedInEmail,
              'role': 'STAFF',
              'staffUid': values['staffUid'] as String? ?? user.uid,
              'joinedAt': FieldValue.serverTimestamp(),
            }, SetOptions(merge: true));
      }
      var hasCloudRecords = false;
      if (role == 'OWNER') {
        final ownerUid = gym?.data()?['ownerUid'] as String? ?? user.uid;
        final workspaces = <DocumentReference<Map<String, dynamic>>>[
          gymRef.collection('gym_owners').doc(ownerUid),
          firestore.doc('tenants/$tenantId'),
        ];
        for (final workspace in workspaces) {
          // A seeded profile, plans, or settings do not mean the business
          // records have reached the cloud. Treat only gym activity and
          // member data as proof that Firestore is the source of truth, so
          // data left in the first device's local database can be migrated.
          for (final collection in [
            'members',
            'payments',
            'membership_history',
            'attendance',
            'reports',
            'payment_reports',
          ]) {
            try {
              final rows = await workspace
                  .collection(collection)
                  .limit(1)
                  .get();
              if (rows.docs.isNotEmpty) {
                hasCloudRecords = true;
                break;
              }
            } on FirebaseException catch (error) {
              if (error.code != 'permission-denied') rethrow;
            }
          }
          if (hasCloudRecords) break;
        }
      }
      access.add(
        CloudGymAccess(
          uid: user.uid,
          email: user.email ?? email.trim().toLowerCase(),
          tenantId: tenantId,
          role: role!,
          name: values['userName'] as String? ?? user.displayName ?? email,
          gymName:
              gymDetails?.data()?['name'] as String? ??
              values['name'] as String? ??
              'GymPulse gym',
          hasCloudRecords: hasCloudRecords,
          trialStartedAt: trialStartedAt,
          trialEndsAt: trialEndsAt,
          package: validPackage ? package : null,
          billingCycle: validPackage ? cycle : null,
          packageEndsAt: validPackage ? packageEndsAt : null,
          adminAccessStatus: adminAccessStatus,
          adminAccessMessage: adminControl['message']?.toString() ?? '',
        ),
      );
    }
    if (access.isEmpty) {
      await FirebaseAuth.instance.signOut();
      if (inactiveStaffGyms.isNotEmpty) {
        throw StateError(
          'This staff account is disabled for gym ${inactiveStaffGyms.first}. Ask the gym admin to reactivate it.',
        );
      }
      throw StateError(
        'This email signed in, but it is not linked to an active gym owner or staff account. Ask the gym admin to check the account and its access.',
      );
    }
    return access;
  }

  Future<void> selectGym(CloudGymAccess gym, String localWorkspaceId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      FirestoreSyncService.tenantPreferenceKey(localWorkspaceId),
      gym.tenantId,
    );
  }

  Future<String> createStaffAccount({
    required String tenantId,
    required String name,
    required String email,
    required String password,
  }) async {
    final firestore = FirebaseFirestore.instance;
    final gymRef = firestore.doc('gyms/$tenantId');
    final gym = await gymRef.get();
    final ownerUid = gym.data()?['ownerUid'] as String?;
    final owner = FirebaseAuth.instance.currentUser;
    if (!gym.exists || ownerUid == null || ownerUid.isEmpty || owner == null) {
      throw StateError('Open and sync this gym before adding staff.');
    }
    if (owner.uid != ownerUid) {
      throw StateError('Only this gym’s signed-in owner can create staff.');
    }
    final normalizedEmail = email.trim().toLowerCase();
    final safeName = name.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(normalizedEmail) ||
        password.length < 8 ||
        safeName.length < 2 ||
        safeName.length > 100) {
      throw ArgumentError(
        'Enter a valid name, email, and 8+ character password.',
      );
    }

    final secondaryName =
        'GymPulseStaffProvisioner-${DateTime.now().microsecondsSinceEpoch}';
    final secondaryApp = await Firebase.initializeApp(
      name: secondaryName,
      options: Firebase.app().options,
    );
    final staffAuth = FirebaseAuth.instanceFor(app: secondaryApp);
    User? staffUser;
    var createdNow = false;
    try {
      try {
        final result = await staffAuth.createUserWithEmailAndPassword(
          email: normalizedEmail,
          password: password,
        );
        staffUser = result.user;
        createdNow = staffUser != null;
      } on FirebaseAuthException catch (error) {
        if (error.code != 'email-already-in-use') rethrow;
        try {
          final result = await staffAuth.signInWithEmailAndPassword(
            email: normalizedEmail,
            password: password,
          );
          staffUser = result.user;
        } on FirebaseAuthException {
          throw StateError(
            'This email already has a Firebase account. Enter its current password or use a different email.',
          );
        }
      }
      final staffId = staffUser?.uid;
      if (staffId == null || staffId.isEmpty) {
        throw StateError('Firebase did not create a staff sign-in.');
      }

      final gymName = (gym.data()?['name'] as String? ?? 'GymPulse gym');
      // Firebase Authentication owns the credential; never store a readable
      // password or password hash in the Firestore staff profile.
      final staffData = {
        'uid': staffId,
        'name': safeName,
        'email': normalizedEmail,
        'role': 'STAFF',
        'active': true,
        'createdBy': owner.uid,
        'createdAt': FieldValue.serverTimestamp(),
        'credentialProvider': 'firebase_auth',
      };
      final batch = firestore.batch();
      batch.set(
        gymRef
            .collection('gym_owners')
            .doc(ownerUid)
            .collection('staffs')
            .doc(staffId),
        staffData,
        SetOptions(merge: true),
      );
      batch.set(
        firestore
            .collection('users')
            .doc(staffId)
            .collection('gyms')
            .doc(tenantId),
        {
          'tenantId': tenantId,
          'workspaceId': tenantId,
          'name': gymName,
          'userName': safeName,
          'email': normalizedEmail,
          'role': 'STAFF',
          'staffUid': staffId,
          'joinedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      await batch.commit();
      await registerUsernameMapping(safeName, normalizedEmail);
      return staffId;
    } catch (_) {
      if (createdNow && staffUser != null) {
        try {
          await staffUser.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      try {
        await staffAuth.signOut();
      } catch (_) {}
      try {
        await secondaryApp.delete();
      } catch (_) {}
    }
  }

  Future<List<Map<String, Object?>>> staffAccounts({
    required String tenantId,
  }) async {
    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    final gym = await FirebaseFirestore.instance.doc('gyms/$tenantId').get();
    final ownerUid = gym.data()?['ownerUid'] as String?;
    if (ownerUid == null || ownerUid.isEmpty || currentUid != ownerUid) {
      throw StateError('Sign in as this gym’s owner to manage staff.');
    }
    final snapshot = await FirebaseFirestore.instance
        .doc('gyms/$tenantId/gym_owners/$ownerUid')
        .collection('staffs')
        .orderBy('name')
        .get();
    return snapshot.docs
        .map(
          (document) => <String, Object?>{
            ...document.data(),
            'uid': document.id,
          },
        )
        .toList();
  }

  Future<void> setStaffActive({
    required String tenantId,
    required String staffUid,
    required bool active,
  }) async {
    final firestore = FirebaseFirestore.instance;
    final gym = await firestore.doc('gyms/$tenantId').get();
    final ownerUid = gym.data()?['ownerUid'] as String?;
    if (ownerUid == null || ownerUid.isEmpty) {
      throw StateError('This gym has not been migrated to the new structure.');
    }
    await firestore
        .doc('gyms/$tenantId/gym_owners/$ownerUid/staffs/$staffUid')
        .update({'active': active});
  }

  static DateTime? _asDate(Object? value) {
    if (value is Timestamp) return value.toDate().toUtc();
    if (value is DateTime) return value.toUtc();
    if (value is String) return DateTime.tryParse(value)?.toUtc();
    return null;
  }
}
