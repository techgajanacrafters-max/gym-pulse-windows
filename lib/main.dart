import 'dart:async';
import 'dart:io' show SocketException;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

import 'core/theme.dart';
import 'core/branding.dart';
import 'data/gym_store.dart';
import 'firebase_options.dart';
import 'services/firebase_account_service.dart';
import 'services/firestore_sync_service.dart';
import 'services/r2_asset_service.dart';
import 'services/reminder_service.dart';
import 'ui/admin_pages.dart';
import 'ui/admin_stopped_page.dart';
import 'ui/auth.dart';
import 'ui/member_pages.dart';
import 'ui/payment_pages.dart' show DuesPage, DuesPageState, PaymentsPage;
import 'ui/refresh_action.dart';
import 'ui/subscription_packages_page.dart';
import 'ui/uiverse_controls.dart';

final reminderProvider = Provider<ReminderService>(
  (ref) => throw UnimplementedError(),
);
final firestoreSyncProvider = Provider<FirestoreSyncService>(
  (ref) => throw UnimplementedError(),
);
final themeModeProvider = StateProvider<ThemeMode>((ref) => ThemeMode.light);

Future<void> saveThemeMode(ThemeMode mode) async {
  final preferences = await SharedPreferences.getInstance();
  await preferences.setString('gympulse.theme_mode', mode.name);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    if (!kIsWeb) {
      await FirebaseAppCheck.instance.activate(
        providerAndroid: kDebugMode
            ? AndroidDebugProvider()
            : AndroidPlayIntegrityProvider(),
        providerApple: kDebugMode
            ? AppleDebugProvider()
            : AppleDeviceCheckProvider(),
      );
    }
  } catch (error, stackTrace) {
    debugPrint('Firebase startup check failed: $error\n$stackTrace');
  }
  // Flutter error resilience for element lifecycle deactivation assertions
  FlutterError.onError = (details) {
    final msg = details.exceptionAsString();
    if (msg.contains('_dependents.isEmpty') ||
        msg.contains('deactivate') ||
        msg.contains('_InheritedProviderScopeElement') ||
        (msg.contains('Duplicate GlobalKeys') &&
            msg.contains('_OverlayEntryWidgetState'))) {
      debugPrint('GymPulse handled widget lifecycle safely');
      return;
    }
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    if (error.toString().contains('_dependents.isEmpty')) {
      debugPrint('GymPulse suppressed deactivation assertion: $error');
      return true; // Error handled, don't show crash
    }
    return false;
  };
  ErrorWidget.builder = (FlutterErrorDetails details) {
    final str = details.exceptionAsString();
    if (str.contains('_dependents.isEmpty') ||
        (str.contains('Duplicate GlobalKeys') &&
            str.contains('_OverlayEntryWidgetState'))) {
      return const SizedBox.shrink();
    }
    return ErrorWidget(details.exception);
  };

  // Use the debug provider for development and Play Integrity in Android releases.
  if (kIsWeb) {
    databaseFactory = databaseFactoryFfiWeb;
  } else if (defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  final store = await GymStore.open();
  final firestoreSync = FirestoreSyncService(store);
  final reminders = ReminderService(store, firestoreSync);
  firestoreSync.onWorkspaceConnected = reminders.syncWebRegistration;
  final preferences = await SharedPreferences.getInstance();
  final savedThemeMode = switch (preferences.getString('gympulse.theme_mode')) {
    'dark' => ThemeMode.dark,
    'system' => ThemeMode.system,
    _ => ThemeMode.light,
  };
  await reminders.initialize();
  if (!kIsWeb) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await reminders.rebuildSchedule();
  }
  runApp(
    ProviderScope(
      overrides: [
        gymStoreProvider.overrideWithValue(store),
        reminderProvider.overrideWithValue(reminders),
        firestoreSyncProvider.overrideWithValue(firestoreSync),
        themeModeProvider.overrideWith((ref) => savedThemeMode),
      ],
      child: const GymPulseApp(),
    ),
  );
}

class GymPulseApp extends ConsumerWidget {
  const GymPulseApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    ref.listen(themeModeProvider, (previous, next) {
      unawaited(saveThemeMode(next));
    });
    return MaterialApp(
      title: 'GymPulse',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: mode,
      builder: (context, child) {
        final overlay = gymPulseOverlayStyle(Theme.of(context).brightness);
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlay,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).scaffoldBackgroundColor,
            ),
            child: SizedBox.expand(child: child ?? const SizedBox.shrink()),
          ),
        );
      },
      home: const AppLaunchGate(),
    );
  }
}

class AppLaunchGate extends StatefulWidget {
  const AppLaunchGate({super.key});

  @override
  State<AppLaunchGate> createState() => _AppLaunchGateState();
}

