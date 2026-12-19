import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:intl/intl.dart';

import '../core/theme.dart';
import '../core/branding.dart';
import '../data/gym_store.dart';
import '../widgets/member_avatar.dart';
import 'admin_pages.dart' show MemberProfilePage, EquipmentPage;
import 'payment_pages.dart';
import 'uiverse_controls.dart';

final selectedMemberIdsProvider = StateProvider<Set<int>>((ref) => <int>{});

String inr(Object? minor) => NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: 0,
).format(((minor as num?) ?? 0) / 100);
String shortDate(Object? value) => value == null
    ? '—'
    : DateFormat('d MMM y').format(DateTime.parse(value as String));

class HomePage extends ConsumerWidget {
  const HomePage({
    required this.onOpenMembers,
    required this.onAddMember,
    required this.onOpenPayments,
    this.onOpenScanner,
    this.onOpenSettings,
    required this.onOpenPlans,
    super.key,
  });
  final VoidCallback onOpenMembers;
  final VoidCallback onAddMember;
  final VoidCallback onOpenPayments;
  final VoidCallback? onOpenScanner;
  final VoidCallback? onOpenSettings;
  final VoidCallback onOpenPlans;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(gymStoreProvider);
    ref.watch(refreshProvider);
    return FutureBuilder<Map<String, Object?>>(
      future: store.dashboard(),
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data == null) {
          if (snapshot.hasError)
            return Center(
              child: Text('Dashboard unavailable: ${snapshot.error}'),
            );
          return const Center(child: GymPulseLoader());
        }
        final recent = (data['recent'] as List<Map<String, Object?>>)
            .take(3)
            .toList();
        final recentMembers =
            (data['recentMembers'] as List<Map<String, Object?>>)
                .take(3)
                .toList();
        final monthlyMembers =
            (data['monthlyMembers'] as List<Map<String, Object?>>?) ?? const [];
        final monthly = (data['monthly'] as List<Map<String, Object?>>);
        final weeklyAttendance =
            (data['weeklyAttendance'] as List<Map<String, Object?>>);
        final session = ref.watch(sessionProvider);
        final adminName = session?.name.trim();
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 100),
          children: [
            _AdminWelcomeHero(
              name: adminName == null || adminName.isEmpty
                  ? 'Admin'
                  : adminName,
              date: DateTime.now(),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _metric(
                  context,
                  'Members',
                  '${data['total']}',
                  Icons.groups_rounded,
                  gymAccent,
                  onTap: onOpenMembers,
                ),
                _metric(
                  context,
                  'Active',
                  '${data['active']}',
                  Icons.verified_rounded,
                  gymLime,
                  onTap: onOpenMembers,
                ),
                _metric(
                  context,
                  'Fees due',
                  '${data['due']}',
                  Icons.event_busy_rounded,
                  gymAmber,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const DuesPage(standalone: true),
                    ),
                  ),
                ),
                _metric(
                  context,
                  'Today visits',
                  '${data['attendance']}',
                  Icons.how_to_reg_rounded,
                  gymSky,
                  onTap: onOpenScanner,
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: gymAccent.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.bolt_rounded,
                    color: gymAccent,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Quick actions',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.3,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _quickAction(
                  context,
                  Icons.person_add_rounded,
                  'Add member',
                  onAddMember,
                  accentColor: gymAccent,
                ),
                _quickAction(
                  context,
                  Icons.payments_rounded,
                  'Payments',
                  onOpenPayments,
                  accentColor: gymOrange,
                ),
                _quickAction(
                  context,
                  Icons.card_membership_rounded,
                  'Membership plans',
                  onOpenPlans,
                  accentColor: gymLime,
                ),
                _quickAction(
                  context,
                  Icons.fitness_center_rounded,
                  'Equipment',
                  () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const EquipmentPage()),
                  ),
                  accentColor: gymSky,
                ),
              ],
            ),
            const SizedBox(height: 16),
            _MembersGrowthCard(rows: monthlyMembers),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Recent members',
                    maxLines: 2,
                    softWrap: true,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onOpenMembers,
                  child: const Text('View all'),
                ),
              ],
            ),
            if (recentMembers.isEmpty)
              const GymCard(
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Text('New members will appear here.'),
                ),
              ),
            ...recentMembers.map((member) {
              return GymCard(
                child: ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 2,
                  ),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          MemberProfilePage(memberId: member['id'] as int),
                    ),
                  ),
                  leading: MemberAvatar(
                    name: (member['name'] as String? ?? '').trim(),
                    photoReference: (member['photo_url'] as String? ?? '')
                        .trim(),
                    radius: 20,
                    backgroundColor: gymAccent.withValues(alpha: .14),
                    foregroundColor: gymAccent,
                    fontSize: 16,
                  ),
                  title: Text('${member['name']}'),
                  subtitle: Text(
                    '${member['plan_name']} · ${member['member_code']}',
                  ),
                  trailing: _status(context, member),
                ),
              );
            }),
            const SizedBox(height: 12),
            GymCard(
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(
                            color: gymAccent.withValues(alpha: .10),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.auto_graph_rounded,
                            color: gymAccent,
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'COLLECTED THIS MONTH',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.1,
                                ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: gymLime.withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.trending_up_rounded,
                                color: gymLime,
                                size: 14,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Live sync',
                                style: TextStyle(
                                  color: gymLime,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      inr(data['revenue']),
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            fontWeight: FontWeight.w900,
                            letterSpacing: -.6,
                          ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 140,
                      child: monthly.isEmpty
                          ? Center(
                              child: Text(
                                'Collections appear here as you record payments.',
                                style: TextStyle(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                  fontSize: 13,
                                ),
                              ),
                            )
                          : _revenueChart(monthly, context),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            GymCard(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.show_chart_rounded, size: 18),
                        const SizedBox(width: 8),
                        Text(
                          'Visits · last 7 days',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const Spacer(),
                        Text(
                          'Live local data',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 145,
                      child: _attendanceTrendChart(weeklyAttendance, context),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Recent payments',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const PaymentsPage()),
                  ),
                  child: const Text('View all'),
                ),
              ],
            ),
            if (recent.isEmpty)
              const GymCard(
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Text('No payments recorded yet.'),
                ),
              ),
            ...recent.map(
              (r) => GymCard(
                child: ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.receipt_long_outlined),
                  ),
                  title: Text('${r['member_name']}'),
                  subtitle: Text('${shortDate(r['paid_at'])} · ${r['mode']}'),
                  trailing: Text(
                    inr(r['amount_minor']),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
            if (session?.isAdmin == true)
              GymCard(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const DuesPage(standalone: true),
                    ),
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          color:
                              ((data['outstanding'] as num?)?.toInt() ?? 0) > 0
                              ? const Color(0xFFEF4444)
                              : gymAccent,
                          width: 4,
                        ),
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: gymAmber.withValues(alpha: .15),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.account_balance_wallet_rounded,
                            color: gymAmber,
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  Text(
                                    'Outstanding dues',
                                    maxLines: 1,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w800),
                                  ),
                                  if (((data['due'] as num?)?.toInt() ?? 0) > 0)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(
                                          0xFFEF4444,
                                        ).withValues(alpha: .15),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '${data['due']} pending',
                                        style: const TextStyle(
                                          color: Color(0xFFEF4444),
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'Tap to review pending member fees & collect',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              inr(data['outstanding']),
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w900,
                                    color:
                                        ((data['outstanding'] as num?)
                                                    ?.toInt() ??
                                                0) >
                                            0
                                        ? const Color(0xFFEF4444)
                                        : Theme.of(
                                            context,
                                          ).colorScheme.onSurface,
                                  ),
                            ),
                            const SizedBox(height: 2),
                            const Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 14,
                              color: Colors.grey,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _metric(
    BuildContext context,
    String label,
    String value,
    IconData icon,
    Color color, {
    Color? tint,
    VoidCallback? onTap,
  }) => SizedBox(
    width: (MediaQuery.sizeOf(context).width - 50) / 2,
    child: GymCard(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, color: color, size: 20),
                  ),
                  if (onTap != null)
                    Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 12,
                      color: Theme.of(context).colorScheme.outline,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                value,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w900,
                  letterSpacing: -.5,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _quickAction(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback onTap, {
    Color accentColor = gymAccent,
    Color? cardTint,
  }) => SizedBox(
    width: (MediaQuery.sizeOf(context).width - 50) / 2,
    child: GymCard(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: accentColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _revenueChart(List<Map<String, Object?>> rows, BuildContext context) {
    final max = rows
        .map((r) => (r['total'] as num).toDouble() / 100)
        .fold<double>(1, (a, b) => a > b ? a : b);
    final theme = Theme.of(context);
    final gridColor = theme.colorScheme.outline.withValues(alpha: .22);
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    );
    return BarChart(
      BarChartData(
        maxY: max * 1.2,
        gridData: FlGridData(
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: gridColor, strokeWidth: 1),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              getTitlesWidget: (value, meta) {
                final index = value.round();
                if (index < 0 || index >= rows.length) {
                  return const SizedBox.shrink();
                }
                final month = DateTime.parse('${rows[index]['month']}-01');
                return SideTitleWidget(
                  meta: meta,
                  child: Text(
                    DateFormat('MMM').format(month),
                    style: labelStyle,
                  ),
                );
              },
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < rows.length; i++)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: (rows[i]['total'] as num).toDouble() / 100,
                  color: gymAccent,
                  width: 16,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(5),
                  ),
                ),
              ],
            ),
        ],
        barTouchData: BarTouchData(
          enabled: true,
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => const Color(0xFF123B7A),
            getTooltipItem: (group, groupIndex, rod, rodIndex) {
              return BarTooltipItem(
                '₹${rod.toY.toStringAsFixed(0)}',
                const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _attendanceTrendChart(
    List<Map<String, Object?>> rows,
    BuildContext context,
  ) {
    final maxVisits = rows
        .map((row) => (row['visits'] as num).toDouble())
        .fold<double>(
          1,
          (maxValue, value) => maxValue > value ? maxValue : value,
        );
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    final labelStyle = theme.textTheme.labelSmall;
    return LineChart(
      LineChartData(
        minX: 0,
        maxX: (rows.length - 1).toDouble(),
        minY: 0,
        maxY: maxVisits + 1,
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: maxVisits < 4 ? 1 : maxVisits / 4,
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: 1,
              reservedSize: 22,
              getTitlesWidget: (value, meta) {
                final index = value.round();
                if (index < 0 || index >= rows.length) {
                  return const SizedBox.shrink();
                }
                final day = DateTime.parse(rows[index]['day'] as String);
                return SideTitleWidget(
                  meta: meta,
                  child: Text(DateFormat('E').format(day), style: labelStyle),
                );
              },
            ),
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: [
              for (var i = 0; i < rows.length; i++)
                FlSpot(i.toDouble(), (rows[i]['visits'] as num).toDouble()),
            ],
            isCurved: true,
            color: color,
            barWidth: 3,
            dotData: const FlDotData(show: true),
            belowBarData: BarAreaData(
              show: true,
              color: color.withValues(alpha: .10),
            ),
          ),
        ],
        lineTouchData: LineTouchData(
          enabled: true,
          touchTooltipData: LineTouchTooltipData(
            getTooltipItems: (touchedSpots) {
              return touchedSpots.map((spot) {
                return LineTooltipItem(
                  spot.y.toStringAsFixed(1),
                  const TextStyle(
                    color: Colors.white, // CHANGE TEXT COLOR HERE
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                );
              }).toList();
            },
          ),
        ),
      ),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }
}

class _MembersGrowthCard extends StatelessWidget {
  const _MembersGrowthCard({required this.rows});

  final List<Map<String, Object?>> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.labelSmall;
    final surfaceColor = theme.colorScheme.surface;

    final now = DateTime.now();
    final chartRows = rows.isNotEmpty
        ? rows
        : List.generate(6, (index) {
            final monthDate = DateTime(now.year, now.month - 5 + index, 1);
            final key =
                '${monthDate.year.toString().padLeft(4, '0')}-${monthDate.month.toString().padLeft(2, '0')}';
            return <String, Object?>{'month': key, 'count': 0};
          });
    final totalAdded = chartRows.fold<int>(
      0,
      (sum, row) => sum + ((row['count'] as num?)?.toInt() ?? 0),
    );
    final maxCount = chartRows
        .map((row) => ((row['count'] as num?)?.toDouble() ?? 0))
        .fold<double>(2, (a, b) => a > b ? a : b);

    return GymCard(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: gymLime.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.trending_up_rounded,
                    size: 18,
                    color: gymLime,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Members growth',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -.2,
                            ),
                      ),
                      Text(
                        'Month-wise new members (last 6 months)',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: gymLime.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '+$totalAdded',
                    style: const TextStyle(
                      color: gymLime,
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 155,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: 1),
                duration: const Duration(milliseconds: 900),
                curve: Curves.easeOutCubic,
                builder: (_, progress, __) => LineChart(
                  LineChartData(
                    minX: 0,
                    maxX: (chartRows.length - 1).toDouble(),
                    minY: 0,
                    maxY: maxCount + 1,
                    gridData: FlGridData(
                      drawVerticalLine: false,
                      horizontalInterval: maxCount < 4 ? 1 : maxCount / 4,
                    ),
                    borderData: FlBorderData(show: false),
                    titlesData: FlTitlesData(
                      leftTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          interval: 1,
                          reservedSize: 24,
                          getTitlesWidget: (value, meta) {
                            final index = value.round();
                            if (index < 0 || index >= chartRows.length) {
                              return const SizedBox.shrink();
                            }
                            final rawMonth =
                                chartRows[index]['month'] as String? ?? '';
                            final parsed = DateTime.tryParse('$rawMonth-01');
                            final label = parsed != null
                                ? DateFormat('MMM').format(parsed)
                                : rawMonth;
                            return SideTitleWidget(
                              meta: meta,
                              child: Text(label, style: labelStyle),
                            );
                          },
                        ),
                      ),
                    ),
                    lineBarsData: [
                      LineChartBarData(
                        spots: [
                          for (var i = 0; i < chartRows.length; i++)
                            FlSpot(
                              i.toDouble(),
                              ((chartRows[i]['count'] as num?)?.toDouble() ??
                                      0) *
                                  progress,
                            ),
                        ],
                        isCurved: true,
                        gradient: const LinearGradient(
                          colors: [gymAccent, gymLime],
                        ),
                        barWidth: 3.2,
                        dotData: FlDotData(
                          show: true,
                          getDotPainter: (spot, percent, barData, index) =>
                              FlDotCirclePainter(
                                radius: 3.8,
                                color: gymLime,
                                strokeWidth: 2,
                                strokeColor: surfaceColor,
                              ),
                        ),
                        belowBarData: BarAreaData(
                          show: true,
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              gymLime.withValues(alpha: .22),
                              gymLime.withValues(alpha: .0),
                            ],
                          ),
                        ),
                      ),
                    ],
                    lineTouchData: LineTouchData(
                      enabled: true,
                      touchTooltipData: LineTouchTooltipData(
                        getTooltipItems: (touchedSpots) {
                          return touchedSpots.map((spot) {
                            final count = spot.y.round();
                            return LineTooltipItem(
                              '$count ${count == 1 ? 'member' : 'members'}',
                              const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            );
                          }).toList();
                        },
                      ),
                    ),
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

