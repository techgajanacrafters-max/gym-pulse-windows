import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/theme.dart';
import '../core/branding.dart';
import '../data/gym_store.dart';
import '../services/report_service.dart';
import '../widgets/member_avatar.dart';
import '../main.dart' show firestoreSyncProvider, reminderProvider, showMessage;
import 'member_pages.dart' show inr, shortDate;
import 'admin_pages.dart' show showGymUpiQrDialog;
import 'uiverse_controls.dart';

class DuesPage extends ConsumerStatefulWidget {
  const DuesPage({this.standalone = false, super.key});

  final bool standalone;

  @override
  ConsumerState<DuesPage> createState() => DuesPageState();
}

class DuesPageState extends ConsumerState<DuesPage> {
  String filter = 'All'; // 'All', 'Overdue', 'Due soon'
  String sessionFilter = 'All sessions';
  String planFilter = 'All plans';
  String sortBy = 'Due date'; // 'Due date', 'Amount', 'Name'
  String search = '';
  final TextEditingController _searchController = TextEditingController();
  late Future<List<Map<String, Object?>>> _membersFuture;
  late Future<List<Map<String, Object?>>> _plansFuture;
  late Future<Map<String, String>> _sessionLabelsFuture;
  final ScrollController _scrollController = ScrollController();

  Future<void> _sendWhatsAppReminder(
    Map<String, Object?> member, {
    required bool overdue,
    required int balanceMinor,
  }) async {
    final rawPhone = (member['phone'] as String? ?? '').trim();
    var phone = rawPhone.replaceAll(RegExp(r'\D'), '');
    if (phone.startsWith('00')) phone = phone.substring(2);
    if (phone.length == 10) phone = '91$phone';
    if (phone.startsWith('0') && phone.length == 11) {
      phone = phone.substring(1);
    }
    if (phone.length < 10 || phone.length > 15) {
      if (mounted)
        showMessage(context, 'Add a valid WhatsApp number for this member.');
      return;
    }

    final dueDate = member['due_date'] as String? ?? '';
    final gym = await ref.read(gymStoreProvider).gymProfile();
    final gymName = (gym['name'] as String? ?? 'GymPulse').trim();
    final name = (member['name'] as String? ?? 'Member').trim();
    final status = overdue ? 'overdue' : 'due soon';
    final message =
        'Hi $name, this is a friendly reminder from $gymName. Your membership fee is $status. '
        'Balance: ${inr(balanceMinor)}. Due date: ${shortDate(dueDate)}. '
        'Please contact the gym if you have already paid. Thank you.';
    final uri = Uri.https('wa.me', '/$phone', {'text': message});
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (mounted) {
      showMessage(
        context,
        opened
            ? 'WhatsApp opened. Review the reminder and tap Send.'
            : 'Could not open WhatsApp on this device.',
      );
    }
  }

  @override
  void initState() {
    super.initState();
    final store = ref.read(gymStoreProvider);
    _membersFuture = store.members(filter: 'All');
    _plansFuture = store.plans();
    _sessionLabelsFuture = store.trainingSessionLabels();
  }

  void _reloadMembers() {
    if (!mounted) return;
    setState(() {
      final store = ref.read(gymStoreProvider);
      _membersFuture = store.members(filter: 'All');
      _plansFuture = store.plans();
      _sessionLabelsFuture = store.trainingSessionLabels();
    });
  }

  void scrollToTop() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(refreshProvider);
    ref.listen<int>(refreshProvider, (previous, next) {
      if (previous != next) _reloadMembers();
    });

    final canPop = ModalRoute.of(context)?.canPop ?? false;
    final isStandalone = widget.standalone || canPop;

