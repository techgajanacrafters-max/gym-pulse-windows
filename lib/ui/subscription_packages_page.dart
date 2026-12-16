import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/theme.dart';
import '../core/branding.dart';
import '../data/gym_store.dart';
import 'subscription_payment_page.dart';

class SubscriptionPackagesPage extends ConsumerStatefulWidget {
  const SubscriptionPackagesPage({super.key});

  @override
  ConsumerState<SubscriptionPackagesPage> createState() =>
      _SubscriptionPackagesPageState();
}

class _SubscriptionPackagesPageState
    extends ConsumerState<SubscriptionPackagesPage> {
  bool yearly = true;
  String selectedPackage = 'Growth';
  List<_PackagePlan> _loadedPackages = _packages;

  @override
  void initState() {
    super.initState();
    final store = ref.read(gymStoreProvider);
    selectedPackage = store.selectedPackage;
    _fetchRemotePackages();
  }

  Future<void> _fetchRemotePackages() async {
    if (Firebase.apps.isEmpty) return;
    try {
      final snap = await FirebaseFirestore.instance
          .collection('platform_packages')
          .get();
      if (snap.docs.isEmpty || !mounted) return;
      final remote = <_PackagePlan>[];
      for (final doc in snap.docs) {
        final d = doc.data();
        if (d['active'] == false) continue;
        final name = (d['name'] as String? ?? '').trim();
        if (name.isEmpty) continue;
        final features = ((d['features'] as List<dynamic>?) ?? const [])
            .map((e) => e.toString())
            .where((e) => e.trim().isNotEmpty)
            .toList();
        remote.add(
          _PackagePlan(
            name: name,
            monthly: (d['monthly'] as num?)?.toInt() ?? 499,
            annual: (d['annual'] as num?)?.toInt() ?? 4990,
            capacity: (d['capacity'] as String? ?? '').trim(),
            description: (d['description'] as String? ?? '').trim(),
            features: features,
            icon: Icons.trending_up_rounded,
            featured: d['featured'] == true,
          ),
        );
      }
      if (remote.isNotEmpty && mounted) {
        remote.sort((a, b) => a.monthly.compareTo(b.monthly));
        setState(() => _loadedPackages = remote);
      }
    } catch (_) {
      // Keep default packages when offline.
    }
  }

  // ── Package definitions ──────────────────────────────────────────────────
  static const _packages = <_PackagePlan>[
    _PackagePlan(
      name: 'Growth',
      monthly: 499,
      annual: 4990,
      capacity: 'Up to 500 members · 5 staff',
      description:
          'One complete plan for membership, payments, attendance and reporting.',
      features: [
        'Member profiles, plans and renewals',
        'Payments, fees due and professional receipts',
        'Attendance reports and QR check-in',
        'Staff activity history and payment reminders',
        'Cloud backup, sync and data export',
        'Member, revenue and attendance reports',
        'Up to 500 members and 5 staff accounts',
      ],
      icon: Icons.trending_up_rounded,
      featured: true,
    ),
  ];

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final store = ref.watch(gymStoreProvider);
    if (ref.watch(sessionProvider)?.isAdmin != true) {
      return Scaffold(
        appBar: AppBar(title: const Text('Subscription')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Only the gym owner can view subscription plans or submit a payment.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('GymPulse packages')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          // Active package banner
          if (store.packageTimerActive && store.packageEndsAt != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: const Color(0xFF10B981).withValues(alpha: .35),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: const BoxDecoration(
                        color: Color(0xFF10B981),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${store.selectedPackage} package active',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Active until ${DateFormat('d MMMM yyyy').format(store.packageEndsAt!.toLocal())}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Hero header
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              color: gymAccent,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 58,
                  height: 58,
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .95),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const GymPulseLogo(width: 48, height: 46),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'GYMPULSE FOR GYMS',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: gymSky,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Simple plans for your gym',
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 5),
                      const Text(
                        'All GymPulse features in one plan, with a 7-day Growth trial.',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Billing cycle toggle
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Monthly')),
              ButtonSegment(value: true, label: Text('Yearly · save more')),
            ],
            selected: {yearly},
            onSelectionChanged: (selection) =>
                setState(() => yearly = selection.first),
          ),

          const SizedBox(height: 12),

          // Package cards
          for (final plan in _loadedPackages)
            _buildPackageCard(context, plan, store),
        ],
      ),
    );
  }

  Widget _buildPackageCard(
    BuildContext context,
    _PackagePlan plan,
    GymStore store,
  ) {
    final theme = Theme.of(context);
    final price = yearly ? plan.annual : plan.monthly;
    final isSelected = selectedPackage == plan.name;
    return GymCard(
      margin: const EdgeInsets.only(bottom: 16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: plan.featured ? gymAccent : theme.colorScheme.outlineVariant,
          width: plan.featured ? 1.8 : 1,
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: gymAccent.withValues(alpha: .12),
                  foregroundColor: gymAccent,
                  child: Icon(plan.icon),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        plan.name,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(plan.capacity, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                if (plan.featured)
                  const Chip(
                    label: Text('POPULAR'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text(plan.description),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '₹$price',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(width: 6),
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Text(yearly ? '/ year' : '/ month'),
                ),
              ],
            ),
            if (yearly)
              Text(
                'Equivalent to ₹${(price / 12).round()} per month',
                style: theme.textTheme.bodySmall,
              ),
            const Divider(height: 28),
            for (final feature in plan.features)
              Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.check_circle_rounded,
                      size: 20,
                      color: gymAccent,
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(feature)),
                  ],
                ),
              ),
            const SizedBox(height: 10),

            // ── Active Plan Status Badge ─────────────────────────────────────
            if (isSelected)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  vertical: 12,
                  horizontal: 16,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: const Color(0xFF10B981),
                    width: 1.2,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.check_circle_rounded,
                      color: Color(0xFF10B981),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        store.packageEndsAt != null
                            ? 'Current Plan · Active until ${DateFormat('d MMM yyyy').format(store.packageEndsAt!.toLocal())}'
                            : 'Active Plan · 7-Day Growth Free Trial Included',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFF10B981),
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              const SizedBox.shrink(),
            const SizedBox(height: 12),

            // Payment review is manual: the owner pays by UPI and submits proof.
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SubscriptionPaymentPage(
                      cycle: yearly ? 'yearly' : 'monthly',
                      packageName: plan.name,
                      monthlyPrice: plan.monthly,
                      annualPrice: plan.annual,
                    ),
                  ),
                ),
                icon: const Icon(Icons.payment_rounded),
                label: Text('Pay ₹$price by UPI'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Data model ───────────────────────────────────────────────────────────────

class _PackagePlan {
  const _PackagePlan({
    required this.name,
    required this.monthly,
    required this.annual,
    required this.capacity,
    required this.description,
    required this.features,
    required this.icon,
    this.featured = false,
  });

  final String name;
  final int monthly;
  final int annual;
  final String capacity;
  final String description;
  final List<String> features;
  final IconData icon;
  final bool featured;
}