class _AdminWelcomeHero extends StatelessWidget {
  const _AdminWelcomeHero({required this.name, required this.date});

  final String name;
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 370;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - value)),
          child: child,
        ),
      ),
      child: Container(
        height: 196,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFF334155), width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .18),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: 220,
              child: Semantics(
                image: true,
                label: 'Athlete training with a dumbbell',
                child: ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    colors: [Colors.transparent, Colors.black87],
                    stops: [0.0, 0.45],
                  ).createShader(bounds),
                  blendMode: BlendMode.dstIn,
                  child: Image.asset(
                    'assets/images/admin_training_hero.jpg',
                    fit: BoxFit.cover,
                    alignment: Alignment.centerRight,
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(compact ? 14 : 22, 18, 18, 18),
              child: LayoutBuilder(
                builder: (context, constraints) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: .15),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              color: gymLime,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            'ADMIN DASHBOARD',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.1,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Welcome back,',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: .85),
                        fontSize: compact ? 17 : 19,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -.3,
                      ),
                    ),
                    Text(
                      '$name!',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: compact ? 28 : 32,
                        height: 1.15,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -.6,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.calendar_today_rounded,
                          color: Colors.white.withValues(alpha: .75),
                          size: 14,
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            DateFormat('EEEE, d MMMM').format(date),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: .85),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MembersPage extends ConsumerStatefulWidget {
  const MembersPage({super.key});

  @override
  ConsumerState<MembersPage> createState() => _MembersPageState();
}

