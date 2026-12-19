import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/branding.dart';
import '../core/theme.dart';
import '../data/gym_store.dart';
import '../main.dart' show firestoreSyncProvider, showMessage;
import '../services/firebase_account_service.dart';
import '../services/subscription_payment_service.dart';
import 'refresh_action.dart';

String _paymentHistorySummary(Map<String, dynamic> data) {
  final status = data['status']?.toString() ?? 'pending';
  final reference = 'Ref ${data['transactionId'] ?? '—'} · $status';
  if (status != 'approved') return reference;
  final rawApprovedAt = data['approvedAt'] ?? data['reviewedAt'];
  final approvedAt = rawApprovedAt is Timestamp
      ? rawApprovedAt.toDate()
      : rawApprovedAt is DateTime
      ? rawApprovedAt
      : rawApprovedAt is String
      ? DateTime.tryParse(rawApprovedAt)
      : null;
  if (approvedAt == null) return '$reference\nApproval time pending';
  return '$reference\nApproved ${DateFormat('d MMM y · h:mm a').format(approvedAt.toLocal())}';
}

class SubscriptionPaymentPage extends ConsumerStatefulWidget {
  const SubscriptionPaymentPage({
    required this.cycle,
    this.packageName = 'Growth',
    this.monthlyPrice = 499,
    this.annualPrice = 4990,
    this.customTiers = const [],
    super.key,
  });

  final String cycle;
  final String packageName;
  final int monthlyPrice;
  final int annualPrice;
  final List<Map<String, int>> customTiers;

  @override
  ConsumerState<SubscriptionPaymentPage> createState() =>
      _SubscriptionPaymentPageState();
}