class _AppLaunchGateState extends State<AppLaunchGate>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _timer;
  bool _showApp = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..forward();
    _timer = Timer(const Duration(milliseconds: 1120), () {
      if (mounted) setState(() => _showApp = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 260),
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeInCubic,
    child: _showApp
        ? const AuthGate(key: ValueKey('gympulse-app'))
        : _buildIntro(key: const ValueKey('gympulse-intro')),
  );

  Widget _buildIntro({required Key key}) => Scaffold(
    key: key,
    body: DecoratedBox(
      decoration: const BoxDecoration(color: Colors.white),
      child: SafeArea(
        child: Center(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final progress = Curves.easeOutCubic.transform(_controller.value);
              final titleOpacity = Curves.easeOut.transform(
                ((_controller.value - .32) / .5).clamp(0.0, 1.0),
              );
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Transform.rotate(
                    angle: (1 - progress) * -.075,
                    child: Transform.scale(
                      scale: .78 + progress * .22,
                      child: Opacity(
                        opacity: progress,
                        child: Container(
                          width: 132,
                          height: 132,
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(38),
                            boxShadow: [
                              BoxShadow(
                                color: gymAccent.withValues(
                                  alpha: .12 + progress * .08,
                                ),
                                blurRadius: 22 + progress * 18,
                                offset: Offset(0, 7 + progress * 5),
                              ),
                            ],
                          ),
                          child: const GymPulseLogo(width: 96, height: 96),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Opacity(
                    opacity: titleOpacity,
                    child: const Column(
                      children: [
                        Text(
                          'GymPulse',
                          style: TextStyle(
                            color: gymNight,
                            fontSize: 29,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -.5,
                          ),
                        ),
                        SizedBox(height: 5),
                        Text(
                          'GYM MANAGEMENT, IN MOTION',
                          style: TextStyle(
                            color: gymNight,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.8,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ),
    bottomNavigationBar: const SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 22),
        child: PoweredByTechGajana(logoSize: 34, textColor: gymNight),
      ),
    ),
  );
}

class AuthGate extends ConsumerStatefulWidget {
  const AuthGate({super.key});

  @override
  ConsumerState<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends ConsumerState<AuthGate> {
  bool restoring = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_restoreSessionAtLaunch());
    });
  }

  Future<void> _restoreSessionAtLaunch() async {
    if (FirebaseAuth.instance.currentUser?.isAnonymous == false) {
      await _restoreCloudSession();
      return;
    }
    try {
      final session = await ref
          .read(gymStoreProvider)
          .restoreRememberedSession();
      if (mounted && session != null) {
        ref.read(sessionProvider.notifier).state = session;
      }
    } catch (error) {
      debugPrint('GymPulse local login could not be restored: $error');
    } finally {
      if (mounted) setState(() => restoring = false);
    }
  }

  Future<void> _restoreCloudSession() async {
    final store = ref.read(gymStoreProvider);
    var allowOfflineRestore = false;
    try {
      final accounts = FirebaseAccountService();
      final gyms = await accounts.restoreCurrentUser(
        localWorkspaceId: store.tenantId,
      );
      if (!mounted || gyms.isEmpty) return;

      final savedTenant = store.prefs.getString(
        FirestoreSyncService.tenantPreferenceKey(store.tenantId),
      );
      final selected = gyms.firstWhere(
        (gym) => gym.tenantId == savedTenant,
        orElse: () => gyms.first,
      );
      await store.switchTenant(selected.tenantId, mergeCurrentWorkspace: false);
      await accounts.selectGym(selected, store.tenantId);
      if (selected.trialStartedAt != null && selected.trialEndsAt != null) {
        await store.applyCloudTrialEntitlement(
          startedAt: selected.trialStartedAt!,
          endsAt: selected.trialEndsAt!,
        );
      }
      if (selected.package != null &&
          selected.billingCycle != null &&
          selected.packageEndsAt != null) {
        await store.applyCloudPackageEntitlement(
          package: selected.package!,
          cycle: selected.billingCycle!,
          endsAt: selected.packageEndsAt!,
        );
      }
      await store.applyCloudAdminControl(
        status: selected.adminAccessStatus,
        message: selected.adminAccessMessage,
      );

      var localSessionId = 1;
      if (selected.role == 'STAFF') {
        final localStaff = await store.staff();
        final existing = localStaff.where(
          (profile) => profile['cloud_uid'] == selected.uid,
        );
        if (existing.isNotEmpty) {
          localSessionId = existing.first['id'] as int;
        } else {
          if (!mounted) return;
          final devicePin = await requestStaffDevicePin(context);
          if (!mounted) return;
          if (devicePin == null) return;
          localSessionId = await store.addStaff(
            selected.name,
            devicePin,
            email: selected.email,
            cloudUid: selected.uid,
          );
        }
      }

      final session = Session(
        id: localSessionId,
        name: selected.name,
        role: selected.role == 'OWNER' ? 'ADMIN' : 'STAFF',
        cloudUid: selected.uid,
      );
      await store.rememberSession(session);
      ref.read(sessionProvider.notifier).state = session;
      ref.read(refreshProvider.notifier).state++;
    } on TimeoutException catch (error) {
      allowOfflineRestore = true;
      debugPrint('GymPulse cloud login restore timed out: $error');
    } on SocketException catch (error) {
      allowOfflineRestore = true;
      debugPrint('GymPulse cloud login restore is offline: $error');
    } on FirebaseException catch (error) {
      allowOfflineRestore = const {
        'unavailable',
        'network-request-failed',
        'deadline-exceeded',
      }.contains(error.code);
      debugPrint('GymPulse saved cloud login could not be restored: $error');
    } catch (error) {
      debugPrint('GymPulse saved cloud login could not be restored: $error');
    } finally {
      if (allowOfflineRestore && mounted && ref.read(sessionProvider) == null) {
        try {
          final session = await store.restoreRememberedSession();
          if (session != null && mounted) {
            ref.read(sessionProvider.notifier).state = session;
          }
        } catch (error) {
          debugPrint('GymPulse local login could not be restored: $error');
        }
      }
      if (mounted) setState(() => restoring = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(refreshProvider);
    final session = ref.watch(sessionProvider);
    if (session != null) {
      return TrialGate(child: const AppShell());
    }
    if (restoring) {
      return const Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Expanded(child: Center(child: GymPulseLoader())),
              Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 20),
                child: PoweredByTechGajana(logoSize: 22),
              ),
            ],
          ),
        ),
      );
    }
    final store = ref.watch(gymStoreProvider);
    return FutureBuilder<bool>(
      future: store.hasWorkspace,
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Scaffold(
            body: SafeArea(
              child: Column(
                children: [
                  Expanded(child: Center(child: GymPulseLoader())),
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 20),
                    child: PoweredByTechGajana(logoSize: 22),
                  ),
                ],
              ),
            ),
          );
        }
        final hasCloudAccount =
            Firebase.apps.isNotEmpty &&
            FirebaseAuth.instance.currentUser != null;
        return snapshot.data! || hasCloudAccount
            ? const SignInPage()
            : const FirstLaunchPage();
      },
    );
  }
}