class _MembersPageState extends ConsumerState<MembersPage> {
  String query = '';
  String filter = 'All';
  String batchFilter = 'All batches';
  String planFilter = 'All plans';
  Map<String, String> sessionLabels = GymStore.defaultTrainingSessionLabels;
  late Future<List<Map<String, Object?>>> _plansFuture;

  final search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadSessionLabels();
  }

  Future<void> _loadSessionLabels() async {
    final labels = await ref.read(gymStoreProvider).trainingSessionLabels();
    if (mounted) setState(() => sessionLabels = labels);
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(gymStoreProvider);
    ref.watch(refreshProvider);
    ref.listen<int>(refreshProvider, (_, _) {
      _loadSessionLabels();
      _plansFuture = store.plans(enabledOnly: false);
    });

    _plansFuture = store.plans(enabledOnly: false);

    final isAdmin = ref.watch(sessionProvider)?.isAdmin ?? false;
    final selectedIds = ref.watch(selectedMemberIdsProvider);
    final selectionMode = selectedIds.isNotEmpty;

    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;

    // Theme colors
    final primaryText = dark ? Colors.white : Colors.black;

    final secondaryText = dark
        ? const Color(0xFF9EADC3)
        : const Color(0xFF64748B);

    final accent = dark ? Colors.white : Colors.black;

    final cardColor = dark ? const Color(0xFF182438) : Colors.white;

    final surfaceColor = dark
        ? const Color(0xFF2151A8)
        : const Color(0xFFF4F7FC);

    final borderColor = dark
        ? const Color(0xFF1A4CB1)
        : const Color(0xFFDCE6F5);

    final inputColor = dark ? const Color(0xFF1B48A5) : const Color(0xFFF0F4FF);

    return CustomScrollView(
      key: const PageStorageKey<String>('members_page_scroll'),
      slivers: [
        // ======================================
        // SEARCH BAR
        // ======================================
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 6),
            child: TextField(
              controller: search,
              style: TextStyle(
                color: primaryText,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
              decoration: InputDecoration(
                hintText: 'Search Member ID, Name or Phone...',
                hintStyle: TextStyle(
                  color: secondaryText,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  color: dark ? Colors.white : Colors.black,
                  size: 20,
                ),
                filled: true,
                fillColor: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFF182438)
                    : const Color(0xFFEFF4FF),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  vertical: 6,
                  horizontal: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: borderColor),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: borderColor, width: 1.2),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: accent, width: 1.6),
                ),
                suffixIcon: query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 18),
                        onPressed: () {
                          search.clear();
                          setState(() => query = '');
                        },
                      )
                    : null,
              ),
              onChanged: (value) {
                setState(() => query = value);
              },
            ),
          ),
        ),

        // ======================================
        // FILTER CHIPS
        // ======================================
        SliverToBoxAdapter(
          child: SizedBox(
            height: 52,

            child: ListView(
              scrollDirection: Axis.horizontal,

              padding: const EdgeInsets.symmetric(horizontal: 16),

              children:
                  (isAdmin
                          ? ['All', 'Active', 'Due soon', 'Expired', 'Frozen']
                          : ['All', 'Active', 'Frozen'])
                      .map((value) {
                        final selected = filter == value;

                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),

                          child: ChoiceChip(
                            label: Text(value),

                            selected: selected,

                            showCheckmark: true,
                            checkmarkColor: Colors.white,

                            selectedColor: gymAccent,

                            backgroundColor: dark
                                ? Color(0xFF182438)
                                : Colors.white,

                            side: BorderSide(
                              color: selected ? accent : borderColor,
                            ),

                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),

                            labelStyle: TextStyle(
                              color: selected
                                  ? Colors.white
                                  : (dark ? Colors.white : Colors.black),

                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),

                            onSelected: (_) {
                              setState(() => filter = value);
                            },
                          ),
                        );
                      })
                      .toList(),
            ),
          ),
        ),

        // ======================================
        // TRAINING SESSION & PLAN DROPDOWNS
        // ======================================
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
            child: FutureBuilder<List<Map<String, Object?>>>(
              future: _plansFuture,
              builder: (context, plansSnap) {
                final plansList = plansSnap.data ?? const [];
                return Row(
                  children: [
                    Expanded(
                      child: GymAnimatedDropdown<String>(
                        value: batchFilter,
                        labelText: 'Training session',
                        prefixIcon: Icons.schedule_rounded,
                        items: [
                          const GymDropdownOption(
                            value: 'All batches',
                            label: 'All batches',
                          ),
                          for (final entry in sessionLabels.entries)
                            GymDropdownOption(
                              value: entry.key,
                              label: entry.value,
                            ),
                        ],
                        onChanged: (value) {
                          setState(() {
                            batchFilter = value ?? 'All batches';
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: GymAnimatedDropdown<String>(
                        value: planFilter,
                        labelText: 'Plan',
                        prefixIcon: Icons.card_membership_rounded,
                        items: [
                          const GymDropdownOption(
                            value: 'All plans',
                            label: 'All plans',
                          ),
                          for (final p in plansList)
                            GymDropdownOption(
                              value: p['name'] as String? ?? '',
                              label: p['name'] as String? ?? '',
                            ),
                        ],
                        onChanged: (value) {
                          setState(() {
                            planFilter = value ?? 'All plans';
                          });
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),

        // ======================================
        // MEMBERS LIST
        // ======================================
        FutureBuilder<List<Map<String, Object?>>>(
          future: store.members(
            query: query,
            filter: filter,
            batch: batchFilter,
            plan: planFilter,
          ),

          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done &&
                !snapshot.hasData) {
              return const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: GymPulseLoader()),
              );
            }

            if (snapshot.hasError) {
              return SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    'Members unavailable: ${snapshot.error}',
                    style: TextStyle(color: primaryText),
                  ),
                ),
              );
            }

            final rows = snapshot.data ?? const <Map<String, Object?>>[];

            if (rows.isEmpty) {
              return SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.people_outline_rounded,
                        size: 55,
                        color: secondaryText,
                      ),

                      const SizedBox(height: 12),

                      Text(
                        'No members found',
                        style: TextStyle(
                          color: primaryText,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      const SizedBox(height: 5),

                      Text(
                        'Try changing your search or filters.',
                        style: TextStyle(color: secondaryText, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              );
            }

            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),

              sliver: SliverList.builder(
                itemCount: rows.length + (selectionMode ? 1 : 0),

                itemBuilder: (context, index) {
                  if (selectionMode && index == 0) {
                    final visibleIds = rows
                        .map((m) => m['id'])
                        .whereType<int>()
                        .toSet();
                    final allSelected =
                        visibleIds.isNotEmpty &&
                        visibleIds.every(selectedIds.contains);
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: dark
                            ? const Color(0xFF1D2C44)
                            : const Color(0xFFEFF4FF),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: memberBlue.withValues(alpha: .35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.checklist_rounded,
                            size: 18,
                            color: dark ? gymLime : memberBlue,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${selectedIds.length} selected',
                              style: TextStyle(
                                color: primaryText,
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              ref
                                  .read(selectedMemberIdsProvider.notifier)
                                  .state = allSelected
                                  ? <int>{}
                                  : {...selectedIds, ...visibleIds};
                            },
                            child: Text(
                              allSelected ? 'Unselect all' : 'Select all',
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              ref
                                      .read(selectedMemberIdsProvider.notifier)
                                      .state =
                                  <int>{};
                            },
                            child: const Text('Cancel'),
                          ),
                        ],
                      ),
                    );
                  }

                  final member = rows[selectionMode ? index - 1 : index];
                  final rowId = member['id'] as int;
                  final isSelected = selectedIds.contains(rowId);

                  final name = (member['name'] as String? ?? '').trim();

                  final memberId = member['member_code'] ?? '—';

                  final plan = member['plan_name'] ?? '—';

                  final phone = member['phone'] ?? '—';

                  final dueDate = shortDate(member['due_date']);

                  final sessionKey =
                      member['training_session'] as String? ?? '';
                  final session = sessionLabels[sessionKey] ?? sessionKey;

                  final balance = _balance(member);

                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),

                    decoration: BoxDecoration(
                      color: isSelected
                          ? (dark
                                ? const Color(0xFF1F314D)
                                : const Color(0xFFF3F7FF))
                          : cardColor,

                      borderRadius: BorderRadius.circular(18),

                      border: Border.all(
                        color: isSelected ? memberBlue : borderColor,
                        width: isSelected ? 2.2 : 1.1,
                      ),

                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: dark ? .20 : .045,
                          ),
                          blurRadius: 18,
                          offset: const Offset(0, 7),
                        ),
                      ],
                    ),

                    child: Material(
                      color: Colors.transparent,

                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),

                        onLongPress: () {
                          HapticFeedback.selectionClick();
                          final next = <int>{...selectedIds};
                          if (next.contains(rowId)) {
                            next.remove(rowId);
                          } else {
                            next.add(rowId);
                          }
                          ref.read(selectedMemberIdsProvider.notifier).state =
                              next;
                        },

                        onTap: () {
                          if (selectionMode) {
                            HapticFeedback.selectionClick();
                            final next = <int>{...selectedIds};
                            if (next.contains(rowId)) {
                              next.remove(rowId);
                            } else {
                              next.add(rowId);
                            }
                            ref.read(selectedMemberIdsProvider.notifier).state =
                                next;
                            return;
                          }
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  MemberProfilePage(memberId: rowId),
                            ),
                          ).then((_) {
                            ref.read(refreshProvider.notifier).state++;
                          });
                        },

                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),

                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,

                            children: [
                              // =================================
                              // MEMBER HEADER
                              // =================================
                              Row(
                                children: [
                                  MemberAvatar(
                                    name: name,
                                    photoReference:
                                        member['photo_url']?.toString() ?? '',
                                    radius: 20,
                                    backgroundColor: dark
                                        ? const Color(0xFF161F87)
                                        : const Color(0xFFE8EAFE),
                                    foregroundColor: dark
                                        ? gymCanvas
                                        : memberBlue,
                                    fontSize: 17,
                                  ),

                                  const SizedBox(width: 11),

                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,

                                      children: [
                                        Text(
                                          name.isEmpty
                                              ? 'Unnamed member'
                                              : name,

                                          maxLines: 1,

                                          overflow: TextOverflow.ellipsis,

                                          style: TextStyle(
                                            color: dark
                                                ? Colors.white
                                                : Colors.black,
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: -.2,
                                          ),
                                        ),

                                        const SizedBox(height: 2),

                                        Text(
                                          'GYMPULSE MEMBER',

                                          style: TextStyle(
                                            color: dark
                                                ? Colors.white
                                                : Colors.black,
                                            fontSize: 9,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 1.0,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),

                                  const SizedBox(width: 8),

                                  _memberStatusBadge(context, member, dark),
                                  if (selectionMode) ...[
                                    const SizedBox(width: 8),
                                    Icon(
                                      isSelected
                                          ? Icons.check_circle_rounded
                                          : Icons
                                                .radio_button_unchecked_rounded,
                                      color: isSelected
                                          ? memberBlue
                                          : secondaryText,
                                      size: 20,
                                    ),
                                  ],
                                ],
                              ),

                              const SizedBox(height: 10),

                              // =================================
                              // MEMBER INFORMATION PANEL
                              // =================================
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),

                                decoration: BoxDecoration(
                                  color: dark
                                      ? const Color(
                                          0xFF30343B,
                                        ) // Grey container in dark theme
                                      : surfaceColor,

                                  borderRadius: BorderRadius.circular(12),

                                  border: Border.all(
                                    color: dark
                                        ? const Color(
                                            0xFF555B64,
                                          ) // Grey border in dark theme
                                        : borderColor.withValues(alpha: .75),
                                    width: 1.1,
                                  ),
                                ),

                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: _memberDetailRow(
                                        Icons.badge_outlined,
                                        'Member ID',
                                        '$memberId',
                                        dark,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _memberDetailRow(
                                        Icons.card_membership_rounded,
                                        'Membership plan',
                                        '$plan',
                                        dark,
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              const SizedBox(height: 8),

                              // =================================
                              // DUE DATE AND SESSION
                              // =================================
                              Wrap(
                                spacing: 7,
                                runSpacing: 6,

                                children: [
                                  _memberInfoBadge(
                                    Icons.calendar_month_rounded,
                                    'Due $dueDate',
                                    dark,
                                    secondaryText,
                                    borderColor,
                                  ),

                                  _memberInfoBadge(
                                    Icons.access_time_rounded,
                                    '$session',
                                    dark,
                                    secondaryText,
                                    borderColor,
                                  ),
                                ],
                              ),

                              const SizedBox(height: 9),

                              Divider(
                                height: 1,
                                color: dark
                                    ? const Color(0xFF000000)
                                    : borderColor,
                                thickness: 1,
                              ),

                              const SizedBox(height: 8),

                              // =================================
                              // PHONE AND BALANCE
                              // =================================
                              Row(
                                children: [
                                  Icon(
                                    Icons.phone_rounded,
                                    size: 15,
                                    color: dark
                                        ? const Color(0xFFB0B7C3)
                                        : secondaryText,
                                  ),

                                  const SizedBox(width: 6),

                                  Expanded(
                                    child: Text(
                                      '$phone',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: dark
                                            ? const Color(0xFFD1D5DB)
                                            : secondaryText,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),

                                  const SizedBox(width: 8),

                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 4,
                                    ),

                                    decoration: BoxDecoration(
                                      color: dark
                                          ? const Color(0xFF30343B)
                                          : accent.withValues(alpha: .12),

                                      borderRadius: BorderRadius.circular(12),

                                      border: Border.all(
                                        color: dark
                                            ? const Color(0xFF555B64)
                                            : accent.withValues(alpha: .15),
                                      ),
                                    ),

                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'Balance ',
                                          style: TextStyle(
                                            color: dark
                                                ? const Color(0xFFB0B7C3)
                                                : secondaryText,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),

                                        Text(
                                          inr(balance),
                                          style: TextStyle(
                                            color: dark
                                                ? const Color(0xFFB9ADFF)
                                                : gymDeepNavy,
                                            fontSize: 14,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            );
          },
        ),
      ],
    );
  }
}

int _balance(Map<String, Object?> m) => memberPendingBalance(m);

Widget _memberDetailRow(IconData icon, String label, String value, bool dark) {
  final primaryTextColor = dark ? Colors.white : Colors.black;
  final secondaryTextColor = dark
      ? const Color(0xFF9EADC3)
      : const Color(0xFF64748B);
  final iconAccent = dark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);

  return Row(
    children: [
      Icon(icon, size: 19, color: iconAccent),

      const SizedBox(width: 11),

      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                color: secondaryTextColor,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: .5,
              ),
            ),

            const SizedBox(height: 3),

            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: primaryTextColor,
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

Widget _memberInfoBadge(
  IconData icon,
  String text,
  bool dark,
  Color textColor,
  Color borderColor,
) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),

    decoration: BoxDecoration(
      color: dark ? const Color(0xFF172438) : const Color(0xFFF5F7FC),

      borderRadius: BorderRadius.circular(9),

      border: Border.all(color: borderColor.withValues(alpha: .7)),
    ),

    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: const Color(0xFF0036A8)),

        const SizedBox(width: 6),

        Text(
          text,
          style: TextStyle(
            color: textColor,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

Widget _memberStatusBadge(
  BuildContext context,
  Map<String, Object?> member,
  bool dark,
) {
  final due = member['due_date'] as String;
  final today = DateTime.now().toIso8601String().substring(0, 10);
  final thirtyDaysAgo = DateTime.now()
      .subtract(const Duration(days: 30))
      .toIso8601String()
      .substring(0, 10);

  final label =
      member['status'] == 'FROZEN' ||
          (member['status'] == 'ACTIVE' && due.compareTo(thirtyDaysAgo) <= 0)
      ? 'Frozen'
      : due.compareTo(today) < 0
      ? 'Expired'
      : due == today
      ? 'Due today'
      : 'Active';

  final color = label == 'Active'
      ? const Color(0xFF10B981)
      : label == 'Frozen'
      ? const Color(0xFF94A3B8)
      : label == 'Due today'
      ? const Color(0xFFF59E0B)
      : const Color(0xFFEF4444);

  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),

    decoration: BoxDecoration(
      color: color.withValues(alpha: dark ? .16 : .12),

      borderRadius: BorderRadius.circular(30),
    ),

    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),

        const SizedBox(width: 6),

        Text(
          label,

          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );
}

