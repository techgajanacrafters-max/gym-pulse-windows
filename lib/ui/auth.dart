import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/branding.dart';
import '../core/theme.dart';
import '../data/gym_store.dart';
import '../main.dart' show firestoreSyncProvider, showMessage;
import '../services/firebase_account_service.dart';
import '../services/firestore_sync_service.dart';
import '../services/security_service.dart';
import 'refresh_action.dart';

Future<String?> requestStaffDevicePin(BuildContext context) async {
  final form = GlobalKey<FormState>();
  final pin = TextEditingController();
  final confirmation = TextEditingController();
  final accepted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Protect this device'),
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Set a 6-digit PIN for quick sign-in on this device.'),
            const SizedBox(height: 14),
            TextFormField(
              controller: pin,
              obscureText: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(labelText: 'Device PIN'),
              validator: (value) =>
                  value == null || !RegExp(r'^\d{6}$').hasMatch(value)
                  ? 'Choose a 6-digit PIN.'
                  : null,
            ),
            TextFormField(
              controller: confirmation,
              obscureText: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(labelText: 'Confirm PIN'),
              validator: (value) =>
                  value != pin.text ? 'PINs do not match.' : null,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (form.currentState!.validate()) {
              Navigator.pop(dialogContext, true);
            }
          },
          child: const Text('Save PIN'),
        ),
      ],
    ),
  );
  final value = pin.text;
  await Future<void>.delayed(const Duration(milliseconds: 250));
  pin.dispose();
  confirmation.dispose();
  return accepted == true ? value : null;
}

String _formatCloudAuthError(Object error) {
  var message = error.toString().replaceFirst('Bad state: ', '');
  if (error is FirebaseAuthException) {
    message = switch (error.code) {
      'invalid-credential' || 'wrong-password' || 'user-not-found' =>
        'The email or password is incorrect. Check your credentials and try again.',
      'user-disabled' =>
        'This account is disabled. Ask the gym admin to reactivate it.',
      'invalid-email' => 'Enter a valid email address.',
      'too-many-requests' =>
        'Too many sign-in attempts. Wait a few minutes and try again.',
      'network-request-failed' =>
        'Could not reach the server. Check your internet connection and try again.',
      _ => error.message ?? error.code,
    };
  }
  if (message.trim().isEmpty) {
    return 'Check your email, password, and internet connection, then try again.';
  }
  return message;
}

Future<void> _completeCloudSignIn(
  BuildContext context,
  WidgetRef ref, {
  required String email,
  required String password,
}) async {
  final store = ref.read(gymStoreProvider);
  final accounts = FirebaseAccountService();
  final previousWorkspaceId = store.tenantId;
  final gyms = await accounts.signIn(
    email: email.trim(),
    password: password,
    localWorkspaceId: previousWorkspaceId,
  );
  if (!context.mounted) return;
  CloudGymAccess selected = gyms.first;
  if (gyms.length > 1) {
    final choice = await showDialog<CloudGymAccess>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Choose a gym'),
        children: gyms
            .map(
              (gym) => SimpleDialogOption(
                onPressed: () => Navigator.pop(dialogContext, gym),
                child: ListTile(
                  title: Text(gym.gymName),
                  subtitle: Text(
                    '${gym.role == 'OWNER' ? 'Owner' : 'Staff'} · ${gym.name}',
                  ),
                ),
              ),
            )
            .toList(),
      ),
    );
    if (!context.mounted) return;
    if (choice == null) {
      throw StateError('Choose a gym to continue.');
    }
    selected = choice;
  }
  final mappedTenant = store.prefs.getString(
    FirestoreSyncService.tenantPreferenceKey(previousWorkspaceId),
  );
  final canMergeThisWorkspace =
      mappedTenant == null || mappedTenant == selected.tenantId;
  final shouldMergeLocalData =
      selected.role == 'OWNER' &&
      !selected.hasCloudRecords &&
      canMergeThisWorkspace;
  if (shouldMergeLocalData && mappedTenant == null) {
    await accounts.selectGym(selected, previousWorkspaceId);
  }
  await store.switchTenant(
    selected.tenantId,
    mergeCurrentWorkspace: shouldMergeLocalData,
  );
  if (!context.mounted) return;
  await accounts.selectGym(selected, store.tenantId);
  if (!context.mounted) return;
  if (selected.role == 'OWNER' && selected.email.isNotEmpty) {
    await store.updateOwnerLoginIdentity(
      email: selected.email,
      cloudUid: selected.uid,
    );
  }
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
  String? staffDevicePin;
  if (selected.role == 'STAFF') {
    final localStaff = await store.staff();
    final existing = localStaff.where(
      (profile) => profile['cloud_uid'] == selected.uid,
    );
    if (existing.isNotEmpty) {
      localSessionId = existing.first['id'] as int;
    } else {
      if (!context.mounted) return;
      final devicePin = await requestStaffDevicePin(context);
      if (!context.mounted) return;
      if (devicePin == null) {
        await accounts.signOut();
        return;
      }
      staffDevicePin = devicePin;
      localSessionId = await store.addStaff(
        selected.name,
        devicePin,
        email: selected.email,
        cloudUid: selected.uid,
      );
    }
  }
  if (selected.name.isNotEmpty && selected.email.isNotEmpty) {
    await accounts.registerUsernameMapping(
      selected.name,
      selected.email,
      name: selected.name,
      tenantId: selected.tenantId,
      role: selected.role == 'OWNER' ? 'ADMIN' : 'STAFF',
      uid: selected.uid,
      pin: staffDevicePin,
    );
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
}

enum _AuthPortalMode { devicePin, cloudSignIn, signUp }

enum _MonkeyMood { normal, angry, sad }

enum AuthNoticeType { success, info, warning, error }

class _AuthNotice {
  const _AuthNotice({
    required this.id,
    required this.type,
    required this.message,
  });

  final int id;
  final AuthNoticeType type;
  final String message;
}

/// First-launch entry: Monkey Avatar Sign In & Sign Up card for new installers.
class FirstLaunchPage extends StatelessWidget {
  const FirstLaunchPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const _AuthPortalScreen(allowDevicePin: false, allowSignUp: true);
  }
}

/// Returning-device entry: Monkey Avatar portal with Device PIN and Sign In.
class SignInPage extends StatelessWidget {
  const SignInPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const _AuthPortalScreen(allowDevicePin: true, allowSignUp: false);
  }
}

// From Uiverse.io by ilkhoeri - https://uiverse.io/ilkhoeri/rare-treefrog-60
// MIT License, Copyright (c) ilkhoeri (ilkhoeri)
class _AuthPortalScreen extends ConsumerStatefulWidget {
  const _AuthPortalScreen({
    required this.allowDevicePin,
    required this.allowSignUp,
  });

  final bool allowDevicePin;
  final bool allowSignUp;

  @override
  ConsumerState<_AuthPortalScreen> createState() => _AuthPortalScreenState();
}

class _AuthPortalScreenState extends ConsumerState<_AuthPortalScreen> {
  late _AuthPortalMode _mode;
  final _formFocusNode = FocusScopeNode();
  bool _formHasFocus = false;

  // Notification banner stack (Uiverse xerith_8140/stupid-panther-7)
  final List<_AuthNotice> _notices = [];
  int _nextNoticeId = 0;

  // Device PIN state
  final _usernameController = TextEditingController();
  final _pinController = TextEditingController();
  List<Map<String, Object?>> _localUsers = [];
  bool _obscurePin = false;

  // Cloud Sign In state
  final _signInFormKey = GlobalKey<FormState>();
  final _signInEmail = TextEditingController();
  final _signInPassword = TextEditingController();
  bool _obscureSignInPassword = false;