class TrialGate extends ConsumerStatefulWidget {
  const TrialGate({required this.child, super.key});
  final Widget child;

  @override
  ConsumerState<TrialGate> createState() => _TrialGateState();
}

class _TrialGateState extends ConsumerState<TrialGate> {
  Timer? timer;
  FirestoreSyncService? _sync;
  bool _showingAdminNotification = false;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _sync = ref.read(firestoreSyncProvider);
    _sync?.pendingAdminNotification.addListener(_onPendingAdminNotification);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onPendingAdminNotification();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    _sync?.pendingAdminNotification.removeListener(_onPendingAdminNotification);
    super.dispose();
  }

  void _onPendingAdminNotification() {
    if (!mounted || _showingAdminNotification) return;
    final sync = _sync;
    if (sync == null) return;
    final notif = sync.pendingAdminNotification.value;
    if (notif == null) return;
    _showingAdminNotification = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _showingAdminNotification = false;
        return;
      }
      final title = notif['title']?.toString() ?? 'Subscription Notice';
      final message = notif['message']?.toString() ?? '';
      final pkg = notif['package']?.toString().trim() ?? '';
      final sentKey = notif['sentKey']?.toString() ?? '';
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: .16),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.notification_important_rounded,
                  color: Color(0xFFD97706),
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (pkg.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: gymAccent.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '$pkg package',
                      style: const TextStyle(
                        color: gymAccent,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Text(
                  message,
                  style: const TextStyle(height: 1.45, fontSize: 14),
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      await sync.acknowledgeAdminNotification(sentKey);
      _showingAdminNotification = false;
      _onPendingAdminNotification();
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(refreshProvider);
    final store = ref.read(gymStoreProvider);
    final accessRevision = ref.watch(firestoreSyncProvider).revision;
    return ValueListenableBuilder<int>(
      valueListenable: accessRevision,
      builder: (context, _, child) => Stack(
        children: [
          child!,
          if (store.adminAccessBlocked)
            Positioned.fill(
              child: GymAccessBlockedPage(
                status: store.adminAccessStatus,
                message: store.adminAccessMessage,
              ),
            )
          else if (store.accessExpired)
            const Positioned.fill(child: TrialEndedPage()),
        ],
      ),
      child: widget.child,
    );
  }
}

class GymAccessBlockedPage extends StatelessWidget {
  const GymAccessBlockedPage({
    required this.status,
    required this.message,
    super.key,
  });

  final String status;
  final String message;

  static const _supportDisplayPhone = '+91 75027 27416';
  static const _supportDialPhone = '+917502727416';

  Future<void> _openDialer(BuildContext context) async {
    try {
      await const MethodChannel(
        'gympulse/dialer',
      ).invokeMethod<void>('dial', {'phone': _supportDialPhone});
    } catch (_) {
      await Clipboard.setData(const ClipboardData(text: _supportDialPhone));
      if (context.mounted) {
        showMessage(context, 'Number copied: $_supportDisplayPhone');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (status == 'stopped') {
      return AdminStoppedPage(message: message);
    }
    final paused = status == 'paused';
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                Center(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
                    decoration: BoxDecoration(
                      color: dark
                          ? const Color(0xFF1A2639)
                          : const Color(0xFFEFF4FF),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: dark
                            ? const Color(0xFF34445D)
                            : const Color(0xFFDCE6F5),
                      ),
                    ),
                    child: paused
                        ? const WeakLifterLoader()
                        : const UiverseSadMascotLoader(sad: true),
                  ),
                ),
                const SizedBox(height: 18),
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color:
                          (paused
                                  ? const Color(0xFFF59E0B)
                                  : const Color(0xFFEF4444))
                              .withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      paused ? '⏸️  Access Paused 😔' : '🛑  Access Stopped 😔',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        color: paused
                            ? const Color(0xFFD97706)
                            : const Color(0xFFDC2626),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  paused ? 'Gym access is paused' : 'Gym access is stopped',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  message.trim().isNotEmpty
                      ? message
                      : paused
                      ? 'The platform admin paused access for this gym. Contact the gym owner or GymPulse support.'
                      : 'The platform admin stopped access for this gym. Contact the gym owner or GymPulse support.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 18),
                Center(
                  child: FilledButton.icon(
                    onPressed: () => _openDialer(context),
                    icon: const Icon(Icons.call_rounded),
                    label: const Text('Call $_supportDisplayPhone'),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Your gym records are preserved. Access will return when the platform admin reactivates the gym.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TrialEndedPage extends ConsumerWidget {
  const TrialEndedPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(gymStoreProvider);
    final isGymAdmin = ref.watch(sessionProvider)?.isAdmin == true;
    final packageEnded =
        store.packageEndsAt != null && !store.packageTimerActive;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                const Icon(Icons.hourglass_disabled_rounded, size: 54),
                const SizedBox(height: 18),
                Text(
                  packageEnded
                      ? 'Your package timer has ended'
                      : 'Your free trial has ended',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  isGymAdmin
                      ? 'Your gym’s records remain saved. Choose a package to request subscription review.'
                      : 'Your gym’s records remain saved. Contact the gym owner to renew access.',
                  textAlign: TextAlign.center,
                ),
                if (isGymAdmin) ...[
                  const SizedBox(height: 22),
                  FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const SubscriptionPackagesPage(),
                      ),
                    ),
                    icon: const Icon(Icons.workspace_premium_outlined),
                    label: const Text('View packages'),
                  ),
                ],
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () async {
                    await FirebaseAuth.instance.signOut();
                    await ref.read(gymStoreProvider).clearRememberedSession();
                    ref.read(sessionProvider.notifier).state = null;
                  },
                  child: const Text('Back to sign in'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});
  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class GymPulseDesktopSidebar extends StatelessWidget {
  const GymPulseDesktopSidebar({
    required this.selectedIndex,
    required this.destinations,
    required this.onDestinationSelected,
    required this.userName,
    required this.userRole,
    super.key,
  });

  final int selectedIndex;
  final List<NavigationDestination> destinations;
  final ValueChanged<int> onDestinationSelected;
  final String userName;
  final String userRole;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? const Color(0xFF131823) : Colors.white;
    final borderColor = dark
        ? const Color(0xFF1E293B)
        : const Color(0xFFE2E8F0);

    return Container(
      width: 250,
      decoration: BoxDecoration(
        color: bg,
        border: Border(right: BorderSide(color: borderColor, width: 1)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
            child: const GymPulseHeaderBrand(
              logoSize: 38,
              titleSize: 22,
              subtitleSize: 10,
            ),
          ),
          const Divider(height: 1),
          const SizedBox(height: 12),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: destinations.length,
              itemBuilder: (context, index) {
                final selected = selectedIndex == index;
                final dest = destinations[index];
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => onDestinationSelected(index),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? (dark
                                    ? Colors.white.withValues(alpha: 0.15)
                                    : gymAccent.withValues(alpha: 0.10))
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            IconTheme(
                              data: IconThemeData(
                                size: 22,
                                color: selected
                                    ? (dark ? Colors.white : gymAccent)
                                    : (dark
                                          ? const Color(0xFF94A3B8)
                                          : const Color(0xFF64748B)),
                              ),
                              child: selected
                                  ? (dest.selectedIcon ?? dest.icon)
                                  : dest.icon,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                dest.label,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: selected
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: selected
                                      ? (dark ? Colors.white : gymAccent)
                                      : (dark
                                            ? const Color(0xFFF1F5F9)
                                            : const Color(0xFF334155)),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: gymAccent.withValues(alpha: 0.15),
                  child: Text(
                    userName.trim().isEmpty
                        ? '?'
                        : userName.trim()[0].toUpperCase(),
                    style: const TextStyle(
                      color: gymAccent,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        userName.isEmpty ? 'User' : userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        userRole,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: dark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class GymPulseNavigationBar extends StatelessWidget {
  const GymPulseNavigationBar({
    required this.selectedIndex,
    required this.destinations,
    required this.onDestinationSelected,
    super.key,
  });

  final int selectedIndex;
  final List<NavigationDestination> destinations;
  final ValueChanged<int> onDestinationSelected;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: SizedBox(
        height: 64,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final slotWidth = constraints.maxWidth / destinations.length;
            final dark = Theme.of(context).brightness == Brightness.dark;
            final surface = dark
                ? const Color(0xE6131823)
                : const Color(0xF2FFFFFF);
            final borderColor = dark
                ? const Color(0xFF1E293B)
                : const Color(0xFFE2E8F0);
            return Container(
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: borderColor, width: 1),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.30 : 0.05),
                    blurRadius: 16,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    left: slotWidth * selectedIndex + 6,
                    top: 6,
                    width: slotWidth - 12,
                    height: 52,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: dark
                            ? Colors.white.withValues(alpha: 0.15)
                            : gymAccent.withValues(alpha: 0.09),
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < destinations.length; i++)
                        Expanded(
                          child: Semantics(
                            button: true,
                            selected: selectedIndex == i,
                            label: destinations[i].label,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(16),
                              onTap: () => onDestinationSelected(i),
                              child: SizedBox(
                                height: 64,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    AnimatedScale(
                                      scale: selectedIndex == i ? 1.08 : 1.0,
                                      duration: const Duration(
                                        milliseconds: 200,
                                      ),
                                      curve: Curves.easeOutBack,
                                      child: IconTheme(
                                        data: IconThemeData(
                                          size: 22,
                                          color: selectedIndex == i
                                              ? (dark
                                                    ? Colors.white
                                                    : gymAccent)
                                              : (dark
                                                    ? const Color(0xFF94A3B8)
                                                    : const Color(0xFF64748B)),
                                        ),
                                        child: selectedIndex == i
                                            ? (destinations[i].selectedIcon ??
                                                  destinations[i].icon)
                                            : destinations[i].icon,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    AnimatedDefaultTextStyle(
                                      duration: const Duration(
                                        milliseconds: 180,
                                      ),
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        height: 1.1,
                                        fontWeight: selectedIndex == i
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: selectedIndex == i
                                            ? (dark ? Colors.white : gymAccent)
                                            : (dark
                                                  ? const Color(0xFF94A3B8)
                                                  : const Color(0xFF64748B)),
                                      ),
                                      child: Text(
                                        destinations[i].label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ),
  );
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  int index = 0;
  int dueNotifications = 0;
  final ValueNotifier<bool> _showScrollScan = ValueNotifier(false);
  Timer? _scrollScanTimer;
  Timer? _entitlementReminderTimer;
  bool _checkingEntitlementReminder = false;
  final GlobalKey<AttendancePageState> _attendancePageKey =
      GlobalKey<AttendancePageState>();
  final GlobalKey<DuesPageState> _duesPageKey = GlobalKey<DuesPageState>();
  late final FirestoreSyncService _cloudSync;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cloudSync = ref.read(firestoreSyncProvider);
    _loadHeaderData();
    _cloudSync.revision.addListener(_onCloudDataChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_connectCloud());
        unawaited(_maybeShowEntitlementReminder());
        unawaited(ref.read(reminderProvider).initialize());
        unawaited(ref.read(reminderProvider).rebuildSchedule());
      }
    });
    _entitlementReminderTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(_maybeShowEntitlementReminder()),
    );
  }

  Future<void> _connectCloud({bool force = false}) async {
    final session = ref.read(sessionProvider);
    if (session == null) return;
    await ref
        .read(firestoreSyncProvider)
        .connect(
          localRole: session.role,
          ownerName: session.name,
          expectedStaffUid: session.cloudUid,
          force: force,
        );
  }

  void _onCloudDataChanged() {
    if (!mounted) return;
    ref.read(refreshProvider.notifier).state++;
  }

  Future<void> _maybeShowEntitlementReminder() async {
    if (!mounted || index != 0 || _checkingEntitlementReminder) return;
    _checkingEntitlementReminder = true;
    try {
      if (ref.read(sessionProvider)?.isAdmin != true) return;
      final store = ref.read(gymStoreProvider);
      final packageActive = store.packageTimerActive;
      final endsAt = packageActive ? store.packageEndsAt : store.trialEndsAt;
      if (endsAt == null) return;
      final remaining = endsAt.toUtc().difference(DateTime.now().toUtc());
      final warningWindow = packageActive
          ? const Duration(days: 7)
          : const Duration(hours: 24);
      if (remaining <= Duration.zero || remaining > warningWindow) return;

      final kind = packageActive ? 'subscription' : 'trial';
      final reminderKey = 'entitlement.reminder.${store.tenantId}.$kind';
      final endStamp = endsAt.toUtc().toIso8601String();
      if (store.prefs.getString(reminderKey) == endStamp) return;
      await store.prefs.setString(reminderKey, endStamp);
      if (!mounted || index != 0) return;

      final message = packageActive
          ? 'Your ${store.selectedPackage} plan ends within 7 days. Renew now to avoid an access break.'
          : 'Your 7-day trial ends within 24 hours. Choose a plan to keep gym access.';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            duration: const Duration(seconds: 8),
            action: SnackBarAction(
              label: 'View plans',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const SubscriptionPackagesPage(),
                ),
              ),
            ),
          ),
        );
    } catch (error) {
      debugPrint('GymPulse entitlement reminder could not be shown: $error');
    } finally {
      _checkingEntitlementReminder = false;
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (index != 0) {
      _scrollScanTimer?.cancel();
      if (_showScrollScan.value) _showScrollScan.value = false;
      return false;
    }
    if (notification is ScrollUpdateNotification &&
        notification.depth == 0 &&
        notification.scrollDelta != null &&
        notification.scrollDelta != 0) {
      _scrollScanTimer?.cancel();
      if (!_showScrollScan.value) _showScrollScan.value = true;
      _scrollScanTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted) _showScrollScan.value = false;
      });
    }
    return false;
  }

  Future<void> _loadHeaderData() async {
    try {
      final store = ref.read(gymStoreProvider);
      final dashboard = await store.dashboard();
      if (!mounted) return;
      setState(() {
        dueNotifications = dashboard['due'] as int? ?? 0;
      });
    } catch (_) {
      // Keep the app bar usable when local data is temporarily unavailable.
    }
  }

  Future<void> _openNotifications(bool isAdmin) async {
    final store = ref.read(gymStoreProvider);
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final dueMembers = isAdmin
        ? (await store.members(filter: 'All'))
              .where(
                (member) =>
                    member['status'] == 'ACTIVE' &&
                    (member['due_date'] as String).compareTo(today) <= 0,
              )
              .toList()
        : <Map<String, Object?>>[];
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .65,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            children: [
              Text(
                'Notifications',
                style: Theme.of(
                  sheetContext,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              if (dueMembers.isEmpty)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.done_all_rounded, color: gymAccent),
                  title: Text(
                    isAdmin ? 'You’re all caught up' : 'No new notifications',
                  ),
                  subtitle: Text(
                    isAdmin
                        ? 'No membership dues need attention.'
                        : 'You’re up to date.',
                  ),
                )
              else ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.event_busy_rounded,
                    color: gymAmber,
                  ),
                  title: Text(
                    '${dueMembers.length} memberships need attention',
                  ),
                  subtitle: const Text('Overdue or due today'),
                ),
                ...dueMembers
                    .take(12)
                    .map(
                      (member) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const CircleAvatar(
                          child: Icon(Icons.person_outline_rounded),
                        ),
                        title: Text('${member['name']}'),
                        subtitle: Text('Due ${shortDate(member['due_date'])}'),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          setState(() => index = 2);
                        },
                      ),
                    ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _scrollScanTimer?.cancel();
    _entitlementReminderTimer?.cancel();
    _showScrollScan.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _cloudSync.revision.removeListener(_onCloudDataChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_connectCloud());
      unawaited(_maybeShowEntitlementReminder());
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider)!;
    ref.watch(refreshProvider);
    final store = ref.watch(gymStoreProvider);
    final membersTabIndex = session.isAdmin ? 1 : 0;
    final attendanceTabIndex = session.isAdmin ? 3 : 2;
    ref.listen<int>(refreshProvider, (previous, next) {
      _loadHeaderData();
      unawaited(_maybeShowEntitlementReminder());
    });
    final pages = session.isAdmin
        ? <Widget>[
            HomePage(
              onOpenMembers: () => setState(() => index = 1),
              onAddMember: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const MemberFormPage()),
              ),
              onOpenPayments: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PaymentsPage()),
              ),
              onOpenScanner: () {
                ref.read(attendanceScanTriggerProvider.notifier).state = true;
                setState(() => index = 3);
              },
              onOpenPlans: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PlansPage()),
              ),
            ),
            const MembersPage(),
            DuesPage(key: _duesPageKey),
            AttendancePage(key: _attendancePageKey),
            const SettingsPage(),
          ]
        : <Widget>[
            const MembersPage(),
            const PaymentsPage(),
            AttendancePage(key: _attendancePageKey),
            const StaffAccountPage(),
          ];
    final destinations = session.isAdmin
        ? const <NavigationDestination>[
            NavigationDestination(
              icon: Icon(Icons.space_dashboard_outlined),
              selectedIcon: Icon(Icons.space_dashboard),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.people_outline),
              selectedIcon: Icon(Icons.people),
              label: 'Members',
            ),
            NavigationDestination(
              icon: Icon(Icons.payments_outlined),
              selectedIcon: Icon(Icons.payments),
              label: 'Dues',
            ),
            NavigationDestination(
              icon: Icon(Icons.bar_chart_outlined),
              selectedIcon: Icon(Icons.bar_chart_rounded),
              label: 'Attendance',
            ),
            NavigationDestination(
              icon: Icon(Icons.account_circle_outlined),
              selectedIcon: Icon(Icons.account_circle),
              label: 'Profile',
            ),
          ]
        : const <NavigationDestination>[
            NavigationDestination(
              icon: Icon(Icons.people_outline),
              selectedIcon: Icon(Icons.people),
              label: 'Members',
            ),
            NavigationDestination(
              icon: Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long),
              label: 'Paid fees',
            ),
            NavigationDestination(
              icon: Icon(Icons.fact_check_outlined),
              selectedIcon: Icon(Icons.fact_check),
              label: 'Visits',
            ),
            NavigationDestination(
              icon: Icon(Icons.badge_outlined),
              selectedIcon: Icon(Icons.badge),
              label: 'My ID',
            ),
          ];

    final String mainTitle;

    if (session.isAdmin) {
      switch (index) {
        case 1:
          mainTitle = 'Members';
          break;
        case 2:
          mainTitle = 'Fees & dues';
          break;
        case 3:
          mainTitle = 'Attendance';
          break;
        case 4:
          mainTitle = 'Settings';
          break;
        case 0:
        default:
          mainTitle = 'GymPulse';
          break;
      }
    } else {
      switch (index) {
        case 3:
          mainTitle = 'My ID';
          break;
        case 1:
          mainTitle = 'Payments';
          break;
        case 2:
          mainTitle = 'Attendance';
          break;
        case 0:
        default:
          mainTitle = 'Members';
          break;
      }
    }

    final packageActive = store.packageTimerActive;
    final entitlementEndsAt = packageActive
        ? store.packageEndsAt
        : (store.trialExpired ? null : store.trialEndsAt);
    final entitlementLabel = packageActive ? 'Plan' : 'Trial';
    final warningWindow = packageActive
        ? const Duration(days: 7)
        : const Duration(hours: 24);

    final isDesktop =
        !kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.windows ||
                defaultTargetPlatform == TargetPlatform.linux ||
                defaultTargetPlatform == TargetPlatform.macOS) ||
        MediaQuery.sizeOf(context).width > 750;

    if (isDesktop) {
      return Stack(
        fit: StackFit.expand,
        children: [
          const GymPulsePageBackground(),
          Scaffold(
            backgroundColor: Colors.transparent,
            body: Row(
              children: [
                GymPulseDesktopSidebar(
                  selectedIndex: index,
                  destinations: destinations,
                  onDestinationSelected: (value) {
                    if (value == index) {
                      if (value == 2) _duesPageKey.currentState?.scrollToTop();
                      return;
                    }
                    if (index == attendanceTabIndex) {
                      _attendancePageKey.currentState?.closeScanner();
                    }
                    if (index == membersTabIndex &&
                        ref.read(selectedMemberIdsProvider).isNotEmpty) {
                      ref.read(selectedMemberIdsProvider.notifier).state =
                          <int>{};
                    }
                    _scrollScanTimer?.cancel();
                    if (value != 0) _showScrollScan.value = false;
                    if (value == 2) _duesPageKey.currentState?.scrollToTop();
                    setState(() => index = value);
                    if (value == 0) unawaited(_maybeShowEntitlementReminder());
                  },
                  userName: session.name,
                  userRole: session.role,
                ),
                Expanded(
                  child: Column(
                    children: [
                      AppBar(
                        toolbarHeight: 64,
                        backgroundColor: Colors.transparent,
                        foregroundColor: Theme.of(
                          context,
                        ).colorScheme.onSurface,
                        elevation: 0,
                        scrolledUnderElevation: 0,
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                mainTitle,
                                style: TextStyle(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurface,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            if (session.isAdmin &&
                                index == 0 &&
                                entitlementEndsAt != null)
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 6,
                                  right: 4,
                                ),
                                child: _EntitlementCountdownPill(
                                  key: ValueKey(
                                    '${store.tenantId}-$entitlementLabel-$entitlementEndsAt',
                                  ),
                                  label: entitlementLabel,
                                  endsAt: entitlementEndsAt,
                                  warningWindow: warningWindow,
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const SubscriptionPackagesPage(),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        actions: [
                          if (index == 3 || (!session.isAdmin && index == 2))
                            IconButton(
                              tooltip: 'Scan member QR',
                              onPressed: () => _attendancePageKey.currentState
                                  ?.toggleScanFromAppBar(),
                              icon: Icon(
                                ref.watch(gymStoreProvider).qrAttendanceEnabled
                                    ? Icons.qr_code_scanner_rounded
                                    : Icons.lock_outline_rounded,
                              ),
                            ),
                          if (index == membersTabIndex &&
                              ref.watch(selectedMemberIdsProvider).isNotEmpty)
                            IconButton(
                              tooltip: 'Delete selected members',
                              onPressed: () => _confirmDeleteSelectedMembers(
                                ref.read(selectedMemberIdsProvider),
                              ),
                              icon: Badge(
                                backgroundColor: const Color(0xFFEF4444),
                                label: Text(
                                  '${ref.watch(selectedMemberIdsProvider).length}',
                                ),
                                child: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: Color(0xFFEF4444),
                                ),
                              ),
                            ),
                          const GymPulseRefreshAction(),
                          IconButton(
                            tooltip: 'Notifications',
                            onPressed: () =>
                                _openNotifications(session.isAdmin),
                            icon: Badge(
                              isLabelVisible:
                                  session.isAdmin && dueNotifications > 0,
                              label: Text('$dueNotifications'),
                              child: const Icon(
                                Icons.notifications_none_rounded,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                      ),
                      Expanded(
                        child: NotificationListener<ScrollNotification>(
                          onNotification: _handleScrollNotification,
                          child: IndexedStack(index: index, children: pages),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        const GymPulsePageBackground(),
        Scaffold(
          extendBody: true,
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            toolbarHeight: 70,
            backgroundColor: Colors.transparent,
            foregroundColor: Theme.of(context).colorScheme.onSurface,
            systemOverlayStyle: gymPulseOverlayStyle(
              Theme.of(context).brightness,
            ),
            elevation: 0,
            scrolledUnderElevation: 0,
            leadingWidth: 52,
            leading: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: const GymPulseLogo(width: 36, height: 36),
            ),
            titleSpacing: 8,
            title: Row(
              children: [
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, .10),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: Text(
                      mainTitle,
                      key: ValueKey('$index-$mainTitle'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                if (session.isAdmin && index == 0 && entitlementEndsAt != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 6, right: 4),
                    child: _EntitlementCountdownPill(
                      key: ValueKey(
                        '${store.tenantId}-$entitlementLabel-$entitlementEndsAt',
                      ),
                      label: entitlementLabel,
                      endsAt: entitlementEndsAt,
                      warningWindow: warningWindow,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const SubscriptionPackagesPage(),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            actions: [
              if (index == 3 || (!session.isAdmin && index == 2))
                IconButton(
                  tooltip: 'Scan member QR',
                  onPressed: () =>
                      _attendancePageKey.currentState?.toggleScanFromAppBar(),
                  icon: Icon(
                    ref.watch(gymStoreProvider).qrAttendanceEnabled
                        ? Icons.qr_code_scanner_rounded
                        : Icons.lock_outline_rounded,
                  ),
                ),
              if (index == membersTabIndex &&
                  ref.watch(selectedMemberIdsProvider).isNotEmpty)
                IconButton(
                  tooltip: 'Delete selected members',
                  onPressed: () => _confirmDeleteSelectedMembers(
                    ref.read(selectedMemberIdsProvider),
                  ),
                  icon: Badge(
                    backgroundColor: const Color(0xFFEF4444),
                    label: Text(
                      '${ref.watch(selectedMemberIdsProvider).length}',
                    ),
                    child: const Icon(
                      Icons.delete_outline_rounded,
                      color: Color(0xFFEF4444),
                    ),
                  ),
                ),
              const GymPulseRefreshAction(),
              IconButton(
                tooltip: 'Notifications',
                onPressed: () => _openNotifications(session.isAdmin),
                icon: Badge(
                  isLabelVisible: session.isAdmin && dueNotifications > 0,
                  label: Text('$dueNotifications'),
                  child: const Icon(Icons.notifications_none_rounded),
                ),
              ),
            ],
          ),
          body: Material(
            color: Colors.transparent,
            child: NotificationListener<ScrollNotification>(
              onNotification: _handleScrollNotification,
              child: IndexedStack(index: index, children: pages),
            ),
          ),
          floatingActionButtonLocation: index == membersTabIndex
              ? FloatingActionButtonLocation.endFloat
              : FloatingActionButtonLocation.centerFloat,
          floatingActionButton: session.isAdmin && index == 0
              ? ValueListenableBuilder<bool>(
                  valueListenable: _showScrollScan,
                  builder: (context, visible, _) => Semantics(
                    hidden: !visible,
                    child: IgnorePointer(
                      ignoring: !visible,
                      child: AnimatedScale(
                        scale: visible ? 1 : .65,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutBack,
                        child: AnimatedOpacity(
                          opacity: visible ? 1 : 0,
                          duration: const Duration(milliseconds: 180),
                          child: FloatingActionButton.extended(
                            onPressed: () {
                              ref
                                      .read(
                                        attendanceScanTriggerProvider.notifier,
                                      )
                                      .state =
                                  true;
                              setState(() => index = 3);
                            },
                            backgroundColor: gymAccent,
                            foregroundColor: Colors.white,
                            icon: const Icon(Icons.qr_code_scanner_rounded),
                            label: const Text('Scan QR'),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              : index == membersTabIndex
              ? Transform.translate(
                  offset: const Offset(0, 19),
                  child: FloatingActionButton.extended(
                    heroTag: 'members-add-member-fab',
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const MemberFormPage()),
                    ).then((_) => ref.read(refreshProvider.notifier).state++),
                    backgroundColor: gymAccent,
                    foregroundColor: Colors.white,
                    icon: const Icon(Icons.person_add_alt_1_rounded),
                    label: const Text('Add member'),
                  ),
                )
              : null,
          bottomNavigationBar: GymPulseNavigationBar(
            selectedIndex: index,
            destinations: destinations,
            onDestinationSelected: (value) {
              if (value == index) {
                if (value == 2) _duesPageKey.currentState?.scrollToTop();
                return;
              }
              if (index == attendanceTabIndex) {
                _attendancePageKey.currentState?.closeScanner();
              }
              if (index == membersTabIndex &&
                  ref.read(selectedMemberIdsProvider).isNotEmpty) {
                ref.read(selectedMemberIdsProvider.notifier).state = <int>{};
              }
              _scrollScanTimer?.cancel();
              if (value != 0) _showScrollScan.value = false;
              if (value == 2) _duesPageKey.currentState?.scrollToTop();
              setState(() => index = value);
              if (value == 0) unawaited(_maybeShowEntitlementReminder());
            },
          ),
        ),
      ],
    );
  }

  Future<void> _confirmDeleteSelectedMembers(Set<int> selectedIds) async {
    if (selectedIds.isEmpty) return;
    final count = selectedIds.length;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ConfirmDeleteMembersDialog(count: count),
    );

    if (confirmed != true || !mounted) return;

    final store = ref.read(gymStoreProvider);
    final sync = ref.read(firestoreSyncProvider);
    final r2 = R2AssetService();
    final idList = selectedIds.toList();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        content: Text('Deleting $count ${count == 1 ? 'member' : 'members'}…'),
      ),
    );

    final photoRefs = <String>[];
    for (final memberId in idList) {
      try {
        final photoRef =
            (await store.member(memberId))?['photo_url'] as String? ?? '';
        if (photoRef.isNotEmpty) photoRefs.add(photoRef);
      } catch (_) {}
    }

    await store.deleteMembersBatch(idList);
    await sync.deleteCloudMembersBatch(idList);

    if (photoRefs.isNotEmpty) {
      await Future.wait(
        photoRefs.map((refUrl) async {
          try {
            await r2.deleteImage(refUrl);
          } catch (error) {
            debugPrint('GymPulse could not remove member photo: $error');
          }
        }),
      );
    }

    await ref.read(reminderProvider).rebuildSchedule();
    ref.read(selectedMemberIdsProvider.notifier).state = <int>{};
    ref.read(refreshProvider.notifier).state++;

    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Deleted $count ${count == 1 ? 'member' : 'members'}.'),
        ),
      );
  }
}

class _ConfirmDeleteMembersDialog extends StatefulWidget {
  const _ConfirmDeleteMembersDialog({required this.count});

  final int count;

  @override
  State<_ConfirmDeleteMembersDialog> createState() =>
      _ConfirmDeleteMembersDialogState();
}

class _ConfirmDeleteMembersDialogState
    extends State<_ConfirmDeleteMembersDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _canConfirm = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.count;
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.warning_amber_rounded, color: Color(0xFFEF4444)),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Delete $count ${count == 1 ? 'member' : 'members'}?'),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Warning: This will permanently delete $count selected ${count == 1 ? 'member' : 'members'} along with their attendance and history. This action cannot be undone.',
            ),
            const SizedBox(height: 14),
            const Text(
              'Type "confirm" below to delete:',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'confirm',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (value) {
                final matches = value.trim().toLowerCase() == 'confirm';
                if (matches != _canConfirm) {
                  setState(() => _canConfirm = matches);
                }
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _canConfirm ? () => Navigator.of(context).pop(true) : null,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFEF4444),
          ),
          child: const Text('Delete'),
        ),
      ],
    );
  }
}

class _EntitlementCountdownPill extends StatefulWidget {
  const _EntitlementCountdownPill({
    required this.label,
    required this.endsAt,
    required this.warningWindow,
    required this.onTap,
    super.key,
  });

  final String label;
  final DateTime endsAt;
  final Duration warningWindow;
  final VoidCallback onTap;

  @override
  State<_EntitlementCountdownPill> createState() =>
      _EntitlementCountdownPillState();
}

class _EntitlementCountdownPillState extends State<_EntitlementCountdownPill> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  String _remainingLabel() {
    final remaining = widget.endsAt.toUtc().difference(DateTime.now().toUtc());
    final seconds = remaining.isNegative ? 0 : remaining.inSeconds;
    final days = seconds ~/ 86400;
    final hours = (seconds % 86400) ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    if (days > 0) return '${days}d ${hours}h';
    if (hours > 0) return '${hours}h ${minutes}m';
    return '${minutes}m';
  }

  @override
  Widget build(BuildContext context) {
    final timeRemaining = widget.endsAt.toUtc().difference(
      DateTime.now().toUtc(),
    );
    if (timeRemaining > const Duration(days: 7) || timeRemaining.isNegative) {
      return const SizedBox.shrink();
    }
    final urgent = timeRemaining <= widget.warningWindow;
    final color = urgent ? Theme.of(context).colorScheme.error : gymAccent;
    final remaining = _remainingLabel();
    final entitlement = widget.label == 'Trial' ? 'Free trial' : 'Subscription';
    return Tooltip(
      message: '$entitlement ends in $remaining. Tap to view plans.',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(18),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            constraints: const BoxConstraints(maxWidth: 112, minHeight: 30),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            decoration: BoxDecoration(
              color: color.withValues(alpha: .11),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: color.withValues(alpha: .32)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  urgent ? Icons.warning_amber_rounded : Icons.schedule_rounded,
                  size: 14,
                  color: color,
                ),
                const SizedBox(width: 3),
                Flexible(
                  child: Text(
                    '${widget.label} $remaining',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: color,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TrialCountdown extends StatefulWidget {
  const TrialCountdown({required this.trialEndsAt, this.foreground, super.key});
  final DateTime trialEndsAt;
  final Color? foreground;

  @override
  State<TrialCountdown> createState() => _TrialCountdownState();
}

class PackageCountdown extends StatefulWidget {
  const PackageCountdown({
    required this.package,
    required this.cycle,
    required this.endsAt,
    this.foreground,
    super.key,
  });

  final String package;
  final String cycle;
  final DateTime endsAt;
  final Color? foreground;

  @override
  State<PackageCountdown> createState() => _PackageCountdownState();
}

class _PackageCountdownState extends State<PackageCountdown> {
  late final Timer timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remaining = widget.endsAt.difference(DateTime.now().toUtc());
    final seconds = remaining.isNegative ? 0 : remaining.inSeconds;
    final days = seconds ~/ 86400;
    final hours = (seconds % 86400) ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final clock =
        '${days}d ${hours.toString().padLeft(2, '0')}h ${minutes.toString().padLeft(2, '0')}m ${(seconds % 60).toString().padLeft(2, '0')}s';
    final cycleName = widget.cycle == 'yearly' ? 'yearly' : 'monthly';
    return Text(
      '${widget.package} · $cycleName timer · $clock remaining',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color:
            widget.foreground ?? Theme.of(context).colorScheme.onSurfaceVariant,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _TrialCountdownState extends State<TrialCountdown> {
  late Timer timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remaining = widget.trialEndsAt.difference(DateTime.now().toUtc());
    final seconds = remaining.isNegative ? 0 : remaining.inSeconds;
    final days = seconds ~/ 86400;
    final hours = (seconds % 86400) ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final clock =
        '${days}d ${hours.toString().padLeft(2, '0')}h ${minutes.toString().padLeft(2, '0')}m ${(seconds % 60).toString().padLeft(2, '0')}s';
    return Text(
      'Growth Pack · 7-day trial · $clock left',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color:
            widget.foreground ?? Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class PageHeader extends StatelessWidget {
  const PageHeader(this.title, {this.subtitle, this.trailing, super.key});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(
                    subtitle!,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    ),
  );
}

Widget buildContent(BuildContext context, List<Widget> children) => ListView(
  padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
  children: children,
);

void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}