    final content = Material(
      color: Colors.transparent,
      child: CustomScrollView(
        controller: _scrollController,
        key: const PageStorageKey<String>('dues_page_scroll'),
        slivers: [
          FutureBuilder<List<Map<String, Object?>>>(
            future: _membersFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done &&
                  !snapshot.hasData) {
                return const SliverFillRemaining(
                  hasScrollBody: false,
                  child: GymPulseLoader(),
                );
              }
              if (snapshot.hasError) {
                return SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text('Fees unavailable: ${snapshot.error}'),
                  ),
                );
              }

              final today = DateTime.now().toIso8601String().substring(0, 10);
              final allDues = (snapshot.data ?? const <Map<String, Object?>>[])
                  .where((member) => member['status'] == 'ACTIVE')
                  .where((member) {
                    final due = member['due_date'] as String;
                    final balance = _balance(member);
                    return balance > 0 || due.compareTo(today) <= 0;
                  })
                  .toList();

              final totalDueMinor = allDues.fold<int>(
                0,
                (sum, m) => sum + _balance(m),
              );
              final overdueCount = allDues.where((m) {
                final due = m['due_date'] as String;
                return due.compareTo(today) < 0;
              }).length;
              final dueSoonCount = allDues.length - overdueCount;

              // Apply filter & search
              final filteredRows = allDues.where((m) {
                final name = (m['name'] as String? ?? '').toLowerCase();
                final phone = (m['phone'] as String? ?? '').toLowerCase();
                final code = (m['member_code'] as String? ?? '').toLowerCase();
                final q = search.trim().toLowerCase();
                if (q.isNotEmpty &&
                    !name.contains(q) &&
                    !phone.contains(q) &&
                    !code.contains(q)) {
                  return false;
                }
                final due = m['due_date'] as String;
                final isOverdue = due.compareTo(today) < 0;
                if (filter == 'Overdue' && !isOverdue) return false;
                if (filter == 'Due soon' && isOverdue) return false;

                final session = (m['training_session'] as String? ?? 'Full day').trim();
                if (sessionFilter != 'All sessions' && session != sessionFilter) {
                  return false;
                }

                final planName = (m['plan_name'] as String? ?? '').trim();
                if (planFilter != 'All plans' && planName != planFilter) {
                  return false;
                }

                return true;
              }).toList();

              filteredRows.sort((a, b) {
                if (sortBy == 'Amount') {
                  return _balance(b).compareTo(_balance(a));
                }
                if (sortBy == 'Name') {
                  return (a['name'] as String? ?? '').compareTo(b['name'] as String? ?? '');
                }
                return (a['due_date'] as String? ?? '').compareTo(b['due_date'] as String? ?? '');
              });

              return SliverList(
                delegate: SliverChildListDelegate([
                  // Summary Card
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 1, 16, 8),
                    child: GymCard(
                      tint: gymLime,
                      clipBehavior: Clip.antiAlias,
                      child: Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [memberNavy, gymAccent],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: .82),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(
                                    Icons.account_balance_wallet_rounded,
                                    color: Colors.black,
                                    size: 22,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'TOTAL OUTSTANDING',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.1,
                                        ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEF4444),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    '${allDues.length} pending',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Text(
                              inr(totalDueMinor),
                              style: Theme.of(context).textTheme.headlineMedium
                                  ?.copyWith(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: -.5,
                                  ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(
                                        alpha: .78,
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.warning_amber_rounded,
                                          size: 16,
                                          color: Color(0xFFF87171),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '$overdueCount Overdue',
                                          style: const TextStyle(
                                            color: gymNight,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          Theme.of(context).brightness ==
                                              Brightness.dark
                                          ? const Color(0xFF263449)
                                          : Colors.white.withValues(alpha: .85),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.schedule_rounded,
                                          size: 16,
                                          color: gymAmber,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '$dueSoonCount Due soon',
                                          style: TextStyle(
                                            color:
                                                Theme.of(context).brightness ==
                                                    Brightness.dark
                                                ? gymCanvas
                                                : gymAccent,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // Search Bar & Filter Chips
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Material(
                      color: Colors.transparent,
                      child: TextField(
                        controller: _searchController,
                        decoration: InputDecoration(
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                ? gymCanvas
                                : gymAccent,
                          ),
                          hintText: 'Search by name, phone or code...',
                          hintStyle: TextStyle(
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                ? gymCanvas
                                : gymAccent,
                          ),
                          filled: true,
                          fillColor:
                              Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xFF1B2638)
                              : const Color(0xFFEFF4FF),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 16,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: const BorderSide(
                              color: Color(0xFFD6E4FF),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: const BorderSide(
                              color: Color(0xFF3478F6),
                              width: 1.5,
                            ),
                          ),
                          suffixIcon: search.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => search = '');
                                  },
                                )
                              : null,
                        ),
                        onChanged: (v) => setState(() => search = v),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ChoiceChip(
                            selectedColor: gymAccent,
                            backgroundColor:
                                Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFF1B2638)
                                : Colors.white,
                            side: BorderSide(
                              color: filter == 'All'
                                  ? gymAccent
                                  : const Color(0xFFDCE6F5),
                            ),
                            showCheckmark: false,
                            labelStyle: TextStyle(
                              color: filter == 'All'
                                  ? Colors.white
                                  : const Color(0xFF526580),
                              fontWeight: FontWeight.w700,
                            ),
                            label: Text('All (${allDues.length})'),
                            selected: filter == 'All',
                            onSelected: (_) => setState(() => filter = 'All'),
                          ),
                          const SizedBox(width: 8),
                          ChoiceChip(
                            selectedColor: gymAccent,
                            backgroundColor:
                                Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFF1B2638)
                                : Colors.white,
                            side: BorderSide(
                              color: filter == 'Overdue'
                                  ? gymAccent
                                  : const Color(0xFFDCE6F5),
                            ),
                            showCheckmark: false,
                            labelStyle: TextStyle(
                              color: filter == 'Overdue'
                                  ? Colors.white
                                  : const Color(0xFF526580),
                              fontWeight: FontWeight.w700,
                            ),
                            avatar: const Icon(
                              Icons.error_outline_rounded,
                              size: 16,
                              color: Color(0xFFEF4444),
                            ),
                            label: Text('Overdue ($overdueCount)'),
                            selected: filter == 'Overdue',
                            onSelected: (_) =>
                                setState(() => filter = 'Overdue'),
                          ),
                          const SizedBox(width: 8),
                          ChoiceChip(
                            selectedColor: gymAccent,
                            backgroundColor:
                                Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFF1B2638)
                                : Colors.white,
                            side: BorderSide(
                              color: filter == 'Due soon'
                                  ? gymAccent
                                  : const Color(0xFFDCE6F5),
                            ),
                            showCheckmark: false,
                            labelStyle: TextStyle(
                              color: filter == 'Due soon'
                                  ? Colors.white
                                  : const Color(0xFF526580),
                              fontWeight: FontWeight.w700,
                            ),
                            avatar: const Icon(
                              Icons.access_time_rounded,
                              size: 16,
                              color: gymAmber,
                            ),
                            label: Text('Due soon ($dueSoonCount)'),
                            selected: filter == 'Due soon',
                            onSelected: (_) =>
                                setState(() => filter = 'Due soon'),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Session, Plan & Sorting Filter Dropdowns
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                    child: FutureBuilder<
                      ({
                        Map<String, String> sessionLabels,
                        List<Map<String, Object?>> plans,
                      })
                    >(
                      future: () async {
                        final labels = await _sessionLabelsFuture;
                        final plansList = await _plansFuture;
                        return (sessionLabels: labels, plans: plansList);
                      }(),
                      builder: (context, filterSnap) {
                        final sessionLabels =
                            filterSnap.data?.sessionLabels ??
                            GymStore.defaultTrainingSessionLabels;
                        final plansList = filterSnap.data?.plans ?? const [];

                        return Row(
                          children: [
                            Expanded(
                              child: GymAnimatedDropdown<String>(
                                value: sessionFilter,
                                labelText: 'Session',
                                items: [
                                  const GymDropdownOption(
                                    value: 'All sessions',
                                    label: 'All sessions',
                                  ),
                                  GymDropdownOption(
                                    value: 'AM',
                                    label: sessionLabels['AM'] ?? 'AM · Morning',
                                  ),
                                  GymDropdownOption(
                                    value: 'PM',
                                    label: sessionLabels['PM'] ?? 'PM · Evening',
                                  ),
                                  GymDropdownOption(
                                    value: 'Full day',
                                    label:
                                        sessionLabels['Full day'] ?? 'Full day',
                                  ),
                                ],
                                onChanged: (val) {
                                  if (val != null) {
                                    setState(() => sessionFilter = val);
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: GymAnimatedDropdown<String>(
                                value: planFilter,
                                labelText: 'Plan',
                                items: [
                                  const GymDropdownOption(
                                    value: 'All plans',
                                    label: 'All plans',
                                  ),
                                  ...plansList.map(
                                    (p) => GymDropdownOption(
                                      value: p['name'] as String,
                                      label: p['name'] as String,
                                    ),
                                  ),
                                ],
                                onChanged: (val) {
                                  if (val != null) {
                                    setState(() => planFilter = val);
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: GymAnimatedDropdown<String>(
                                value: sortBy,
                                labelText: 'Sort by',
                                items: const [
                                  GymDropdownOption(
                                    value: 'Due date',
                                    label: 'Due date',
                                  ),
                                  GymDropdownOption(
                                    value: 'Amount',
                                    label: 'Highest due',
                                  ),
                                  GymDropdownOption(
                                    value: 'Name',
                                    label: 'Name A-Z',
                                  ),
                                ],
                                onChanged: (val) {
                                  if (val != null) {
                                    setState(() => sortBy = val);
                                  }
                                },
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),

                  // Member Dues List
                  if (filteredRows.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(40),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.check_circle_outline_rounded,
                              size: 56,
                              color: const Color(
                                0xFF10B981,
                              ).withValues(alpha: .7),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              allDues.isEmpty
                                  ? 'No outstanding fees!'
                                  : 'No members match filter',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurface,
                                  ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              allDues.isEmpty
                                  ? 'All members are fully up to date.'
                                  : 'Try searching for another member.',
                              style: TextStyle(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth;
                        final isDesktop = width > 700;
                        final isTablet = width > 480;
                        final crossAxisCount =
                            isDesktop ? 3 : (isTablet ? 2 : 1);

                        if (crossAxisCount == 1) {
                          return Column(
                            children: filteredRows
                                .map((m) =>
                                    _buildDueCardItem(context, m, today))
                                .toList(),
                          );
                        }

                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          child: GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: crossAxisCount,
                              mainAxisExtent: 220,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                            ),
                            itemCount: filteredRows.length,
                            itemBuilder: (context, i) => _buildDueCardItem(
                              context,
                              filteredRows[i],
                              today,
                            ),
                          ),
                        );
                      },
                    ),
                  const SizedBox(height: 100),
                ]),
              );
            },
          ),
        ],
      ),
    );

    if (isStandalone) {
      return Stack(
        fit: StackFit.expand,
        children: [
          const GymPulsePageBackground(),
          Scaffold(
            backgroundColor: Colors.transparent,
            appBar: AppBar(title: const Text('Fees & dues')),
            body: content,
          ),
        ],
      );
    }
    return content;
  }

  Widget _buildDueCardItem(
    BuildContext context,
    Map<String, Object?> member,
    String today,
  ) {
    final due = member['due_date'] as String;
    final balance = _balance(member);
    final overdue = due.compareTo(today) < 0;
    final memberCode = member['member_code'] as String? ?? '';

    return GymCard(
      margin: EdgeInsets.zero,
      tint: overdue ? const Color(0xFFEF4444) : gymAccent,
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xFF131823)
              : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border(
            right: BorderSide(
              color: overdue ? const Color(0xFFEF4444) : gymAccent,
              width: 4,
            ),
          ),
        ),
        padding: const EdgeInsets.all(14),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MemberAvatar(
                    name: (member['name'] as String? ?? '').trim(),
                    photoReference: ((member['photo_url']
                                ?.toString()
                                .trim()
                                .isNotEmpty ==
                            true)
                        ? member['photo_url']!.toString().trim()
                        : member['photo_path']?.toString().trim() ?? ''),
                    memberCode: memberCode,
                    radius: 20,
                    backgroundColor: overdue
                        ? const Color(0xFFEF4444).withValues(alpha: 0.15)
                        : Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xFF34316B)
                            : const Color(0xFFE5EDFF),
                    foregroundColor:
                        overdue ? const Color(0xFFEF4444) : gymAccent,
                    fontSize: 15,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${member['name']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${member['plan_name']} · $memberCode',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: (overdue
                              ? const Color(0xFFEF4444)
                              : const Color(0xFFF59E0B))
                          .withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      overdue ? 'Overdue' : 'Due soon',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: overdue
                            ? const Color(0xFFDC2626)
                            : const Color(0xFFD97706),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'BALANCE DUE',
                        style: Theme.of(context)
                            .textTheme
                            .labelSmall
                            ?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                              fontWeight: FontWeight.w800,
                              letterSpacing: .8,
                            ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        inr(balance),
                        style:
                            Theme.of(context).textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w900,
                                  color: overdue
                                      ? const Color(0xFFEF4444)
                                      : gymDeepNavy,
                                ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Send WhatsApp reminder',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _sendWhatsAppReminder(
                          member,
                          overdue: overdue,
                          balanceMinor: balance,
                        ),
                        icon: const Icon(
                          Icons.chat_bubble_outline_rounded,
                          color: Color(0xFF10B981),
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 4),
                      FilledButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                PaymentFormPage(memberId: member['id'] as int),
                          ),
                        ).then(
                          (_) => ref.read(refreshProvider.notifier).state++,
                        ),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        icon: const Icon(Icons.payments_rounded, size: 16),
                        label: const Text('Receive Fee'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

int _balance(Map<String, Object?> m) => memberPendingBalance(m);

class PaymentsPage extends ConsumerStatefulWidget {
  const PaymentsPage({super.key});

  @override
  ConsumerState<PaymentsPage> createState() => _PaymentsPageState();
}

class _PaymentsPageState extends ConsumerState<PaymentsPage> {
  String selectedMode = 'All';
  String periodFilter =
      'this_month'; // 'this_month', 'last_month', 'custom', 'all'
  DateTimeRange? customRange;
  String searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  late Future<
    ({List<Map<String, Object?>> payments, List<Map<String, Object?>> members})
  >
  _dataFuture;

  @override
  void initState() {
    super.initState();
    _dataFuture = _loadData();
  }

  Future<
    ({List<Map<String, Object?>> payments, List<Map<String, Object?>> members})
  >
  _loadData() async {
    final payments = await ref.read(firestoreSyncProvider).paymentHistoryRows();
    final members = await ref.read(gymStoreProvider).members(filter: 'All');
    return (payments: payments, members: members);
  }

  void _reloadData() {
    if (!mounted) return;
    setState(() {
      _dataFuture = _loadData();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _editPayment(
    GymStore store,
    Map<String, Object?> payment,
  ) async {
    final formKey = GlobalKey<FormState>();
    final amountController = TextEditingController(
      text: ((payment['amount_minor'] as num).toInt() / 100).toStringAsFixed(0),
    );
    final referenceController = TextEditingController(
      text: payment['reference'] as String? ?? '',
    );
    final noteController = TextEditingController(
      text: payment['note'] as String? ?? '',
    );
    var mode = payment['mode'] as String? ?? 'Cash';
    final modes = <String>{
      'Cash',
      'UPI',
      'Card',
      'Bank transfer',
      'Other',
      mode,
    }.toList();
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('Edit payment'),
        content: SizedBox(
          width: 420,
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: amountController,
                  keyboardType: TextInputType.number,
                  maxLength: 8,
                  decoration: const InputDecoration(
                    labelText: 'Amount received (₹)',
                    prefixText: '₹ ',
                  ),
                  validator: (value) {
                    final amount = int.tryParse((value ?? '').trim());
                    return amount == null || amount < 1
                        ? 'Enter an amount of at least ₹1.'
                        : null;
                  },
                ),
                const SizedBox(height: 10),
                StatefulBuilder(
                  builder: (_, setModeState) => GymAnimatedDropdown<String>(
                    value: mode,
                    labelText: 'Payment method',
                    prefixIcon: Icons.payment_rounded,
                    items: modes
                        .map(
                          (item) => GymDropdownOption<String>(
                            value: item,
                            label: item,
                          ),
                        )
                        .toList(),
                    onChanged: (value) => setModeState(() {
                      mode = value ?? mode;
                    }),
                  ),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: referenceController,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Reference (optional)',
                  ),
                  validator: (value) => (value ?? '').length > 100
                      ? 'Reference must be 100 characters or fewer.'
                      : null,
                ),
                TextFormField(
                  controller: noteController,
                  maxLength: 250,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                  ),
                  validator: (value) => (value ?? '').length > 250
                      ? 'Note must be 250 characters or fewer.'
                      : null,
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Payment date and receipt number stay unchanged.',
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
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
            child: const Text('Save changes'),
          ),
        ],
      ),
    );
    try {
      if (save != true || !mounted) return;
      await store.updatePayment(
        paymentId: payment['id'] as int,
        amountMinor: int.parse(amountController.text.trim()) * 100,
        mode: mode,
        reference: referenceController.text,
        note: noteController.text,
      );
      ref.read(refreshProvider.notifier).state++;
      if (mounted) showMessage(context, 'Payment updated.');
    } catch (error) {
      if (mounted) showMessage(context, 'Could not update payment: $error');
    } finally {
      amountController.dispose();
      referenceController.dispose();
      noteController.dispose();
    }
  }

  bool _inDateRange(String paidAtRaw, DateTime start, DateTime end) {
    final dt = DateTime.tryParse(paidAtRaw);
    if (dt == null) return false;
    return !dt.isBefore(start) && !dt.isAfter(end);
  }

  String _formatDateTime(Object? raw) {
    final text = raw as String? ?? '';
    final dt = DateTime.tryParse(text);
    if (dt == null) return shortDate(raw);
    return DateFormat('d MMM y · h:mm a').format(dt.toLocal());
  }

  Future<void> _pickCustomRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange:
          customRange ??
          DateTimeRange(
            start: DateTime(now.year, now.month, 1),
            end: DateTime(now.year, now.month, now.day),
          ),
    );
    if (picked != null && mounted) {
      setState(() {
        customRange = picked;
        periodFilter = 'custom';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(gymStoreProvider);
    ref.watch(refreshProvider);
    ref.listen<int>(refreshProvider, (previous, next) {
      if (previous != next) _reloadData();
    });
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Payment history & receipts'),
        elevation: 0,
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const DuesPage(standalone: true),
              ),
            ).then((_) => _reloadData()),
            icon: const Icon(Icons.payments_outlined, size: 18),
            label: const Text('Collect fee'),
          ),
        ],
      ),
      body: FutureBuilder<({List<Map<String, Object?>> payments, List<Map<String, Object?>> members})>(
        future: _dataFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done &&
              !snapshot.hasData) {
            return const Center(child: GymPulseLoader());
          }
          if (snapshot.hasError && !snapshot.hasData) {
            return Center(
              child: Text('Payments unavailable: ${snapshot.error}'),
            );
          }

          final allRows =
              snapshot.data?.payments ?? const <Map<String, Object?>>[];
          final members =
              snapshot.data?.members ?? const <Map<String, Object?>>[];

          final memberDueMap = <int, int>{};
          var totalToCollect = 0;
          for (final m in members) {
            final id = (m['id'] as num?)?.toInt();
            final bal = _balance(m);
            if (id != null) memberDueMap[id] = bal;
            if (m['status'] == 'ACTIVE') {
              totalToCollect += bal;
            }
          }

          final now = DateTime.now();
          final today = now.toIso8601String().substring(0, 10);
          final thisMonthStart = DateTime(now.year, now.month, 1);
          final thisMonthEnd = DateTime(now.year, now.month + 1, 0, 23, 59, 59);
          final lastMonthStart = DateTime(now.year, now.month - 1, 1);
          final lastMonthEnd = DateTime(now.year, now.month, 0, 23, 59, 59);

          final collectedThisMonth = allRows
              .where(
                (r) => _inDateRange(
                  r['paid_at'] as String? ?? '',
                  thisMonthStart,
                  thisMonthEnd,
                ),
              )
              .fold<int>(
                0,
                (sum, row) =>
                    sum + ((row['amount_minor'] as num?)?.toInt() ?? 0),
              );

          final periodRows = allRows.where((r) {
            final paidAt = r['paid_at'] as String? ?? '';
            switch (periodFilter) {
              case 'this_month':
                return _inDateRange(paidAt, thisMonthStart, thisMonthEnd);
              case 'last_month':
                return _inDateRange(paidAt, lastMonthStart, lastMonthEnd);
              case 'custom':
                final range = customRange;
                if (range == null) return true;
                final start = DateTime(
                  range.start.year,
                  range.start.month,
                  range.start.day,
                );
                final end = DateTime(
                  range.end.year,
                  range.end.month,
                  range.end.day,
                  23,
                  59,
                  59,
                );
                return _inDateRange(paidAt, start, end);
              default:
                return true;
            }
          }).toList();

          final collectedSelectedPeriod = periodRows.fold<int>(
            0,
            (sum, row) => sum + ((row['amount_minor'] as num?)?.toInt() ?? 0),
          );

          final periodHeading = switch (periodFilter) {
            'this_month' => "THIS MONTH'S COLLECTION",
            'last_month' => "LAST MONTH'S COLLECTION",
            'custom' when customRange != null =>
              '${DateFormat('d MMM').format(customRange!.start).toUpperCase()} – ${DateFormat('d MMM').format(customRange!.end).toUpperCase()}',
            _ => 'ALL-TIME COLLECTION',
          };

          // Modes available
          final modes = <String>{'All'};
          for (final r in allRows) {
            final m = r['mode'] as String? ?? '';
            if (m.isNotEmpty) modes.add(m);
          }

          // Filter rows by mode & search
          final q = searchQuery.trim().toLowerCase();
          final filteredRows = periodRows.where((r) {
            if (selectedMode != 'All' && r['mode'] != selectedMode) {
              return false;
            }
            if (q.isNotEmpty) {
              final memberName = (r['member_name'] as String? ?? '')
                  .toLowerCase();
              final receipt = (r['receipt_no'] as String? ?? '').toLowerCase();
              final phone = (r['member_phone'] as String? ?? '').toLowerCase();
              final code = (r['member_code'] as String? ?? '').toLowerCase();
              final note = (r['note'] as String? ?? '').toLowerCase();
              final mode = (r['mode'] as String? ?? '').toLowerCase();
              return memberName.contains(q) ||
                  receipt.contains(q) ||
                  phone.contains(q) ||
                  code.contains(q) ||
                  note.contains(q) ||
                  mode.contains(q);
            }
            return true;
          }).toList();

          return CustomScrollView(
            slivers: [
              // Statistics Overview Card
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                  child: Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [gymAccent, gymNavAccent],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: [
                        BoxShadow(
                          color: gymAccent.withValues(alpha: .26),
                          blurRadius: 16,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: .2),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: const Icon(
                                Icons.account_balance_wallet_rounded,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    periodHeading,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: Colors.white.withValues(
                                            alpha: .85,
                                          ),
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.0,
                                        ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    inr(collectedSelectedPeriod),
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineSmall
                                        ?.copyWith(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w900,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: .2),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                '${filteredRows.length} receipts',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: .16),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: .22),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Collected this month',
                                      style: TextStyle(
                                        color: Colors.white.withValues(
                                          alpha: .85,
                                        ),
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      inr(collectedThisMonth),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: .16),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: .22),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Have to collect',
                                      style: TextStyle(
                                        color: Colors.white.withValues(
                                          alpha: .85,
                                        ),
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      inr(totalToCollect),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Search Bar
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: 'Search by member, phone, receipt # or note',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      suffixIcon: searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded, size: 18),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => searchQuery = '');
                              },
                            )
                          : null,
                    ),
                    onChanged: (v) => setState(() => searchQuery = v),
                  ),
                ),
              ),

              // Calendar / Period Filter Chips
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 46,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          showCheckmark: false,
                          label: const Text('This month'),
                          selected: periodFilter == 'this_month',
                          onSelected: (_) =>
                              setState(() => periodFilter = 'this_month'),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          showCheckmark: false,
                          label: const Text('Last month'),
                          selected: periodFilter == 'last_month',
                          onSelected: (_) =>
                              setState(() => periodFilter = 'last_month'),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          showCheckmark: false,
                          avatar: const Icon(
                            Icons.calendar_month_rounded,
                            size: 16,
                          ),
                          label: Text(
                            periodFilter == 'custom' && customRange != null
                                ? '${DateFormat('d MMM').format(customRange!.start)} – ${DateFormat('d MMM').format(customRange!.end)}'
                                : 'Custom',
                          ),
                          selected: periodFilter == 'custom',
                          onSelected: (_) => _pickCustomRange(),
                        ),
                      ),
                      ChoiceChip(
                        showCheckmark: false,
                        label: const Text('All time'),
                        selected: periodFilter == 'all',
                        onSelected: (_) => setState(() => periodFilter = 'all'),
                      ),
                    ],
                  ),
                ),
              ),

              // Mode Filter Chips
              if (modes.length > 2)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 44,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: modes.map((m) {
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            showCheckmark: false,
                            label: Text(m),
                            selected: selectedMode == m,
                            onSelected: (_) => setState(() => selectedMode = m),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),

              // List of Receipts
              if (filteredRows.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.receipt_long_rounded,
                            size: 52,
                            color: Theme.of(
                              context,
                            ).colorScheme.primary.withValues(alpha: .6),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            allRows.isEmpty
                                ? 'No payments yet'
                                : 'No matching payments',
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            allRows.isEmpty
                                ? 'Receipts will appear here when a payment is recorded.'
                                : 'Try clearing your search query or filters.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  sliver: SliverList.builder(
                    itemCount: filteredRows.length,
                    itemBuilder: (context, index) {
                      final payment = filteredRows[index];
                      final amount = inr(payment['amount_minor']);
                      final receipt = '${payment['receipt_no']}';
                      final mode = '${payment['mode']}';
                      final note = (payment['note'] as String? ?? '').trim();
                      final memberId = (payment['member_id'] as num?)?.toInt();
                      final dueBalance = memberId == null
                          ? 0
                          : (memberDueMap[memberId] ?? 0);
                      final isToday = (payment['paid_at'] as String? ?? '')
                          .startsWith(today);
                      final accentColor = isToday
                          ? const Color(0xFF10B981)
                          : gymAccent;

                      return Container(
                        margin: const EdgeInsets.symmetric(vertical: 6),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF151E2D)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: isDark
                                ? const Color(0xFF293950)
                                : const Color(0xFFDCE6F5),
                            width: 1,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: () async {
                            final gym =
                                (await store.gymProfile())['name'] as String;
                            await ReportService.receipt(
                              store.db,
                              payment['id'] as int,
                              gym,
                            );
                          },
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border(
                                left: BorderSide(color: accentColor, width: 4),
                              ),
                            ),
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: 42,
                                      height: 42,
                                      decoration: BoxDecoration(
                                        color: accentColor.withValues(
                                          alpha: .12,
                                        ),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        Icons.receipt_long_rounded,
                                        color: accentColor,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${payment['member_name']}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w800,
                                                ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '$receipt · ${_formatDateTime(payment['paid_at'])}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall
                                                ?.copyWith(
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                          ),
                                          const SizedBox(height: 6),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: _modeColor(
                                                    mode,
                                                  ).withValues(alpha: .14),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  mode,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    color: _modeColor(mode),
                                                  ),
                                                ),
                                              ),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color:
                                                      (dueBalance > 0
                                                              ? const Color(
                                                                  0xFFF59E0B,
                                                                )
                                                              : const Color(
                                                                  0xFF10B981,
                                                                ))
                                                          .withValues(
                                                            alpha: .14,
                                                          ),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  dueBalance > 0
                                                      ? 'Due: ${inr(dueBalance)}'
                                                      : 'Settled',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    color: dueBalance > 0
                                                        ? const Color(
                                                            0xFFD97706,
                                                          )
                                                        : const Color(
                                                            0xFF10B981,
                                                          ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          '-$amount',
                                          textAlign: TextAlign.end,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                color: const Color(0xFF10B981),
                                                fontWeight: FontWeight.w900,
                                              ),
                                        ),
                                        const SizedBox(height: 4),
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                              tooltip: 'Edit payment',
                                              visualDensity:
                                                  VisualDensity.compact,
                                              padding: EdgeInsets.zero,
                                              constraints:
                                                  const BoxConstraints.tightFor(
                                                    width: 34,
                                                    height: 34,
                                                  ),
                                              onPressed: () =>
                                                  _editPayment(store, payment),
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 18,
                                              ),
                                            ),
                                            IconButton(
                                              tooltip:
                                                  'Share invoice to WhatsApp',
                                              visualDensity:
                                                  VisualDensity.compact,
                                              padding: EdgeInsets.zero,
                                              constraints:
                                                  const BoxConstraints.tightFor(
                                                    width: 34,
                                                    height: 34,
                                                  ),
                                              onPressed: () async {
                                                try {
                                                  final gym =
                                                      (await store
                                                              .gymProfile())['name']
                                                          as String? ??
                                                      'GymPulse';
                                                  await ReportService.receipt(
                                                    store.db,
                                                    payment['id'] as int,
                                                    gym,
                                                    shareViaWhatsApp: true,
                                                  );
                                                } catch (error) {
                                                  if (context.mounted) {
                                                    showMessage(
                                                      context,
                                                      error.toString(),
                                                    );
                                                  }
                                                }
                                              },
                                              icon: const Icon(
                                                Icons
                                                    .chat_bubble_outline_rounded,
                                                size: 18,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                if (note.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? const Color(0xFF1E293B)
                                          : const Color(0xFFF4F7FC),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Icon(
                                          Icons.sticky_note_2_outlined,
                                          size: 14,
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            note,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall
                                                ?.copyWith(
                                                  color: Theme.of(
                                                    context,
                                                  ).colorScheme.onSurface,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Color _modeColor(String mode) {
    return switch (mode.toLowerCase()) {
      'upi' => const Color(0xFF0D9488),
      'card' => const Color(0xFF8B5CF6),
      'cash' => const Color(0xFF10B981),
      _ => gymAccent,
    };
  }
}

class PaymentFormPage extends ConsumerStatefulWidget {
  const PaymentFormPage({required this.memberId, super.key});

  final int memberId;

  @override
  ConsumerState<PaymentFormPage> createState() => _PaymentFormPageState();
}

class _PaymentFormPageState extends ConsumerState<PaymentFormPage> {
  final form = GlobalKey<FormState>();
  final amount = TextEditingController();
  final note = TextEditingController();
  String mode = 'Cash';
  bool busy = false;

  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(gymStoreProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Receive payment')),
      body: FutureBuilder<Map<String, Object?>?>(
        future: store.member(widget.memberId),
        builder: (context, s) {
          final m = s.data;
          if (m == null) return const Center(child: GymPulseLoader());
          final total = membershipCycleTotalMinor(m);
          final balance = _balance(m);
          final maxAllowedRupees = (balance / 100).ceil();

          // Prefill with exact pending balance if empty
          if (amount.text.isEmpty && maxAllowedRupees > 0) {
            amount.text = '$maxAllowedRupees';
          }

          return Form(
            key: form,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                GymCard(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m['name'] as String,
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${m['plan_name']} · Renewal due ${shortDate(m['due_date'])}',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                        const Divider(height: 20),
                        Row(
                          children: [
                            Text(
                              'Plan fee: ${inr(total)}',
                              style: TextStyle(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const Spacer(),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    (balance > 0
                                            ? const Color(0xFFEF4444)
                                            : const Color(0xFF10B981))
                                        .withValues(alpha: .14),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                balance > 0
                                    ? 'Balance: ${inr(balance)}'
                                    : 'Fully paid',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: balance > 0
                                      ? const Color(0xFFEF4444)
                                      : const Color(0xFF10B981),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                TextFormField(
                  controller: amount,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Amount received (₹)',
                    prefixText: '₹ ',
                    helperText: maxAllowedRupees > 0
                        ? 'Maximum fee payable: ₹$maxAllowedRupees'
                        : 'No pending dues for this cycle',
                  ),
                  validator: (v) {
                    if (balance <= 0) {
                      return 'This membership cycle is already fully paid.';
                    }
                    final n = int.tryParse((v ?? '').trim());
                    if (n == null || n < 1) {
                      return 'Enter an amount of at least ₹1.';
                    }
                    if (n > maxAllowedRupees) {
                      return 'Amount cannot exceed the pending fee of ₹$maxAllowedRupees.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                GymAnimatedDropdown<String>(
                  value: mode,
                  labelText: 'Payment method',
                  prefixIcon: Icons.payment_rounded,
                  items: ['Cash', 'UPI', 'Card', 'Bank transfer', 'Other']
                      .map((e) => GymDropdownOption<String>(value: e, label: e))
                      .toList(),
                  onChanged: (v) => setState(() => mode = v ?? 'Cash'),
                ),
                if (mode == 'UPI') ...[
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () => showGymUpiQrDialog(
                      context,
                      store,
                      amountRupees: int.tryParse(amount.text.trim()),
                    ),
                    icon: const Icon(Icons.qr_code_2_rounded),
                    label: const Text('Open Gym UPI QR'),
                  ),
                ],
                const SizedBox(height: 12),
                TextFormField(
                  controller: note,
                  maxLength: 250,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                  ),
                  validator: (value) => (value ?? '').length > 250
                      ? 'Note must be 250 characters or fewer.'
                      : null,
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: (busy || balance <= 0)
                      ? null
                      : () async {
                          if (!form.currentState!.validate()) return;
                          final entered = int.parse(amount.text.trim());
                          if (entered > maxAllowedRupees) {
                            showMessage(
                              context,
                              'Amount cannot exceed pending fee of ₹$maxAllowedRupees.',
                            );
                            return;
                          }
                          setState(() => busy = true);
                          try {
                            final receipt = await store.recordPayment(
                              memberId: widget.memberId,
                              amountMinor: entered * 100,
                              mode: mode,
                              note: note.text,
                            );
                            await ref.read(reminderProvider).rebuildSchedule();
                            ref.read(refreshProvider.notifier).state++;
                            if (context.mounted) {
                              showMessage(context, 'Payment saved · $receipt');
                              Navigator.pop(context);
                            }
                          } catch (e) {
                            if (context.mounted)
                              showMessage(
                                context,
                                'Could not save payment: $e',
                              );
                          } finally {
                            if (mounted) setState(() => busy = false);
                          }
                        },
                  child: Text(busy ? 'Saving…' : 'Save payment'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