Widget _memberInfo(IconData icon, String text) {
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 15, color: const Color(0xFF64748B)),
      const SizedBox(width: 5),
      Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Color(0xFF64748B),
        ),
      ),
    ],
  );
}

Widget _status(BuildContext context, Map<String, Object?> m) {
  final due = m['due_date'] as String;
  final today = DateTime.now().toIso8601String().substring(0, 10);
  final thirtyDaysAgo = DateTime.now()
      .subtract(const Duration(days: 30))
      .toIso8601String()
      .substring(0, 10);
  final label =
      m['status'] == 'FROZEN' ||
          (m['status'] == 'ACTIVE' && due.compareTo(thirtyDaysAgo) <= 0)
      ? 'Frozen'
      : due.compareTo(today) < 0
      ? 'Expired'
      : due == today
      ? 'Due today'
      : 'Active';
  final color = label == 'Active'
      ? memberMint
      : label == 'Frozen'
      ? Colors.blueGrey
      : label == 'Due today'
      ? const Color(0xFFF59E0B)
      : const Color(0xFFEF4444);
  final bg = color.withValues(alpha: 0.12);
  return Container(
    margin: const EdgeInsets.only(bottom: 3),
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 5,
          height: 5,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: const Border(
              left: BorderSide(color: Color(0xFF3478F6), width: 4),
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF123B7A).withValues(alpha: 0.06),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
        ),
        const SizedBox(width: 4.5),
        Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}
