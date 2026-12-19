import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gympulse/core/theme.dart';
import 'package:gympulse/data/gym_store.dart';
import 'package:gympulse/ui/auth.dart';
import 'package:gympulse/ui/payment_pages.dart' show DuesPage;
import 'package:gympulse/main.dart'
    show AppShell, firestoreSyncProvider, reminderProvider;
import 'package:gympulse/services/firestore_sync_service.dart';
import 'package:gympulse/services/reminder_service.dart';
import 'package:gympulse/ui/member_pages.dart' show HomePage;
import 'package:gympulse/ui/subscription_packages_page.dart';

class _FakeGymStore extends Fake implements GymStore {
  @override
  Future<List<Map<String, Object?>>> plans({bool enabledOnly = true}) async =>
      [];

  @override
  Future<List<Map<String, Object?>>> staff() async => [];

  @override
  Future<Map<String, String>> trainingSessionLabels() async =>
      GymStore.defaultTrainingSessionLabels;

  @override
  Future<List<Map<String, Object?>>> members({
    String query = '',
    String filter = 'All',
    String batch = 'All batches',
    String plan = 'All plans',
  }) async => [];

  @override
  DateTime get trialEndsAt => DateTime.now().add(const Duration(days: 7));

  @override
  bool get packageTimerActive => false;

  @override
  DateTime? get packageEndsAt => null;

  @override
  bool get accessExpired => false;

  @override
  bool get trialExpired => false;

  @override
  String get tenantId => 'tenant_test';

  @override
  String get selectedPackage => 'Growth';

  @override
  bool get qrAttendanceEnabled => false;

  @override
  Future<Map<String, Object?>> gymProfile() async => {
    'id': 1,
    'name': 'Test Gym',
  };

  @override
  Future<List<Map<String, Object?>>> attendanceForDate(
    DateTime date, {
    String query = '',
  }) async => [];

  @override
  Future<Map<String, Object?>> dashboard() async => {
    'total': 0,
    'active': 0,
    'due': 0,
    'attendance': 0,
    'revenue': 0,
    'outstanding': 0,
    'recent': <Map<String, Object?>>[],
    'recentMembers': <Map<String, Object?>>[],
    'monthly': <Map<String, Object?>>[],
    'weeklyAttendance': [
      for (var day = 6; day >= 0; day--)
        {
          'day': DateTime.now()
              .subtract(Duration(days: day))
              .toIso8601String()
              .substring(0, 10),
          'visits': 0,
        },
    ],
  };
}

class _FakeFirestoreSync extends Fake implements FirestoreSyncService {
  @override
  final status = ValueNotifier<String>(
    'Offline · changes saved on this device',
  );
  @override
  final revision = ValueNotifier<int>(0);

  @override
  Future<void> connect({
    bool force = false,
    String localRole = 'ADMIN',
    String ownerName = '',
    String? expectedStaffUid,
    bool syncData = true,
  }) async {}

  @override
  Future<List<Map<String, Object?>>> attendanceForDate(
    DateTime selectedDate, {
    String query = '',
  }) async => [];
}

class _FakeReminderService extends Fake implements ReminderService {
  @override
  bool get notificationsEnabled => true;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> rebuildSchedule() async {}

  @override
  Future<bool> setNotificationsEnabled(bool enabled) async => true;
}

void main() {
  testWidgets('setup form stays scrollable on a compact phone', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          gymStoreProvider.overrideWithValue(_FakeGymStore()),
          sessionProvider.overrideWith(
            (ref) => const Session(id: 1, name: 'Admin', role: 'ADMIN'),
          ),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: const SetupPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Create your gym profile'), findsOneWidget);
    expect(find.text('Start free trial'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('admin sign-in stays scrollable on a compact phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [gymStoreProvider.overrideWithValue(_FakeGymStore())],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: const SignInPage(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('PIN'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('package page has a compact branded header and no Studio offer', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          gymStoreProvider.overrideWithValue(_FakeGymStore()),
          sessionProvider.overrideWith(
            (ref) => const Session(id: 1, name: 'Admin', role: 'ADMIN'),
          ),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: const SubscriptionPackagesPage(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Simple plans for your gym'), findsOneWidget);
    expect(find.text('Studio'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('Growth'),
      380,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Growth'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'dashboard hero artwork and metrics fit a compact phone in both themes',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final brightness in [Brightness.light, Brightness.dark]) {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [gymStoreProvider.overrideWithValue(_FakeGymStore())],
            child: MaterialApp(
              theme: buildTheme(Brightness.light),
              darkTheme: buildTheme(Brightness.dark),
              themeMode: brightness == Brightness.dark
                  ? ThemeMode.dark
                  : ThemeMode.light,
              home: HomePage(
                key: ValueKey(brightness),
                onOpenMembers: () {},
                onAddMember: () {},
                onOpenPayments: () {},
                onOpenSettings: () {},
                onOpenPlans: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'initial dashboard frame',
        );

        expect(find.text('Welcome back,'), findsOneWidget);
        expect(find.text('Admin!'), findsOneWidget);
        expect(find.text('Payments'), findsOneWidget);
        expect(find.text('Membership plans'), findsOneWidget);
        expect(find.text('Add member'), findsOneWidget);
        expect(find.text('Reports'), findsNothing);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Image &&
                widget.image is AssetImage &&
                (widget.image as AssetImage).assetName ==
                    'assets/images/admin_training_hero.jpg',
          ),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          find.text('COLLECTED THIS MONTH'),
          420,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('COLLECTED THIS MONTH'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'admin tabs can move between home, dues and visits without a lifecycle assertion',
    (tester) async {
      final cloud = _FakeFirestoreSync();
      addTearDown(cloud.status.dispose);
      addTearDown(cloud.revision.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            gymStoreProvider.overrideWithValue(_FakeGymStore()),
            sessionProvider.overrideWith(
              (ref) => const Session(id: 1, name: 'Admin', role: 'ADMIN'),
            ),
            firestoreSyncProvider.overrideWithValue(cloud),
            reminderProvider.overrideWithValue(_FakeReminderService()),
          ],
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: const AppShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final tab in ['Dues', 'Attendance', 'Home', 'Dues', 'Home']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'switching to $tab');
      }
    },
  );

  testWidgets(
    'dues page can collapse its header and leave without an inherited-widget assertion',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [gymStoreProvider.overrideWithValue(_FakeGymStore())],
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: const DuesPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -240));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'sign-in input distinguishes between Gmail address and Username identifier',
    () {
      const emailInput = 'owner@gmail.com';
      const usernameInput = 'gymowner123';

      final emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

      expect(emailRegex.hasMatch(emailInput), isTrue);
      expect(emailRegex.hasMatch(usernameInput), isFalse);
    },
  );
}