  // Sign Up state
  final _signUpFormKey = GlobalKey<FormState>();
  final _signUpGym = TextEditingController();
  final _signUpName = TextEditingController();
  final _signUpUsername = TextEditingController();
  final _signUpEmail = TextEditingController();
  final _signUpPassword = TextEditingController();
  final _signUpPin = TextEditingController();
  bool _obscureSignUpPassword = false;
  bool _obscureSignUpPin = false;

  bool _busy = false;
  _MonkeyMood _monkeyMood = _MonkeyMood.normal;
  Timer? _moodTimer;

  bool get _isMonkeyBlind {
    if (_monkeyMood != _MonkeyMood.normal) return false;
    return switch (_mode) {
      _AuthPortalMode.devicePin => _obscurePin,
      _AuthPortalMode.cloudSignIn => _obscureSignInPassword,
      _AuthPortalMode.signUp => _obscureSignUpPassword || _obscureSignUpPin,
    };
  }

  void _setMonkeyMood(_MonkeyMood mood) {
    _moodTimer?.cancel();
    if (!mounted) return;
    setState(() => _monkeyMood = mood);
    if (mood != _MonkeyMood.normal) {
      _moodTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _monkeyMood = _MonkeyMood.normal);
      });
    }
  }

  void _toggleMonkeyBlind() {
    setState(() {
      _monkeyMood = _MonkeyMood.normal;
      switch (_mode) {
        case _AuthPortalMode.devicePin:
          _obscurePin = !_obscurePin;
        case _AuthPortalMode.cloudSignIn:
          _obscureSignInPassword = !_obscureSignInPassword;
        case _AuthPortalMode.signUp:
          final next = !_isMonkeyBlind;
          _obscureSignUpPassword = next;
          _obscureSignUpPin = next;
      }
    });
  }

  void _pushNotice(AuthNoticeType type, String message) {
    final id = ++_nextNoticeId;
    setState(() {
      _notices.add(_AuthNotice(id: id, type: type, message: message));
      if (_notices.length > 3) {
        _notices.removeAt(0);
      }
    });
    switch (type) {
      case AuthNoticeType.error:
        _setMonkeyMood(_MonkeyMood.angry);
      case AuthNoticeType.warning:
        _setMonkeyMood(_MonkeyMood.sad);
      case AuthNoticeType.success:
      case AuthNoticeType.info:
        _setMonkeyMood(_MonkeyMood.normal);
    }
  }

  void _dismissNotice(int id) {
    if (!mounted) return;
    setState(() {
      _notices.removeWhere((n) => n.id == id);
    });
  }

  @override
  void initState() {
    super.initState();
    _mode = widget.allowDevicePin
        ? _AuthPortalMode.devicePin
        : _AuthPortalMode.cloudSignIn;
    _formFocusNode.addListener(() {
      if (mounted && _formHasFocus != _formFocusNode.hasFocus) {
        setState(() => _formHasFocus = _formFocusNode.hasFocus);
      }
    });
    if (widget.allowDevicePin) {
      _loadLocalUsers();
    }
  }

  @override
  void dispose() {
    _moodTimer?.cancel();
    _formFocusNode.dispose();
    _usernameController.dispose();
    _pinController.dispose();
    _signInEmail.dispose();
    _signInPassword.dispose();
    _signUpGym.dispose();
    _signUpName.dispose();
    _signUpUsername.dispose();
    _signUpEmail.dispose();
    _signUpPassword.dispose();
    _signUpPin.dispose();
    super.dispose();
  }

  Future<void> _loadLocalUsers() async {
    final store = ref.read(gymStoreProvider);
    final list = await store.staff();
    final profile = await store.gymProfile();
    final currentUser = Firebase.apps.isEmpty
        ? null
        : FirebaseAuth.instance.currentUser;
    final cloudDisplayName = currentUser?.displayName;

    if (_usernameController.text.isEmpty) {
      if (cloudDisplayName != null && cloudDisplayName.trim().isNotEmpty) {
        _usernameController.text = cloudDisplayName.trim();
      } else if (profile['name'] != null &&
          (profile['name'] as String).trim().isNotEmpty) {
        _usernameController.text = (profile['name'] as String).trim();
      }
    }

    if (!mounted) return;
    setState(() {
      _localUsers = list.where((u) => (u['enabled'] as int) == 1).toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFEFF3F8),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_notices.isNotEmpty) ...[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 380),
                    child: Column(
                      children: _notices
                          .map(
                            (notice) => Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _UiverseNotificationCard(
                                key: ValueKey(notice.id),
                                type: notice.type,
                                message: notice.message,
                                onClose: () => _dismissNotice(notice.id),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(28),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 28,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: FocusScope(
                      node: _formFocusNode,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const GymPulseLogo(width: 72, height: 50),
                              const SizedBox(height: 4),
                              const Text(
                                'GymPulse',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.4,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 12),
                              _MonkeyAvatar(
                                size: 150,
                                blind: _isMonkeyBlind,
                                focused: _formHasFocus,
                                mood: _monkeyMood,
                                onTap: _toggleMonkeyBlind,
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          _buildModeTabs(),
                          const SizedBox(height: 14),
                          _buildFormBody(),
                        ],
                      ),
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

  Widget _buildModeTabs() {
    final tabs = <(_AuthPortalMode, String)>[
      if (widget.allowDevicePin) (_AuthPortalMode.devicePin, 'PIN'),
      (_AuthPortalMode.cloudSignIn, 'Sign In'),
      if (widget.allowSignUp) (_AuthPortalMode.signUp, 'Sign Up'),
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Row(
        children: tabs.map((entry) {
          final (mode, label) = entry;
          final active = _mode == mode;
          return Expanded(
            child: GestureDetector(
              onTap: _busy ? null : () => setState(() => _mode = mode),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(vertical: 7),
                decoration: BoxDecoration(
                  color: active ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.06),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active
                        ? const Color(0xFF111827)
                        : const Color(0xFF6B7280),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildFormBody() {
    return switch (_mode) {
      _AuthPortalMode.devicePin => _buildDevicePinForm(),
      _AuthPortalMode.cloudSignIn => _buildCloudSignInForm(),
      _AuthPortalMode.signUp => _buildSignUpForm(),
    };
  }

  Widget _buildTitle(String title) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.only(bottom: 12),
      margin: const EdgeInsets.only(bottom: 14),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x4D000000), width: 2)),
      ),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w600,
          color: Color(0xB3000000),
        ),
      ),
    );
  }

  Widget _buildLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: Color(0xE6000000),
        ),
      ),
    );
  }

  InputDecoration _uiverseInputDecoration({
    String? hintText,
    Widget? suffixToggle,
  }) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: const TextStyle(color: Color(0x66000000), fontSize: 15),
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      suffixIcon: suffixToggle,
      suffixIconConstraints: const BoxConstraints(minWidth: 64, minHeight: 36),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: Color(0xFF8F8F8F), width: 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: Color(0xFF8F8F8F), width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: Color(0xFF0969DA), width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: Color(0xFFDC2626), width: 1.5),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: Color(0xFFDC2626), width: 2),
      ),
    );
  }

  Widget _buildBlindToggle({
    required bool obscured,
    required VoidCallback onToggle,
  }) {
    return InkWell(
      onTap: onToggle,
      child: Container(
        width: 64,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          border: Border(left: BorderSide(color: Color(0xFF8F8F8F), width: 1)),
        ),
        child: Text(
          obscured ? 'Show' : 'Hide',
          style: const TextStyle(
            color: Color(0xFF4D4D4D),
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _buildSubmitButton({
    required String label,
    required VoidCallback onPressed,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SizedBox(
        height: 40,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: const Color(0x33161616)),
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFFFFFFFF), Color(0xFFF3F4F6)],
            ),
          ),
          child: TextButton(
            onPressed: _busy ? null : onPressed,
            style: TextButton.styleFrom(
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16),
            ),
            child: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.black87,
                    ),
                  )
                : Text(
                    label,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.25,
                      color: Colors.black,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildDevicePinForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildTitle('Welcome back'),
        _buildLabel('Username'),
        TextField(
          controller: _usernameController,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          style: const TextStyle(color: Color(0xB3000000), fontSize: 17),
          decoration: _uiverseInputDecoration(hintText: 'Enter name or email'),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(child: _buildLabel('6-digit PIN')),
            GestureDetector(
              onTap: _busy ? null : _recoverAdminPin,
              child: const Text(
                'Recover PIN?',
                style: TextStyle(
                  color: Color(0xB3000000),
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],
        ),
        TextField(
          controller: _pinController,
          obscureText: _obscurePin,
          keyboardType: TextInputType.number,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          style: const TextStyle(color: Color(0xB3000000), fontSize: 17),
          decoration: _uiverseInputDecoration(
            hintText: '••••••',
            suffixToggle: _buildBlindToggle(
              obscured: _obscurePin,
              onToggle: () => setState(() => _obscurePin = !_obscurePin),
            ),
          ).copyWith(counterText: ''),
          onSubmitted: (_) => _unlockWithPin(),
        ),
        _buildSubmitButton(label: 'Submit', onPressed: _unlockWithPin),
      ],
    );
  }

  Widget _buildCloudSignInForm() {
    return Form(
      key: _signInFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTitle('Sign In'),
          _buildLabel('Username or email'),
          TextFormField(
            controller: _signInEmail,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.email],
            style: const TextStyle(color: Color(0xB3000000), fontSize: 17),
            decoration: _uiverseInputDecoration(
              hintText: 'Username or you@example.com',
            ),
            validator: (value) => value == null || value.trim().length < 2
                ? 'Enter your username or email address.'
                : null,
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: _buildLabel('Password')),
              GestureDetector(
                onTap: _busy ? null : _sendPasswordReset,
                child: const Text(
                  'Forgot password?',
                  style: TextStyle(
                    color: Color(0xB3000000),
                    fontWeight: FontWeight.w500,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ],
          ),
          TextFormField(
            controller: _signInPassword,
            obscureText: _obscureSignInPassword,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            style: const TextStyle(color: Color(0xB3000000), fontSize: 17),
            decoration: _uiverseInputDecoration(
              hintText: '••••••••',
              suffixToggle: _buildBlindToggle(
                obscured: _obscureSignInPassword,
                onToggle: () => setState(
                  () => _obscureSignInPassword = !_obscureSignInPassword,
                ),
              ),
            ),
            validator: (value) => (value ?? '').length < 8
                ? 'Enter at least 8 characters.'
                : null,
            onFieldSubmitted: (_) => _submitCloudSignIn(),
          ),
          _buildSubmitButton(label: 'Submit', onPressed: _submitCloudSignIn),
        ],
      ),
    );
  }

  Widget _buildSignUpForm() {
    return Form(
      key: _signUpFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTitle('Sign Up'),
          _buildLabel('Gym name'),
          TextFormField(
            controller: _signUpGym,
            textInputAction: TextInputAction.next,
            textCapitalization: TextCapitalization.words,
            style: const TextStyle(color: Color(0xB3000000), fontSize: 16),
            decoration: _uiverseInputDecoration(hintText: 'IronCore Fitness'),
            validator: (v) =>
                v == null || v.trim().length < 2 ? 'Enter a gym name.' : null,
          ),
          const SizedBox(height: 6),
          _buildLabel('Your name'),
          TextFormField(
            controller: _signUpName,
            textInputAction: TextInputAction.next,
            textCapitalization: TextCapitalization.words,
            style: const TextStyle(color: Color(0xB3000000), fontSize: 16),
            decoration: _uiverseInputDecoration(hintText: 'Alex Morgan'),
            validator: (v) =>
                v == null || v.trim().length < 2 ? 'Enter your name.' : null,
          ),
          const SizedBox(height: 6),
          _buildLabel('Username'),
          TextFormField(
            controller: _signUpUsername,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            style: const TextStyle(color: Color(0xB3000000), fontSize: 16),
            decoration: _uiverseInputDecoration(
              hintText: 'alex_morgan or alex123',
            ),
            validator: (v) {
              final val = (v ?? '').trim();
              if (val.length < 3) return 'Enter a username (3+ characters).';
              if (!RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(val)) {
                return 'Use letters, numbers, underscores or hyphens.';
              }
              return null;
            },
          ),
          const SizedBox(height: 6),
          _buildLabel('Email'),
          TextFormField(
            controller: _signUpEmail,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.email],
            style: const TextStyle(color: Color(0xB3000000), fontSize: 16),
            decoration: _uiverseInputDecoration(hintText: 'you@example.com'),
            validator: (value) =>
                value == null ||
                    !RegExp(
                      r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                    ).hasMatch(value.trim())
                ? 'Enter a valid email address.'
                : null,
          ),
          const SizedBox(height: 6),
          _buildLabel('Password'),
          TextFormField(
            controller: _signUpPassword,
            obscureText: _obscureSignUpPassword,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.newPassword],
            style: const TextStyle(color: Color(0xB3000000), fontSize: 16),
            decoration: _uiverseInputDecoration(
              hintText: 'At least 8 characters',
              suffixToggle: _buildBlindToggle(
                obscured: _obscureSignUpPassword,
                onToggle: () => setState(
                  () => _obscureSignUpPassword = !_obscureSignUpPassword,
                ),
              ),
            ),
            validator: (value) =>
                (value ?? '').length < 8 ? 'Use at least 8 characters.' : null,
          ),
          const SizedBox(height: 6),
          _buildLabel('6-digit PIN'),
          TextFormField(
            controller: _signUpPin,
            obscureText: _obscureSignUpPin,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textInputAction: TextInputAction.next,
            style: const TextStyle(color: Color(0xB3000000), fontSize: 16),
            decoration: _uiverseInputDecoration(
              hintText: '••••••',
              suffixToggle: _buildBlindToggle(
                obscured: _obscureSignUpPin,
                onToggle: () =>
                    setState(() => _obscureSignUpPin = !_obscureSignUpPin),
              ),
            ).copyWith(counterText: ''),
            validator: (v) => v == null || !RegExp(r'^\d{6}$').hasMatch(v)
                ? 'Choose a 6-digit PIN.'
                : null,
          ),
          _buildSubmitButton(
            label: 'Create Account',
            onPressed: _createAccount,
          ),
        ],
      ),
    );
  }

  Future<void> _unlockWithPin() async {
    final enteredUser = _usernameController.text.trim().toLowerCase();
    final cleanEntered = enteredUser.replaceAll(RegExp(r'\s+'), '');
    final enteredPin = _pinController.text.trim();

    if (enteredPin.length < 6 || !RegExp(r'^\d{6}$').hasMatch(enteredPin)) {
      _pushNotice(
        AuthNoticeType.warning,
        'Enter your username and 6-digit PIN.',
      );
      return;
    }

    if (enteredUser.isEmpty) {
      _pushNotice(AuthNoticeType.warning, 'Please enter your username.');
      return;
    }

    final store = ref.read(gymStoreProvider);
    final freshStaff = await store.staff();
    final activeUsers = freshStaff
        .where((u) => (u['enabled'] as int?) == 1)
        .toList();
    if (mounted) {
      setState(() => _localUsers = activeUsers);
    }

    final matchedUser = activeUsers.cast<Map<String, Object?>?>().firstWhere((
      u,
    ) {
      if (u == null) return false;
      final name = (u['name'] as String? ?? '').trim().toLowerCase();
      final cleanName = name.replaceAll(RegExp(r'\s+'), '');
      final email = (u['email'] as String? ?? '').trim().toLowerCase();
      final id = (u['id'] as num?)?.toInt() ?? 0;
      final staffCode = 'stf-${id.toString().padLeft(2, '0')}';

      return cleanEntered == cleanName ||
          enteredUser == name ||
          (email.isNotEmpty &&
              (enteredUser == email ||
                  cleanEntered == email.split('@').first)) ||
          enteredUser == staffCode;
    }, orElse: () => null);

    if (matchedUser == null) {
      // Check Firestore username directory for cross-device PIN unlock
      setState(() => _busy = true);
      try {
        final cloudRecord = await FirebaseAccountService()
            .resolveUsernameRecord(enteredUser);
        if (!mounted) return;
        final pinSalt = cloudRecord?['pinSalt'] as String?;
        final pinHash = cloudRecord?['pinHash'] as String?;
        final cloudTenantId = cloudRecord?['tenantId'] as String?;
        final cloudEmail = (cloudRecord?['email'] as String? ?? '').trim();
        final cloudName =
            (cloudRecord?['name'] as String? ?? _usernameController.text.trim())
                .trim();
        final cloudRole =
            ((cloudRecord?['role'] as String? ?? 'STAFF').toUpperCase() ==
                'ADMIN')
            ? 'ADMIN'
            : 'STAFF';
        final cloudUid = (cloudRecord?['uid'] as String? ?? '').trim();

        if (pinSalt != null &&
            pinHash != null &&
            cloudTenantId != null &&
            cloudTenantId.isNotEmpty) {
          final computed = await SecurityService.hashPin(
            enteredPin,
            salt: base64Decode(pinSalt),
          );
          if (!mounted) return;
          if (computed.hash != pinHash) {
            _pinController.clear();
            _pushNotice(
              AuthNoticeType.error,
              'Incorrect PIN. Please check your username and 6-digit PIN.',
            );
            return;
          }
          await store.switchTenant(cloudTenantId);
          var localId = 1;
          if (cloudRole == 'STAFF') {
            localId = await store.addStaff(
              cloudName,
              enteredPin,
              email: cloudEmail,
              cloudUid: cloudUid,
            );
          } else {
            await store.updateOwnerLoginIdentity(
              email: cloudEmail,
              cloudUid: cloudUid,
              name: cloudName,
            );
          }
          final session = Session(
            id: localId,
            name: cloudName,
            role: cloudRole,
            cloudUid: cloudUid.isEmpty ? null : cloudUid,
          );
          await store.rememberSession(session);
          if (!mounted) return;
          _pushNotice(
            AuthNoticeType.success,
            'Signed in successfully! Welcome back, $cloudName.',
          );
          ref.read(sessionProvider.notifier).state = session;
          ref.read(refreshProvider.notifier).state++;
          return;
        }

        if (cloudEmail.isNotEmpty) {
          _signInEmail.text = _usernameController.text.trim();
          setState(() => _mode = _AuthPortalMode.cloudSignIn);
          _pushNotice(
            AuthNoticeType.info,
            'Account found! Sign in once with your password to link this device & PIN.',
          );
          return;
        }
      } catch (_) {
        // Fall through to not-found message
      } finally {
        if (mounted) setState(() => _busy = false);
      }

      _pushNotice(
        AuthNoticeType.error,
        'Username "$enteredUser" not found. Check your username or email.',
      );
      return;
    }

    final matchedUserId = matchedUser['id'] as int;

    setState(() => _busy = true);
    try {
      final session = await store.authenticate(
        enteredPin,
        userId: matchedUserId,
      );
      if (!mounted) return;
      if (session == null) {
        _pinController.clear();
        _pushNotice(
          AuthNoticeType.error,
          'Incorrect PIN. Please check your username and 6-digit PIN.',
        );
      } else {
        _pushNotice(
          AuthNoticeType.success,
          'Signed in successfully! Welcome back, ${session.name}.',
        );
        await store.rememberSession(session);
        ref.read(sessionProvider.notifier).state = session;
      }
    } catch (e) {
      if (!mounted) return;
      final s = e.toString();
      _pushNotice(
        AuthNoticeType.error,
        s.contains('LOCKED:')
            ? 'Too many attempts. Try again in ${s.split(':').last} seconds.'
            : 'Sign-in failed. Check your username and 6-digit PIN.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitCloudSignIn() async {
    if (!_signInFormKey.currentState!.validate()) {
      _setMonkeyMood(_MonkeyMood.sad);
      return;
    }
    setState(() => _busy = true);
    try {
      final email = await _resolveSignInEmail();
      await _completeCloudSignIn(
        context,
        ref,
        email: email,
        password: _signInPassword.text,
      );
      if (mounted) {
        _pushNotice(AuthNoticeType.success, 'Signed in successfully!');
      }
    } catch (error) {
      if (mounted) {
        _pushNotice(AuthNoticeType.error, _formatCloudAuthError(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendPasswordReset() async {
    setState(() => _busy = true);
    try {
      final email = await _resolveSignInEmail();
      await FirebaseAccountService().sendPasswordReset(email);
      if (mounted) {
        _pushNotice(
          AuthNoticeType.info,
          'Password reset email sent to $email.',
        );
      }
    } catch (error) {
      if (mounted) {
        _pushNotice(AuthNoticeType.error, _formatCloudAuthError(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _resolveSignInEmail() async {
    final identifier = _signInEmail.text.trim();
    if (identifier.isEmpty) return '';

    if (RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(identifier)) {
      return identifier;
    }

    final store = ref.read(gymStoreProvider);
    final accounts = FirebaseAccountService();

    final localEmail = await store.emailForUsername(identifier);
    if (localEmail != null && localEmail.isNotEmpty) {
      return localEmail;
    }

    final cloudEmail = await accounts.resolveEmailFromUsername(identifier);
    if (cloudEmail != null && cloudEmail.isNotEmpty) {
      return cloudEmail;
    }

    throw StateError(
      'Could not find an account linked to "$identifier". Check the spelling or enter your Gmail address.',
    );
  }

  Future<void> _createAccount() async {
    if (!(_signUpFormKey.currentState?.validate() ?? false)) {
      _pushNotice(
        AuthNoticeType.warning,
        'Please complete all required fields.',
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final accounts = FirebaseAccountService();
      final store = ref.read(gymStoreProvider);
      final sync = ref.read(firestoreSyncProvider);
      final gymName = _signUpGym.text.trim();
      final ownerName = _signUpName.text.trim();
      final username = _signUpUsername.text.trim();
      final email = _signUpEmail.text.trim();
      final password = _signUpPassword.text;
      final pin = _signUpPin.text;
      final preferredUsername = _signUpUsername.text.trim().isNotEmpty
          ? _signUpUsername.text.trim()
          : _signUpName.text.trim();
      await store.createOwner(
        gym: gymName,
        owner: preferredUsername,
        pin: pin,
        email: email,
      );
      if (mounted) {
        _pushNotice(
          AuthNoticeType.success,
          'ID successfully created! Welcome, $preferredUsername.',
        );
      }

      final session = Session(id: 1, name: preferredUsername, role: 'ADMIN');
      await store.rememberSession(session);
      if (!mounted) return;
      ref.read(sessionProvider.notifier).state = session;
      ref.read(refreshProvider.notifier).state++;
      unawaited(
        _finishOwnerCloudSignup(
          accounts: accounts,
          store: store,
          sync: sync,
          gymName: gymName,
          ownerName: ownerName,
          username: username,
          email: email,
          password: password,
          pin: pin,
        ),
      );
    } catch (error) {
      if (mounted) {
        _pushNotice(AuthNoticeType.error, _formatCloudAuthError(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finishOwnerCloudSignup({
    required FirebaseAccountService accounts,
    required GymStore store,
    required FirestoreSyncService sync,
    required String gymName,
    required String ownerName,
    required String username,
    required String email,
    required String password,
    required String pin,
  }) async {
    try {
      await accounts.linkOwnerAccount(email: email, password: password);
      final user = FirebaseAuth.instance.currentUser;
      await user?.updateDisplayName(username);
      final uid = user?.uid;
      if (uid == null) return;

      await sync.connect(
        localRole: 'ADMIN',
        ownerName: ownerName,
        force: true,
        syncData: false,
      );
      await store.updateOwnerLoginIdentity(
        email: email,
        cloudUid: uid,
        name: username,
      );
      await Future.wait([
        accounts.registerUsernameMapping(
          username,
          email,
          name: username,
          tenantId: sync.tenantId,
          role: 'ADMIN',
          uid: uid,
          pin: pin,
        ),
        accounts.registerUsernameMapping(
          ownerName,
          email,
          name: username,
          tenantId: sync.tenantId,
          role: 'ADMIN',
          uid: uid,
          pin: pin,
        ),
      ]);
      unawaited(accounts.registerUsernameMapping(gymName, email));
      unawaited(
        sync.connect(localRole: 'ADMIN', ownerName: ownerName, force: true),
      );
    } catch (error) {
      debugPrint('GymPulse cloud signup will need retry: $error');
    }
  }

  Future<void> _recoverAdminPin() async {
    final phrase = TextEditingController();
    final newPin = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Recover admin PIN'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: phrase,
              decoration: const InputDecoration(labelText: 'Recovery phrase'),
            ),
            TextField(
              controller: newPin,
              keyboardType: TextInputType.number,
              maxLength: 6,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'New 6-digit PIN'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset PIN'),
          ),
        ],
      ),
    );
    if (!mounted) {
      phrase.dispose();
      newPin.dispose();
      return;
    }
    if (result == true) {
      if (phrase.text.trim().length < 12) {
        _pushNotice(AuthNoticeType.warning, 'Enter the full recovery phrase.');
      } else if (!RegExp(r'^\d{6}$').hasMatch(newPin.text)) {
        _pushNotice(AuthNoticeType.warning, 'Enter a 6-digit PIN.');
      } else {
        final reset = await ref
            .read(gymStoreProvider)
            .resetAdminPin(phrase.text, newPin.text);
        if (mounted) {
          _pushNotice(
            reset ? AuthNoticeType.success : AuthNoticeType.error,
            reset
                ? 'Admin PIN reset. Sign in with the new PIN.'
                : 'Recovery phrase did not match.',
          );
        }
      }
    }
    phrase.dispose();
    newPin.dispose();
  }
}

// From Uiverse.io by ilkhoeri - https://uiverse.io/ilkhoeri/rare-treefrog-60
// MIT License, Copyright (c) ilkhoeri (ilkhoeri)
class _MonkeyAvatar extends StatefulWidget {
  const _MonkeyAvatar({
    this.size = 166,
    required this.blind,
    required this.focused,
    required this.mood,
    required this.onTap,
  });

  final double size;
  final bool blind;
  final bool focused;
  final _MonkeyMood mood;
  final VoidCallback onTap;

  @override
  State<_MonkeyAvatar> createState() => _MonkeyAvatarState();
}

class _MonkeyAvatarState extends State<_MonkeyAvatar>
    with TickerProviderStateMixin {
  late final AnimationController _handsController;
  late final AnimationController _blinkController;
  late final AnimationController _slickController;
  late final AnimationController _shakeController;
  late final AnimationController _idleController;
  Timer? _blinkTimer;

  @override
  void initState() {
    super.initState();
    _handsController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      value: widget.blind ? 1.0 : 0.0,
    );
    _blinkController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _slickController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    );
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _idleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
    if (widget.focused && !widget.blind) {
      _slickController.repeat();
    }
    _scheduleBlink();
  }

  void _scheduleBlink() {
    _blinkTimer?.cancel();
    _blinkTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || widget.blind) return;
      _blinkController.forward().then((_) {
        if (mounted) _blinkController.reverse();
      });
    });
  }

  @override
  void didUpdateWidget(covariant _MonkeyAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.blind != widget.blind) {
      if (widget.blind) {
        _handsController.forward();
        _slickController.stop();
        _slickController.value = 0;
      } else {
        _handsController.reverse();
        if (widget.focused) _slickController.repeat();
      }
    }
    if (oldWidget.focused != widget.focused) {
      if (widget.focused && !widget.blind) {
        _slickController.repeat();
      } else {
        _slickController.stop();
        _slickController.value = 0;
      }
    }
    if (oldWidget.mood != widget.mood && widget.mood != _MonkeyMood.normal) {
      _shakeController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _handsController.dispose();
    _blinkController.dispose();
    _slickController.dispose();
    _shakeController.dispose();
    _idleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double size = widget.size;
    final Color borderColor = switch (widget.mood) {
      _MonkeyMood.angry => const Color(0xFFDC2626),
      _MonkeyMood.sad => const Color(0xFFD97706),
      _MonkeyMood.normal => const Color(0xFF707070),
    };
    return GestureDetector(
      onTap: widget.onTap,
      child: Tooltip(
        message: widget.blind ? 'Show password' : 'Hide password',
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white,
            border: Border.all(
              color: borderColor,
              width: widget.mood == _MonkeyMood.normal ? 1 : 2,
            ),
          ),
          child: ClipOval(
            child: AnimatedBuilder(
              animation: Listenable.merge([
                _handsController,
                _blinkController,
                _slickController,
                _shakeController,
                _idleController,
              ]),
              builder: (context, _) {
                final handsProgress = Curves.easeInOutCubic.transform(
                  _handsController.value,
                );
                final blinkProgress = _blinkController.value;
                final idleProgress = Curves.easeInOutSine.transform(
                  _idleController.value,
                );
                final shakeOffset = _shakeController.isAnimating
                    ? math.sin(_shakeController.value * math.pi * 4) *
                          (1 - _shakeController.value) *
                          0.12
                    : 0.0;
                final slickAngle = widget.focused && !widget.blind
                    ? math.sin(_slickController.value * 2 * math.pi) * 0.07
                    : 0.0;
                return CustomPaint(
                  size: Size.square(size),
                  painter: _MonkeyPainter(
                    handsProgress: handsProgress,
                    blinkProgress: blinkProgress,
                    idleProgress: idleProgress,
                    blind: widget.blind,
                    slickAngle: slickAngle + shakeOffset,
                    focused: widget.focused,
                    mood: widget.mood,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _MonkeyPainter extends CustomPainter {
  const _MonkeyPainter({
    required this.handsProgress,
    required this.blinkProgress,
    required this.idleProgress,
    required this.blind,
    required this.slickAngle,
    required this.focused,
    required this.mood,
  });

  final double handsProgress;
  final double blinkProgress;
  final double idleProgress;
  final bool blind;
  final double slickAngle;
  final bool focused;
  final _MonkeyMood mood;

  @override
  void paint(Canvas canvas, Size size) {
    // Scale 64x64 viewBox proportionally to the avatar size
    final double svgSize = size.width - 8;
    final double offset = (size.width - svgSize) / 2;
    final double scale = svgSize / 64.0;

    canvas.save();
    canvas.translate(offset, offset + 4);
    canvas.scale(scale, scale);

    final skinPaint = Paint()..color = const Color(0xFFE8B48A);
    final skinShadowPaint = Paint()..color = const Color(0xFFD1976A);
    final hairPaint = Paint()..color = const Color(0xFF1E2430);
    final tankPaint = Paint()..color = const Color(0xFF1D4ED8);
    final tankTrimPaint = Paint()
      ..color = const Color(0xFF60A5FA)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final darkPaint = Paint()..color = const Color(0xFF231F20);

    // Subtle side-to-side upper-body & head tilt when typing
    canvas.save();
    canvas.translate(32, 64);
    canvas.rotate(slickAngle);
    canvas.translate(-32, -64);

    // Broad muscular shoulders & traps
    final shouldersPath = Path()
      ..moveTo(4, 64)
      ..quadraticBezierTo(5, 43, 18, 41)
      ..lineTo(46, 41)
      ..quadraticBezierTo(59, 43, 60, 64)
      ..close();
    canvas.drawPath(shouldersPath, skinPaint);

    // Resting muscular biceps on left & right sides
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(10.5, 53), width: 13.5, height: 17),
      skinPaint,
    );
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(53.5, 53), width: 13.5, height: 17),
      skinPaint,
    );
    // Bicep muscle contour lines
    final contourPaint = Paint()
      ..color = const Color(0xFFC58A5E)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.3;
    canvas.drawArc(
      Rect.fromCenter(center: const Offset(11.5, 53), width: 9, height: 12),
      1.9,
      2.2,
      false,
      contourPaint,
    );
    canvas.drawArc(
      Rect.fromCenter(center: const Offset(52.5, 53), width: 9, height: 12),
      -0.9,
      2.2,
      false,
      contourPaint,
    );

    // Gym tank top / singlet across broad chest
    final tankPath = Path()
      ..moveTo(14, 64)
      ..lineTo(16.5, 44.5)
      ..lineTo(23.5, 42.5)
      ..quadraticBezierTo(32, 50, 40.5, 42.5)
      ..lineTo(47.5, 44.5)
      ..lineTo(50, 64)
      ..close();
    canvas.drawPath(tankPath, tankPaint);
    final necklinePath = Path()
      ..moveTo(23.5, 42.5)
      ..quadraticBezierTo(32, 50, 40.5, 42.5);
    canvas.drawPath(necklinePath, tankTrimPaint);

    // Pec definition line
    canvas.drawLine(
      const Offset(23.5, 55.5),
      const Offset(31, 56.5),
      Paint()
        ..color = const Color(0xFF1E3A8A)
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      const Offset(33, 56.5),
      const Offset(40.5, 55.5),
      Paint()
        ..color = const Color(0xFF1E3A8A)
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round,
    );

    // Strong neck
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(25.5, 34, 13, 12),
        const Radius.circular(4),
      ),
      skinShadowPaint,
    );

    // Ears
    canvas.drawOval(
      Rect.fromCenter(
        center: const Offset(15.5, 27.5),
        width: 5.5,
        height: 8.5,
      ),
      skinShadowPaint,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: const Offset(48.5, 27.5),
        width: 5.5,
        height: 8.5,
      ),
      skinShadowPaint,
    );

    // Strong square-jawed friendly head
    final headPath = Path()
      ..moveTo(17, 22)
      ..quadraticBezierTo(17, 10, 32, 10)
      ..quadraticBezierTo(47, 10, 47, 22)
      ..lineTo(46.2, 31)
      ..quadraticBezierTo(45, 39.5, 32, 41)
      ..quadraticBezierTo(19, 39.5, 17.8, 31)
      ..close();
    canvas.drawPath(headPath, skinPaint);

    // Short dark styled hair
    final hairPath = Path()
      ..moveTo(16.5, 23.5)
      ..quadraticBezierTo(15.5, 11.5, 26, 7.5)
      ..quadraticBezierTo(34, 5.0, 42.5, 8.8)
      ..quadraticBezierTo(48.8, 12.5, 47.5, 23.5)
      ..quadraticBezierTo(45.5, 17.0, 41.5, 15.8)
      ..quadraticBezierTo(34, 14.0, 25.5, 16.5)
      ..quadraticBezierTo(19.5, 17.5, 16.5, 23.5)
      ..close();
    canvas.drawPath(hairPath, hairPaint);

    // Eyes (keep blink & focused eye-follow)
    final double eyeRy = blind
        ? 0.6
        : focused
        ? 2.2
        : (2.8 - blinkProgress * 2.3);
    final double eyeCy = blind
        ? 26.2
        : focused
        ? 27.8
        : (26.2 - blinkProgress * 0.8);

    // White sclera when eyes open
    if (!blind && eyeRy > 1.2) {
      final whitePaint = Paint()..color = Colors.white;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(25.2, eyeCy),
          width: 6.2,
          height: eyeRy * 2.1,
        ),
        whitePaint,
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(38.8, eyeCy),
          width: 6.2,
          height: eyeRy * 2.1,
        ),
        whitePaint,
      );
    }

    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(25.2, eyeCy),
        width: 3.8,
        height: eyeRy * 1.7,
      ),
      darkPaint,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(38.8, eyeCy),
        width: 3.8,
        height: eyeRy * 1.7,
      ),
      darkPaint,
    );

    // Friendly nose
    final nosePaint = Paint()
      ..color = const Color(0xFFC58A5E)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.6;
    canvas.drawArc(
      Rect.fromCenter(center: const Offset(32, 30.8), width: 4.5, height: 3.2),
      0.2,
      math.pi - 0.4,
      false,
      nosePaint,
    );

    // Eyebrows & Mouth (normal smile + angry/sad/blind expressions)
    final browPaint = Paint()
      ..color = const Color(0xFF1E2430)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.0;

    final mouthPaint = Paint()
      ..color = const Color(0xFF3C281E)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = blind ? 2.8 : 2.1;

    if (mood == _MonkeyMood.angry) {
      canvas.drawLine(
        const Offset(21.2, 21.0),
        const Offset(28.5, 23.0),
        browPaint,
      );
      canvas.drawLine(
        const Offset(42.8, 21.0),
        const Offset(35.5, 23.0),
        browPaint,
      );
      final blushPaint = Paint()..color = const Color(0x55EF4444);
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(22, 30.5), width: 5, height: 3),
        blushPaint,
      );
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(42, 30.5), width: 5, height: 3),
        blushPaint,
      );
      canvas.drawArc(
        Rect.fromCenter(center: const Offset(32, 37.0), width: 11, height: 5.5),
        math.pi + 0.25,
        math.pi - 0.5,
        false,
        mouthPaint,
      );
    } else if (mood == _MonkeyMood.sad) {
      canvas.drawLine(
        const Offset(21.2, 23.0),
        const Offset(28.2, 21.0),
        browPaint,
      );
      canvas.drawLine(
        const Offset(42.8, 23.0),
        const Offset(35.8, 21.0),
        browPaint,
      );
      final tearPaint = Paint()..color = const Color(0xFF38BDF8);
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(23.0, 30.8),
          width: 2.2,
          height: 3.4,
        ),
        tearPaint,
      );
      canvas.drawArc(
        Rect.fromCenter(
          center: const Offset(32, 37.2),
          width: 10.5,
          height: 5.5,
        ),
        math.pi + 0.3,
        math.pi - 0.6,
        false,
        mouthPaint,
      );
    } else {
      // Friendly confident brows
      canvas.drawArc(
        Rect.fromCenter(
          center: const Offset(25.2, 22.0),
          width: 7.2,
          height: 3.0,
        ),
        math.pi + 0.2,
        math.pi - 0.4,
        false,
        browPaint,
      );
      canvas.drawArc(
        Rect.fromCenter(
          center: const Offset(38.8, 22.0),
          width: 7.2,
          height: 3.0,
        ),
        math.pi + 0.2,
        math.pi - 0.4,
        false,
        browPaint,
      );
      if (blind) {
        canvas.drawArc(
          Rect.fromCenter(
            center: const Offset(32, 35.2),
            width: 6.5,
            height: 4,
          ),
          0,
          math.pi,
          false,
          mouthPaint,
        );
      } else {
        // Friendly warm smile
        canvas.drawArc(
          Rect.fromCenter(
            center: const Offset(32, 34.2),
            width: 12.5,
            height: 7.2,
          ),
          0.18,
          math.pi - 0.36,
          false,
          mouthPaint,
        );
      }
    }
    canvas.restore();

    // Muscular arms & dumbbell:
    // - Password shown (handsProgress = 0): lifts & holds dumbbell in TWO hands with happy face
    // - Password hidden (handsProgress = 1): left hand holds dumbbell, right hand smoothly covers eyes
    final double bob = (1.0 - handsProgress) * (idleProgress - 0.5) * 2.2;
    final double dumbbellX = 32.0 - handsProgress * 9.5;
    final double dumbbellY = 49.5 + bob + handsProgress * 2.0;
    final double dumbbellTilt = -0.09 * handsProgress;

    final forearmStroke = Paint()
      ..color = const Color(0xFFD99E73)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final handFill = Paint()..color = const Color(0xFFE8B48A);
    final handStroke = Paint()
      ..color = const Color(0xFFC58A5E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;

    // Left arm holds dumbbell in both states (shifts slightly toward center when 1-handed)
    final double leftHandX = 21.5 + (dumbbellX - 32.0) * 0.45;
    final double leftHandY = dumbbellY;
    final leftArm = Path()
      ..moveTo(11.0, 52.0)
      ..quadraticBezierTo(10.5, 59.5, leftHandX, leftHandY);
    canvas.drawPath(leftArm, forearmStroke);

    // Dumbbell (bar + weight plates)
    canvas.save();
    canvas.translate(dumbbellX, dumbbellY);
    canvas.rotate(dumbbellTilt);
    canvas.translate(-dumbbellX, -dumbbellY);

    final barPaint = Paint()..color = const Color(0xFF94A3B8);
    final plateDark = Paint()..color = const Color(0xFF1E293B);
    final plateMid = Paint()..color = const Color(0xFF334155);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(dumbbellX, dumbbellY),
          width: 34,
          height: 3.8,
        ),
        const Radius.circular(1.8),
      ),
      barPaint,
    );
    for (final side in [-1, 1]) {
      final px = dumbbellX + side * 16.5;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(px, dumbbellY),
            width: 6.2,
            height: 15.0,
          ),
          const Radius.circular(2.6),
        ),
        plateDark,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(px - side * 3.5, dumbbellY),
            width: 4.0,
            height: 11.2,
          ),
          const Radius.circular(2.0),
        ),
        plateMid,
      );
    }
    canvas.restore();

    // Left hand gripping dumbbell
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(leftHandX, leftHandY),
          width: 7.8,
          height: 7.4,
        ),
        const Radius.circular(3.5),
      ),
      handFill,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(leftHandX, leftHandY),
          width: 7.8,
          height: 7.4,
        ),
        const Radius.circular(3.5),
      ),
      handStroke,
    );

    // Right arm & hand:
    // At handsProgress = 0: grips right side of dumbbell
    // At handsProgress = 1: smoothly raises up to cover BOTH eyes!
    final double rightHandX = 42.5 + (32.0 - 42.5) * handsProgress;
    final double rightHandY = dumbbellY + (25.5 - dumbbellY) * handsProgress;
    final double rightHandW = 7.8 + (24.0 - 7.8) * handsProgress;
    final double rightHandH = 7.4 + (11.5 - 7.4) * handsProgress;
    final double rightElbowX = 53.0 + (54.5 - 53.0) * handsProgress;
    final double rightElbowY = 58.0 + (45.0 - 58.0) * handsProgress;

    final rightArm = Path()
      ..moveTo(53.0, 52.0)
      ..quadraticBezierTo(rightElbowX, rightElbowY, rightHandX, rightHandY);
    canvas.drawPath(rightArm, forearmStroke);

    final rightHandRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(rightHandX, rightHandY),
        width: rightHandW,
        height: rightHandH,
      ),
      const Radius.circular(5.2),
    );
    canvas.drawRRect(rightHandRect, handFill);
    canvas.drawRRect(rightHandRect, handStroke);

    if (handsProgress > 0.35) {
      final fingerPaint = Paint()
        ..color = const Color(0xFFC58A5E).withValues(alpha: handsProgress)
        ..strokeWidth = 1.1
        ..strokeCap = StrokeCap.round;
      for (final dx in [-5.5, 0.0, 5.5]) {
        canvas.drawLine(
          Offset(rightHandX + dx, rightHandY - 3.5),
          Offset(rightHandX + dx, rightHandY + 2.5),
          fingerPaint,
        );
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MonkeyPainter oldDelegate) =>
      oldDelegate.handsProgress != handsProgress ||
      oldDelegate.blinkProgress != blinkProgress ||
      oldDelegate.idleProgress != idleProgress ||
      oldDelegate.blind != blind ||
      oldDelegate.slickAngle != slickAngle ||
      oldDelegate.focused != focused ||
      oldDelegate.mood != mood;
}