class _SubscriptionPaymentPageState
    extends ConsumerState<SubscriptionPaymentPage> {
  final _transactionController = TextEditingController();
  String _cycle = 'monthly';
  bool _busy = false;
  String? _paymentHistoryUid;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _paymentHistoryStream;
  String _upiId = 'dineshg1729-1@okhdfcbank';
  String _payeeName = 'Dinesh Dhina';
  late int _monthlyPrice = widget.monthlyPrice;
  late int _annualPrice = widget.annualPrice;
  late List<Map<String, int>> _customTiers = widget.customTiers;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _packagesSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _qrSub;

  @override
  void initState() {
    super.initState();
    _cycle = widget.cycle;
    _listenPaymentQr();
    _listenPackagePrices();
  }

  void _listenPaymentQr() {
    if (Firebase.apps.isEmpty) return;
    try {
      _qrSub = FirebaseFirestore.instance
          .collection('platform_settings')
          .doc('payment_qr')
          .snapshots()
          .listen((snap) {
            if (!snap.exists || !mounted) return;
            final data = snap.data() ?? const {};
            final remoteUpi = (data['upiId'] as String? ?? '').trim();
            final remotePayee = (data['payeeName'] as String? ?? '').trim();
            if (remoteUpi.isNotEmpty) {
              setState(() {
                _upiId = remoteUpi;
                if (remotePayee.isNotEmpty) _payeeName = remotePayee;
              });
            }
          });
    } catch (_) {}
  }

  void _listenPackagePrices() {
    if (Firebase.apps.isEmpty) return;
    try {
      _packagesSub = FirebaseFirestore.instance
          .collection('platform_packages')
          .snapshots()
          .listen((snap) {
            if (!mounted) return;
            for (final doc in snap.docs) {
              final d = doc.data();
              final name = (d['name'] as String? ?? '').trim();
              if (name.toLowerCase() ==
                  widget.packageName.trim().toLowerCase()) {
                final rawTiers = d['customTiers'];
                final parsedTiers = <Map<String, int>>[];
                if (rawTiers is List) {
                  for (final item in rawTiers) {
                    if (item is Map) {
                      final yrs = (item['years'] as num?)?.toInt() ?? 0;
                      final prc = (item['price'] as num?)?.toInt() ?? 0;
                      if (yrs >= 2 && prc > 0) {
                        parsedTiers.add({'years': yrs, 'price': prc});
                      }
                    }
                  }
                }
                final legacyTwoYear = (d['twoYear'] as num?)?.toInt() ?? 0;
                final legacyYears = ((d['multiYears'] as num?)?.toInt() ?? 2)
                    .clamp(2, 25);
                if (parsedTiers.isEmpty && legacyTwoYear > 0) {
                  parsedTiers.add({
                    'years': legacyYears,
                    'price': legacyTwoYear,
                  });
                }
                parsedTiers.sort((a, b) => a['years']!.compareTo(b['years']!));
                setState(() {
                  _monthlyPrice =
                      (d['monthly'] as num?)?.toInt() ?? _monthlyPrice;
                  _annualPrice = (d['annual'] as num?)?.toInt() ?? _annualPrice;
                  _customTiers = parsedTiers;
                  if (_cycle.startsWith('years_')) {
                    final yrs = int.tryParse(_cycle.substring(6));
                    if (!parsedTiers.any((t) => t['years'] == yrs)) {
                      _cycle = 'yearly';
                    }
                  }
                });
                break;
              }
            }
          });
    } catch (_) {}
  }

  @override
  void dispose() {
    _packagesSub?.cancel();
    _qrSub?.cancel();
    _transactionController.dispose();
    super.dispose();
  }

  int get _amount {
    if (_cycle == 'monthly') return _monthlyPrice;
    if (_cycle.startsWith('years_')) {
      final yrs = int.tryParse(_cycle.substring(6));
      final match = _customTiers.where((t) => t['years'] == yrs).firstOrNull;
      if (match != null) return match['price']!;
    }
    return _annualPrice;
  }

  String get _cycleLabel {
    if (_cycle == 'monthly') return 'Monthly';
    if (_cycle.startsWith('years_')) {
      return '${_cycle.substring(6)} Years';
    }
    return 'Yearly';
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> _historyFor(
    String? uid,
    SubscriptionPaymentService service,
  ) {
    if (_paymentHistoryStream == null || _paymentHistoryUid != uid) {
      _paymentHistoryUid = uid;
      _paymentHistoryStream = service.submissions().asBroadcastStream();
    }
    return _paymentHistoryStream!;
  }

  Future<bool> _connectGymOwner() async {
    final session = ref.read(sessionProvider);
    if (session?.isAdmin != true) return false;
    final emailController = TextEditingController();
    final passwordController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Connect gym owner account'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Link this gym to its owner email so the payment is sent to the Super Admin review page.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: emailController,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Owner email'),
                validator: (value) =>
                    value == null ||
                        !RegExp(
                          r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                        ).hasMatch(value.trim())
                    ? 'Enter a valid email.'
                    : null,
              ),
              TextFormField(
                controller: passwordController,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Password'),
                validator: (value) => (value ?? '').length < 8
                    ? 'Use at least 8 characters.'
                    : null,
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
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, true);
              }
            },
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    final email = emailController.text.trim();
    final password = passwordController.text;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    emailController.dispose();
    passwordController.dispose();
    if (accepted != true || !mounted) return false;

    setState(() => _busy = true);
    try {
      await FirebaseAccountService().linkOwnerAccount(
        email: email,
        password: password,
      );
      if (!mounted) return false;
      await ref
          .read(firestoreSyncProvider)
          .connect(
            localRole: session!.role,
            ownerName: session.name,
            force: true,
          );
      if (!mounted) return false;
      showMessage(context, 'Gym owner account connected. You can submit now.');
      setState(() {});
      return true;
    } catch (error) {
      if (!mounted) return false;
      showMessage(context, error.toString().replaceFirst('Bad state: ', ''));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    final transactionId = _transactionController.text.trim();
    final validationError = SubscriptionPaymentService.transactionIdError(
      transactionId,
    );
    if (validationError != null) {
      showMessage(context, validationError);
      return;
    }
    final session = ref.read(sessionProvider);
    if (session?.isAdmin != true) {
      showMessage(
        context,
        'Only the gym owner can submit a subscription payment.',
      );
      return;
    }
    if (FirebaseAuth.instance.currentUser?.email == null) {
      final connected = await _connectGymOwner();
      if (!connected || FirebaseAuth.instance.currentUser?.email == null) {
        return;
      }
    }
    setState(() => _busy = true);
    try {
      final service = SubscriptionPaymentService(
        store: ref.read(gymStoreProvider),
        sync: ref.read(firestoreSyncProvider),
      );
      final receipt = await service.submit(
        cycle: _cycle,
        transactionId: transactionId,
        ownerName: session!.name,
        packageName: widget.packageName,
        amountMinor: _amount * 100,
      );
      if (!mounted) return;
      _transactionController.clear();
      showMessage(
        context,
        receipt.queuedForSync
            ? 'Saved securely. It will reach the admin review page when Firebase reconnects.'
            : 'Payment sent to the admin review page. Your plan activates after approval.',
      );
    } catch (error) {
      if (mounted) {
        showMessage(context, SubscriptionPaymentService.errorLabel(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final store = ref.watch(gymStoreProvider);
    final session = ref.watch(sessionProvider);
    if (session?.isAdmin != true) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Subscription'),
          actions: const [GymPulseRefreshAction()],
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Subscription payments are managed by the gym owner. Ask your admin for access.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    final service = SubscriptionPaymentService(
      store: store,
      sync: ref.read(firestoreSyncProvider),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text('Pay for ${widget.packageName}'),
        actions: const [GymPulseRefreshAction()],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              color: gymAccent,
            ),
            child: Row(
              children: [
                Container(
                  height: 56,
                  width: 56,
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(17),
                  ),
                  child: const GymPulseLogo(width: 46, height: 46),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${widget.packageName} subscription',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                        ),
                      ),
                      const SizedBox(height: 5),
                      const Text(
                        'Pay by UPI. We verify each payment before activation.',
                        style: TextStyle(color: Colors.white70, height: 1.35),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(
                value: 'monthly',
                label: Text('Monthly · ₹$_monthlyPrice'),
                icon: const Icon(Icons.calendar_month_rounded),
              ),
              ButtonSegment(
                value: 'yearly',
                label: Text('Yearly · ₹$_annualPrice'),
                icon: const Icon(Icons.event_available_rounded),
              ),
              for (final tier in _customTiers)
                ButtonSegment(
                  value: 'years_${tier['years']}',
                  label: Text('${tier['years']} Years · ₹${tier['price']}'),
                  icon: const Icon(Icons.workspace_premium_rounded),
                ),
            ],
            selected: {_cycle},
            onSelectionChanged: (value) => setState(() => _cycle = value.first),
          ),
          const SizedBox(height: 14),
          GymCard(
            tint: _cycle == 'monthly'
                ? const Color(0xFF72D7F4)
                : _cycle.startsWith('years_')
                ? const Color(0xFF7DE2B8)
                : const Color(0xFF8E9BFF),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '$_cycleLabel QR payment',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Text(
                        '₹$_amount',
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: gymAccent,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    width: 270,
                    constraints: const BoxConstraints(maxWidth: 270),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .10),
                          blurRadius: 24,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: QrImageView(
                      data:
                          'upi://pay?pa=${Uri.encodeComponent(_upiId)}&pn=${Uri.encodeComponent(_payeeName)}&am=$_amount&cu=INR',
                      size: 236,
                      backgroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 13),
                  Text(
                    'UPI · $_upiId',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '$_payeeName · Scan using any UPI app',
                    style: theme.textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Submit payment details',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _transactionController,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            maxLength: 12,
            decoration: const InputDecoration(
              labelText: 'UPI transaction ID / UTR',
              hintText: 'For example, 425612345678',
              prefixIcon: Icon(Icons.receipt_long_rounded),
              helperText:
                  'Enter the exact UPI reference. We check its format and duplicates; payment is verified before activation.',
            ),
          ),
          const SizedBox(height: 14),
          if (FirebaseAuth.instance.currentUser?.email == null)
            OutlinedButton.icon(
              onPressed: _busy ? null : _connectGymOwner,
              icon: const Icon(Icons.verified_user_outlined),
              label: const Text('Connect gym owner email'),
            ),
          if (FirebaseAuth.instance.currentUser?.email == null)
            const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _busy ? null : _submit,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send_rounded),
            label: Text(
              _busy ? 'Checking & sending…' : 'Submit ₹$_amount payment',
            ),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(54),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            'Only the transaction reference and review details are stored. Payment screenshots are not collected.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 22),
          Text(
            'Payment history',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          if (session?.isAdmin == true)
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _historyFor(
                FirebaseAuth.instance.currentUser?.uid,
                service,
              ),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const GymCard(
                    child: ListTile(
                      title: Text('Payment history is unavailable.'),
                    ),
                  );
                }
                final docs = [...?snapshot.data?.docs]
                  ..sort((a, b) {
                    final aDate = a.data()['createdAt'];
                    final bDate = b.data()['createdAt'];
                    final aMs = aDate is Timestamp
                        ? aDate.millisecondsSinceEpoch
                        : 0;
                    final bMs = bDate is Timestamp
                        ? bDate.millisecondsSinceEpoch
                        : 0;
                    return bMs.compareTo(aMs);
                  });
                if (docs.isEmpty) {
                  return const GymCard(
                    child: ListTile(
                      leading: Icon(Icons.history_rounded),
                      title: Text('No subscription payments submitted yet.'),
                    ),
                  );
                }
                return Column(
                  children: [
                    for (final doc in docs)
                      GymCard(
                        child: ListTile(
                          leading: Icon(
                            doc.data()['status'] == 'approved'
                                ? Icons.verified_rounded
                                : doc.data()['status'] == 'rejected'
                                ? Icons.error_outline_rounded
                                : Icons.hourglass_top_rounded,
                            color: doc.data()['status'] == 'approved'
                                ? const Color(0xFF11A879)
                                : doc.data()['status'] == 'rejected'
                                ? const Color(0xFFC64B55)
                                : gymAccent,
                          ),
                          title: Text(
                            '₹${((doc.data()['amountMinor'] as num?)?.toInt() ?? 0) ~/ 100} · ${doc.data()['cycle']}',
                          ),
                          subtitle: Text(_paymentHistorySummary(doc.data())),
                        ),
                      ),
                  ],
                );
              },
            )
          else
            const GymCard(
              child: ListTile(
                title: Text('Sign in as the gym owner to view payment status.'),
              ),
            ),
        ],
      ),
    );
  }
}
