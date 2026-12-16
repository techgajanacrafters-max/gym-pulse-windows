import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../data/gym_store.dart';
import 'firestore_sync_service.dart';

class ReminderService {
  ReminderService(this.store, this.firestoreSync);
  final GymStore store;
  final FirestoreSyncService firestoreSync;
  final FlutterLocalNotificationsPlugin plugin =
      FlutterLocalNotificationsPlugin();
  bool _ready = false;
  String? _webToken;
  String? webReminderError;
  StreamSubscription<RemoteMessage>? _foregroundMessages;
  StreamSubscription<String>? _webTokenRefresh;

  static const _webVapidKey = String.fromEnvironment('FIREBASE_WEB_VAPID_KEY');

  String get _enabledKey => 'notifications.enabled.${store.tenantId}';

  bool get notificationsEnabled => store.prefs.getBool(_enabledKey) ?? false;

  Future<void> initialize() async {
    if (kIsWeb) {
      await plugin.initialize(settings: const InitializationSettings());
      _ready = true;
      _foregroundMessages ??= FirebaseMessaging.onMessage.listen((message) {
        final title = message.notification?.title;
        final body = message.notification?.body;
        if (title == null || body == null) return;
        unawaited(
          plugin.show(
            id: message.messageId.hashCode & 0x7fffffff,
            title: title,
            body: body,
            notificationDetails: NotificationDetails(
              web: WebNotificationDetails(
                iconUrl: Uri.parse('/icons/Icon-192.png'),
                badgeUrl: Uri.parse('/icons/Icon-192.png'),
              ),
            ),
          ),
        );
      });
      _webTokenRefresh ??= FirebaseMessaging.instance.onTokenRefresh.listen((
        token,
      ) {
        if (notificationsEnabled) unawaited(_registerWebToken(token));
      });
      await syncWebRegistration();
      return;
    }
    tzdata.initializeTimeZones();
    final local = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(local.identifier));
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
        windows: WindowsInitializationSettings(
          appName: 'GymPulse',
          appUserModelId: 'com.gympulse.GymPulse',
          guid: 'f5a51ae6-f1bc-46c9-a19a-45ec5788a2c7',
        ),
      ),
    );
    final android = plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      await android.createNotificationChannel(
        const AndroidNotificationChannel(
          'membership_due',
          'Membership due reminders',
          description: 'Local membership due-date reminders',
          importance: Importance.high,
        ),
      );
    }
    _ready = true;
    if (!store.prefs.containsKey(_enabledKey)) {
      final granted = await requestPermission();
      await store.prefs.setBool(_enabledKey, granted);
      if (granted) {
        await rebuildSchedule();
      }
    }
  }

  Future<bool> requestPermission() async {
    if (kIsWeb) {
      try {
        final settings = await FirebaseMessaging.instance.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
        return settings.authorizationStatus == AuthorizationStatus.authorized ||
            settings.authorizationStatus == AuthorizationStatus.provisional;
      } catch (_) {
        return false;
      }
    }

    final android = plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      await android.createNotificationChannel(
        const AndroidNotificationChannel(
          'membership_due',
          'Membership due reminders',
          description: 'Local membership due-date reminders',
          importance: Importance.high,
        ),
      );
      final granted = await android.requestNotificationsPermission() ?? false;
      if (!granted) return false;
    }

    final apple = plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (apple != null) {
      final granted =
          await apple.requestPermissions(
            alert: true,
            badge: true,
            sound: true,
          ) ??
          false;
      if (!granted) return false;
    }

    return true;
  }

  Future<void> rebuildSchedule() async {
    if (kIsWeb) {
      if (!_ready) await initialize();
      await syncWebRegistration();
      return;
    }
    if (!_ready) await initialize();
    await plugin.cancelAll();
    await store.db.delete('notification_log');
    if (!notificationsEnabled) return;
    final rules = await store.reminderRules();
    final members = await store.members(filter: 'All');
    final scheduled =
        <({int id, DateTime at, String title, String body, int member})>[];
    for (final member in members) {
      if (member['status'] == 'INACTIVE' || member['status'] == 'FROZEN')
        continue;
      for (final rule in rules.where((r) => (r['enabled'] as int) == 1)) {
        final due = DateTime.parse(member['due_date']! as String);
        final when = due.subtract(Duration(days: rule['offset_days']! as int));
        final time = (rule['time_of_day']! as String).split(':');
        final fire = DateTime(
          when.year,
          when.month,
          when.day,
          int.parse(time[0]),
          int.parse(time[1]),
        );
        if (fire.isAfter(DateTime.now())) {
          final id =
              ('${member['id']}:${rule['id']}:${fire.year}${fire.month}${fire.day}')
                  .hashCode &
              0x7fffffff;
          final offset = rule['offset_days']! as int;
          final label = offset == 0
              ? 'due today'
              : offset > 0
              ? 'due in $offset days'
              : 'overdue';
          scheduled.add((
            id: id,
            at: fire,
            title: 'Membership fee reminder',
            body: '${member['name']} is $label.',
            member: member['id']! as int,
          ));
        }
      }
    }
    scheduled.sort((a, b) => a.at.compareTo(b.at));
    // iOS retains only the nearest 64 pending local notifications; use the same conservative cap on both platforms.
    for (final item in scheduled.take(60)) {
      await plugin.zonedSchedule(
        id: item.id,
        title: item.title,
        body: item.body,
        scheduledDate: tz.TZDateTime.from(item.at, tz.local),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'membership_due',
            'Membership due reminders',
            channelDescription: 'Local membership due-date reminders',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          ),
          macOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: 'member:${item.member}',
      );
      await store.db.insert('notification_log', {
        'id': store.newCloudSafeId(),
        'member_id': item.member,
        'scheduled_at': item.at.toIso8601String(),
        'status': 'scheduled',
      });
    }
    await scheduleDailySummary();
  }

  Future<bool> setNotificationsEnabled(bool enabled) async {
    if (kIsWeb) return _setWebNotificationsEnabled(enabled);
    if (!_ready) await initialize();
    if (!enabled) {
      await store.prefs.setBool(_enabledKey, false);
      await plugin.cancelAll();
      await store.db.delete('notification_log');
      return true;
    }

    final permissionGranted = await requestPermission();
    if (!permissionGranted) return false;
    await store.prefs.setBool(_enabledKey, true);
    await rebuildSchedule();
    return true;
  }

  String? _webTenantId() =>
      firestoreSync.tenantId ??
      store.prefs.getString('firebase.billing.tenant.${store.tenantId}');

  Future<bool> _setWebNotificationsEnabled(bool enabled) async {
    webReminderError = null;
    final messaging = FirebaseMessaging.instance;
    try {
      if (!enabled) {
        final tenantId = _webTenantId();
        final token =
            _webToken ??
            store.prefs.getString('notifications.web_token.${store.tenantId}');
        if (tenantId != null &&
            token != null &&
            FirebaseAuth.instance.currentUser != null) {
          await FirebaseFunctions.instanceFor(region: 'us-central1')
              .httpsCallable('unregisterWebReminderToken')
              .call({'tenantId': tenantId, 'token': token});
        }
        await store.prefs.setBool(_enabledKey, false);
        await store.prefs.remove('notifications.web_token.${store.tenantId}');
        _webToken = null;
        if (token != null) await messaging.deleteToken();
        return true;
      }

      if (_webVapidKey.isEmpty) {
        webReminderError =
            'Web push is not configured yet. Add the Firebase Web Push key to this deployment.';
        return false;
      }
      if (!await messaging.isSupported()) {
        webReminderError =
            'This browser cannot receive push reminders. On iPhone, add GymPulse to the Home Screen first.';
        return false;
      }
      if (FirebaseAuth.instance.currentUser == null || _webTenantId() == null) {
        webReminderError =
            'Sign in to the gym cloud account before enabling reminders.';
        return false;
      }
      final permission = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (permission.authorizationStatus != AuthorizationStatus.authorized &&
          permission.authorizationStatus != AuthorizationStatus.provisional) {
        webReminderError =
            'Allow notifications for GymPulse in your browser settings.';
        return false;
      }
      final token = await messaging.getToken(
        vapidKey: _webVapidKey,
        serviceWorkerScriptPath:
            'firebase-cloud-messaging-push-scope/firebase-messaging-sw.js',
      );
      if (token == null || token.isEmpty) {
        webReminderError = 'Firebase did not create a web push token.';
        return false;
      }
      await _registerWebToken(token);
      await store.prefs.setBool(_enabledKey, true);
      await store.prefs.setString(
        'notifications.web_token.${store.tenantId}',
        token,
      );
      _webToken = token;
      return true;
    } catch (error) {
      webReminderError = error.toString();
      debugPrint('GymPulse web reminder setup failed: $error');
      return false;
    }
  }

  Future<void> _registerWebToken(String token) async {
    if (_webVapidKey.isEmpty || FirebaseAuth.instance.currentUser == null) {
      return;
    }
    final tenantId = _webTenantId();
    if (tenantId == null || tenantId.isEmpty) return;
    await FirebaseFunctions.instanceFor(
      region: 'us-central1',
    ).httpsCallable('registerWebReminderToken').call({
      'tenantId': tenantId,
      'token': token,
      'timezoneOffsetMinutes': DateTime.now().timeZoneOffset.inMinutes,
    });
    _webToken = token;
    await store.prefs.setString(
      'notifications.web_token.${store.tenantId}',
      token,
    );
  }

  Future<void> syncWebRegistration() async {
    if (!kIsWeb ||
        !notificationsEnabled ||
        _webVapidKey.isEmpty ||
        FirebaseAuth.instance.currentUser == null ||
        _webTenantId() == null) {
      return;
    }
    final settings = await FirebaseMessaging.instance.getNotificationSettings();
    if (settings.authorizationStatus != AuthorizationStatus.authorized &&
        settings.authorizationStatus != AuthorizationStatus.provisional) {
      return;
    }
    final token = await FirebaseMessaging.instance.getToken(
      vapidKey: _webVapidKey,
      serviceWorkerScriptPath:
          'firebase-cloud-messaging-push-scope/firebase-messaging-sw.js',
    );
    if (token != null && token.isNotEmpty) await _registerWebToken(token);
  }

  Future<void> scheduleDailySummary() async {
    if (!_ready) await initialize();
    if (!notificationsEnabled) return;
    final now = DateTime.now();
    var at = DateTime(now.year, now.month, now.day, 9);
    if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
    final all = await store.members(filter: 'All');
    final today = now.toIso8601String().substring(0, 10);
    final weekFromNow = now
        .add(const Duration(days: 7))
        .toIso8601String()
        .substring(0, 10);
    final todayDue = all
        .where((m) => m['due_date'] == today && m['status'] == 'ACTIVE')
        .toList();
    final soon = all
        .where(
          (m) =>
              (m['due_date']! as String).compareTo(today) > 0 &&
              (m['due_date']! as String).compareTo(weekFromNow) <= 0 &&
              m['status'] == 'ACTIVE',
        )
        .length;
    final overdue = all
        .where(
          (m) =>
              (m['due_date']! as String).compareTo(today) < 0 &&
              m['status'] == 'ACTIVE',
        )
        .length;
    final body =
        '${todayDue.length} due today. $soon due soon; $overdue overdue.';
    await plugin.zonedSchedule(
      id: 900000,
      title: 'GymPulse daily dues',
      body: body,
      scheduledDate: tz.TZDateTime.from(at, tz.local),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'daily_dues',
          'Daily dues summary',
          channelDescription: 'Daily local summary for membership dues',
        ),
        iOS: DarwinNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }
}