// From Uiverse.io by xerith_8140 - https://uiverse.io/xerith_8140/stupid-panther-7
// MIT License, Copyright (c) xerith_8140 (Xerith)
class _UiverseNotificationCard extends StatefulWidget {
  const _UiverseNotificationCard({
    super.key,
    required this.type,
    required this.message,
    required this.onClose,
  });

  final AuthNoticeType type;
  final String message;
  final VoidCallback onClose;

  @override
  State<_UiverseNotificationCard> createState() =>
      _UiverseNotificationCardState();
}

class _UiverseNotificationCardState extends State<_UiverseNotificationCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progressController;

  @override
  void initState() {
    super.initState();
    _progressController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    )..forward();
    _progressController.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        widget.onClose();
      }
    });
  }

  @override
  void dispose() {
    _progressController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (bgColor, fgColor, gridColor, icon) = switch (widget.type) {
      AuthNoticeType.success => (
        const Color(0xFF7DFFBC),
        const Color(0xFF047857),
        const Color(0x4010B981),
        Icons.check_circle_outline_rounded,
      ),
      AuthNoticeType.info => (
        const Color(0xFF7EB8FF),
        const Color(0xFF1E3A8A),
        const Color(0x403B83F6),
        Icons.info_outline_rounded,
      ),
      AuthNoticeType.warning => (
        const Color(0xFFFFE57E),
        const Color(0xFF78350F),
        const Color(0x40F59F0B),
        Icons.warning_amber_rounded,
      ),
      AuthNoticeType.error => (
        const Color(0xFFFF7E7E),
        const Color(0xFF7F1D1D),
        const Color(0x40EF4444),
        Icons.cancel_outlined,
      ),
    };

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(6),
        boxShadow: const [
          BoxShadow(
            color: Color(0x336F6F6F),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: CustomPaint(
        painter: _GridPatternPainter(gridColor: gridColor),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: fgColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.message,
                      style: TextStyle(
                        color: fgColor,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: widget.onClose,
                    borderRadius: BorderRadius.circular(5),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: fgColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: AnimatedBuilder(
                animation: _progressController,
                builder: (context, _) => Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: 1.0 - _progressController.value,
                    child: Container(height: 2, color: fgColor),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GridPatternPainter extends CustomPainter {
  const _GridPatternPainter({required this.gridColor});

  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    const step = 28.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPatternPainter oldDelegate) =>
      oldDelegate.gridColor != gridColor;
}

class SetupPage extends ConsumerStatefulWidget {
  const SetupPage({super.key});
  @override
  ConsumerState<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends ConsumerState<SetupPage> {
  final form = GlobalKey<FormState>();
  final gym = TextEditingController(),
      owner = TextEditingController(),
      adminEmail = TextEditingController(),
      adminPassword = TextEditingController(),
      confirmAdminPassword = TextEditingController(),
      pin = TextEditingController(),
      confirm = TextEditingController();
  bool busy = false, obscure = true, obscureAdminPassword = true;
  @override
  void dispose() {
    gym.dispose();
    owner.dispose();
    adminEmail.dispose();
    adminPassword.dispose();
    confirmAdminPassword.dispose();
    pin.dispose();
    confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      actions: const [GymPulseRefreshAction()],
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        tooltip: 'Back',
        onPressed: () async {
          final store = ref.read(gymStoreProvider);
          final workspaces = await store.workspaces();
          if (workspaces.length > 1) {
            for (final w in workspaces) {
              final id = w['id'] as String;
              if (id != store.tenantId) {
                await store.switchTenant(id);
                break;
              }
            }
          }
          if (context.mounted) {
            if (Navigator.canPop(context)) {
              Navigator.pop(context);
            } else {
              ref.read(refreshProvider.notifier).state++;
            }
          }
        },
      ),
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: ListView(
          padding: const EdgeInsets.all(24),
          shrinkWrap: true,
          children: [
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? const Color(0xFF1E222D)
                      : Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: gymAccent.withValues(alpha: .12),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const GymPulseLogo(width: 80, height: 56),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Your gym, in good shape.',
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            const Text(
              '7-Day Growth Free Trial automatically activated.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: Color(0xFF10B981),
              ),
            ),
            const SizedBox(height: 24),
            GymCard(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Form(
                  key: form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Create your gym profile',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: gym,
                        maxLength: 100,
                        decoration: const InputDecoration(
                          labelText: 'Gym name',
                        ),
                        textCapitalization: TextCapitalization.words,
                        validator: (v) => v == null || v.trim().length < 2
                            ? 'Enter a gym name.'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: owner,
                        maxLength: 100,
                        decoration: const InputDecoration(
                          labelText: 'Owner name',
                        ),
                        textCapitalization: TextCapitalization.words,
                        validator: (v) => v == null || v.trim().length < 2
                            ? 'Enter an owner name.'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: adminEmail,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.next,
                        autofillHints: const [AutofillHints.email],
                        decoration: const InputDecoration(
                          labelText: 'Admin email',
                          prefixIcon: Icon(Icons.email_outlined),
                        ),
                        validator: (value) {
                          final email = value?.trim() ?? '';
                          return RegExp(
                                r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                              ).hasMatch(email)
                              ? null
                              : 'Enter a valid admin email address.';
                        },
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: adminPassword,
                        obscureText: obscureAdminPassword,
                        autofillHints: const [AutofillHints.newPassword],
                        decoration: InputDecoration(
                          labelText: 'Admin password',
                          prefixIcon: const Icon(Icons.lock_outline_rounded),
                          suffixIcon: IconButton(
                            tooltip: obscureAdminPassword
                                ? 'Show password'
                                : 'Hide password',
                            onPressed: () => setState(
                              () =>
                                  obscureAdminPassword = !obscureAdminPassword,
                            ),
                            icon: Icon(
                              obscureAdminPassword
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                          ),
                        ),
                        validator: (value) => value == null || value.length < 8
                            ? 'Use at least 8 characters.'
                            : null,
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: confirmAdminPassword,
                        obscureText: true,
                        autofillHints: const [AutofillHints.newPassword],
                        decoration: const InputDecoration(
                          labelText: 'Confirm password',
                          prefixIcon: Icon(Icons.lock_reset_rounded),
                        ),
                        validator: (value) => value != adminPassword.text
                            ? 'Passwords do not match.'
                            : null,
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: pin,
                        obscureText: obscure,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        decoration: InputDecoration(
                          labelText: '6-digit admin PIN',
                          suffixIcon: IconButton(
                            onPressed: () => setState(() => obscure = !obscure),
                            icon: Icon(
                              obscure
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                          ),
                        ),
                        validator: (v) =>
                            v == null || !RegExp(r'^\d{6}$').hasMatch(v)
                            ? 'Choose a 6-digit PIN.'
                            : null,
                      ),
                      const SizedBox(height: 4),
                      TextFormField(
                        controller: confirm,
                        obscureText: true,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        decoration: const InputDecoration(
                          labelText: 'Confirm PIN',
                        ),
                        validator: (v) =>
                            v != pin.text ? 'PINs do not match.' : null,
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: busy ? null : _submit,
                        child: Text(
                          busy ? 'Creating profile...' : 'Start free trial',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> _submit() async {
    if (!form.currentState!.validate()) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => busy = true);
    try {
      final store = ref.read(gymStoreProvider);
      final accounts = FirebaseAccountService();
      await store.createOwner(
        gym: gym.text,
        owner: owner.text,
        pin: pin.text,
        email: adminEmail.text.trim(),
      );

      String? cloudUid;
      String? cloudError;
      try {
        await accounts.linkOwnerAccount(
          email: adminEmail.text,
          password: adminPassword.text,
        );
        await FirebaseAuth.instance.currentUser?.updateDisplayName(
          owner.text.trim(),
        );
        cloudUid = FirebaseAuth.instance.currentUser?.uid;
        if (cloudUid != null) {
          try {
            await store.updateOwnerLoginIdentity(
              email: adminEmail.text.trim(),
              cloudUid: cloudUid,
            );
          } catch (_) {}
        }
      } catch (error) {
        cloudError = switch (error) {
          FirebaseAuthException(code: 'network-request-failed') =>
            'No internet connection.',
          FirebaseAuthException(code: 'email-already-in-use') =>
            'This email already has an account. Sign in instead.',
          FirebaseAuthException(code: 'weak-password') =>
            'Use a stronger password (at least 8 characters).',
          _ => error.toString().replaceFirst('Bad state: ', ''),
        };
        final signedIn = FirebaseAuth.instance.currentUser;
        if (signedIn?.email?.toLowerCase() ==
            adminEmail.text.trim().toLowerCase()) {
          cloudUid = signedIn?.uid;
        } else if (signedIn != null && !signedIn.isAnonymous) {
          await FirebaseAccountService().signOut();
        }
      }

      unawaited(accounts.registerUsernameMapping(owner.text, adminEmail.text));
      unawaited(accounts.registerUsernameMapping(gym.text, adminEmail.text));

      final session = Session(
        id: 1,
        name: owner.text.trim(),
        role: 'ADMIN',
        cloudUid: cloudUid,
      );
      await store.rememberSession(session);
      ref.read(sessionProvider.notifier).state = session;
      ref.read(refreshProvider.notifier).state++;

      if (cloudUid != null) {
        final sync = ref.read(firestoreSyncProvider);
        unawaited(
          sync.connect(
            localRole: 'ADMIN',
            ownerName: owner.text.trim(),
            force: true,
          ),
        );
      }

      if (mounted && navigator.canPop()) navigator.pop();
      if (cloudError != null && mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Profile created. $cloudError')),
        );
      }
    } catch (e) {
      if (mounted) {
        showMessage(context, 'Could not create profile: $e');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
