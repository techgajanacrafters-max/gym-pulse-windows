import 'dart:convert';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/theme.dart';
import '../core/branding.dart';
import '../data/gym_store.dart';
import '../services/firebase_account_service.dart';
import 'subscription_packages_page.dart';
import '../services/report_service.dart';
import '../services/qr_attendance_service.dart';
import '../services/sound_feedback.dart';
import '../services/r2_asset_service.dart';
import '../services/firebase_callable.dart';
import '../widgets/member_avatar.dart';
import '../main.dart'
    show
        firestoreSyncProvider,
        reminderProvider,
        saveThemeMode,
        showMessage,
        themeModeProvider;
import 'member_pages.dart' show inr, shortDate;
import 'payment_pages.dart';
import 'uiverse_controls.dart';
import 'refresh_action.dart';

Future<void> _saveMemberQrImage(
  BuildContext context, {
  required String payload,
  required String memberCode,
}) async {
  try {
    final qrPainter = QrPainter(
      data: payload,
      version: QrVersions.auto,
      gapless: false,
      color: Colors.black,
      emptyColor: Colors.white,
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const canvasSize = 1024.0;
    const padding = 80.0;
    const qrSize = canvasSize - (padding * 2);

    // Draw solid white quiet-zone background so MLKit and all scanners detect it
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, canvasSize, canvasSize),
      Paint()..color = Colors.white,
    );
    canvas.save();
    canvas.translate(padding, padding);
    qrPainter.paint(canvas, const Size(qrSize, qrSize));
    canvas.restore();

    final picture = recorder.endRecording();
    final img = await picture.toImage(canvasSize.toInt(), canvasSize.toInt());
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) throw StateError('Could not generate the QR image.');
    final saved = await FilePicker.saveFile(
      fileName: 'gympulse-$memberCode-qr.png',
      bytes: byteData.buffer.asUint8List(),
      mimeType: 'image/png',
      dialogTitle: 'Save member QR image',
    );
    if (saved != null && context.mounted) {
      showMessage(context, 'QR image saved.');
    }
  } catch (error) {
    if (context.mounted)
      showMessage(context, 'Could not save QR image: $error');
  }
}

class MemberFormPage extends ConsumerStatefulWidget {
  const MemberFormPage({this.member, super.key});
  final Map<String, Object?>? member;
  @override
  ConsumerState<MemberFormPage> createState() => _MemberFormPageState();
}

class _MemberFormPageState extends ConsumerState<MemberFormPage> {
  final form = GlobalKey<FormState>();
  late final Future<List<Map<String, Object?>>> _plansFuture;
  late final Future<int> _totalMembersFuture;
  late final memberIdController = TextEditingController(
    text: (widget.member?['member_code'] as String?) ?? '',
  );
  late final admissionFeeController = TextEditingController(
    text: widget.member == null
        ? ''
        : '${(((widget.member?['admission_minor'] as int? ?? 0) < 0 ? 0 : (widget.member?['admission_minor'] as int? ?? 0)) / 100).round()}',
  );
  late final discountController = TextEditingController(
    text: widget.member == null
        ? ''
        : '${(((widget.member?['discount_minor'] as int? ?? 0)) / 100).round()}',
  );
  late final advanceAmount = TextEditingController();
  late final name = TextEditingController(
    text: (widget.member?['name'] as String?) ?? '',
  );
  late final phone = TextEditingController(
    text: (widget.member?['phone'] as String?) ?? '',
  );
  late final email = TextEditingController(
    text: (widget.member?['email'] as String?) ?? '',
  );
  late final address = TextEditingController(
    text: (widget.member?['address'] as String?) ?? '',
  );
  late final emergencyName = TextEditingController(
    text: (widget.member?['emergency_name'] as String?) ?? '',
  );
  late final emergencyPhone = TextEditingController(
    text: (widget.member?['emergency_phone'] as String?) ?? '',
  );
  late final health = TextEditingController(
    text: (widget.member?['health_notes'] as String?) ?? '',
  );
  String memberType = 'New';
  String _memberCodePrefix = 'GYM';
  int _nextAdmissionNo = 1;
  int _defaultAdmissionFee = 0;
  String gender = '';
  String trainingSession = 'Full day';
  late Future<Map<String, String>> _trainingSessionLabelsFuture;
  DateTime? dob;
  int? plan;
  Uint8List? _photoBytes;
  String _photoReference = '';
  bool _photoChanged = false;
  DateTime join = DateTime.now(),
      due = DateTime.now().add(const Duration(days: 30));
  bool saving = false;

  @override
  void initState() {
    super.initState();
    final store = ref.read(gymStoreProvider);
    _plansFuture = store.plans(enabledOnly: widget.member == null);
    _trainingSessionLabelsFuture = store.trainingSessionLabels();
    _totalMembersFuture = store.totalMemberCount();
    _photoReference = widget.member?['photo_url'] as String? ?? '';
    if (_photoReference.isNotEmpty) _loadMemberPhoto(_photoReference);
    if (widget.member == null) {
      _loadNewMemberDefaults(store);
    }
  }

  Future<void> _loadNewMemberDefaults(GymStore store) async {
    final prefix = await store.memberCodePrefix();
    final nextNo = await store.nextAdmissionNumber();
    final fee = await store.defaultAdmissionFeeRupees();
    if (!mounted) return;
    setState(() {
      final previousPrefix = '$_memberCodePrefix-';
      _memberCodePrefix = prefix;
      _nextAdmissionNo = nextNo;
      _defaultAdmissionFee = fee;
      if (memberType == 'New') {
        memberIdController.text = '$prefix-$nextNo';
      } else if (memberIdController.text.trim() == previousPrefix) {
        memberIdController.text = '$prefix-';
      }
      if (memberType == 'New' && admissionFeeController.text.trim().isEmpty) {
        admissionFeeController.text = '$fee';
      }
    });
  }

  Future<void> _loadMemberPhoto(String reference) async {
    try {
      final bytes = await R2AssetService().loadImage(reference);
      if (mounted && !_photoChanged) setState(() => _photoBytes = bytes);
    } catch (error) {
      debugPrint('GymPulse could not load the member photo: $error');
    }
  }

  Future<void> _chooseMemberPhoto(ImageSource source) async {
    try {
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 82,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        _photoBytes = bytes;
        _photoChanged = true;
      });
    } catch (error) {
      if (mounted) showMessage(context, 'Could not open image source: $error');
    }
  }

  void _removeMemberPhoto() {
    setState(() {
      _photoBytes = null;
      _photoChanged = true;
    });
  }

  @override
  void dispose() {
    for (final c in [
      memberIdController,
      admissionFeeController,
      discountController,
      advanceAmount,
      name,
      phone,
      email,
      address,
      emergencyName,
      emergencyPhone,
      health,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(refreshProvider, (_, _) {
      setState(() {
        _trainingSessionLabelsFuture = ref
            .read(gymStoreProvider)
            .trainingSessionLabels();
      });
    });
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Text(widget.member == null ? 'Add member' : 'Edit member'),
        actions: const [GymPulseRefreshAction()],
      ),
      body: FutureBuilder<List<Map<String, Object?>>>(
        future: _plansFuture,
        builder: (context, s) {
          if (s.connectionState == ConnectionState.waiting && !s.hasData) {
            return const Center(child: GymPulseLoader());
          }
          if (s.hasError && !s.hasData) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Membership plans could not be loaded. Please return to Settings and try again.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
            );
          }
          // Deduplicate plans by id — guards against duplicate rows in DB.
          final _seenIds = <int>{};
          final plans = (s.data ?? [])
              .where((row) => _seenIds.add(row['id'] as int))
              .toList();
          if (plans.isNotEmpty && plan == null && widget.member != null) {
            final memberPlanId = widget.member?['plan_id'] as int?;
            final hasMemberPlan =
                memberPlanId != null &&
                plans.any((row) => row['id'] == memberPlanId);
            plan = hasMemberPlan ? memberPlanId : (plans.first['id'] as int);
            join = DateTime.parse(widget.member!['join_date'] as String);
            due = DateTime.parse(widget.member!['due_date'] as String);
            gender = widget.member!['gender'] as String? ?? '';
            trainingSession =
                widget.member!['training_session'] as String? ?? 'Full day';
            final dobText = widget.member!['dob'] as String? ?? '';
            dob = dobText.isEmpty ? null : DateTime.tryParse(dobText);
          }
          final dark = Theme.of(context).brightness == Brightness.dark;
          final fieldTheme = Theme.of(context).copyWith(
            textTheme: Theme.of(context).textTheme.apply(
              bodyColor: dark ? Colors.white : Colors.black,
              displayColor: dark ? Colors.white : Colors.black,
            ),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: dark ? const Color(0xFF211E25) : Colors.white,
              labelStyle: TextStyle(
                color: dark ? const Color(0xFFCBD5E1) : Colors.black,
                fontWeight: FontWeight.w500,
              ),
              prefixIconColor: dark ? const Color(0xFF94A3B8) : Colors.black87,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: dark ? const Color(0xFF475569) : Colors.black,
                  width: 1.2,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: gymAccent, width: 1.8),
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: dark ? const Color(0xFF475569) : Colors.black,
                ),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 16,
              ),
            ),
          );
          final selectedPlanRow = (plans.isEmpty || plan == null)
              ? null
              : plans.cast<Map<String, Object?>?>().firstWhere(
                  (row) => row?['id'] == plan,
                  orElse: () => null,
                );
          final planPriceRupees = selectedPlanRow == null
              ? 0
              : ((selectedPlanRow['price_minor'] as int? ?? 0) / 100).round();
          final appliedAdmissionFee =
              int.tryParse(admissionFeeController.text.trim()) ?? 0;
          final appliedDiscount =
              int.tryParse(discountController.text.trim()) ?? 0;
          final totalWithAdmission =
              ((planPriceRupees + appliedAdmissionFee) - appliedDiscount).clamp(
                0,
                100000000,
              );

          return Theme(
            data: fieldTheme,
            child: Form(
              key: form,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (widget.member == null) ...[
                    FutureBuilder<int>(
                      future: _totalMembersFuture,
                      builder: (context, snapshot) =>
                          _MemberStrengthHero(total: snapshot.data ?? 0),
                    ),
                    const SizedBox(height: 16),
                  ],
                  _MemberFormSection(
                    title: 'Member photo',
                    subtitle: 'Add a photo from your gallery or take one now.',
                    icon: Icons.account_circle_outlined,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 38,
                            backgroundColor: Theme.of(
                              context,
                            ).colorScheme.primaryContainer,
                            backgroundImage: _photoBytes == null
                                ? null
                                : MemoryImage(_photoBytes!),
                            child: _photoBytes == null
                                ? Text(
                                    name.text.trim().isEmpty
                                        ? '?'
                                        : name.text.trim()[0].toUpperCase(),
                                    style: const TextStyle(
                                      color: gymAccent,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 24,
                                    ),
                                  )
                                : null,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: saving
                                      ? null
                                      : () => _chooseMemberPhoto(
                                          ImageSource.gallery,
                                        ),
                                  icon: const Icon(Icons.upload_rounded),
                                  label: const Text('Upload image'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: saving
                                      ? null
                                      : () => _chooseMemberPhoto(
                                          ImageSource.camera,
                                        ),
                                  icon: const Icon(Icons.camera_alt_outlined),
                                  label: const Text('Camera'),
                                ),
                                if (_photoBytes != null ||
                                    _photoReference.isNotEmpty)
                                  TextButton.icon(
                                    onPressed: saving
                                        ? null
                                        : _removeMemberPhoto,
                                    icon: const Icon(Icons.delete_outline),
                                    label: const Text('Remove'),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _MemberFormSection(
                    title: 'Member ID & Type',
                    subtitle: 'Choose New or Old member and set the ID.',
                    icon: Icons.badge_outlined,
                    children: [
                      if (widget.member == null) ...[
                        GymAnimatedDropdown<String>(
                          value: memberType,
                          labelText: 'Member type *',
                          prefixIcon: Icons.person_add_alt_1_outlined,
                          items: const [
                            GymDropdownOption(
                              value: 'New',
                              label: 'New member',
                            ),
                            GymDropdownOption(
                              value: 'Old',
                              label: 'Old member',
                            ),
                          ],
                          onChanged: (value) {
                            if (value == null) return;
                            setState(() {
                              memberType = value;
                              if (value == 'New') {
                                memberIdController.text =
                                    '$_memberCodePrefix-$_nextAdmissionNo';
                                admissionFeeController.text =
                                    '$_defaultAdmissionFee';
                              } else {
                                memberIdController.text = '$_memberCodePrefix-';
                                admissionFeeController.text = '0';
                              }
                            });
                          },
                        ),
                        const SizedBox(height: 12),
                      ],
                      TextFormField(
                        controller: memberIdController,
                        readOnly: false,
                        maxLength: 24,
                        style: TextStyle(
                          color: dark ? Colors.white : Colors.black,
                          fontWeight: FontWeight.w700,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Member ID / Admission No *',
                          hintText: 'Enter member ID',
                          prefixIcon: const Icon(Icons.tag_rounded),
                        ),
                        validator: (v) {
                          final id = (v ?? '').trim();
                          if (id.isEmpty) return 'Enter a member ID.';
                          if (widget.member == null &&
                              memberType == 'Old' &&
                              id == '$_memberCodePrefix-') {
                            return 'Enter the existing member ID.';
                          }
                          return null;
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _MemberFormSection(
                    title: 'Personal details',
                    subtitle: 'The member’s name and contact information.',
                    icon: Icons.person_outline_rounded,
                    children: [
                      TextFormField(
                        controller: name,
                        maxLength: 100,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Full name *',
                          prefixIcon: Icon(Icons.badge_outlined),
                        ),
                        validator: (v) => (v ?? '').trim().length < 3
                            ? 'Enter at least 3 characters.'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: phone,
                        maxLength: 10,
                        keyboardType: TextInputType.phone,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Phone number *',
                          prefixIcon: Icon(Icons.phone_outlined),
                        ),
                        validator: (v) {
                          final value = (v ?? '').trim();
                          final digits = value.replaceAll(RegExp(r'\D'), '');
                          return RegExp(r'^\+?[0-9 ()-]+$').hasMatch(value) &&
                                  digits.length >= 7 &&
                                  digits.length <= 10
                              ? null
                              : 'Enter a valid phone number with 7–10 digits.';
                        },
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: email,
                        maxLength: 254,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Email (optional)',
                          prefixIcon: Icon(Icons.mail_outline_rounded),
                        ),
                        validator: (v) =>
                            (v == null ||
                                v.trim().isEmpty ||
                                RegExp(
                                  r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                                ).hasMatch(v.trim()))
                            ? null
                            : 'Enter a valid email.',
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _MemberFormSection(
                    title: 'Membership',
                    icon: Icons.card_membership_outlined,
                    children: [
                      if (plans.isNotEmpty) ...[
                        GymAnimatedDropdown<int>(
                          value: plans.any((row) => row['id'] == plan)
                              ? plan
                              : null,
                          hintText: 'Select membership plan',
                          labelText: 'Membership plan *',
                          prefixIcon: Icons.loyalty_outlined,
                          items: plans
                              .map(
                                (x) => GymDropdownOption<int>(
                                  value: x['id'] as int,
                                  label:
                                      '${x['name']} · ${inr(x['price_minor'])}',
                                ),
                              )
                              .toList(),
                          onChanged: (v) => setState(() {
                            plan = v;
                            if (v != null) due = _dueForPlan(plans, v, join);
                          }),
                          validator: (v) =>
                              v == null ? 'Choose a membership plan.' : null,
                        ),
                        const SizedBox(height: 12),
                        if (memberType == 'New') ...[
                          TextFormField(
                            controller: admissionFeeController,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            style: TextStyle(
                              color: dark ? Colors.white : Colors.black,
                            ),
                            decoration: InputDecoration(
                              labelText: 'Admission fee (₹) (optional)',
                              hintText: '0',
                              prefixIcon: const Icon(
                                Icons.app_registration_rounded,
                              ),
                              helperText:
                                  'Charged once for first-time members only.',
                              helperStyle: TextStyle(
                                color: dark ? Colors.white70 : Colors.black54,
                                fontSize: 11,
                              ),
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextFormField(
                          controller: discountController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          style: TextStyle(
                            color: dark ? Colors.white : Colors.black,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Discount amount (₹) (optional)',
                            prefixText: '₹ ',
                            prefixIcon: Icon(Icons.sell_outlined),
                          ),
                          onChanged: (_) => setState(() {}),
                          validator: (v) {
                            final trimmed = (v ?? '').trim();
                            if (trimmed.isEmpty) return null;
                            final n = int.tryParse(trimmed);
                            if (n == null || n < 0) return 'Enter 0 or more.';
                            final base = planPriceRupees + appliedAdmissionFee;
                            if (n > base) {
                              return 'Discount cannot exceed total fee (₹$base).';
                            }
                            return null;
                          },
                        ),
                        if (widget.member == null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: dark
                                  ? const Color(0xFF1E293B)
                                  : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: dark
                                    ? const Color(0xFF334155)
                                    : Colors.black26,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('Plan fee'),
                                    Text(
                                      '₹$planPriceRupees',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                                if (appliedAdmissionFee > 0) ...[
                                  const SizedBox(height: 4),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      const Text('Admission fee (New)'),
                                      Text(
                                        '₹$appliedAdmissionFee',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                                if (appliedDiscount > 0) ...[
                                  const SizedBox(height: 4),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      const Text('Discount'),
                                      Text(
                                        '-₹$appliedDiscount',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF10B981),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                                const Divider(height: 14),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text(
                                      'Total payable',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    Text(
                                      '₹$totalWithAdmission',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: gymAccent,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: advanceAmount,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            style: TextStyle(
                              color: dark ? Colors.white : Colors.black,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Advance amount (₹) (optional)',
                              prefixText: '₹ ',
                              prefixIcon: Icon(Icons.payments_outlined),
                            ),
                            validator: (v) {
                              final trimmed = (v ?? '').trim();
                              if (trimmed.isEmpty) return null;
                              final n = int.tryParse(trimmed);
                              if (n == null || n < 0) return 'Enter 0 or more.';
                              return null;
                            },
                          ),
                        ],
                      ] else
                        const ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.info_outline_rounded),
                          title: Text('No membership plans available'),
                          subtitle: Text(
                            'Create a plan in Settings before adding a member.',
                          ),
                        ),
                      const SizedBox(height: 12),
                      FutureBuilder<Map<String, String>>(
                        future: _trainingSessionLabelsFuture,
                        builder: (context, sessionSnapshot) {
                          final labels =
                              sessionSnapshot.data ??
                              GymStore.defaultTrainingSessionLabels;
                          if (!labels.containsKey(trainingSession)) {
                            trainingSession = 'Full day';
                          }
                          return GymAnimatedDropdown<String>(
                            value: trainingSession,
                            labelText: 'Training session',
                            prefixIcon: Icons.schedule_rounded,
                            items: labels.entries
                                .map(
                                  (entry) => GymDropdownOption(
                                    value: entry.key,
                                    label: entry.value,
                                  ),
                                )
                                .toList(),
                            onChanged: (value) => setState(() {
                              trainingSession = value ?? 'Full day';
                            }),
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final joinDate = _dateField(
                            context,
                            'Join date',
                            join,
                            (v) => setState(() {
                              join = v;
                              if (plan != null) {
                                if (plan != null) {
                                  due = _dueForPlan(plans, plan!, join);
                                }
                              }
                            }),
                          );
                          final dueDate = _dateField(
                            context,
                            'Due date',
                            due,
                            (v) => setState(() => due = v),
                          );
                          if (constraints.maxWidth < 360) {
                            return Column(
                              children: [
                                joinDate,
                                const SizedBox(height: 10),
                                dueDate,
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(child: joinDate),
                              const SizedBox(width: 10),
                              Expanded(child: dueDate),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _MemberFormSection(
                    title: 'Address',
                    subtitle: 'A valid address is required for every member.',
                    icon: Icons.location_on_outlined,
                    children: [
                      TextFormField(
                        controller: address,
                        maxLength: 300,
                        maxLines: 3,
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Home address *',
                          alignLabelWithHint: true,
                          prefixIcon: Icon(Icons.home_outlined),
                        ),
                        validator: (v) {
                          final value = (v ?? '').trim();
                          if (value.isEmpty) return 'Enter the member address.';
                          if (value.length > 300) {
                            return 'Address must be 300 characters or fewer.';
                          }
                          return null;
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  GymCard(
                    margin: EdgeInsets.zero,
                    child: ExpansionTile(
                      maintainState: true,
                      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      leading: const CircleAvatar(
                        backgroundColor: gymLimeSoft,
                        child: Icon(
                          Icons.health_and_safety_outlined,
                          color: gymNight,
                        ),
                      ),
                      title: const Text(
                        'Additional details',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: const Text(
                        'Gender, birth date and emergency contact',
                      ),
                      initiallyExpanded: widget.member != null,
                      children: [
                        GymAnimatedDropdown<String>(
                          value: gender.isEmpty ? null : gender,
                          labelText: 'Gender (optional)',
                          hintText: 'Select gender',
                          prefixIcon: Icons.wc_outlined,
                          items:
                              [
                                    'Female',
                                    'Male',
                                    'Non-binary',
                                    'Prefer not to say',
                                  ]
                                  .map(
                                    (value) => GymDropdownOption(
                                      value: value,
                                      label: value,
                                    ),
                                  )
                                  .toList(),
                          onChanged: (value) =>
                              setState(() => gender = value ?? ''),
                        ),
                        const SizedBox(height: 12),
                        _dateField(
                          context,
                          'Date of birth (optional)',
                          dob ?? DateTime(2000),
                          (value) => setState(() => dob = value),
                          placeholder: dob == null ? 'Not set' : null,
                          firstDate: DateTime(1900),
                          lastDate: DateTime.now(),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: emergencyName,
                          maxLength: 100,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Emergency contact name',
                            prefixIcon: Icon(Icons.contact_emergency_outlined),
                          ),
                          validator: (v) {
                            final value = (v ?? '').trim();
                            if (value.isEmpty &&
                                emergencyPhone.text.trim().isNotEmpty) {
                              return 'Enter the emergency contact name.';
                            }
                            if (value.isNotEmpty && value.length < 2) {
                              return 'Enter at least 2 characters.';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: emergencyPhone,
                          maxLength: 20,
                          keyboardType: TextInputType.phone,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Emergency contact phone',
                            prefixIcon: Icon(Icons.phone_in_talk_outlined),
                          ),
                          validator: (v) {
                            final value = (v ?? '').trim();
                            if (value.isEmpty &&
                                emergencyName.text.trim().isNotEmpty) {
                              return 'Enter the emergency contact phone.';
                            }
                            if (value.isEmpty) return null;
                            final digits = value.replaceAll(RegExp(r'\D'), '');
                            return RegExp(r'^\+?[0-9 ()-]+$').hasMatch(value) &&
                                    digits.length >= 7 &&
                                    digits.length <= 15
                                ? null
                                : 'Enter a valid phone number with 7–15 digits.';
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: health,
                          maxLength: 500,
                          maxLines: 3,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            labelText: 'Health notes (optional)',
                            alignLabelWithHint: true,
                            prefixIcon: Icon(Icons.notes_rounded),
                          ),
                          validator: (v) => (v ?? '').length > 500
                              ? 'Health notes must be 500 characters or fewer.'
                              : null,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          );
        },
      ),
      bottomNavigationBar: FutureBuilder<List<Map<String, Object?>>>(
        future: _plansFuture,
        builder: (context, planSnapshot) {
          final canSave =
              planSnapshot.connectionState == ConnectionState.done &&
              !planSnapshot.hasError &&
              planSnapshot.data?.isNotEmpty == true;
          return SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(
                  top: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
              ),
              child: SizedBox(
                height: 54,
                child: FilledButton.icon(
                  onPressed: saving || !canSave ? null : _saveMember,
                  icon: saving
                      ? const SizedBox(
                          width: 19,
                          height: 19,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_rounded),
                  label: Text(
                    saving
                        ? 'Saving member…'
                        : !canSave
                        ? planSnapshot.hasError
                              ? 'Plans unavailable'
                              : 'No membership plans'
                        : widget.member == null
                        ? 'Save member'
                        : 'Save changes',
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _saveMember() async {
    final currentForm = form.currentState;
    if (currentForm == null || !currentForm.validate()) {
      if (mounted) {
        showMessage(
          context,
          'Please fill in all required fields marked with *.',
        );
      }
      return;
    }
    final plans = await _plansFuture;
    if (plans.isEmpty || plan == null) {
      if (mounted) {
        showMessage(context, 'Create or enable a membership plan first.');
      }
      return;
    }
    final today = DateUtils.dateOnly(DateTime.now());
    if (DateUtils.dateOnly(join).isAfter(today)) {
      showMessage(context, 'Join date cannot be in the future.');
      return;
    }
    if (!DateUtils.dateOnly(due).isAfter(DateUtils.dateOnly(join))) {
      showMessage(context, 'Due date must be after the join date.');
      return;
    }

    final store = ref.read(gymStoreProvider);
    final existingMemberId = widget.member?['id'] as int?;
    final dupMessage = await store.checkDuplicateMember(
      id: existingMemberId,
      code: memberIdController.text.trim(),
      name: name.text.trim(),
      phone: phone.text.trim(),
    );
    if (dupMessage != null) {
      if (mounted) {
        showMessage(context, dupMessage);
      }
      return;
    }

    setState(() => saving = true);
    String? uploadedPhotoReference;
    var memberSaved = false;
    try {
      final existingMemberId = widget.member?['id'] as int?;
      final intendedMemberId = existingMemberId ?? store.newCloudSafeId();
      var photoReferenceForSave = _photoReference;
      String? photoUploadError;
      if (_photoChanged) {
        photoReferenceForSave = _photoBytes == null ? '' : _photoReference;
        if (_photoBytes != null) {
          try {
            uploadedPhotoReference = await R2AssetService().uploadImage(
              tenantId:
                  ref.read(firestoreSyncProvider).tenantId ?? store.tenantId,
              type: 'member-photo',
              memberId: intendedMemberId,
              bytes: _photoBytes!,
              contentType: R2AssetService.detectContentType(_photoBytes!),
            );
            photoReferenceForSave = uploadedPhotoReference;
          } catch (error) {
            photoUploadError = error.toString().replaceFirst('Bad state: ', '');
          }
        }
      }
      final data = <String, Object?>{
        'member_code': memberIdController.text.trim(),
        'name': name.text.trim(),
        'phone': phone.text.trim(),
        'email': email.text.trim(),
        'address': address.text.trim(),
        'emergency_name': emergencyName.text.trim(),
        'emergency_phone': emergencyPhone.text.trim(),
        'health_notes': health.text.trim(),
        'photo_path': '',
        'photo_url': photoReferenceForSave,
        'gender': gender,
        'dob': dob == null ? '' : _day(dob!),
        'plan_id': plan!,
        'admission_minor':
            (int.tryParse(admissionFeeController.text.trim()) ?? 0) * 100,
        'discount_minor':
            (int.tryParse(discountController.text.trim()) ?? 0) * 100,
        'join_date': _day(join),
        'due_date': _day(due),
        'status': 'ACTIVE',
        'training_session': trainingSession,
      };
      final id = await store.saveMember(
        data,
        id: existingMemberId,
        newId: existingMemberId == null ? intendedMemberId : null,
      );
      memberSaved = true;
      if (_photoChanged) {
        final previousReference = _photoReference;
        _photoReference = photoReferenceForSave;
        if (photoUploadError == null &&
            previousReference != photoReferenceForSave) {
          try {
            await R2AssetService().deleteImage(previousReference);
          } catch (error) {
            debugPrint(
              'GymPulse could not remove previous member photo: $error',
            );
          }
        }
      }
      if (widget.member == null && memberType == 'New') {
        final memberCode = memberIdController.text.trim();
        final prefix = '$_memberCodePrefix-';
        final numericId = memberCode.startsWith(prefix)
            ? int.tryParse(memberCode.substring(prefix.length))
            : null;
        if (numericId != null) {
          await store.setLastAdmissionNumber(numericId);
        }
      }
      final advRupees = int.tryParse(advanceAmount.text.trim()) ?? 0;
      if (widget.member == null && advRupees > 0) {
        await store.recordPayment(
          memberId: id,
          amountMinor: advRupees * 100,
          mode: 'Cash',
          note: 'Advance / Admission payment',
        );
      }
      final savedMember = await store.member(id);
      await store.db.insert('membership_history', {
        'id': store.newCloudSafeId(),
        'member_id': id,
        'plan_id': plan,
        'event': widget.member == null ? 'JOIN' : 'UPDATE',
        'from_date': _day(join),
        'to_date': _day(due),
        'detail': 'Member profile saved',
        'created_at': DateTime.now().toIso8601String(),
      });
      await ref.read(reminderProvider).rebuildSchedule();
      ref.read(refreshProvider.notifier).state++;
      if (mounted) {
        Navigator.pop(context, savedMember);
        if (photoUploadError != null) {
          Future<void>.delayed(Duration.zero, () {
            if (context.mounted) {
              showMessage(
                context,
                'Member saved, but the photo could not upload: $photoUploadError',
              );
            }
          });
        }
      }
    } catch (error) {
      if (!memberSaved && uploadedPhotoReference != null) {
        unawaited(R2AssetService().deleteImage(uploadedPhotoReference));
      }
      if (mounted) showMessage(context, 'Could not save member: $error');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  DateTime _dueForPlan(
    List<Map<String, Object?>> plans,
    int planId,
    DateTime start,
  ) {
    final matches = plans.where((row) => row['id'] == planId);
    final duration = matches.isEmpty
        ? 30
        : (matches.first['duration_days'] as num?)?.toInt() ?? 30;
    return DateUtils.dateOnly(start).add(Duration(days: duration));
  }

  Widget _dateField(
    BuildContext c,
    String label,
    DateTime v,
    ValueChanged<DateTime> set, {
    String? placeholder,
    DateTime? firstDate,
    DateTime? lastDate,
  }) => Material(
    color: Theme.of(c).colorScheme.surfaceContainerLow,
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () async {
        final d = await showDatePicker(
          context: c,
          initialDate: v,
          firstDate: firstDate ?? DateTime(1980),
          lastDate: lastDate ?? DateTime(2100),
        );
        if (d != null) set(d);
      },
      child: Container(
        constraints: const BoxConstraints(minHeight: 72),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Theme.of(c).colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(
              Icons.calendar_month_outlined,
              color: Theme.of(c).colorScheme.primary,
              size: 20,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(c).textTheme.labelSmall?.copyWith(
                      color: Theme.of(c).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    placeholder ?? shortDate(_day(v)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(c).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
  String _day(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class _MemberFormSection extends StatelessWidget {
  const _MemberFormSection({
    required this.title,
    this.subtitle,
    required this.icon,
    required this.children,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => GymCard(
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: gymLimeSoft,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, color: gymNight),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xFFF1F5F9)
                            : const Color(0xFF111827),
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xFF9AAAC1)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    ),
  );
}

class _MemberStrengthHero extends StatelessWidget {
  const _MemberStrengthHero({required this.total});

  final int total;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: .96, end: 1),
    duration: const Duration(milliseconds: 360),
    curve: Curves.easeOutCubic,
    builder: (context, scale, child) => Transform.scale(
      scale: scale,
      alignment: Alignment.center,
      child: child,
    ),
    child: GymCard(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: SizedBox(
        height: 174,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              image: true,
              label: 'Group of bodybuilders at a fitness event',
              child: Image.asset(
                'assets/images/bodybuilder_group.jpg',
                fit: BoxFit.cover,
                alignment: Alignment.center,
              ),
            ),
            ColoredBox(color: gymNight.withValues(alpha: .62)),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.fitness_center_rounded,
                        color: gymLime,
                        size: 19,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'TOTAL STRENGTH',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '$total ${total == 1 ? 'member' : 'members'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: gymLime,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Stronger together. One rep at a time.',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class MemberProfilePage extends ConsumerWidget {
  const MemberProfilePage({required this.memberId, super.key});
  final int memberId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(gymStoreProvider);
    ref.watch(refreshProvider);
    final isAdmin = ref.watch(sessionProvider)?.isAdmin ?? false;
    final qrEnabled = store.qrAttendanceEnabled;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Member profile'),
        actions: [
          if (isAdmin) ...[
            IconButton(
              tooltip: 'Edit',
              onPressed: () async {
                final m = await store.member(memberId);
                if (m != null && context.mounted)
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => MemberFormPage(member: m),
                    ),
                  );
                ref.read(refreshProvider.notifier).state++;
              },
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              tooltip: 'Delete member',
              onPressed: () async {
                var deletePayments = false;
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (dialogCtx) => StatefulBuilder(
                    builder: (dialogCtx, setDialogState) => AlertDialog(
                      title: const Text('Delete member?'),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Remove this member from the active list?',
                          ),
                          const SizedBox(height: 12),
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: deletePayments,
                            onChanged: (val) => setDialogState(
                              () => deletePayments = val ?? false,
                            ),
                            title: const Text(
                              'Also delete collected payments from this member',
                              style: TextStyle(fontSize: 13.5),
                            ),
                          ),
                        ],
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogCtx, false),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(dialogCtx, true),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFFEF4444),
                          ),
                          child: const Text('Delete'),
                        ),
                      ],
                    ),
                  ),
                );
                if (confirm != true || !context.mounted) return;
                final memberPhotoReference =
                    (await store.member(memberId))?['photo_url'] as String? ??
                    '';
                await store.deleteMember(
                  memberId,
                  deletePayments: deletePayments,
                );
                await ref
                    .read(firestoreSyncProvider)
                    .deleteCloudMember(memberId);
                try {
                  if (memberPhotoReference.isNotEmpty) {
                    await R2AssetService().deleteImage(memberPhotoReference);
                  }
                } catch (error) {
                  debugPrint('GymPulse could not remove member photo: $error');
                }
                await ref.read(reminderProvider).rebuildSchedule();
                ref.read(refreshProvider.notifier).state++;
                if (context.mounted) {
                  showMessage(
                    context,
                    deletePayments
                        ? 'Member and their payments deleted.'
                        : 'Member deleted. Collected payments kept.',
                  );
                  Navigator.pop(context);
                }
              },
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
          const GymPulseRefreshAction(),
        ],
      ),
      body: FutureBuilder<Map<String, Object?>?>(
        future: store.member(memberId),
        builder: (context, s) {
          final m = s.data;
          if (m == null) return const Center(child: GymPulseLoader());
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (qrEnabled)
                GymCard(
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.qr_code_2_rounded,
                              color: gymAccent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Member check-in QR',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: QrImageView(
                            data: m['qr_payload'] as String,
                            size: 190,
                            backgroundColor: Colors.white,
                            eyeStyle: const QrEyeStyle(
                              eyeShape: QrEyeShape.square,
                              color: gymNight,
                            ),
                            dataModuleStyle: const QrDataModuleStyle(
                              dataModuleShape: QrDataModuleShape.square,
                              color: gymNight,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Scan this code to check in ${m['name']}.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: () => _saveMemberQrImage(
                            context,
                            payload: m['qr_payload'] as String,
                            memberCode: m['member_code'] as String,
                          ),
                          icon: const Icon(Icons.download_rounded),
                          label: const Text('Download QR image'),
                        ),
                      ],
                    ),
                  ),
                )
              else if (isAdmin)
                GymCard(
                  child: ListTile(
                    leading: const Icon(Icons.qr_code_2_rounded),
                    title: const Text('Member QR is locked'),
                    subtitle: const Text(
                      'Choose the Growth package to show QR check-in for this member.',
                    ),
                    trailing: const Icon(Icons.lock_outline_rounded),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const SubscriptionPackagesPage(),
                      ),
                    ),
                  ),
                ),
              GymCard(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      MemberAvatar(
                        name: m['name'] as String? ?? '',
                        photoReference: m['photo_url'] as String? ?? '',
                        radius: 34,
                        backgroundColor: Theme.of(
                          context,
                        ).colorScheme.primaryContainer,
                        foregroundColor: gymAccent,
                        fontSize: 24,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              m['name'] as String,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'ID: ${((m['member_code'] as String? ?? '').trim().isNotEmpty ? m['member_code'] : '#${m['id']}')} · ${m['plan_name']}',
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Joined ${shortDate(m['join_date'])}',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Call member',
                        onPressed: () async {
                          final phone = (m['phone'] as String? ?? '').trim();
                          if (phone.isEmpty) return;
                          try {
                            await const MethodChannel(
                              'gympulse/dialer',
                            ).invokeMethod<bool>('dial', {'phone': phone});
                          } catch (_) {
                            if (context.mounted) {
                              showMessage(
                                context,
                                'Could not open phone dialer for $phone.',
                              );
                            }
                          }
                        },
                        icon: const Icon(Icons.call_rounded, color: gymLime),
                      ),
                    ],
                  ),
                ),
              ),
              GymCard(
                child: Column(
                  children: [
                    ListTile(
                      title: const Text('Phone'),
                      subtitle: Text(m['phone'] as String),
                    ),
                    ListTile(
                      title: const Text('Email'),
                      subtitle: Text(
                        (m['email'] as String).isEmpty
                            ? '—'
                            : m['email'] as String,
                      ),
                    ),
                    ListTile(
                      title: const Text('Membership'),
                      subtitle: Text(
                        'Joined ${shortDate(m['join_date'])} · Due ${shortDate(m['due_date'])}',
                      ),
                    ),
                    ListTile(
                      title: const Text('Address'),
                      subtitle: Text(
                        (m['address'] as String).isEmpty
                            ? '—'
                            : m['address'] as String,
                      ),
                    ),
                    ListTile(
                      title: const Text('Emergency contact'),
                      subtitle: Text(
                        '${m['emergency_name']} · ${m['emergency_phone']}',
                      ),
                    ),
                    ListTile(
                      title: const Text('Health notes'),
                      subtitle: Text(
                        (m['health_notes'] as String).isEmpty
                            ? '—'
                            : m['health_notes'] as String,
                      ),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => PaymentFormPage(memberId: memberId),
                  ),
                ).then((_) => ref.read(refreshProvider.notifier).state++),
                icon: const Icon(Icons.payments_outlined),
                label: const Text('Record payment'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Fees paid',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (isAdmin)
                    TextButton.icon(
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => MemberFormPage(member: m),
                          ),
                        );
                        ref.read(refreshProvider.notifier).state++;
                      },
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('Edit membership'),
                    ),
                ],
              ),
              FutureBuilder<List<Map<String, Object?>>>(
                future: store.db.query(
                  'payments',
                  where: 'member_id=?',
                  whereArgs: [memberId],
                  orderBy: 'paid_at DESC',
                ),
                builder: (context, p) => Column(
                  children: (p.data ?? [])
                      .map(
                        (x) => ListTile(
                          title: Text(inr(x['amount_minor'])),
                          subtitle: Text(
                            '${shortDate(x['paid_at'])} · ${x['mode']}',
                          ),
                          trailing: IconButton(
                            tooltip: 'Open GymPulse receipt',
                            icon: const Icon(Icons.receipt_long_outlined),
                            onPressed: () async {
                              try {
                                final profile = await store.gymProfile();
                                await ReportService.receipt(
                                  store.db,
                                  x['id'] as int,
                                  profile['name'] as String? ?? 'GymPulse',
                                );
                              } catch (error) {
                                if (context.mounted) {
                                  showMessage(
                                    context,
                                    'Could not open receipt: $error',
                                  );
                                }
                              }
                            },
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class AttendancePage extends ConsumerStatefulWidget {
  const AttendancePage({super.key});
  @override
  ConsumerState<AttendancePage> createState() => AttendancePageState();
}

enum QrFeedbackKind { checking, success, error }

class AttendancePageState extends ConsumerState<AttendancePage>
    with SingleTickerProviderStateMixin {
  String query = '';
  final TextEditingController _searchController = TextEditingController();
  bool scan = false;
  bool showAttendanceTable = false;
  String visitFilter = 'All';
  String sessionFilter = 'All sessions';
  Map<String, String> _sessionLabels = GymStore.defaultTrainingSessionLabels;
  int? checkingInMemberId;
  int scanDelay = 0;
  bool scanProcessing = false;
  Timer? scanCooldownTimer;
  Timer? feedbackTimer;
  String? qrFeedback;
  int? expandedAttendanceMemberId;
  QrFeedbackKind qrFeedbackKind = QrFeedbackKind.checking;
  late final AnimationController scanAnimation;
  late final MobileScannerController scannerController =
      MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates);
  DateTime selectedDate = DateTime.now();

  bool get selectedToday => DateUtils.isSameDay(selectedDate, DateTime.now());

  void toggleScanFromAppBar() {
    final qrIncluded = ref.read(gymStoreProvider).qrAttendanceEnabled;
    if (!qrIncluded) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const SubscriptionPackagesPage()),
      );
      return;
    }
    if (scan) {
      closeScanner();
      return;
    }
    setState(() => scan = true);
    scanAnimation.repeat(reverse: true);
  }

  void closeScanner() {
    final wasScanning = scan;
    if (scan || qrFeedback != null || scanDelay > 0) {
      setState(() {
        scan = false;
        qrFeedback = null;
        scanDelay = 0;
      });
    }
    scanAnimation.stop();
    scanAnimation.value = 0;
    feedbackTimer?.cancel();
    scanCooldownTimer?.cancel();
    if (wasScanning) {
      unawaited(scannerController.stop().catchError((_) {}));
    }
  }

  @override
  void initState() {
    super.initState();
    _loadSessionLabels();
    scanAnimation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    );
  }

  Future<void> _loadSessionLabels() async {
    final labels = await ref.read(gymStoreProvider).trainingSessionLabels();
    if (mounted) setState(() => _sessionLabels = labels);
  }

  @override
  void dispose() {
    _searchController.dispose();
    scanCooldownTimer?.cancel();
    feedbackTimer?.cancel();
    scanAnimation.dispose();
    unawaited(scannerController.dispose());
    super.dispose();
  }

  void _showQrFeedback(String message, QrFeedbackKind kind) {
    if (!mounted) return;
    feedbackTimer?.cancel();
    setState(() {
      qrFeedback = message;
      qrFeedbackKind = kind;
    });
    feedbackTimer = Timer(const Duration(milliseconds: 2100), () {
      if (mounted) setState(() => qrFeedback = null);
    });
  }

  Widget _qrFeedbackCard({
    required Key key,
    required String message,
    required QrFeedbackKind kind,
  }) {
    final color = switch (kind) {
      QrFeedbackKind.checking => gymNight,
      QrFeedbackKind.success => gymAccent,
      QrFeedbackKind.error => const Color(0xFFB7435A),
    };
    final icon = switch (kind) {
      QrFeedbackKind.checking => Icons.qr_code_scanner_rounded,
      QrFeedbackKind.success => Icons.check_circle_rounded,
      QrFeedbackKind.error => Icons.qr_code_2_rounded,
    };
    return Card(
      key: key,
      color: color,
      elevation: 10,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 38),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _startScanCooldown() {
    scanCooldownTimer?.cancel();
    setState(() => scanDelay = 3);
    scanCooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => scanDelay--);
      if (scanDelay <= 0) timer.cancel();
    });
  }

  bool _isGymAttendanceQr(String? raw) {
    if (raw == null) return false;
    final trimmed = raw.trim();
    return trimmed.startsWith('GYMPULSE_ATTENDANCE:') ||
        trimmed.contains('gympulse-cloud-2026-11.web.app/checkin.html');
  }

  Future<void> _handleGymAttendanceQr(
    BuildContext context,
    GymStore store,
  ) async {
    if (ref.read(sessionProvider)?.isAdmin == true) {
      showMessage(context, 'This QR is for members.');
      return;
    }
    await _openDateTimeAttendanceDialog(context, store);
  }

  Future<void> _showCheckInAlertDialog(
    BuildContext context, {
    required String title,
    required String message,
    Future<void> Function()? onAdminOverride,
    String overrideLabel = 'Check In Anyway',
  }) async {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(
          Icons.error_outline_rounded,
          color: Color(0xFFDC2626),
          size: 40,
        ),
        title: Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        content: Text(message, textAlign: TextAlign.center),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          if (onAdminOverride != null)
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                await onAdminOverride();
              },
              child: Text(overrideLabel),
            ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
            ),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _checkInWithPayload(
    BuildContext context,
    GymStore store,
    String? rawValue,
  ) async {
    if (scanProcessing) return;
    if (_isGymAttendanceQr(rawValue)) {
      scanProcessing = true;
      try {
        _startScanCooldown();
        closeScanner();
        await _handleGymAttendanceQr(context, store);
      } finally {
        scanProcessing = false;
      }
      return;
    }
    scanProcessing = true;
    _startScanCooldown();
    _showQrFeedback('Checking member...', QrFeedbackKind.checking);
    try {
      final result = await QrAttendanceService(
        lookupMember: (payload) async {
          var clean = payload
              .trim()
              .replaceAll('\uFEFF', '')
              .replaceAll('\u200B', '')
              .trim();
          if (clean.startsWith('"') &&
              clean.endsWith('"') &&
              clean.length >= 2) {
            clean = clean.substring(1, clean.length - 1).trim();
          }
          if (clean.startsWith("'") &&
              clean.endsWith("'") &&
              clean.length >= 2) {
            clean = clean.substring(1, clean.length - 1).trim();
          }
          if (clean.isEmpty) return null;

          // If payload is JSON, extract identifiers
          String? jsonCode, jsonPayload, jsonPhone;
          int? jsonId;
          if (clean.startsWith('{') && clean.endsWith('}')) {
            try {
              final parsed = jsonDecode(clean);
              if (parsed is Map) {
                jsonPayload = parsed['qr_payload']?.toString();
                jsonCode = (parsed['member_code'] ?? parsed['code'])
                    ?.toString();
                jsonPhone = parsed['phone']?.toString();
                final rawId = parsed['id'] ?? parsed['member_id'];
                if (rawId is int)
                  jsonId = rawId;
                else if (rawId is String)
                  jsonId = int.tryParse(rawId);
              }
            } catch (_) {}
          }

          // Search criteria list
          final candidates = <String>{
            clean,
            if (jsonPayload != null && jsonPayload.isNotEmpty) jsonPayload,
            if (jsonCode != null && jsonCode.isNotEmpty) jsonCode,
            if (jsonPhone != null && jsonPhone.isNotEmpty) jsonPhone,
          };

          for (final cand in candidates) {
            // 1. Case-insensitive match on qr_payload
            var rows = await store.db.query(
              'members',
              where: 'LOWER(qr_payload) = LOWER(?)',
              whereArgs: [cand],
              limit: 1,
            );
            if (rows.isNotEmpty) return rows.first;

            // 2. Case-insensitive match on member_code (e.g. GP-2026-0001)
            rows = await store.db.query(
              'members',
              where: 'LOWER(member_code) = LOWER(?)',
              whereArgs: [cand],
              limit: 1,
            );
            if (rows.isNotEmpty) return rows.first;

            // 3. Match on phone number
            final digitsOnly = cand.replaceAll(RegExp(r'\D'), '');
            rows = await store.db.query(
              'members',
              where: 'phone=? OR phone=?',
              whereArgs: [cand, digitsOnly.isNotEmpty ? digitsOnly : cand],
              limit: 1,
            );
            if (rows.isNotEmpty) return rows.first;

            // 4. Match on numeric member id
            final numId = int.tryParse(cand) ?? jsonId;
            if (numId != null) {
              rows = await store.db.query(
                'members',
                where: 'id=?',
                whereArgs: [numId],
                limit: 1,
              );
              if (rows.isNotEmpty) return rows.first;
            }
          }

          // 5. Broad fallback match across all members
          final all = await store.members(filter: 'All');
          final cleanLower = clean.toLowerCase();
          for (final m in all) {
            final q = (m['qr_payload'] as String? ?? '').trim().toLowerCase();
            final code = (m['member_code'] as String? ?? '')
                .trim()
                .toLowerCase();
            final phone = (m['phone'] as String? ?? '').trim();
            final phoneDigits = phone.replaceAll(RegExp(r'\D'), '');

            if (q.isNotEmpty && (cleanLower == q || cleanLower.contains(q)))
              return m;
            if (code.isNotEmpty &&
                (cleanLower == code || cleanLower.contains(code)))
              return m;
            if (phone.isNotEmpty &&
                (clean.contains(phone) ||
                    (phoneDigits.length >= 7 && clean.contains(phoneDigits))))
              return m;
          }

          // 5b. Substring match on qr_payload (handles encoded variants)
          final allRows = await store.db.query('members');
          for (final row in allRows) {
            final stored = (row['qr_payload'] as String? ?? '')
                .toLowerCase()
                .trim();
            final scanned = clean.toLowerCase().trim();
            if (stored.isNotEmpty &&
                (stored == scanned ||
                    scanned.contains(stored) ||
                    stored.contains(scanned))) {
              return row;
            }
          }
          return null;
        },
        toggleAttendance: (memberId) {
          final session = ref.read(sessionProvider);
          return store.toggleQrAttendance(
            memberId,
            allowExpired: false,
            handledBy: session != null
                ? '${session.name} (${session.role})'
                : 'Staff',
            handledByRole: session?.role ?? 'STAFF',
          );
        },
      ).scan(rawValue);
      if (!mounted) return;
      if (result.status == QrScanStatus.notFound) {
        unawaited(playCheckInErrorBeep());
        _showQrFeedback('Invalid member – not found', QrFeedbackKind.error);
        await _showCheckInAlertDialog(
          context,
          title: 'Invalid Member',
          message: 'Member not found. Please check the QR code or Member ID.',
        );
        return;
      }
      if (result.status == QrScanStatus.rejected) {
        unawaited(playCheckInErrorBeep());
        final message = result.message ?? 'Check-in not allowed';
        final isExpired = message == 'EXPIRED';
        final session = ref.read(sessionProvider);
        final displayMsg = isExpired
            ? 'This member’s plan has expired. Please renew before checking in.'
            : message;
        _showQrFeedback(
          isExpired ? 'Expired member – renew plan' : message,
          QrFeedbackKind.error,
        );
        await _showCheckInAlertDialog(
          context,
          title: isExpired ? 'Expired Member' : 'Check-In Blocked',
          message: displayMsg,
          onAdminOverride:
              (isExpired &&
                  (session?.isAdmin ?? false) &&
                  result.memberId != null)
              ? () async {
                  await store.toggleQrAttendance(
                    result.memberId!,
                    allowExpired: true,
                    handledBy: '${session!.name} (${session.role})',
                    handledByRole: session.role,
                  );
                  ref.read(refreshProvider.notifier).state++;
                  if (mounted) {
                    _showQrFeedback(
                      'Checked in ${result.memberName ?? 'member'} (admin override).',
                      QrFeedbackKind.success,
                    );
                  }
                }
              : null,
        );
        return;
      }
      ref.read(refreshProvider.notifier).state++;
      final name = result.memberName ?? 'member';
      _showQrFeedback(
        result.status == QrScanStatus.checkedOut
            ? 'Checked out $name.'
            : 'Checked in $name for this session.',
        QrFeedbackKind.success,
      );
    } catch (error) {
      _showQrFeedback('Check-in failed - ', QrFeedbackKind.error);
    } finally {
      scanProcessing = false;
    }
  }

  Future<void> _handleQrCapture(
    BuildContext context,
    GymStore store,
    BarcodeCapture capture,
  ) async {
    if (scanDelay > 0 || scanProcessing) return;
    final value = capture.barcodes.isEmpty
        ? null
        : capture.barcodes.first.rawValue;
    if (_isGymAttendanceQr(value)) {
      scanProcessing = true;
      try {
        _startScanCooldown();
        closeScanner();
        await _handleGymAttendanceQr(context, store);
      } finally {
        scanProcessing = false;
      }
      return;
    }
    await _checkInWithPayload(context, store, value);
  }

  Future<void> _showGymAttendanceQrDialog(
    BuildContext context,
    GymStore store,
  ) async {
    final profile = await store.gymProfile();
    final gymName = (profile['name'] as String? ?? 'GymPulse').trim();
    final cloudTenantId =
        ref.read(firestoreSyncProvider).tenantId ?? store.tenantId;
    final qrData =
        'https://gympulse-cloud-2026-11.web.app/checkin.html?gym=${Uri.encodeComponent(cloudTenantId)}';
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Gym Attendance QR'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const GymPulseLogo(width: 56, height: 56),
              const SizedBox(height: 8),
              Text(
                gymName.isEmpty ? 'GymPulse' : gymName,
                style: Theme.of(
                  ctx,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFDCE6F5)),
                ),
                child: SizedBox(
                  width: 190,
                  height: 190,
                  child: QrImageView(
                    data: qrData,
                    size: 190,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const PoweredByTechGajana(logoSize: 28),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await ReportService.gymAttendanceQrPoster(
                  gymName: gymName,
                  qrData: qrData,
                );
              } catch (e) {
                if (context.mounted) {
                  showMessage(context, 'Could not export QR: $e');
                }
              }
            },
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('Download QR'),
          ),
        ],
      ),
    );
  }

  Future<void> _openDateTimeAttendanceDialog(
    BuildContext context,
    GymStore store,
  ) async {
    final allMembers = await store.members(filter: 'All');
    final activeMembers = allMembers
        .where((m) => m['status'] != 'INACTIVE')
        .toList();
    if (!context.mounted) return;
    if (activeMembers.isEmpty) {
      showMessage(context, 'Add an active member first.');
      return;
    }

    int? selectedMemberId = activeMembers.first['id'] as int;
    DateTime pickedDate = selectedDate;
    TimeOfDay checkInTime = TimeOfDay.now();
    TimeOfDay? checkOutTime;

    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Mark Attendance'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GymAnimatedDropdown<int>(
                  value: selectedMemberId,
                  labelText: 'Member',
                  prefixIcon: Icons.person_outline_rounded,
                  items: activeMembers
                      .map(
                        (m) => GymDropdownOption<int>(
                          value: m['id'] as int,
                          label: '${m['name']} (${m['member_code']})',
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setDialogState(() => selectedMemberId = v),
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.calendar_month_rounded),
                  title: const Text('Date'),
                  subtitle: Text(DateFormat('EEE, d MMM y').format(pickedDate)),
                  trailing: const Icon(Icons.edit_outlined, size: 18),
                  onTap: () async {
                    final d = await showDatePicker(
                      context: ctx,
                      initialDate: pickedDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now().add(const Duration(days: 30)),
                    );
                    if (d != null) setDialogState(() => pickedDate = d);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.login_rounded),
                  title: const Text('Check-in time'),
                  subtitle: Text(checkInTime.format(ctx)),
                  trailing: const Icon(Icons.edit_outlined, size: 18),
                  onTap: () async {
                    final t = await showTimePicker(
                      context: ctx,
                      initialTime: checkInTime,
                    );
                    if (t != null) setDialogState(() => checkInTime = t);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.logout_rounded),
                  title: const Text('Check-out time'),
                  subtitle: Text(
                    checkOutTime == null
                        ? 'Not set'
                        : checkOutTime!.format(ctx),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (checkOutTime != null)
                        IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () =>
                              setDialogState(() => checkOutTime = null),
                        ),
                      const Icon(Icons.edit_outlined, size: 18),
                    ],
                  ),
                  onTap: () async {
                    final t = await showTimePicker(
                      context: ctx,
                      initialTime: checkOutTime ?? TimeOfDay.now(),
                    );
                    if (t != null) setDialogState(() => checkOutTime = t);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Mark Present'),
            ),
          ],
        ),
      ),
    );

    if (save != true || selectedMemberId == null || !mounted) return;
    final checkInDt = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      checkInTime.hour,
      checkInTime.minute,
    );
    final checkOutDt = checkOutTime == null
        ? null
        : DateTime(
            pickedDate.year,
            pickedDate.month,
            pickedDate.day,
            checkOutTime!.hour,
            checkOutTime!.minute,
          );
    final session = ref.read(sessionProvider);
    final handler = session == null
        ? 'Staff'
        : '${session.name} (${session.role})';
    try {
      await store.recordAttendanceWithTimes(
        memberId: selectedMemberId!,
        date: pickedDate,
        checkIn: checkInDt,
        checkOut: checkOutDt,
        source: 'qr',
        handledBy: handler,
        handledByRole: session?.role ?? 'STAFF',
      );
      setState(() => selectedDate = pickedDate);
      ref.read(refreshProvider.notifier).state++;
      if (mounted) showMessage(context, 'Attendance marked.');
    } catch (e) {
      if (mounted) showMessage(context, e.toString());
    }
  }

  Future<void> _manualCheckInDialog(
    BuildContext context,
    GymStore store,
  ) async {
    final rawPrefix = await store.memberCodePrefix();
    final prefix = '$rawPrefix-';
    if (!context.mounted) return;
    final controller = TextEditingController(text: prefix);
    controller.selection = TextSelection.collapsed(offset: prefix.length);
    final input = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Member ID Check-in / Check-out'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Member code or phone',
            hintText: 'e.g. ${prefix}1 or 9876543210',
            helperText: 'Enter the same ID again after 5 minutes to check out.',
            prefixIcon: const Icon(Icons.badge_outlined),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (input != null && input.isNotEmpty && input != prefix && mounted) {
      await _checkInWithPayload(context, store, input);
    }
  }

  Future<void> _scanQrImage(BuildContext context, GymStore store) async {
    if (scanProcessing) return;
    try {
      final image = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 100,
      );
      if (image == null || !mounted) return;
      BarcodeCapture? capture;
      try {
        capture = await scannerController.analyzeImage(image.path);
      } catch (_) {
        capture = await scannerController.analyzeImage(
          image.path,
          formats: const [BarcodeFormat.qrCode],
        );
      }
      if (!mounted) return;
      if (capture == null || capture.barcodes.isEmpty) {
        _startScanCooldown();
        _showQrFeedback('QR not found in this image', QrFeedbackKind.error);
        return;
      }
      await _handleQrCapture(context, store, capture);
    } catch (_) {
      if (!mounted) return;
      _startScanCooldown();
      _showQrFeedback(
        'Could not read the QR image - choose a clearer photo',
        QrFeedbackKind.error,
      );
    }
  }

  Future<void> _editVisitTimes(
    BuildContext context,
    GymStore store,
    Map<String, Object?> member,
  ) async {
    final attendanceId = member['attendance_id'] as int?;
    final checkInValue = member['check_in'] as String?;
    if (attendanceId == null || checkInValue == null) return;
    final originalIn = DateTime.parse(checkInValue).toLocal();
    final originalOutValue = member['check_out'] as String? ?? '';
    final originalOut = originalOutValue.isEmpty
        ? null
        : DateTime.parse(originalOutValue).toLocal();

    var visitDate = DateTime(originalIn.year, originalIn.month, originalIn.day);
    var checkInTime = TimeOfDay.fromDateTime(originalIn);
    var checkOutTime = originalOut == null
        ? null
        : TimeOfDay.fromDateTime(originalOut);

    final result = await showDialog<(DateTime, TimeOfDay, TimeOfDay?)>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Edit ${member['name']} visit'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.calendar_month_rounded,
                  color: gymAccent,
                ),
                title: const Text('Date'),
                subtitle: Text(DateFormat('EEE, d MMM y').format(visitDate)),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: visitDate,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now().add(const Duration(days: 30)),
                  );
                  if (picked != null) {
                    setDialogState(() => visitDate = picked);
                  }
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.login_rounded, color: gymAccent),
                title: const Text('Check-in time'),
                subtitle: Text(checkInTime.format(context)),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: () async {
                  final picked = await showTimePicker(
                    context: context,
                    initialTime: checkInTime,
                  );
                  if (picked != null) {
                    setDialogState(() => checkInTime = picked);
                  }
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.logout_rounded, color: gymAccent),
                title: const Text('Check-out time'),
                subtitle: Text(
                  checkOutTime?.format(context) ?? 'Still checked in',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (checkOutTime != null)
                      IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 18),
                        onPressed: () =>
                            setDialogState(() => checkOutTime = null),
                      ),
                    const Icon(Icons.edit_outlined, size: 18),
                  ],
                ),
                onTap: () async {
                  final picked = await showTimePicker(
                    context: context,
                    initialTime: checkOutTime ?? checkInTime,
                  );
                  if (picked != null) {
                    setDialogState(() => checkOutTime = picked);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, (
                visitDate,
                checkInTime,
                checkOutTime,
              )),
              child: const Text('Save times'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !context.mounted) return;

    final selectedDate = result.$1;
    final selectedInTime = result.$2;
    final selectedOutTime = result.$3;

    final checkIn = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
      selectedInTime.hour,
      selectedInTime.minute,
    );

    DateTime? checkOut;
    if (selectedOutTime != null) {
      final outDt = DateTime(
        selectedDate.year,
        selectedDate.month,
        selectedDate.day,
        selectedOutTime.hour,
        selectedOutTime.minute,
      );
      checkOut = !outDt.isAfter(checkIn)
          ? outDt.add(const Duration(days: 1))
          : outDt;
    }

    try {
      await store.updateAttendanceTimes(
        attendanceId,
        checkIn: checkIn,
        checkOut: checkOut,
      );
      ref.read(refreshProvider.notifier).state++;
    } catch (error) {
      if (context.mounted)
        showMessage(context, 'Could not update visit: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(gymStoreProvider);
    ref.watch(refreshProvider);
    ref.listen<int>(refreshProvider, (_, _) => _loadSessionLabels());
    ref.listen<bool>(attendanceScanTriggerProvider, (_, trigger) {
      if (trigger) {
        setState(() => scan = true);
        scanAnimation.repeat(reverse: true);
        ref.read(attendanceScanTriggerProvider.notifier).state = false;
      }
    });
    final qrIncluded = store.qrAttendanceEnabled;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return PopScope(
      canPop: !scan,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && scan) closeScanner();
      },

      child: CustomScrollView(
        key: const PageStorageKey<String>('attendance-reports-page'),
        slivers: [
          if (scan && qrIncluded)
            SliverToBoxAdapter(
              child: SizedBox(
                height: 258,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: MobileScanner(
                        controller: scannerController,
                        onDetect: (capture) =>
                            _handleQrCapture(context, store, capture),
                      ),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedBuilder(
                          animation: scanAnimation,
                          builder: (context, _) {
                            final progress = scanAnimation.value;
                            return Center(
                              child: Container(
                                width: 228,
                                height: 148,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(22),
                                  border: Border.all(
                                    color: gymSky.withValues(
                                      alpha: .72 + progress * .28,
                                    ),
                                    width: 2 + progress,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: gymAccent.withValues(
                                        alpha: .20 + progress * .20,
                                      ),
                                      blurRadius: 12 + progress * 10,
                                    ),
                                  ],
                                ),
                                child: Stack(
                                  children: [
                                    Positioned(
                                      left: 14,
                                      right: 14,
                                      top: 14 + progress * 116,
                                      child: Container(
                                        height: 2,
                                        decoration: BoxDecoration(
                                          color: gymSky,
                                          boxShadow: [
                                            BoxShadow(
                                              color: gymSky.withValues(
                                                alpha: .8,
                                              ),
                                              blurRadius: 8,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    Positioned(
                      top: 12,
                      left: 12,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: gymNight.withValues(alpha: .82),
                          borderRadius: BorderRadius.circular(30),
                        ),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.radar_rounded,
                                color: gymSky,
                                size: 17,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'LIVE QR SCAN',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: .7,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Tooltip(
                            message: 'Enter code or phone',
                            child: IconButton.filledTonal(
                              onPressed: scanProcessing
                                  ? null
                                  : () => _manualCheckInDialog(context, store),
                              icon: const Icon(Icons.pin_outlined),
                              style: IconButton.styleFrom(
                                backgroundColor: gymNight.withValues(
                                  alpha: .88,
                                ),
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: 'Choose QR image',
                            child: IconButton.filledTonal(
                              onPressed: scanProcessing
                                  ? null
                                  : () => _scanQrImage(context, store),
                              icon: const Icon(Icons.photo_library_outlined),
                              style: IconButton.styleFrom(
                                backgroundColor: gymNight.withValues(
                                  alpha: .88,
                                ),
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      bottom: 10,
                      left: 12,
                      right: 12,
                      child: Center(
                        child: Text(
                          scanDelay > 0
                              ? 'Ready for next scan in ${scanDelay}s'
                              : 'Align the member QR inside the frame',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            shadows: [
                              Shadow(color: Colors.black, blurRadius: 6),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (qrFeedback != null)
                      Positioned.fill(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: .34),
                          child: Center(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 260),
                              transitionBuilder: (child, animation) =>
                                  FadeTransition(
                                    opacity: animation,
                                    child: ScaleTransition(
                                      scale: Tween<double>(begin: .9, end: 1)
                                          .animate(
                                            CurvedAnimation(
                                              parent: animation,
                                              curve: Curves.easeOutBack,
                                            ),
                                          ),
                                      child: child,
                                    ),
                                  ),
                              child: _qrFeedbackCard(
                                key: ValueKey(qrFeedback),
                                message: qrFeedback!,
                                kind: qrFeedbackKind,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: isDark ? Colors.white : null,
                      ),
                      onPressed: () =>
                          _showGymAttendanceQrDialog(context, store),
                      icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                      label: const Text('Gym QR'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () =>
                          _openDateTimeAttendanceDialog(context, store),
                      icon: const Icon(Icons.edit_calendar_rounded, size: 18),
                      label: const Text('Date & Time'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    tooltip: showAttendanceTable ? 'Cards view' : 'Table view',
                    style: IconButton.styleFrom(
                      minimumSize: const Size(46, 46),
                      foregroundColor: isDark ? Colors.white : gymAccent,
                      side: BorderSide(
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFCBD5E1),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => setState(
                      () => showAttendanceTable = !showAttendanceTable,
                    ),
                    icon: Icon(
                      showAttendanceTable
                          ? Icons.view_agenda_outlined
                          : Icons.table_chart_outlined,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    color: isDark
                        ? const Color(0xFFBFBFBF)
                        : const Color(0xFF0036A8),
                  ),

                  hintText:
                      'Search Member ID, Name or Phone · ${DateFormat('d MMM').format(selectedDate)}',

                  hintStyle: TextStyle(
                    color: isDark
                        ? const Color(0xFF9BAAC0)
                        : const Color(0xFF8493AA),
                  ),

                  filled: true,
                  fillColor: isDark
                      ? const Color(0xFF182438)
                      : const Color(0xFFEFF4FF),

                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),

                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide(
                      color: isDark
                          ? const Color(0xFF34445D)
                          : const Color(0xFFDCE6F5),
                    ),
                  ),

                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: const BorderSide(
                      color: Color(0xFF3478F6),
                      width: 1.5,
                    ),
                  ),

                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (query.isNotEmpty)
                        IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => query = '');
                          },
                        ),
                      IconButton(
                        tooltip: 'Select date',
                        icon: Icon(
                          Icons.calendar_month_rounded,
                          color: Theme.of(context).brightness == Brightness.dark
                              ? gymCanvas
                              : const Color(0xFF123B7A),
                        ),
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: selectedDate,
                            firstDate: DateTime(2020),
                            lastDate: DateTime.now().add(
                              const Duration(days: 365),
                            ),
                          );

                          if (picked != null && mounted) {
                            setState(() => selectedDate = picked);
                          }
                        },
                      ),
                    ],
                  ),
                ),
                onChanged: (value) => setState(() => query = value),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: GymAnimatedDropdown<String>(
                      value: visitFilter,
                      labelText: 'Visit status',
                      items: const ['All', 'Present', 'Absent', 'Check-out']
                          .map(
                            (value) =>
                                GymDropdownOption(value: value, label: value),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value != null) setState(() => visitFilter = value);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GymAnimatedDropdown<String>(
                      value: sessionFilter,
                      labelText: 'Session',
                      items: [
                        const GymDropdownOption(
                          value: 'All sessions',
                          label: 'All sessions',
                        ),
                        ..._sessionLabels.entries.map(
                          (entry) => GymDropdownOption(
                            value: entry.key,
                            label: entry.value,
                          ),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null)
                          setState(() => sessionFilter = value);
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          FutureBuilder<List<Map<String, Object?>>>(
            future: ref
                .read(firestoreSyncProvider)
                .attendanceForDate(selectedDate, query: query),
            builder: (context, snapshot) {
              if (!snapshot.hasData &&
                  snapshot.connectionState != ConnectionState.done)
                return const SliverFillRemaining(
                  hasScrollBody: false,
                  child: GymPulseLoader(),
                );
              if (snapshot.hasError)
                return SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text('Visits unavailable: ${snapshot.error}'),
                  ),
                );
              final allMembers =
                  snapshot.data ?? const <Map<String, Object?>>[];
              final presentCount = allMembers
                  .where(
                    (member) =>
                        member['attendance_id'] != null &&
                        member['attendance_status'] != 'ABSENT',
                  )
                  .length;
              final members = allMembers.where((member) {
                final attendanceId = member['attendance_id'];
                final attendanceStatus =
                    member['attendance_status'] as String? ?? 'PRESENT';
                final isAbsent = attendanceStatus == 'ABSENT';
                final isPresent = attendanceId != null && !isAbsent;
                final checkInValue = member['check_in'] as String?;
                if (sessionFilter != 'All sessions') {
                  if (attendanceId == null || checkInValue == null)
                    return false;
                  final visitAt = DateTime.parse(checkInValue).toLocal();
                  final session = visitAt.hour < 12 ? 'AM' : 'PM';
                  if (session != sessionFilter) return false;
                }
                final checkOut = member['check_out'] as String? ?? '';
                return switch (visitFilter) {
                  'Present' => isPresent,
                  'Absent' => attendanceId == null || isAbsent,
                  'Check-out' => attendanceId != null && checkOut.isEmpty,
                  _ => true,
                };
              }).toList();
              if (showAttendanceTable) {
                return SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: _attendanceLedgerTable(context, members),
                  ),
                );
              }
              return SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => index == 0
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF103C35)
                                      : const Color(0xFFDDF7EC),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '$presentCount Present',
                                  style: const TextStyle(
                                    color: Color(0xFF10B981),
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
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
                                  color: isDark
                                      ? const Color(0xFF45232C)
                                      : const Color(0xFFFFE8E8),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '${allMembers.length - presentCount} Absent',
                                  style: const TextStyle(
                                    color: Color(0xFFEF4444),
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '${members.length} shown',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        )
                      : _attendanceMemberCard(
                          context,
                          store,
                          members[index - 1],
                        ),
                  childCount: members.length + 1,
                ),
              );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 100)),
        ],
      ),
    );
  }

  Widget _attendanceLedgerTable(
    BuildContext context,
    List<Map<String, Object?>> members,
  ) {
    final dateLabel = DateFormat('dd MMM yyyy').format(selectedDate);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = Colors.black;

    Widget cell(String text, {bool header = false, TextAlign? align}) =>
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          child: Text(
            text,
            textAlign: align,
            style: TextStyle(
              color: isDark ? Colors.white : Colors.black,
              fontWeight: header ? FontWeight.w800 : FontWeight.w500,
              fontSize: header ? 13 : 12,
            ),
          ),
        );

    TableRow dataRow(Map<String, Object?> member) {
      final attendanceId = member['attendance_id'];
      final isPresent =
          attendanceId != null && member['attendance_status'] != 'ABSENT';
      final isAbsent = !isPresent;
      return TableRow(
        children: [
          cell(dateLabel),
          cell(member['name'] as String? ?? ''),
          cell(member['member_code'] as String? ?? ''),
          cell(isPresent ? '✓' : '—', align: TextAlign.center),
          cell(isAbsent ? '✓' : '—', align: TextAlign.center),
        ],
      );
    }

    final rows = <TableRow>[
      TableRow(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF263449) : const Color(0xFFE8EEF8),
        ),
        children: [
          cell('Date', header: true),
          cell('Member name', header: true),
          cell('Member ID', header: true),
          cell('Present', header: true, align: TextAlign.center),
          cell('Absent', header: true, align: TextAlign.center),
        ],
      ),
      for (final member in members) dataRow(member),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: 690,
        child: Table(
          border: TableBorder.all(color: borderColor, width: 1),
          columnWidths: const {
            0: FixedColumnWidth(118),
            1: FlexColumnWidth(1.4),
            2: FlexColumnWidth(1.2),
            3: FixedColumnWidth(82),
            4: FixedColumnWidth(82),
          },
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: rows,
        ),
      ),
    );
  }

  Widget _attendanceMemberCard(
    BuildContext context,
    GymStore store,
    Map<String, Object?> member,
  ) {
    final attendanceId = member['attendance_id'] as int?;
    final memberId = member['id'] as int;
    final checkInRaw = member['check_in'] as String? ?? '';
    final checkOutRaw = member['check_out'] as String? ?? '';
    final checkInAt = DateTime.tryParse(checkInRaw)?.toLocal();
    final checkOutAt = DateTime.tryParse(checkOutRaw)?.toLocal();
    final handledBy = member['handled_by'] as String? ?? '';
    final handledByRole = member['handled_by_role'] as String? ?? '';
    final isAbsent = member['attendance_status'] == 'ABSENT';
    final isPresent = attendanceId != null && !isAbsent;
    final selectedToday = DateUtils.isSameDay(selectedDate, DateTime.now());
    final currentSessionStartHour = DateTime.now().hour < 12 ? 0 : 12;
    final visitSessionStartHour = checkInAt == null
        ? null
        : (checkInAt.hour < 12 ? 0 : 12);
    final hasCurrentSessionVisit =
        attendanceId != null &&
        !isAbsent &&
        visitSessionStartHour == currentSessionStartHour;
    final canCheckIn =
        selectedToday &&
        (attendanceId == null ||
            isAbsent ||
            (checkOutRaw.isNotEmpty && !hasCurrentSessionVisit));
    final canCheckOut =
        attendanceId != null && !isAbsent && checkOutRaw.isEmpty;
    final session = ref.read(sessionProvider);
    final currentHandler = session == null
        ? 'Staff'
        : '${session.name} (${session.role})';
    final currentRole = session?.role ?? 'STAFF';
    final isBusy = checkingInMemberId == memberId;
    final isHistoryExpanded = expandedAttendanceMemberId == memberId;
    final stateColor = isPresent
        ? const Color(0xFF10B981)
        : const Color(0xFFEF4444);

    Future<void> checkIn() async {
      setState(() => checkingInMemberId = memberId);
      try {
        await store.checkIn(
          memberId,
          allowExpired: false,
          source: 'manual',
          handledBy: currentHandler,
          handledByRole: currentRole,
        );
        ref.read(refreshProvider.notifier).state++;
        if (context.mounted) {
          showMessage(context, 'Checked in by $currentHandler');
        }
      } catch (error) {
        final errorText = error.toString().replaceFirst('Bad state: ', '');
        if (errorText.toLowerCase().contains('already checked in')) {
          ref.read(refreshProvider.notifier).state++;
        }
        unawaited(playCheckInErrorBeep());
        final isExpired = errorText.contains('EXPIRED');
        if (context.mounted) {
          await _showCheckInAlertDialog(
            context,
            title: isExpired
                ? 'Expired Member'
                : errorText.toLowerCase().contains('not found')
                ? 'Invalid Member'
                : 'Check-In Blocked',
            message: isExpired
                ? 'This member’s plan has expired. Please renew before checking in.'
                : errorText,
            onAdminOverride: (isExpired && (session?.isAdmin ?? false))
                ? () async {
                    await store.checkIn(
                      memberId,
                      allowExpired: true,
                      source: 'manual',
                      handledBy: currentHandler,
                      handledByRole: currentRole,
                    );
                    ref.read(refreshProvider.notifier).state++;
                    if (context.mounted) {
                      showMessage(context, 'Checked in by $currentHandler');
                    }
                  }
                : null,
          );
        }
      } finally {
        if (mounted) setState(() => checkingInMemberId = null);
      }
    }

    Future<void> checkOut() async {
      if (attendanceId == null) return;
      setState(() => checkingInMemberId = memberId);
      try {
        await store.checkOut(
          attendanceId,
          handledBy: currentHandler,
          handledByRole: currentRole,
        );
        ref.read(refreshProvider.notifier).state++;
        if (context.mounted) {
          showMessage(context, 'Checked out by $currentHandler');
        }
      } catch (error) {
        if (context.mounted) {
          showMessage(context, 'Could not check out: $error');
        }
      } finally {
        if (mounted) setState(() => checkingInMemberId = null);
      }
    }

    Widget timeCell(String label, String value, IconData icon) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: dark ? const Color(0xFF1A2639) : const Color(0xFFF6F9FF),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: dark ? const Color(0xFF34445D) : const Color(0xFFDCE6F5),
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 16, color: gymAccent),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      letterSpacing: .45,
                      fontWeight: FontWeight.w800,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      );
    }

    final Widget actionButton;
    if (canCheckIn) {
      actionButton = FilledButton.icon(
        onPressed: isBusy ? null : checkIn,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(50),
          backgroundColor: const Color(0xFF123B7A),
          foregroundColor: Colors.white,
          elevation: 3,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        icon: isBusy
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : const Icon(Icons.login_rounded),
        label: const Text('Check in'),
      );
    } else if (canCheckOut) {
      actionButton = FilledButton.icon(
        onPressed: isBusy ? null : checkOut,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(50),
          foregroundColor: const Color(0xFFFFFFFF),
          side: const BorderSide(color: Color(0xFFDCE6F5)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        icon: isBusy
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : const Icon(Icons.logout_rounded),
        label: const Text('Check out'),
      );
    } else {
      actionButton = OutlinedButton.icon(
        onPressed: null,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        icon: const Icon(Icons.verified_rounded),
        label: Text(
          selectedToday
              ? 'Already checked in this session'
              : 'Historical attendance',
        ),
      );
    }

    return GymCard(
      margin: const EdgeInsets.fromLTRB(16, 5, 16, 8),
      clipBehavior: Clip.antiAlias,

      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xFF151E2D)
              : Colors.white,

          borderRadius: BorderRadius.circular(18),

          border: Border.all(color: const Color(0xFF293950), width: 1),

          // Existing border property here
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 23,
                    backgroundColor: stateColor.withValues(alpha: .14),
                    child: Icon(
                      isPresent
                          ? Icons.check_circle_rounded
                          : Icons.cancel_outlined,
                      color: stateColor,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        if (scan) closeScanner();
                        setState(() {
                          expandedAttendanceMemberId = isHistoryExpanded
                              ? null
                              : memberId;
                        });
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              member['name']?.toString() ?? 'Member',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              member['member_code']?.toString() ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              isHistoryExpanded
                                  ? 'Tap to hide attendance history'
                                  : 'Tap to view attendance history',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: gymAccent),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: stateColor.withValues(alpha: .13),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isPresent ? Icons.check_rounded : Icons.close_rounded,
                          size: 15,
                          color: stateColor,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          isPresent ? 'Present' : 'Absent',
                          style: TextStyle(
                            color: stateColor,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert_rounded, size: 20),
                    tooltip: 'Visit options',
                    onSelected: (action) async {
                      if (action == 'present') {
                        await store.markPresent(
                          memberId,
                          handledBy: currentHandler,
                          handledByRole: currentRole,
                          date: selectedDate,
                        );
                        ref.read(refreshProvider.notifier).state++;
                        if (context.mounted)
                          showMessage(
                            context,
                            'Marked present by ' + currentHandler,
                          );
                      } else if (action == 'absent') {
                        await store.markAbsent(
                          memberId,
                          handledBy: currentHandler,
                          handledByRole: currentRole,
                          date: selectedDate,
                        );
                        ref.read(refreshProvider.notifier).state++;
                        if (context.mounted)
                          showMessage(
                            context,
                            'Marked absent by ' + currentHandler,
                          );
                      } else if (action == 'times' && attendanceId != null) {
                        _editVisitTimes(context, store, member);
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'present',
                        child: Text('Mark Present'),
                      ),
                      const PopupMenuItem(
                        value: 'absent',
                        child: Text('Mark Absent'),
                      ),
                      if (attendanceId != null)
                        const PopupMenuItem(
                          value: 'times',
                          child: Text('Edit Visit Times'),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  timeCell(
                    'CHECK-IN',
                    checkInAt == null
                        ? '—'
                        : DateFormat('h:mm a').format(checkInAt),
                    Icons.login_rounded,
                  ),
                  const SizedBox(width: 10),
                  timeCell(
                    'CHECK-OUT',
                    checkOutAt == null
                        ? (isPresent ? 'Not checked out' : '—')
                        : DateFormat('h:mm a').format(checkOutAt),
                    Icons.logout_rounded,
                  ),
                ],
              ),
              if (handledBy.isNotEmpty) ...[
                const SizedBox(height: 11),
                Row(
                  children: [
                    Icon(
                      handledByRole == 'ADMIN'
                          ? Icons.shield_outlined
                          : Icons.badge_outlined,
                      size: 16,
                      color: handledByRole == 'ADMIN'
                          ? (Theme.of(context).brightness == Brightness.dark
                                ? gymCanvas
                                : gymAccent)
                          : const Color(0xFF0D9488),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Handled by ' + handledBy,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: handledByRole == 'ADMIN'
                              ? (Theme.of(context).brightness == Brightness.dark
                                    ? gymCanvas
                                    : gymAccent)
                              : const Color(0xFF0D9488),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              SizedBox(width: double.infinity, child: actionButton),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: isHistoryExpanded
                    ? _memberAttendanceLedger(context, memberId)
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _memberAttendanceLedger(BuildContext context, int memberId) {
    final textColor = Theme.of(context).colorScheme.onSurface;
    final mutedColor = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Attendance history · last 30 days',
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<Map<String, Object?>>>(
            future: ref
                .read(firestoreSyncProvider)
                .memberAttendanceLedger(memberId, selectedDate),
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done &&
                  !snapshot.hasData) {
                return const SizedBox(
                  height: 90,
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.hasError) {
                return Text(
                  'Attendance history unavailable: ${snapshot.error}',
                );
              }
              final days = snapshot.data ?? const [];
              if (days.isEmpty) {
                return Text(
                  'No attendance dates found for this member.',
                  style: TextStyle(color: mutedColor),
                );
              }
              Widget cell(
                String value, {
                required int flex,
                bool header = false,
                TextAlign align = TextAlign.left,
              }) => Expanded(
                flex: flex,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 9,
                  ),
                  child: Text(
                    value,
                    textAlign: align,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: header ? 11 : 10,
                      fontWeight: header ? FontWeight.w800 : FontWeight.w600,
                      color: header ? textColor : mutedColor,
                    ),
                  ),
                ),
              );
              return Container(
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).dividerColor),
                  borderRadius: BorderRadius.circular(12),
                ),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  height: 260,
                  child: Column(
                    children: [
                      Container(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHighest,
                        child: Row(
                          children: [
                            cell('Date', flex: 6, header: true),
                            cell(
                              'Present',
                              flex: 2,
                              header: true,
                              align: TextAlign.center,
                            ),
                            cell(
                              'Absent',
                              flex: 2,
                              header: true,
                              align: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView.separated(
                          itemCount: days.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            color: Theme.of(context).dividerColor,
                          ),
                          itemBuilder: (context, index) {
                            final entry = days[index];
                            final date = DateTime.parse(
                              entry['date']! as String,
                            );
                            final present = entry['present'] == true;
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 6,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 9,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          DateFormat(
                                            'EEEE, d MMM yyyy',
                                          ).format(date),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: mutedColor,
                                          ),
                                        ),
                                        if (!present)
                                          const Padding(
                                            padding: EdgeInsets.only(top: 2),
                                            child: Text(
                                              'No check-in recorded for this date.',
                                              style: TextStyle(
                                                fontSize: 9,
                                                color: Color(0xFFB54747),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                cell(
                                  present ? '✓' : '—',
                                  flex: 2,
                                  align: TextAlign.center,
                                ),
                                cell(
                                  present ? '—' : '✓',
                                  flex: 2,
                                  align: TextAlign.center,
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class MemberAttendanceCalendarPage extends ConsumerStatefulWidget {
  const MemberAttendanceCalendarPage({required this.memberId, super.key});
  final int memberId;

  @override
  ConsumerState<MemberAttendanceCalendarPage> createState() =>
      _MemberAttendanceCalendarPageState();
}

class _MemberAttendanceCalendarPageState
    extends ConsumerState<MemberAttendanceCalendarPage> {
  DateTime selectedDate = DateTime.now();

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(gymStoreProvider);
    ref.watch(refreshProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Member attendance'),
        actions: const [GymPulseRefreshAction()],
      ),
      body: FutureBuilder<Map<String, Object?>?>(
        future: store.member(widget.memberId),
        builder: (context, memberSnapshot) {
          if (!memberSnapshot.hasData) {
            return const Center(child: GymPulseLoader());
          }
          final member = memberSnapshot.data;
          if (member == null)
            return const Center(child: Text('Member not found.'));
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
            children: [
              Text(
                '${member['name']}',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text('${member['member_code']} · ${member['phone']}'),
              const SizedBox(height: 16),
              GestureDetector(
                onHorizontalDragEnd: (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  if (velocity.abs() < 180) return;
                  setState(() {
                    selectedDate = DateTime(
                      selectedDate.year,
                      selectedDate.month + (velocity < 0 ? 1 : -1),
                      1,
                    );
                    final today = DateUtils.dateOnly(DateTime.now());
                    if (DateUtils.dateOnly(selectedDate).isAfter(today)) {
                      selectedDate = DateTime(
                        today.year,
                        today.month,
                        today.day,
                      );
                    }
                  });
                },
                child: GymCard(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              tooltip: 'Previous month',
                              onPressed: () => setState(() {
                                selectedDate = DateTime(
                                  selectedDate.year,
                                  selectedDate.month - 1,
                                  1,
                                );
                              }),
                              icon: const Icon(Icons.chevron_left_rounded),
                            ),
                            Expanded(
                              child: Text(
                                DateFormat('MMMM yyyy').format(selectedDate),
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Next month',
                              onPressed:
                                  selectedDate.year == DateTime.now().year &&
                                      selectedDate.month >= DateTime.now().month
                                  ? null
                                  : () => setState(() {
                                      selectedDate = DateTime(
                                        selectedDate.year,
                                        selectedDate.month + 1,
                                        1,
                                      );
                                    }),
                              icon: const Icon(Icons.chevron_right_rounded),
                            ),
                          ],
                        ),
                        FutureBuilder<Set<String>>(
                          future: ref
                              .read(firestoreSyncProvider)
                              .attendanceDatesForMember(
                                widget.memberId,
                                selectedDate,
                              ),
                          builder: (context, snapshot) {
                            if (!snapshot.hasData) {
                              return const SizedBox(
                                height: 220,
                                child: Center(
                                  child: CircularProgressIndicator(),
                                ),
                              );
                            }
                            return _AttendanceCalendar(
                              month: selectedDate,
                              selectedDate: selectedDate,
                              presentDays: snapshot.data!,
                              onSelect: (date) =>
                                  setState(() => selectedDate = date),
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 16,
                          children: [
                            _CalendarLegend(
                              color: _attendancePresentColor(context),
                              label: 'Present',
                            ),
                            _CalendarLegend(
                              color: _attendanceAbsentColor(context),
                              label: 'Absent',
                            ),
                            _CalendarLegend(
                              color: _attendanceUpcomingColor(context),
                              label: 'Upcoming',
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                DateFormat('EEEE, d MMMM yyyy').format(selectedDate),
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              FutureBuilder<List<Map<String, Object?>>>(
                future: ref
                    .read(firestoreSyncProvider)
                    .memberAttendanceForDate(widget.memberId, selectedDate),
                builder: (context, snapshot) {
                  if (!snapshot.hasData) {
                    return const GymCard(
                      child: ListTile(title: LinearProgressIndicator()),
                    );
                  }
                  final visits = snapshot.data!;
                  if (visits.isEmpty) {
                    return const GymCard(
                      child: ListTile(
                        leading: Icon(
                          Icons.event_busy_rounded,
                          color: Color(0xFFB54747),
                        ),
                        title: Text('Absent'),
                        subtitle: Text('No check-in recorded for this date.'),
                      ),
                    );
                  }
                  return Column(
                    children: visits.map((visit) {
                      final checkIn = DateTime.parse(
                        visit['check_in'] as String,
                      );
                      final checkOut =
                          (visit['check_out'] as String? ?? '').isEmpty
                          ? null
                          : DateTime.parse(visit['check_out'] as String);
                      return GymCard(
                        child: ListTile(
                          leading: const Icon(
                            Icons.check_circle_rounded,
                            color: gymAccent,
                          ),
                          title: const Text('Present'),
                          subtitle: Text(
                            '${attendanceSessionLabel(checkIn.toLocal())} · In ${DateFormat('h:mm a').format(checkIn.toLocal())}'
                            '${checkOut == null ? ' · Still checked in' : ' · Out ${DateFormat('h:mm a').format(checkOut.toLocal())}'}',
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

class _AttendanceCalendar extends StatelessWidget {
  const _AttendanceCalendar({
    required this.month,
    required this.selectedDate,
    required this.presentDays,
    required this.onSelect,
  });

  final DateTime month;
  final DateTime selectedDate;
  final Set<String> presentDays;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month, 1);
    final start = first.subtract(Duration(days: first.weekday % 7));
    final today = DateUtils.dateOnly(DateTime.now());
    return Column(
      children: [
        Row(
          children: const ['S', 'M', 'T', 'W', 'T', 'F', 'S']
              .map(
                (day) => Expanded(
                  child: Center(
                    child: Text(
                      day,
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 4),
        for (var week = 0; week < 6; week++)
          Row(
            children: [
              for (var weekday = 0; weekday < 7; weekday++)
                Expanded(
                  child: _dayCell(
                    context,
                    start.add(Duration(days: week * 7 + weekday)),
                    today,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _dayCell(BuildContext context, DateTime date, DateTime today) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final key = DateFormat('yyyy-MM-dd').format(date);
    final inMonth = date.month == month.month;
    final present = presentDays.contains(key);
    final isSelected = DateUtils.isSameDay(date, selectedDate);
    final future = date.isAfter(today);
    final color = present
        ? _attendancePresentColor(context)
        : date.isBefore(today)
        ? _attendanceAbsentColor(context)
        : _attendanceUpcomingColor(context);
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        color: color,
        shape: CircleBorder(
          side: BorderSide(
            color: isSelected ? scheme.primary : Colors.transparent,
            width: isSelected ? 1.6 : 0,
          ),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: inMonth && !future ? () => onSelect(date) : null,
          child: SizedBox(
            height: 34,
            child: Center(
              child: Text(
                '${date.day}',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: !inMonth
                      ? Theme.of(
                          context,
                        ).colorScheme.onSurfaceVariant.withValues(alpha: .35)
                      : future
                      ? Theme.of(
                          context,
                        ).colorScheme.onSurfaceVariant.withValues(alpha: .42)
                      : inMonth
                      ? present
                            ? _attendancePresentTextColor(context)
                            : date.isBefore(today)
                            ? (dark
                                  ? const Color(0xFFFFB8B0)
                                  : const Color(0xFF8C3030))
                            : scheme.onSurfaceVariant
                      : null,
                  fontWeight: present || isSelected ? FontWeight.w800 : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Color _attendancePresentColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFF174D37)
    : const Color(0xFFE1F5E8);

Color _attendancePresentTextColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFFA5F3C1)
    : const Color(0xFF166534);

Color _attendanceAbsentColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFF512E3A)
    : const Color(0xFFFCEAEA);

Color _attendanceUpcomingColor(BuildContext context) =>
    Theme.of(context).colorScheme.surfaceContainerHighest;

class _CalendarLegend extends StatelessWidget {
  const _CalendarLegend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 5),
      Text(label, style: Theme.of(context).textTheme.labelSmall),
    ],
  );
}

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  Future<void> _editTrainingSessions(
    BuildContext context,
    WidgetRef ref,
    GymStore store,
  ) async {
    final fullConfig = await store.trainingSessionsFullConfig();
    if (!context.mounted) return;

    var showTime = fullConfig['show_time'] == true;
    final List<Map<String, String>> sessionItems = [];
    final rawList = fullConfig['sessions'] as List? ?? [];

    for (final item in rawList) {
      if (item is Map) {
        sessionItems.add({
          'id':
              item['id']?.toString() ??
              'session_${DateTime.now().millisecondsSinceEpoch}',
          'name': item['name']?.toString() ?? 'Session',
          'startTime': item['startTime']?.toString() ?? '06:00',
          'endTime': item['endTime']?.toString() ?? '11:00',
        });
      }
    }

    if (sessionItems.isEmpty) {
      sessionItems.addAll([
        {
          'id': 'AM',
          'name': 'Morning session',
          'startTime': '06:00',
          'endTime': '11:00',
        },
        {
          'id': 'PM',
          'name': 'Evening session',
          'startTime': '16:00',
          'endTime': '21:00',
        },
        {
          'id': 'Full day',
          'name': 'Full-day session',
          'startTime': '06:00',
          'endTime': '21:00',
        },
      ]);
    }

    final controllers = sessionItems
        .map((s) => TextEditingController(text: s['name']))
        .toList();
    final formKey = GlobalKey<FormState>();

    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => AlertDialog(
          title: const Text('Training sessions & batches'),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // const Text(
                  //   'Configure session names, custom batches, and optional timing shown across dropdowns and filters.',
                  // ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: showTime,
                    title: const Text(
                      'Include session times in dropdowns',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                    subtitle: const Text(
                      'Shows start and end times next to session names',
                      style: TextStyle(fontSize: 12),
                    ),
                    onChanged: (val) =>
                        updateDialog(() => showTime = val ?? false),
                  ),
                  const Divider(height: 16),
                  ...List.generate(sessionItems.length, (index) {
                    final item = sessionItems[index];
                    final controller = controllers[index];
                    final startStr = item['startTime'] ?? '06:00';
                    final endStr = item['endTime'] ?? '11:00';
                    final startParts = startStr.split(':');
                    final endParts = endStr.split(':');
                    final startTimeVal = TimeOfDay(
                      hour: int.tryParse(startParts[0]) ?? 6,
                      minute:
                          int.tryParse(
                            startParts.length > 1 ? startParts[1] : '00',
                          ) ??
                          0,
                    );
                    final endTimeVal = TimeOfDay(
                      hour: int.tryParse(endParts[0]) ?? 11,
                      minute:
                          int.tryParse(
                            endParts.length > 1 ? endParts[1] : '00',
                          ) ??
                          0,
                    );

                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color:
                            Theme.of(dialogContext).brightness ==
                                Brightness.dark
                            ? const Color(0xFF1E293B)
                            : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color:
                              Theme.of(dialogContext).brightness ==
                                  Brightness.dark
                              ? const Color(0xFF334155)
                              : Colors.black12,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: controller,
                                  decoration: InputDecoration(
                                    labelText: 'Session name #${index + 1}',
                                    isDense: true,
                                  ),
                                  maxLength: 40,
                                  validator: (value) =>
                                      (value ?? '').trim().isEmpty
                                      ? 'Enter a session name.'
                                      : null,
                                ),
                              ),
                              if (sessionItems.length > 1)
                                IconButton(
                                  tooltip: 'Delete session',
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    color: Color(0xFFEF4444),
                                    size: 20,
                                  ),
                                  onPressed: () => updateDialog(() {
                                    controllers[index].dispose();
                                    controllers.removeAt(index);
                                    sessionItems.removeAt(index);
                                  }),
                                ),
                            ],
                          ),
                          if (showTime) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () async {
                                      final picked = await showTimePicker(
                                        context: dialogContext,
                                        initialTime: startTimeVal,
                                      );
                                      if (picked != null) {
                                        updateDialog(() {
                                          final h = picked.hour
                                              .toString()
                                              .padLeft(2, '0');
                                          final m = picked.minute
                                              .toString()
                                              .padLeft(2, '0');
                                          item['startTime'] = '$h:$m';
                                        });
                                      }
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            Theme.of(
                                                  dialogContext,
                                                ).brightness ==
                                                Brightness.dark
                                            ? const Color(0xFF0F172A)
                                            : Colors.white,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: Colors.black26,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.login_rounded,
                                            size: 16,
                                            color: gymAccent,
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                const Text(
                                                  'START TIME',
                                                  style: TextStyle(
                                                    fontSize: 9,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                                Text(
                                                  startTimeVal.format(
                                                    dialogContext,
                                                  ),
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () async {
                                      final picked = await showTimePicker(
                                        context: dialogContext,
                                        initialTime: endTimeVal,
                                      );
                                      if (picked != null) {
                                        updateDialog(() {
                                          final h = picked.hour
                                              .toString()
                                              .padLeft(2, '0');
                                          final m = picked.minute
                                              .toString()
                                              .padLeft(2, '0');
                                          item['endTime'] = '$h:$m';
                                        });
                                      }
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            Theme.of(
                                                  dialogContext,
                                                ).brightness ==
                                                Brightness.dark
                                            ? const Color(0xFF0F172A)
                                            : Colors.white,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: Colors.black26,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.logout_rounded,
                                            size: 16,
                                            color: gymAccent,
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                const Text(
                                                  'END TIME',
                                                  style: TextStyle(
                                                    fontSize: 9,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                                Text(
                                                  endTimeVal.format(
                                                    dialogContext,
                                                  ),
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 4),
                  OutlinedButton.icon(
                    onPressed: () => updateDialog(() {
                      final newId =
                          'session_${DateTime.now().millisecondsSinceEpoch}';
                      sessionItems.add({
                        'id': newId,
                        'name': 'Batch ${sessionItems.length + 1}',
                        'startTime': '06:00',
                        'endTime': '11:00',
                      });
                      controllers.add(
                        TextEditingController(
                          text: 'Batch ${sessionItems.length + 1}',
                        ),
                      );
                    }),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Add session field'),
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
              child: const Text('Save sessions'),
            ),
          ],
        ),
      ),
    );

    if (accepted != true) {
      for (final c in controllers) {
        c.dispose();
      }
      return;
    }

    final List<Map<String, String>> finalSessions = [];
    for (var i = 0; i < sessionItems.length; i++) {
      final item = sessionItems[i];
      final newName = controllers[i].text.trim();
      finalSessions.add({
        'id': item['id'] ?? 'AM',
        'name': newName.isNotEmpty ? newName : (item['name'] ?? 'Session'),
        'startTime': item['startTime'] ?? '06:00',
        'endTime': item['endTime'] ?? '11:00',
      });
      controllers[i].dispose();
    }

    await store.saveTrainingSessionConfig(
      showTime: showTime,
      sessions: finalSessions,
    );
    ref.read(refreshProvider.notifier).state++;
    if (context.mounted) {
      showMessage(context, 'Training session configuration updated.');
    }
  }

  Future<void> _resetCloudPassword(BuildContext context) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.email == null || user.email!.isEmpty) {
      showMessage(
        context,
        'Cloud account is not signed in. Sign in to your cloud account first.',
      );
      return;
    }

    final formKey = GlobalKey<FormState>();
    final currentPassword = TextEditingController();
    final newPassword = TextEditingController();
    final confirmPassword = TextEditingController();
    var obscureCurrent = true;
    var obscureNew = true;
    var obscureConfirm = true;

    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => AlertDialog(
          title: const Text('Reset cloud password'),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: currentPassword,
                    obscureText: obscureCurrent,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.lock_outline_rounded),
                      labelText: 'Current password',
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscureCurrent
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => updateDialog(
                          () => obscureCurrent = !obscureCurrent,
                        ),
                      ),
                    ),
                    validator: (v) =>
                        (v ?? '').isEmpty ? 'Enter current password.' : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: newPassword,
                    obscureText: obscureNew,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.lock_reset_rounded),
                      labelText: 'New password (8+ characters)',
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscureNew
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () =>
                            updateDialog(() => obscureNew = !obscureNew),
                      ),
                    ),
                    validator: (v) => (v ?? '').length < 8
                        ? 'Use at least 8 characters.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: confirmPassword,
                    obscureText: obscureConfirm,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(
                        Icons.check_circle_outline_rounded,
                      ),
                      labelText: 'Again new password',
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscureConfirm
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => updateDialog(
                          () => obscureConfirm = !obscureConfirm,
                        ),
                      ),
                    ),
                    validator: (v) {
                      if (v != newPassword.text) {
                        return 'Passwords do not match.';
                      }
                      return null;
                    },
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
              child: const Text('Reset password'),
            ),
          ],
        ),
      ),
    );

    final currPass = currentPassword.text;
    final newPass = newPassword.text;

    await Future<void>.delayed(const Duration(milliseconds: 250));
    currentPassword.dispose();
    newPassword.dispose();
    confirmPassword.dispose();

    if (accepted == true) {
      try {
        final cred = EmailAuthProvider.credential(
          email: user.email!,
          password: currPass,
        );
        await user.reauthenticateWithCredential(cred);
        await user.updatePassword(newPass);
        if (context.mounted) {
          showMessage(context, 'Password updated successfully.');
        }
      } catch (error) {
        if (context.mounted) {
          final msg = error.toString().replaceFirst('Bad state: ', '');
          showMessage(
            context,
            msg.contains('wrong-password') || msg.contains('invalid-credential')
                ? 'Incorrect current password.'
                : msg,
          );
        }
      }
    }
  }

  Future<void> _resetDevicePin(BuildContext context, WidgetRef ref) async {
    final store = ref.read(gymStoreProvider);
    final session = ref.read(sessionProvider);
    if (session == null) return;

    final formKey = GlobalKey<FormState>();
    final currentPin = TextEditingController();
    final newPin = TextEditingController();
    final confirmPin = TextEditingController();
    var obscureCurrent = true;
    var obscureNew = true;
    var obscureConfirm = true;

    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => AlertDialog(
          title: const Text('Reset device PIN'),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: currentPin,
                    obscureText: obscureCurrent,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.pin_outlined),
                      labelText: 'Current 6-digit PIN',
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscureCurrent
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => updateDialog(
                          () => obscureCurrent = !obscureCurrent,
                        ),
                      ),
                    ),
                    validator: (v) => (v ?? '').length != 6
                        ? 'Enter current 6-digit PIN.'
                        : null,
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: newPin,
                    obscureText: obscureNew,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.password_rounded),
                      labelText: 'New 6-digit PIN',
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscureNew
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () =>
                            updateDialog(() => obscureNew = !obscureNew),
                      ),
                    ),
                    validator: (v) =>
                        (v ?? '').length != 6 ? 'Use a 6-digit PIN.' : null,
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: confirmPin,
                    obscureText: obscureConfirm,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      prefixIcon: const Icon(
                        Icons.check_circle_outline_rounded,
                      ),
                      labelText: 'Again new PIN',
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscureConfirm
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => updateDialog(
                          () => obscureConfirm = !obscureConfirm,
                        ),
                      ),
                    ),
                    validator: (v) =>
                        v != newPin.text ? 'PINs do not match.' : null,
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
              child: const Text('Reset PIN'),
            ),
          ],
        ),
      ),
    );

    final currP = currentPin.text.trim();
    final newP = newPin.text.trim();

    await Future<void>.delayed(const Duration(milliseconds: 250));
    currentPin.dispose();
    newPin.dispose();
    confirmPin.dispose();

    if (accepted == true) {
      try {
        final authSession = await store.authenticate(currP, userId: session.id);
        if (authSession == null) {
          if (context.mounted) {
            showMessage(context, 'Incorrect current 6-digit PIN.');
          }
          return;
        }
        if (session.isAdmin) {
          await store.updateAdminPin(newP);
        } else {
          await store.updateStaffPin(session.id, newP);
        }
        if (context.mounted) {
          showMessage(context, 'Device PIN updated successfully.');
        }
      } catch (error) {
        if (context.mounted) {
          showMessage(
            context,
            error.toString().replaceFirst('Bad state: ', ''),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(gymStoreProvider);
    ref.watch(refreshProvider);
    final session = ref.watch(sessionProvider)!;
    final admin = session.isAdmin;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        // GYM CORE CARD (TOP)
        GymCard(
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            children: [
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 5,
                ),
                leading: const Icon(Icons.apartment_rounded),
                title: const Text('Gym profile'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _editGym(context, ref, store),
              ),
              if (admin)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 5,
                  ),
                  leading: const Icon(Icons.schedule_rounded),
                  title: const Text('Training sessions'),
                  subtitle: const Text(
                    'Edit morning, evening and full-day names',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _editTrainingSessions(context, ref, store),
                ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 5,
                ),
                leading: const Icon(Icons.qr_code_2_rounded),
                title: const Text('Gym UPI QR'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showGymUpiQrDialog(context, store),
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 5,
                ),
                leading: const Icon(Icons.fitness_center_rounded),
                title: const Text('Equipment'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const EquipmentPage()),
                ),
              ),
              if (admin)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 5,
                  ),
                  leading: const Icon(Icons.card_membership_outlined),
                  title: const Text('Membership plans'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const PlansPage()),
                  ),
                ),
              if (admin)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 5,
                  ),
                  leading: const Icon(Icons.badge_outlined),
                  title: const Text('Staffs'),
                  subtitle: const Text('Staff accounts & check-in / check-out'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const StaffPage()),
                  ),
                ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 5,
                ),
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('Reminder schedule'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ReminderRulesPage()),
                ),
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 5,
                ),
                leading: const Icon(Icons.notifications_active_outlined),
                title: const Text('Notifications'),
                trailing: VaultToggleSwitch(
                  value: ref.read(reminderProvider).notificationsEnabled,
                  onChanged: (enabled) async {
                    final allowed = await ref
                        .read(reminderProvider)
                        .setNotificationsEnabled(enabled);

                    ref.read(refreshProvider.notifier).state++;

                    if (!context.mounted) return;

                    if (enabled && !allowed) {
                      showMessage(
                        context,
                        kIsWeb
                            ? ref.read(reminderProvider).webReminderError ??
                                  'On iPhone, add GymPulse to the Home Screen and allow notifications.'
                            : 'Allow notifications in device settings to turn them on.',
                      );
                    }
                  },
                ),
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 5,
                ),
                leading: const Icon(Icons.palette_outlined),
                title: const Text('Theme'),
                trailing: SkyThemeToggleSwitch(
                  isDark: ref.watch(themeModeProvider) == ThemeMode.dark,
                  onChanged: (isDark) {
                    final next = isDark ? ThemeMode.dark : ThemeMode.light;
                    ref.read(themeModeProvider.notifier).state = next;
                    unawaited(saveThemeMode(next));
                  },
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 18),

        // SUBSCRIPTION, SYNC & BACKUP CARD (BELOW)
        GymCard(
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            children: [
              if (admin)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 5,
                  ),
                  leading: const Icon(Icons.workspace_premium_outlined),
                  title: const Text('Subscription packages'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const SubscriptionPackagesPage(),
                    ),
                  ),
                ),
              ValueListenableBuilder<String>(
                valueListenable: ref.read(firestoreSyncProvider).status,
                builder: (context, status, _) => ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 5,
                  ),
                  leading: Icon(
                    status == 'Synced'
                        ? Icons.cloud_done_outlined
                        : Icons.cloud_sync_outlined,
                    color: status == 'Synced' ? const Color(0xFF37C978) : null,
                  ),
                  title: const Text('Cloud data sync'),
                  subtitle: Text(
                    status,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  trailing: IconButton(
                    tooltip: 'Sync now',
                    onPressed: () => unawaited(
                      ref
                          .read(firestoreSyncProvider)
                          .connect(
                            localRole: session.role,
                            ownerName: session.name,
                          ),
                    ),
                    icon: const Icon(Icons.sync_rounded),
                  ),
                ),
              ),
              if (admin) ...[
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 5,
                  ),
                  leading: const Icon(Icons.lock_reset_rounded),
                  title: const Text('Reset cloud password'),
                  subtitle: const Text(
                    'Change password with current password confirmation',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _resetCloudPassword(context),
                ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 5,
                  ),
                  leading: const Icon(Icons.pin_outlined),
                  title: const Text('Reset device PIN'),
                  subtitle: const Text(
                    'Change 6-digit PIN for quick device unlock',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _resetDevicePin(context, ref),
                ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 5,
                  ),
                  leading: const Icon(Icons.group_outlined),
                  title: const Text('Export member list'),
                  onTap: () async {
                    final rows = await store.members();
                    await ReportService.exportMembersCsv(rows);
                  },
                ),
              ],
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 5,
                ),
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('About app'),
                subtitle: const Text('Owned & developed by TechGajana'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AboutAppPage()),
                ),
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 5,
                ),
                leading: const Icon(Icons.fingerprint_rounded),
                title: const Text('Biometric integration'),
                subtitle: const Text(
                  'For Biometric integration, submit your interest.',
                ),
                trailing: FilledButton.tonal(
                  onPressed: () =>
                      _openBiometricRequestDialog(context, ref, store),
                  child: const Text('Submit a request'),
                ),
                onTap: () => _openBiometricRequestDialog(context, ref, store),
              ),
            ],
          ),
        ),

        const SizedBox(height: 18),

        // SIGN OUT CARD
        GymCard(
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 12,
            ),
            leading: const Icon(Icons.logout_rounded, color: Color(0xFFCE3E3E)),
            title: const Text(
              'Sign out',
              style: TextStyle(
                color: Color(0xFFCE3E3E),
                fontWeight: FontWeight.w600,
              ),
            ),
            onTap: () async {
              await FirebaseAccountService().signOut();
              await ref.read(gymStoreProvider).clearRememberedSession();
              ref.read(sessionProvider.notifier).state = null;
              ref.read(refreshProvider.notifier).state++;
            },
          ),
        ),
      ],
    );
  }

  Future<void> _openBiometricRequestDialog(
    BuildContext context,
    WidgetRef ref,
    GymStore store,
  ) async {
    final profile = await store.gymProfile();
    final session = ref.read(sessionProvider);
    final sync = ref.read(firestoreSyncProvider);
    final user = FirebaseAuth.instance.currentUser;
    if (!context.mounted) return;

    final gymName = (profile['name']?.toString() ?? '').trim();
    final defaultName = (session?.name ?? '').trim().isNotEmpty
        ? session!.name.trim()
        : (user?.displayName ?? '').trim().isNotEmpty
        ? user!.displayName!.trim()
        : gymName;
    final defaultPhone = (profile['phone']?.toString() ?? '').trim();
    final ownerEmail = (user?.email ?? '').trim();

    final submitted = await showDialog<bool>(
      context: context,
      builder: (_) => _BiometricRequestDialog(
        initialName: defaultName,
        initialPhone: defaultPhone,
        gymId: sync.tenantId ?? store.tenantId,
        gymName: gymName.isEmpty ? 'Gym' : gymName,
        ownerUid: user?.uid ?? '',
        ownerName: defaultName,
        ownerEmail: ownerEmail,
      ),
    );
    if (submitted == true && context.mounted) {
      showMessage(context, 'Biometric integration request submitted!');
    }
  }

  Future<void> _editGym(
    BuildContext context,
    WidgetRef ref,
    GymStore store,
  ) async {
    final current = await store.gymProfile();
    final currentTagline = await store.setting('gym.tagline.v1', '');
    final currentMoto = await store.setting('gym.moto.v1', '');
    final currentLastAdmission = await store.setting(
      'gym.last_admission_no.v1',
      '0',
    );
    final currentAdmissionFee = await store.setting(
      'gym.default_admission_fee.v1',
      '0',
    );
    final currentUpiId = await store.setting('gym.upi_id.v1', '');
    final r2Assets = R2AssetService();
    final originalUpiQr = await store.setting('gym.upi_qr_image.v1', '');
    final originalLogo = await store.setting('gym.logo_image.v1', '');
    Uint8List? originalUpiQrBytes;
    Uint8List? originalLogoBytes;
    try {
      originalUpiQrBytes = await r2Assets.loadImage(originalUpiQr);
    } catch (error) {
      debugPrint('GymPulse could not load the UPI QR from R2: $error');
    }
    try {
      originalLogoBytes = await r2Assets.loadImage(originalLogo);
    } catch (error) {
      debugPrint('GymPulse could not load the gym logo from R2: $error');
    }
    var upiQrBase64 = originalUpiQrBytes == null
        ? (R2AssetService.isR2Reference(originalUpiQr) ? '' : originalUpiQr)
        : base64Encode(originalUpiQrBytes);
    var logoBase64 = originalLogoBytes == null
        ? (R2AssetService.isR2Reference(originalLogo) ? '' : originalLogo)
        : base64Encode(originalLogoBytes);
    var upiQrChanged = false;
    var logoChanged = false;
    final session = ref.read(sessionProvider);
    final canEditGymLogo =
        session?.isAdmin == true &&
        store.packageTimerActive &&
        store.selectedBillingCycle.toLowerCase() == 'yearly';
    final refreshNotifier = ref.read(refreshProvider.notifier);
    final sessionNotifier = ref.read(sessionProvider.notifier);
    final sync = ref.read(firestoreSyncProvider);
    final adminRows = await store.db.query(
      'users',
      where: "role='ADMIN'",
      limit: 1,
    );
    final adminRow = adminRows.isEmpty ? null : adminRows.first;
    final currentUsername = (session?.name.trim().isNotEmpty ?? false)
        ? session!.name.trim()
        : (adminRow?['name'] as String? ?? '');
    final currentEmail =
        (FirebaseAuth.instance.currentUser?.email?.trim().isNotEmpty ?? false)
        ? FirebaseAuth.instance.currentUser!.email!.trim()
        : (adminRow?['email'] as String? ?? '');

    final name = TextEditingController(text: current['name'] as String);
    final usernameController = TextEditingController(text: currentUsername);
    final emailController = TextEditingController(text: currentEmail);
    final tagline = TextEditingController(text: currentTagline);
    final moto = TextEditingController(text: currentMoto);
    final address = TextEditingController(text: current['address'] as String);
    final phone = TextEditingController(text: current['phone'] as String);
    final lastAdmission = TextEditingController(text: currentLastAdmission);
    final admissionFee = TextEditingController(text: currentAdmissionFee);
    final upiId = TextEditingController(text: currentUpiId);
    final gymId = TextEditingController(
      text: ((current['gym_id'] as String?)?.trim().isNotEmpty ?? false)
          ? current['gym_id'] as String
          : (current['name'] as String)
                .toUpperCase()
                .replaceAll(RegExp(r'[^A-Z0-9]+'), '-')
                .replaceAll(RegExp(r'^-|-$'), ''),
    );
    final form = GlobalKey<FormState>();
    Future<void> showLogoUpgrade(BuildContext dialogContext) async {
      await showDialog<void>(
        context: dialogContext,
        builder: (upgradeContext) => AlertDialog(
          icon: const Icon(Icons.lock_outline_rounded),
          title: const Text('Gym logo is locked'),
          content: const Text(
            'Custom gym logos are available to gym owners with an active yearly subscription.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(upgradeContext),
              child: const Text('Not now'),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(upgradeContext);
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const SubscriptionPackagesPage(),
                  ),
                );
              },
              icon: const Icon(Icons.workspace_premium_outlined),
              label: const Text('View packages'),
            ),
          ],
        ),
      );
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Gym profile'),
        content: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatefulBuilder(
                  builder: (ctx, setLogoState) {
                    Uint8List? logoBytes;
                    if (logoBase64.isNotEmpty) {
                      try {
                        logoBytes = base64Decode(logoBase64);
                      } catch (_) {}
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: logoBytes != null
                                ? Image.memory(
                                    logoBytes,
                                    width: 72,
                                    height: 72,
                                    fit: BoxFit.contain,
                                  )
                                : Image.asset(
                                    'assets/images/gympulse_logo.png',
                                    width: 72,
                                    height: 72,
                                    fit: BoxFit.contain,
                                  ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () async {
                                  if (!canEditGymLogo) {
                                    await showLogoUpgrade(ctx);
                                    return;
                                  }
                                  final file = await ImagePicker().pickImage(
                                    source: ImageSource.gallery,
                                    maxWidth: 512,
                                    imageQuality: 85,
                                  );
                                  if (file == null) return;
                                  final bytes = await file.readAsBytes();
                                  if (ctx.mounted) {
                                    setLogoState(() {
                                      logoBase64 = base64Encode(bytes);
                                      logoChanged = true;
                                    });
                                  }
                                },
                                icon: Icon(
                                  canEditGymLogo
                                      ? Icons.image_outlined
                                      : Icons.lock_outline_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  canEditGymLogo
                                      ? logoBytes == null &&
                                                !R2AssetService.isR2Reference(
                                                  originalLogo,
                                                )
                                            ? 'Add gym logo'
                                            : 'Change gym logo'
                                      : 'Gym logo · Yearly plan',
                                ),
                              ),
                            ),
                            if (logoBytes != null ||
                                R2AssetService.isR2Reference(originalLogo) ||
                                originalLogo.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              IconButton(
                                tooltip: 'Reset to default logo',
                                onPressed: () {
                                  if (!canEditGymLogo) {
                                    showLogoUpgrade(ctx);
                                    return;
                                  }
                                  setLogoState(() {
                                    logoBase64 = '';
                                    logoChanged = true;
                                  });
                                },
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                    );
                  },
                ),
                TextFormField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Gym name'),
                  maxLength: 100,
                  validator: (v) => (v ?? '').trim().length < 2
                      ? 'Enter at least 2 characters.'
                      : null,
                ),
                TextFormField(
                  controller: usernameController,
                  decoration: const InputDecoration(
                    labelText: 'Username / Owner name',
                    hintText: 'e.g. alex_morgan or ironcore',
                  ),
                  maxLength: 60,
                  validator: (v) {
                    final val = (v ?? '').trim();
                    if (val.length < 2) {
                      return 'Enter a username (2+ characters).';
                    }
                    return null;
                  },
                ),
                TextFormField(
                  controller: emailController,
                  decoration: const InputDecoration(
                    labelText: 'Owner email',
                    hintText: 'you@example.com',
                  ),
                  keyboardType: TextInputType.emailAddress,
                  validator: (v) {
                    final val = (v ?? '').trim();
                    if (val.isEmpty) return null;
                    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(val)) {
                      return 'Enter a valid email address.';
                    }
                    return null;
                  },
                ),
                // TextFormField(
                //   controller: tagline,
                //   decoration: const InputDecoration(
                //     labelText: 'Tagline',
                //     hintText: 'e.g. Train Hard, Stay Consistent',
                //   ),
                //   maxLength: 120,
                // ),
                TextFormField(
                  controller: moto,
                  decoration: const InputDecoration(
                    labelText: 'Tagline',
                    hintText: 'Shown on payment bills & receipts',
                  ),
                  maxLength: 140,
                ),
                TextFormField(
                  controller: address,
                  decoration: const InputDecoration(labelText: 'Address'),
                  maxLength: 300,
                  validator: (v) => (v ?? '').trim().length > 300
                      ? 'Address must be 300 characters or fewer.'
                      : null,
                ),
                TextFormField(
                  controller: phone,
                  decoration: const InputDecoration(labelText: 'Phone'),
                  keyboardType: TextInputType.phone,
                  maxLength: 20,
                  validator: (v) {
                    final value = (v ?? '').trim();
                    if (value.isEmpty) return null;
                    final digits = value.replaceAll(RegExp(r'\D'), '');
                    return RegExp(r'^\+?[0-9 ()-]+$').hasMatch(value) &&
                            digits.length >= 7 &&
                            digits.length <= 15
                        ? null
                        : 'Enter a valid phone number.';
                  },
                ),
                TextFormField(
                  controller: lastAdmission,
                  decoration: const InputDecoration(
                    labelText: 'Last admission number',
                    helperText: 'Next new member auto-increments from this.',
                  ),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  validator: (v) => int.tryParse((v ?? '').trim()) == null
                      ? 'Enter a valid number.'
                      : null,
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: admissionFee,
                  decoration: const InputDecoration(
                    labelText: 'Default admission fee (₹)',
                    prefixText: '₹ ',
                  ),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  validator: (v) {
                    final n = int.tryParse((v ?? '').trim());
                    return n == null || n < 0 ? 'Enter 0 or more.' : null;
                  },
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: gymId,
                  maxLength: 16,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Gym ID / member code prefix',
                    helperText: 'Letters, numbers and hyphens only.',
                  ),
                  validator: (value) =>
                      RegExp(
                        r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,14}[A-Za-z0-9])?$',
                      ).hasMatch((value ?? '').trim())
                      ? null
                      : 'Use 1–16 letters, numbers or internal hyphens.',
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: upiId,
                  decoration: const InputDecoration(
                    labelText: 'Gym UPI ID',
                    hintText: 'e.g. mygym@okhdfcbank',
                  ),
                ),
                const SizedBox(height: 10),
                StatefulBuilder(
                  builder: (ctx, setDialogState) {
                    Uint8List? previewBytes;
                    if (upiQrBase64.isNotEmpty) {
                      try {
                        previewBytes = base64Decode(upiQrBase64);
                      } catch (_) {}
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (previewBytes != null) ...[
                          Center(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.memory(
                                previewBytes,
                                width: 120,
                                height: 120,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () async {
                                  final file = await ImagePicker().pickImage(
                                    source: ImageSource.gallery,
                                    maxWidth: 800,
                                    imageQuality: 85,
                                  );
                                  if (file == null) return;
                                  final bytes = await file.readAsBytes();
                                  setDialogState(() {
                                    upiQrBase64 = base64Encode(bytes);
                                    upiQrChanged = true;
                                  });
                                },
                                icon: const Icon(
                                  Icons.qr_code_2_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  previewBytes == null
                                      ? 'Upload UPI QR image'
                                      : 'Change QR image',
                                ),
                              ),
                            ),
                            if (previewBytes != null ||
                                R2AssetService.isR2Reference(originalUpiQr) ||
                                originalUpiQr.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              IconButton(
                                tooltip: 'Remove QR image',
                                onPressed: () => setDialogState(() {
                                  upiQrBase64 = '';
                                  upiQrChanged = true;
                                }),
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                            ],
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(c, true);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final profile = {
      'name': name.text.trim(),
      'address': address.text.trim(),
      'phone': phone.text.trim(),
      'gym_id': gymId.text.trim().toUpperCase(),
    };
    final taglineValue = tagline.text.trim();
    final motoValue = moto.text.trim();
    final lastAdmissionValue =
        '${int.tryParse(lastAdmission.text.trim()) ?? 0}';
    final admissionFeeValue = '${int.tryParse(admissionFee.text.trim()) ?? 0}';
    final upiIdValue = upiId.text.trim();
    final newUsername = usernameController.text.trim();
    final newEmail = emailController.text.trim();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    name.dispose();
    usernameController.dispose();
    emailController.dispose();
    tagline.dispose();
    moto.dispose();
    address.dispose();
    phone.dispose();
    lastAdmission.dispose();
    admissionFee.dispose();
    gymId.dispose();
    upiId.dispose();
    if (ok == true) {
      final tenantId = sync.tenantId ?? store.tenantId;
      var upiQrReference = originalUpiQr;
      var logoReference = originalLogo;
      Uint8List? savedLogoBytes = originalLogoBytes;
      final migrateLegacyQr =
          originalUpiQr.isNotEmpty &&
          !R2AssetService.isR2Reference(originalUpiQr);
      final migrateLegacyLogo =
          originalLogo.isNotEmpty &&
          !R2AssetService.isR2Reference(originalLogo);
      if (upiQrChanged || migrateLegacyQr) {
        final bytes = upiQrBase64.isEmpty ? null : base64Decode(upiQrBase64);
        upiQrReference = bytes == null
            ? ''
            : await r2Assets.uploadImage(
                tenantId: tenantId,
                type: 'upi-qr',
                bytes: bytes,
                contentType: R2AssetService.detectContentType(bytes),
              );
      }
      if (logoChanged || migrateLegacyLogo) {
        final bytes = logoBase64.isEmpty ? null : base64Decode(logoBase64);
        logoReference = bytes == null
            ? ''
            : await r2Assets.uploadImage(
                tenantId: tenantId,
                type: 'logo',
                bytes: bytes,
                contentType: R2AssetService.detectContentType(bytes),
              );
        savedLogoBytes = bytes;
      }
      await store.saveGym(profile);
      await store.setSetting('gym.tagline.v1', taglineValue);
      await store.setSetting('gym.moto.v1', motoValue);
      await store.setSetting('gym.last_admission_no.v1', lastAdmissionValue);
      await store.setSetting('gym.default_admission_fee.v1', admissionFeeValue);
      await store.setSetting('gym.upi_id.v1', upiIdValue);
      if (upiQrChanged || migrateLegacyQr) {
        await store.setSetting('gym.upi_qr_image.v1', upiQrReference);
      }
      if (logoChanged || migrateLegacyLogo) {
        await store.setSetting('gym.logo_image.v1', logoReference);
      }
      if (originalUpiQr != upiQrReference) {
        await r2Assets.deleteImage(originalUpiQr);
      }
      if (originalLogo != logoReference) {
        await r2Assets.deleteImage(originalLogo);
      }
      if (logoChanged && logoReference.isEmpty) {
        setCustomGymLogoBytes(null);
      } else if (savedLogoBytes != null &&
          R2AssetService.isR2Reference(logoReference)) {
        setCustomGymLogoBytes(savedLogoBytes);
      }

      await store.updateOwnerLoginIdentity(
        email: newEmail,
        cloudUid: FirebaseAuth.instance.currentUser?.uid ?? '',
        name: newUsername,
      );
      if (session != null && newUsername.isNotEmpty) {
        final updatedSession = Session(
          id: session.id,
          name: newUsername,
          role: session.role,
          cloudUid: session.cloudUid,
        );
        await store.rememberSession(updatedSession);
        sessionNotifier.state = updatedSession;
      }

      if (newUsername.isNotEmpty && newEmail.isNotEmpty) {
        final accounts = FirebaseAccountService();
        await accounts.registerUsernameMapping(newUsername, newEmail);
        await accounts.registerUsernameMapping(profile['name']!, newEmail);
        try {
          await FirebaseAuth.instance.currentUser?.updateDisplayName(
            newUsername,
          );
        } catch (_) {}
      }

      try {
        final tenantId = sync.tenantId ?? store.tenantId;
        final user = FirebaseAuth.instance.currentUser;
        if (tenantId.isNotEmpty && tenantId != 'local') {
          await FirebaseFirestore.instance
              .collection('gyms')
              .doc(tenantId)
              .set({
                'gymId': tenantId,
                'name': profile['name'],
                'ownerName': newUsername,
                if (newEmail.isNotEmpty) 'ownerEmail': newEmail,
                'phone': (profile['phone'] as String? ?? '').isEmpty
                    ? FieldValue.delete()
                    : profile['phone'],
                'address': (profile['address'] as String? ?? '').isEmpty
                    ? FieldValue.delete()
                    : profile['address'],
                'tagline': taglineValue.isEmpty
                    ? FieldValue.delete()
                    : taglineValue,
                'moto': motoValue.isEmpty ? FieldValue.delete() : motoValue,
                'logoBase64': logoBase64.isEmpty
                    ? FieldValue.delete()
                    : logoBase64,
                'email': FieldValue.delete(),
                'username': FieldValue.delete(),
                'ownerUsername': FieldValue.delete(),
                'updatedAt': FieldValue.serverTimestamp(),
                if (user != null) 'ownerUid': user.uid,
              }, SetOptions(merge: true));

          if (user != null) {
            await FirebaseFirestore.instance
                .collection('users')
                .doc(user.uid)
                .collection('gyms')
                .doc(tenantId)
                .set({
                  'name': profile['name'],
                  'username': newUsername,
                  if (newEmail.isNotEmpty) 'ownerEmail': newEmail,
                  'tenantId': tenantId,
                }, SetOptions(merge: true));
          }
        }
      } catch (_) {}
      refreshNotifier.state++;
      if (context.mounted) showMessage(context, 'Gym profile updated.');
    }
  }
}

const _defaultEquipment = <String>[];

const _defaultEquipmentCounts = <String, int>{};

class EquipmentPage extends ConsumerStatefulWidget {
  const EquipmentPage({super.key});

  @override
  ConsumerState<EquipmentPage> createState() => _EquipmentPageState();
}

class _EquipmentPageState extends ConsumerState<EquipmentPage> {
  bool _loading = true;
  List<String> _items = [];
  Map<String, int> _counts = {};
  List<String> _customCategories = [
    'Strength',
    'Cardio',
    'Machines',
    'Accessories',
    'Other',
  ];
  Map<String, String> _itemCategories = {};
  String equipmentFilter = 'All equipment';
  List<String> get categories => ['All equipment', ..._customCategories];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final store = ref.read(gymStoreProvider);
    final rawList = await store.setting(
      'equipment.list.v1',
      jsonEncode(_defaultEquipment),
    );
    final rawCounts = await store.setting(
      'equipment.counts.v1',
      jsonEncode(_defaultEquipmentCounts),
    );
    final rawCategories = await store.setting(
      'equipment.categories.v1',
      jsonEncode(['Strength', 'Cardio', 'Machines', 'Accessories', 'Other']),
    );
    final rawItemCategories = await store.setting(
      'equipment.item_categories.v1',
      '{}',
    );

    List<String> items;
    try {
      final decoded = (jsonDecode(rawList) as List).whereType<String>();
      items = decoded
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList();
    } catch (_) {
      items = [..._defaultEquipment];
    }

    Map<String, int> counts = {};
    try {
      final decoded = jsonDecode(rawCounts) as Map<String, dynamic>;
      for (final entry in decoded.entries) {
        final val = entry.value;
        if (val is num) {
          counts[entry.key] = val.toInt();
        }
      }
    } catch (_) {
      counts = Map<String, int>.from(_defaultEquipmentCounts);
    }

    List<String> loadedCategories;
    try {
      final decoded = (jsonDecode(rawCategories) as List)
          .whereType<String>()
          .map((c) => c.trim())
          .where((c) => c.isNotEmpty && c != 'All equipment')
          .toList();
      loadedCategories = decoded.isNotEmpty
          ? decoded
          : ['Strength', 'Cardio', 'Machines', 'Accessories', 'Other'];
    } catch (_) {
      loadedCategories = [
        'Strength',
        'Cardio',
        'Machines',
        'Accessories',
        'Other',
      ];
    }

    Map<String, String> loadedItemCategories = {};
    try {
      final decoded = jsonDecode(rawItemCategories) as Map<String, dynamic>;
      for (final entry in decoded.entries) {
        if (entry.value is String) {
          loadedItemCategories[entry.key] = entry.value as String;
        }
      }
    } catch (_) {}

    for (final item in items) {
      counts.putIfAbsent(item, () => _defaultEquipmentCounts[item] ?? 0);
    }

    if (!mounted) return;
    setState(() {
      _items = items;
      _counts = counts;
      _customCategories = loadedCategories;
      _itemCategories = loadedItemCategories;
      if (!categories.contains(equipmentFilter)) {
        equipmentFilter = 'All equipment';
      }
      _loading = false;
    });
  }

  Future<void> _save(
    List<String> items,
    Map<String, int> counts, {
    List<String>? customCategories,
    Map<String, String>? itemCategories,
  }) async {
    final store = ref.read(gymStoreProvider);
    final nextCategories = customCategories ?? _customCategories;
    final nextItemCategories = itemCategories ?? _itemCategories;
    await store.setSetting('equipment.list.v1', jsonEncode(items));
    await store.setSetting('equipment.counts.v1', jsonEncode(counts));
    await store.setSetting(
      'equipment.categories.v1',
      jsonEncode(nextCategories),
    );
    await store.setSetting(
      'equipment.item_categories.v1',
      jsonEncode(nextItemCategories),
    );
    if (!mounted) return;
    setState(() {
      _items = items;
      _counts = counts;
      _customCategories = nextCategories;
      _itemCategories = nextItemCategories;
      if (!categories.contains(equipmentFilter)) {
        equipmentFilter = 'All equipment';
      }
    });
    ref.read(refreshProvider.notifier).state++;
  }

  Future<void> _updateCount(String item, int newCount) async {
    if (newCount < 1) return;
    final updatedCounts = Map<String, int>.from(_counts);
    updatedCounts[item] = newCount;
    await _save(_items, updatedCounts);
  }

  Future<void> _setCountDialog(String item) async {
    final current = _counts[item] ?? 1;
    final result = await showDialog<int>(
      context: context,
      builder: (dialogContext) =>
          _EquipmentCountDialog(item: item, current: current),
    );
    if (result != null && result > 0) {
      await _updateCount(item, result);
    }
  }

  Future<void> _editEquipment({String? existing}) async {
    final initialCategory = existing != null
        ? _categoryFor(existing)
        : (_customCategories.isNotEmpty ? _customCategories.first : 'Other');
    final result = await showGeneralDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (dialogContext, _, _) => _EquipmentEditDialog(
        existing: existing,
        initialCount: existing != null ? (_counts[existing] ?? 1) : 1,
        initialCategory: initialCategory,
        categories: List<String>.from(_customCategories),
      ),
      transitionBuilder: (context, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.88, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
    if (result == null || !mounted) return;

    final String name = result['name'] as String;
    final int newCount = result['count'] as int;
    final String chosenCategory = result['category'] as String;
    final List<String> updatedCategories = List<String>.from(
      result['categories'] as List<String>,
    );
    final Map<String, String> renamedCategories = Map<String, String>.from(
      result['renamedCategories'] as Map<String, String>,
    );

    final duplicate = _items.any(
      (item) => item.toLowerCase() == name.toLowerCase() && item != existing,
    );
    if (duplicate) {
      showMessage(context, 'That equipment is already in the list.');
      return;
    }

    final updatedItems = [..._items];
    final updatedCounts = Map<String, int>.from(_counts);
    final updatedItemCategories = Map<String, String>.from(_itemCategories);

    // Apply any category renames or deletions to existing items
    for (final item in updatedItems) {
      final prevCat = updatedItemCategories[item] ?? _categoryFor(item);
      if (renamedCategories.containsKey(prevCat)) {
        updatedItemCategories[item] = renamedCategories[prevCat]!;
      } else if (!updatedCategories.contains(prevCat)) {
        updatedItemCategories[item] = updatedCategories.first;
      }
    }

    if (existing != null) {
      final index = updatedItems.indexOf(existing);
      if (index >= 0) updatedItems[index] = name;
      if (existing != name) {
        updatedCounts.remove(existing);
        updatedItemCategories.remove(existing);
      }
    } else {
      updatedItems.add(name);
    }
    updatedCounts[name] = newCount;
    updatedItemCategories[name] = chosenCategory;
    updatedItems.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    await _save(
      updatedItems,
      updatedCounts,
      customCategories: updatedCategories,
      itemCategories: updatedItemCategories,
    );
  }

  Future<void> _deleteEquipment(String item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove equipment?'),
        content: Text('Remove "$item" from this gym’s equipment list?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final updatedItems = _items.where((name) => name != item).toList();
    final updatedCounts = Map<String, int>.from(_counts)..remove(item);
    await _save(updatedItems, updatedCounts);
  }

  String _categoryFor(String name) {
    final mapped = _itemCategories[name];
    if (mapped != null && _customCategories.contains(mapped)) {
      return mapped;
    }
    final value = name.toLowerCase();
    if (['treadmill', 'bike', 'elliptical', 'rowing'].any(value.contains)) {
      return _customCategories.contains('Cardio')
          ? 'Cardio'
          : _customCategories.first;
    }
    if (['band', 'mat', 'rope'].any(value.contains)) {
      return _customCategories.contains('Accessories')
          ? 'Accessories'
          : _customCategories.first;
    }
    if ([
      'bench',
      'barbell',
      'dumbbell',
      'kettlebell',
      'plates',
      'rack',
      'pull-up',
    ].any(value.contains)) {
      return _customCategories.contains('Strength')
          ? 'Strength'
          : _customCategories.first;
    }
    if (['machine', 'press'].any(value.contains)) {
      return _customCategories.contains('Machines')
          ? 'Machines'
          : _customCategories.first;
    }
    return _customCategories.contains('Other')
        ? 'Other'
        : _customCategories.first;
  }

  int _countForCategory(String category) {
    if (category == 'All equipment') {
      return _counts.values.fold(0, (sum, val) => sum + val);
    }
    return _items
        .where((item) => _categoryFor(item) == category)
        .fold(0, (sum, item) => sum + (_counts[item] ?? 1));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;

    if (_loading) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Equipment'),
          actions: const [GymPulseRefreshAction()],
        ),
        body: const Center(child: GymPulseLoader()),
      );
    }

    final totalUnits = _counts.values.fold(0, (sum, val) => sum + val);
    final filteredItems = equipmentFilter == 'All equipment'
        ? _items
        : _items
              .where((item) => _categoryFor(item) == equipmentFilter)
              .toList();
    final filteredUnits = _countForCategory(equipmentFilter);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Equipment inventory'),
        actions: [
          if (_items.isNotEmpty)
            IconButton(
              tooltip: 'Clear all equipment',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: () async {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (dialogCtx) => AlertDialog(
                    title: const Text('Clear all equipment?'),
                    content: const Text(
                      'Remove all equipment from this list so you can add your own from scratch?',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogCtx, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(dialogCtx, true),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFEF4444),
                        ),
                        child: const Text('Clear all'),
                      ),
                    ],
                  ),
                );
                if (confirm == true) {
                  await _save([], {});
                  if (mounted) showMessage(context, 'All equipment cleared.');
                }
              },
            ),
          const GymPulseRefreshAction(),
        ],
      ),
      floatingActionButton: DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [gymAccent, gymNavAccent],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: gymAccent.withValues(alpha: 0.35),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: FloatingActionButton.extended(
          onPressed: () => _editEquipment(),
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          elevation: 0,
          highlightElevation: 0,
          icon: const Icon(Icons.add_rounded),
          label: const Text(
            'Add equipment',
            style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.2),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 96),
        children: [
          // Total overview card
          GymCard(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: gymAccent.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(
                      Icons.fitness_center_rounded,
                      color: gymAccent,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Total equipment',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_items.length} ${_items.length == 1 ? 'model' : 'models'} · $totalUnits total units',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '$totalUnits',
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w900,
                          letterSpacing: -.8,
                          color: gymAccent,
                        ),
                      ),
                      Text(
                        'UNITS',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Category live filter chips with unit counters
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: categories.map((cat) {
                final selected = equipmentFilter == cat;
                final units = _countForCategory(cat);
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    selected: selected,
                    showCheckmark: false,
                    label: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(cat),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: selected
                                ? Colors.white.withValues(alpha: .24)
                                : theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$units',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: selected
                                  ? Colors.white
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    onSelected: (val) {
                      if (val) setState(() => equipmentFilter = cat);
                    },
                    selectedColor: gymAccent,
                    labelStyle: TextStyle(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected
                          ? Colors.white
                          : theme.colorScheme.onSurface,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        color: selected
                            ? gymAccent
                            : (dark
                                  ? const Color(0xFF1E293B)
                                  : const Color(0xFFE2E8F0)),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),

          // Header for current category & count
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '$equipmentFilter · ${filteredItems.length} types',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.2,
                ),
              ),
              Text(
                '$filteredUnits units',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: gymAccent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          if (filteredItems.isEmpty)
            GymCard(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Center(
                  child: Column(
                    children: [
                      Icon(
                        Icons.fitness_center_rounded,
                        size: 36,
                        color: theme.colorScheme.onSurfaceVariant.withValues(
                          alpha: .4,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _items.isEmpty
                            ? 'Add the equipment available at your gym.'
                            : 'No equipment in this category yet.',
                        style: TextStyle(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Equipment list items with interactive counter
          ...filteredItems.map((item) {
            final category = _categoryFor(item);
            final count = _counts[item] ?? 1;
            final icon = category == 'Cardio'
                ? Icons.directions_run_rounded
                : category == 'Machines'
                ? Icons.precision_manufacturing_outlined
                : category == 'Accessories'
                ? Icons.sports_gymnastics_rounded
                : Icons.fitness_center_rounded;

            return GymCard(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: gymAccent.withValues(alpha: .08),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon, color: gymAccent, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            category,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Interactive counter stepper
                    Container(
                      decoration: BoxDecoration(
                        color: dark
                            ? const Color(0xFF1E293B)
                            : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: dark
                              ? const Color(0xFF334155)
                              : const Color(0xFFE2E8F0),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkWell(
                            borderRadius: const BorderRadius.horizontal(
                              left: Radius.circular(11),
                            ),
                            onTap: count > 1
                                ? () => _updateCount(item, count - 1)
                                : () => _deleteEquipment(item),
                            child: Padding(
                              padding: const EdgeInsets.all(7),
                              child: Icon(
                                count > 1
                                    ? Icons.remove_rounded
                                    : Icons.delete_outline_rounded,
                                size: 16,
                                color: count > 1
                                    ? theme.colorScheme.onSurface
                                    : const Color(0xFFEF4444),
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: () => _setCountDialog(item),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 6,
                              ),
                              child: Text(
                                '$count',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ),
                          InkWell(
                            borderRadius: const BorderRadius.horizontal(
                              right: Radius.circular(11),
                            ),
                            onTap: () => _updateCount(item, count + 1),
                            child: const Padding(
                              padding: const EdgeInsets.all(7),
                              child: Icon(
                                Icons.add_rounded,
                                size: 16,
                                color: gymAccent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    PopupMenuButton<String>(
                      icon: const Icon(Icons.more_vert_rounded, size: 20),
                      onSelected: (action) {
                        if (action == 'edit') {
                          _editEquipment(existing: item);
                        } else if (action == 'count') {
                          _setCountDialog(item);
                        } else {
                          _deleteEquipment(item);
                        }
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: 'count',
                          child: Text('Change quantity'),
                        ),
                        PopupMenuItem(
                          value: 'edit',
                          child: Text('Edit equipment'),
                        ),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _EquipmentCountDialog extends StatefulWidget {
  final String item;
  final int current;

  const _EquipmentCountDialog({required this.item, required this.current});

  @override
  State<_EquipmentCountDialog> createState() => _EquipmentCountDialogState();
}

class _EquipmentCountDialogState extends State<_EquipmentCountDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.current}');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Quantity for ${widget.item}'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
          labelText: 'Number of units',
          suffixText: 'units',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final parsed = int.tryParse(_controller.text.trim());
            if (parsed != null && parsed > 0) {
              Navigator.pop(context, parsed);
            }
          },
          child: const Text('Set'),
        ),
      ],
    );
  }
}

class _EquipmentEditDialog extends StatefulWidget {
  final String? existing;
  final int initialCount;
  final String initialCategory;
  final List<String> categories;

  const _EquipmentEditDialog({
    this.existing,
    required this.initialCount,
    required this.initialCategory,
    required this.categories,
  });

  @override
  State<_EquipmentEditDialog> createState() => _EquipmentEditDialogState();
}

class _EquipmentEditDialogState extends State<_EquipmentEditDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late int _count;
  late String _category;
  late List<String> _categories;
  final Map<String, String> _renamedCategories = {};

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.existing ?? '');
    _count = widget.initialCount;
    _categories = List<String>.from(widget.categories);
    _category = _categories.contains(widget.initialCategory)
        ? widget.initialCategory
        : _categories.first;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<String?> _promptCategoryName({
    required String title,
    String initial = '',
  }) async {
    final controller = TextEditingController(text: initial);
    final form = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Form(
          key: form,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            maxLength: 32,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Category name',
              hintText: 'e.g. Functional, Mobility',
            ),
            validator: (v) {
              final text = (v ?? '').trim();
              if (text.length < 2) return 'Enter at least 2 characters.';
              if (text.toLowerCase() == 'all equipment') {
                return 'Choose a different name.';
              }
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(ctx, controller.text.trim());
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    controller.dispose();
    return result;
  }

  Future<void> _addCategory() async {
    final name = await _promptCategoryName(title: 'Add category');
    if (name == null || !mounted) return;
    final exists = _categories.any(
      (c) => c.toLowerCase() == name.toLowerCase(),
    );
    if (exists) {
      showMessage(context, 'That category already exists.');
      return;
    }
    setState(() {
      _categories.add(name);
      _category = name;
    });
  }

  Future<void> _editCategory(String oldName) async {
    final updated = await _promptCategoryName(
      title: 'Edit category',
      initial: oldName,
    );
    if (updated == null || updated == oldName || !mounted) return;
    final exists = _categories.any(
      (c) => c.toLowerCase() == updated.toLowerCase() && c != oldName,
    );
    if (exists) {
      showMessage(context, 'That category already exists.');
      return;
    }
    setState(() {
      final idx = _categories.indexOf(oldName);
      if (idx >= 0) _categories[idx] = updated;
      if (_category == oldName) _category = updated;
      _renamedCategories[oldName] = updated;
    });
  }

  void _deleteCategory(String target) {
    if (_categories.length <= 1) return;
    setState(() {
      _categories.remove(target);
      if (_category == target) {
        _category = _categories.first;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: dark ? const Color(0xFF131823) : Colors.white,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Gradient Hero Header
              Container(
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [gymAccent, gymNavAccent],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        Icons.fitness_center_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.existing == null
                                ? 'Add equipment'
                                : 'Edit equipment',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Organize gear, category & unit count',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.85),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                child: Form(
                  key: _form,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextFormField(
                        controller: _nameController,
                        autofocus: true,
                        maxLength: 60,
                        decoration: const InputDecoration(
                          labelText: 'Equipment name',
                          hintText: 'e.g. Treadmill, Bench Press, Dumbbells',
                          prefixIcon: Icon(Icons.fitness_center_rounded),
                        ),
                        validator: (value) {
                          final text = (value ?? '').trim();
                          if (text.length < 2) {
                            return 'Enter at least 2 characters.';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Category',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      AnimatedCategoryDropdown(
                        categories: _categories,
                        selected: _category,
                        onSelected: (cat) => setState(() => _category = cat),
                        onAddCategory: _addCategory,
                        onEditCategory: _editCategory,
                        onDeleteCategory: _deleteCategory,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Quantity / Units',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            IconButton.filledTonal(
                              onPressed: _count > 0
                                  ? () => setState(() => _count--)
                                  : null,
                              icon: const Icon(Icons.remove_rounded, size: 18),
                            ),
                            Text(
                              '$_count ${_count == 1 ? 'unit' : 'units'}',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            IconButton.filledTonal(
                              onPressed: () => setState(() => _count++),
                              icon: const Icon(Icons.add_rounded, size: 18),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.pop(context),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 13,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: const Text('Cancel'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              onPressed: () {
                                if (!_form.currentState!.validate()) return;
                                Navigator.pop(context, {
                                  'name': _nameController.text.trim(),
                                  'count': _count,
                                  'category': _category,
                                  'categories': _categories,
                                  'renamedCategories': _renamedCategories,
                                });
                              },
                              style: FilledButton.styleFrom(
                                backgroundColor: gymAccent,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 13,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: const Text(
                                'Save',
                                style: TextStyle(fontWeight: FontWeight.w700),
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
      ),
    );
  }
}

class ReminderRulesPage extends ConsumerStatefulWidget {
  const ReminderRulesPage({super.key});

  @override
  ConsumerState<ReminderRulesPage> createState() => _ReminderRulesPageState();
}

class _ReminderRulesPageState extends ConsumerState<ReminderRulesPage> {
  bool _sendingWhatsappNow = false;

  Future<void> _sendWhatsappRemindersNow(GymStore store) async {
    if (_sendingWhatsappNow) return;
    setState(() => _sendingWhatsappNow = true);
    try {
      await store.setSetting(
        'gym.timezone_offset_minutes.v1',
        '${DateTime.now().timeZoneOffset.inMinutes}',
      );
      await ref.read(firestoreSyncProvider).connect();
      final data = await callGymFunction('sendWhatsappRemindersNow', {
        'tenantId': ref.read(firestoreSyncProvider).tenantId ?? store.tenantId,
      });
      final sent = (data['sent'] as num?)?.toInt() ?? 0;
      final skipped = (data['skipped'] as num?)?.toInt() ?? 0;
      final reason = (data['message'] as String?)?.trim() ?? '';
      if (mounted) {
        showMessage(
          context,
          reason.isNotEmpty
              ? reason
              : 'WhatsApp check finished: $sent sent, $skipped skipped.',
        );
      }
    } catch (e) {
      if (mounted) {
        showMessage(context, 'WhatsApp send failed: $e');
      }
    } finally {
      if (mounted) setState(() => _sendingWhatsappNow = false);
    }
  }

  Widget _buildWhatsappAutomationCard(
    BuildContext context,
    GymStore store,
    bool dark,
    int activeRuleCount,
  ) {
    final tenantId = store.tenantId;
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: tenantId.isEmpty
          ? null
          : FirebaseFirestore.instance
                .collection('gyms')
                .doc(tenantId)
                .snapshots(),
      builder: (context, gymSnap) {
        final gymData = gymSnap.data?.data() ?? const <String, dynamic>{};
        final waControl = Map<String, dynamic>.from(
          (gymData['whatsappControl'] as Map?) ?? const <String, dynamic>{},
        );
        final allowedByAdmin = waControl['enabled'] != false;
        final quotaLimit = (waControl['limit'] as num?)?.toInt() ?? 400;
        final sentCount = (waControl['sentCount'] as num?)?.toInt() ?? 0;
        final remaining = (quotaLimit - sentCount).clamp(0, quotaLimit);

        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('platform_settings')
              .doc('whatsapp_gupshup')
              .snapshots(),
          builder: (context, cfgSnap) {
            final cfg = cfgSnap.data?.data() ?? const <String, dynamic>{};
            final templateId = (cfg['templateId'] as String? ?? '').trim();
            final templateReady = templateId.isNotEmpty;

            return FutureBuilder<String>(
              future: store.setting('gym.whatsapp_reminders_enabled.v1', '0'),
              builder: (context, settingSnap) {
                final autoEnabled = settingSnap.data == '1';
                return Container(
                  margin: const EdgeInsets.only(bottom: 14),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: dark ? const Color(0xFF151E2D) : Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: dark
                          ? const Color(0xFF293950)
                          : const Color(0xFFDCE6F5),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFF25D366,
                              ).withValues(alpha: .14),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(
                              Icons.chat_rounded,
                              color: Color(0xFF16A34A),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'WhatsApp Auto-Reminders',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 15,
                                  ),
                                ),
                                Text(
                                  'Gupshup · Active rules: $activeRuleCount/${GymStore.maxActiveReminderRules} max',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          VaultToggleSwitch(
                            value: autoEnabled && allowedByAdmin,
                            onChanged: (v) async {
                              if (!allowedByAdmin && v) {
                                showMessage(
                                  context,
                                  'WhatsApp API is paused by platform admin.',
                                );
                                return;
                              }
                              await store.setSetting(
                                'gym.whatsapp_reminders_enabled.v1',
                                v ? '1' : '0',
                              );
                              await store.setSetting(
                                'gym.timezone_offset_minutes.v1',
                                '${DateTime.now().timeZoneOffset.inMinutes}',
                              );
                              await ref.read(firestoreSyncProvider).connect();
                              if (mounted) {
                                setState(() {});
                                showMessage(
                                  context,
                                  v
                                      ? 'WhatsApp auto-reminders enabled.'
                                      : 'WhatsApp auto-reminders paused.',
                                );
                              }
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Chip(
                            visualDensity: VisualDensity.compact,
                            avatar: const Icon(
                              Icons.mark_chat_read_outlined,
                              size: 16,
                            ),
                            label: Text(
                              'Usage: $sentCount / $quotaLimit ($remaining left)',
                            ),
                          ),
                          Chip(
                            visualDensity: VisualDensity.compact,
                            avatar: Icon(
                              templateReady
                                  ? Icons.verified_outlined
                                  : Icons.hourglass_top_rounded,
                              size: 16,
                              color: templateReady
                                  ? const Color(0xFF16A34A)
                                  : const Color(0xFFD97706),
                            ),
                            label: Text(
                              templateReady
                                  ? 'Meta template approved'
                                  : 'Template pending Meta approval',
                            ),
                          ),
                        ],
                      ),
                      if (!allowedByAdmin) ...[
                        const SizedBox(height: 6),
                        const Text(
                          'WhatsApp sending for this gym is disabled by Superadmin.',
                          style: TextStyle(
                            color: Color(0xFFEF4444),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _sendingWhatsappNow || !allowedByAdmin
                              ? null
                              : () => _sendWhatsappRemindersNow(store),
                          icon: _sendingWhatsappNow
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.send_rounded, size: 18),
                          label: Text(
                            _sendingWhatsappNow
                                ? 'Sending due WhatsApp reminders...'
                                : 'Send due WhatsApp reminders now',
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _editRule(GymStore store, {Map<String, Object?>? rule}) async {
    final isNew = rule == null;
    final id = rule?['id'] as int?;
    int currentOffset = rule?['offset_days'] as int? ?? 3;
    var ruleKind = currentOffset > 0
        ? 'before'
        : currentOffset == 0
        ? 'ondue'
        : 'overdue';
    final daysController = TextEditingController(
      text: '${currentOffset.abs() == 0 ? 3 : currentOffset.abs()}',
    );

    final rawTime = (rule?['time_of_day'] as String? ?? '09:00').split(':');
    var selectedTime = TimeOfDay(
      hour: int.tryParse(rawTime[0]) ?? 9,
      minute: int.tryParse(rawTime.length > 1 ? rawTime[1] : '00') ?? 0,
    );

    final templateController = TextEditingController(
      text:
          (rule?['template'] as String? ??
                  'Your membership fee is due. Balance: {balance}.')
              .trim(),
    );

    final formKey = GlobalKey<FormState>();

    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(isNew ? 'Add reminder rule' : 'Edit reminder rule'),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('When to send reminder:'),
                  const SizedBox(height: 8),
                  GymAnimatedDropdown<String>(
                    value: ruleKind,
                    labelText: 'Timing',
                    items: const [
                      GymDropdownOption(
                        value: 'before',
                        label: 'Days before due date',
                      ),
                      GymDropdownOption(
                        value: 'ondue',
                        label: 'On the due date',
                      ),
                      GymDropdownOption(
                        value: 'overdue',
                        label: 'Days overdue',
                      ),
                    ],
                    onChanged: (val) {
                      if (val != null) setDialogState(() => ruleKind = val);
                    },
                  ),
                  if (ruleKind != 'ondue') ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: daysController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'Number of days',
                        suffixText: 'days',
                      ),
                      validator: (v) {
                        final n = int.tryParse(v ?? '');
                        return n == null || n < 1 || n > 365
                            ? 'Enter 1–365 days.'
                            : null;
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.access_time_rounded,
                      color: gymAccent,
                    ),
                    title: const Text('Reminder time'),
                    subtitle: Text(selectedTime.format(ctx)),
                    trailing: const Icon(Icons.edit_outlined, size: 18),
                    onTap: () async {
                      final picked = await showTimePicker(
                        context: ctx,
                        initialTime: selectedTime,
                      );
                      if (picked != null) {
                        setDialogState(() => selectedTime = picked);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: templateController,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Notification message / template',
                      hintText:
                          'e.g. Your membership fee is due. Balance: {balance}.',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(ctx, true);
                }
              },
              child: const Text('Save Rule'),
            ),
          ],
        ),
      ),
    );

    final daysVal = int.tryParse(daysController.text.trim()) ?? 1;
    final formattedTime =
        '${selectedTime.hour.toString().padLeft(2, '0')}:${selectedTime.minute.toString().padLeft(2, '0')}';
    final templateVal = templateController.text.trim();

    await Future<void>.delayed(const Duration(milliseconds: 200));
    daysController.dispose();
    templateController.dispose();

    if (accepted != true || !mounted) return;

    final computedOffset = ruleKind == 'before'
        ? daysVal
        : ruleKind == 'overdue'
        ? -daysVal
        : 0;

    final wantsEnabled = (rule?['enabled'] as int? ?? 1) == 1;
    final activeCount = await store.activeReminderRulesCount(excludeId: id);
    final blockedByLimit =
        wantsEnabled && activeCount >= GymStore.maxActiveReminderRules;

    final ruleData = <String, Object?>{
      'offset_days': computedOffset,
      'time_of_day': formattedTime,
      'template': templateVal.isEmpty ? 'Your fee is due.' : templateVal,
      'enabled': blockedByLimit ? 0 : (wantsEnabled ? 1 : 0),
    };

    await store.saveReminderRule(ruleData, id: id);
    await ref.read(reminderProvider).rebuildSchedule();
    if (mounted) {
      setState(() {});
      showMessage(
        context,
        blockedByLimit
            ? 'Reminder rule saved as OFF (max ${GymStore.maxActiveReminderRules} active rules).'
            : 'Reminder rule saved.',
      );
    }
  }

  Future<void> _deleteRule(GymStore store, Map<String, Object?> rule) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.delete_outline_rounded),
        title: const Text('Delete reminder rule?'),
        content: const Text(
          'Are you sure you want to remove this reminder schedule rule?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;
    await store.deleteReminderRule(rule['id'] as int);
    await ref.read(reminderProvider).rebuildSchedule();
    if (mounted) {
      setState(() {});
      showMessage(context, 'Reminder rule deleted.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(gymStoreProvider);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reminder schedule'),
        actions: const [GymPulseRefreshAction()],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editRule(store),
        backgroundColor: gymAccent,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          'Add rule',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: FutureBuilder<List<Map<String, Object?>>>(
        future: store.reminderRules(),
        builder: (context, s) {
          if (!s.hasData) return const Center(child: GymPulseLoader());
          final rules = s.data!;
          final activeRuleCount = rules.where((r) => r['enabled'] == 1).length;
          if (rules.isEmpty) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              children: [
                _buildWhatsappAutomationCard(
                  context,
                  store,
                  dark,
                  activeRuleCount,
                ),
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.notifications_off_outlined,
                        size: 48,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No reminder rules configured',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      const Text('Tap "Add rule" below to create a schedule.'),
                    ],
                  ),
                ),
              ],
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
            itemCount: rules.length + 1,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              if (index == 0) {
                return _buildWhatsappAutomationCard(
                  context,
                  store,
                  dark,
                  activeRuleCount,
                );
              }
              final r = rules[index - 1];
              final n = r['offset_days'] as int;
              final timeStr = r['time_of_day'] as String? ?? '09:00';
              final label = n > 0
                  ? '$n days before due'
                  : n == 0
                  ? 'On the due date'
                  : '${-n} days overdue';
              return Container(
                decoration: BoxDecoration(
                  color: dark ? const Color(0xFF151E2D) : Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: dark
                        ? const Color(0xFF293950)
                        : const Color(0xFFDCE6F5),
                  ),
                ),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  leading: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: gymAccent.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.notifications_outlined,
                      color: gymAccent,
                    ),
                  ),
                  title: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text('At $timeStr · ${r['template'] ?? ''}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      VaultToggleSwitch(
                        value: r['enabled'] == 1,
                        onChanged: (v) async {
                          try {
                            await store.setReminderRule(r['id'] as int, v);
                            await ref.read(reminderProvider).rebuildSchedule();
                            if (mounted) setState(() {});
                          } on StateError catch (e) {
                            if (mounted) {
                              showMessage(context, e.message);
                            }
                          }
                        },
                      ),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert_rounded, size: 20),
                        onSelected: (action) {
                          if (action == 'edit') {
                            _editRule(store, rule: r);
                          } else if (action == 'delete') {
                            _deleteRule(store, r);
                          }
                        },
                        itemBuilder: (context) => const [
                          PopupMenuItem(
                            value: 'edit',
                            child: Text('Edit rule'),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text('Delete rule'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _BiometricRequestDialog extends StatefulWidget {
  const _BiometricRequestDialog({
    required this.initialName,
    required this.initialPhone,
    required this.gymId,
    required this.gymName,
    required this.ownerUid,
    required this.ownerName,
    required this.ownerEmail,
  });

  final String initialName;
  final String initialPhone;
  final String gymId;
  final String gymName;
  final String ownerUid;
  final String ownerName;
  final String ownerEmail;

  @override
  State<_BiometricRequestDialog> createState() =>
      _BiometricRequestDialogState();
}

class _BiometricRequestDialogState extends State<_BiometricRequestDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController = TextEditingController(
    text: widget.initialName,
  );
  late final TextEditingController _phoneController = TextEditingController(
    text: widget.initialPhone,
  );
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await FirebaseFirestore.instance.collection('biometric_requests').add({
        'name': _nameController.text.trim(),
        'phone': _phoneController.text.trim(),
        'gymId': widget.gymId,
        'gymName': widget.gymName,
        'ownerUid': widget.ownerUid,
        'ownerName': widget.ownerName,
        'ownerEmail': widget.ownerEmail,
        'message': 'For Biometric integration, submit your interest.',
        'status': 'pending',
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = 'Could not submit request: $error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: gymAccent.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(
              Icons.fingerprint_rounded,
              color: gymAccent,
              size: 22,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Biometric integration',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'For Biometric integration, submit your interest.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _nameController,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Enter your name' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phoneController,
                enabled: !_submitting,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Mobile number',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                validator: (v) {
                  final digits = (v ?? '').replaceAll(RegExp(r'\D'), '');
                  if (digits.length < 7) return 'Enter a valid mobile number';
                  return null;
                },
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: Color(0xFFEF4444),
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting
              ? null
              : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? 'Submitting…' : 'Submit'),
        ),
      ],
    );
  }
}

class AboutAppPage extends StatelessWidget {
  const AboutAppPage({super.key});

  static const _websiteUrl = 'https://techgajana.org/';
  static const _supportPhone = '+917502727416';
  static const _supportDisplayPhone = '+91 75027 27416';

  Future<void> _openUrl(BuildContext context) async {
    try {
      final uri = Uri.parse(_websiteUrl);
      if (kIsWeb || await canLaunchUrl(uri)) {
        final launched = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
        if (launched) return;
      }
      await const MethodChannel(
        'gympulse/dialer',
      ).invokeMethod<void>('openUrl', {'url': _websiteUrl});
    } catch (_) {
      await Clipboard.setData(const ClipboardData(text: _websiteUrl));
      if (context.mounted) {
        showMessage(context, 'Website copied: $_websiteUrl');
      }
    }
  }

  Future<void> _dialSupport(BuildContext context) async {
    try {
      if (kIsWeb) {
        final launched = await launchUrl(Uri.parse('tel:$_supportPhone'));
        if (launched) return;
      }
      await const MethodChannel(
        'gympulse/dialer',
      ).invokeMethod<void>('dial', {'phone': _supportPhone});
    } catch (_) {
      await Clipboard.setData(const ClipboardData(text: _supportPhone));
      if (context.mounted) {
        showMessage(context, 'Number copied: $_supportDisplayPhone');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final cardBg = dark ? const Color(0xFF151E2D) : Colors.white;
    final cardBorder = dark ? const Color(0xFF293950) : const Color(0xFFDCE6F5);

    const features = <(IconData, String, String)>[
      (
        Icons.people_alt_outlined,
        'Member & Plan Management',
        'Profiles, custom membership plans, renewals, admission fees, and advance balances.',
      ),
      (
        Icons.payments_outlined,
        'Fees, Dues & Receipts',
        'Track pending dues, collect payments with UPI QR, and share PDF invoices via WhatsApp.',
      ),
      (
        Icons.qr_code_scanner_rounded,
        'QR & Web Attendance',
        'Live QR check-in, printable gym wall QR poster for member self-check-in, and date/time logs.',
      ),
      (
        Icons.badge_outlined,
        'Staff Accounts & Attendance',
        'Role-based staff access with separate staff check-in and check-out monitoring.',
      ),
      (
        Icons.cloud_done_outlined,
        'Offline-First + Cloud Sync',
        'Works offline with local SQLite storage and real-time Firebase sync.',
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('About app'),
        actions: const [GymPulseRefreshAction()],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          // App Brand Header
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [gymAccent, gymNavAccent],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: gymAccent.withValues(alpha: .26),
                  blurRadius: 16,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              children: [
                Container(
                  width: 78,
                  height: 78,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: const GymPulseLogo(width: 54, height: 54),
                ),
                const SizedBox(height: 14),
                Text(
                  'GymPulse',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'GYM MANAGEMENT, IN MOTION',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: Colors.white.withValues(alpha: .88),
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.5,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .18),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    'Version 1.0.0',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Owned & Developed By Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'OWNED & DEVELOPED BY',
                  style: theme.textTheme.labelSmall?.copyWith(
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w800,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.asset(
                        'assets/images/techgajana_logo.png',
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'TechGajana Private Limited',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Software, Mentorship & Tech Innovation',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(height: 1),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.language_rounded, color: gymAccent),
                  title: const Text('Official Website'),
                  subtitle: const Text(_websiteUrl),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () => _openUrl(context),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.call_rounded, color: gymAccent),
                  title: const Text('Support Contact'),
                  subtitle: const Text(_supportDisplayPhone),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _dialSupport(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // About This Project Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ABOUT THIS PROJECT',
                  style: theme.textTheme.labelSmall?.copyWith(
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w800,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'GymPulse is a modern, offline-first gym management platform built by TechGajana Private Limited to streamline daily fitness center operations, member billing, attendance tracking, and multi-device cloud synchronization.',
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
                ),
                const SizedBox(height: 14),
                ...features.map(
                  (f) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: gymAccent.withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(f.$1, size: 19, color: gymAccent),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                f.$2,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                f.$3,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const Center(child: PoweredByTechGajana(logoSize: 28)),
        ],
      ),
    );
  }
}

class StaffPage extends ConsumerStatefulWidget {
  const StaffPage({super.key});
  @override
  ConsumerState<StaffPage> createState() => _StaffPageState();
}

class _StaffPageState extends ConsumerState<StaffPage> {
  final name = TextEditingController();
  final email = TextEditingController();
  final password = TextEditingController();
  final pin = TextEditingController();
  bool busy = false;
  DateTime selectedAttendanceDate = DateTime.now();

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    password.dispose();
    pin.dispose();
    super.dispose();
  }

  Future<void> _addStaff(GymStore store) async {
    if (name.text.trim().length < 2 ||
        name.text.trim().length > 100 ||
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email.text.trim()) ||
        password.text.length < 8 ||
        !RegExp(r'^\d{6}$').hasMatch(pin.text)) {
      showMessage(
        context,
        'Enter a name, valid email, 8+ character password and 6-digit device PIN.',
      );
      return;
    }
    final sync = ref.read(firestoreSyncProvider);
    final session = ref.read(sessionProvider);
    setState(() => busy = true);
    String? cloudUid;
    try {
      await sync.connect(
        localRole: 'ADMIN',
        ownerName: session?.name ?? 'Owner',
      );
      final tenantId = sync.tenantId ?? store.tenantId;
      cloudUid = await FirebaseAccountService().createStaffAccount(
        tenantId: tenantId,
        name: name.text,
        email: email.text,
        password: password.text,
      );
      await store.addStaff(
        name.text,
        pin.text,
        email: email.text,
        cloudUid: cloudUid,
      );
      await FirebaseAccountService().registerUsernameMapping(
        name.text,
        email.text,
        name: name.text.trim(),
        tenantId: tenantId,
        role: 'STAFF',
        uid: cloudUid,
        pin: pin.text,
      );
      name.clear();
      email.clear();
      password.clear();
      pin.clear();
      setState(() {});
      showMessage(
        context,
        'Staff cloud account created. Share the sign-in details securely.',
      );
    } catch (error) {
      if (cloudUid != null && sync.tenantId != null) {
        try {
          await FirebaseAccountService().setStaffActive(
            tenantId: sync.tenantId!,
            staffUid: cloudUid,
            active: false,
          );
        } catch (_) {}
      }
      if (mounted)
        showMessage(context, error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<List<Map<String, Object?>>> _loadAllStaffAccounts(
    GymStore store,
    String tenantId,
  ) async {
    final localRows = await store.staff();
    final merged = <String, Map<String, Object?>>{};

    for (final row in localRows) {
      final role = (row['role'] as String? ?? '').toUpperCase();
      if (role == 'ADMIN') continue;
      final cloudUid = (row['cloud_uid'] as String? ?? '').trim();
      final email = (row['email'] as String? ?? '').trim().toLowerCase();
      final key = cloudUid.isNotEmpty
          ? cloudUid
          : (email.isNotEmpty ? email : 'local_${row['id']}');
      merged[key] = {
        'localId': row['id'],
        'uid': cloudUid,
        'name': row['name'] ?? 'Staff',
        'email': row['email'] ?? '',
        'active': (row['enabled'] as int? ?? 1) == 1,
      };
    }

    if (tenantId.isNotEmpty && tenantId != 'local') {
      try {
        final cloudRows = await FirebaseAccountService().staffAccounts(
          tenantId: tenantId,
        );
        for (final account in cloudRows) {
          final uid = (account['uid'] as String? ?? '').trim();
          final email = (account['email'] as String? ?? '')
              .trim()
              .toLowerCase();
          final key = uid.isNotEmpty ? uid : email;
          final existing = merged[key] ?? merged[email];
          merged[key] = {
            if (existing != null && existing['localId'] != null)
              'localId': existing['localId'],
            'uid': uid,
            'name': account['name'] ?? existing?['name'] ?? 'Staff',
            'email': account['email'] ?? existing?['email'] ?? '',
            'active': account['active'] == true,
          };
        }
      } catch (_) {}
    }

    final list = merged.values.toList();
    list.sort(
      (a, b) => '${a['name'] ?? ''}'.toLowerCase().compareTo(
        '${b['name'] ?? ''}'.toLowerCase(),
      ),
    );
    return list;
  }

  Widget _buildStaffAttendanceTab(GymStore store) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return FutureBuilder<List<Map<String, Object?>>>(
      future: store.staffAttendanceForDate(selectedAttendanceDate),
      builder: (context, snapshot) {
        final rows = snapshot.data ?? const <Map<String, Object?>>[];
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF151E2D) : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: dark
                      ? const Color(0xFF293950)
                      : const Color(0xFFDCE6F5),
                ),
              ),
              child: Row(
                children: [
                  const Icon(Icons.calendar_month_rounded, color: gymAccent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      DateFormat('EEE, d MMM y').format(selectedAttendanceDate),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: selectedAttendanceDate,
                        firstDate: DateTime(2020),
                        lastDate: DateTime.now(),
                      );
                      if (picked != null && mounted) {
                        setState(() => selectedAttendanceDate = picked);
                      }
                    },
                    child: const Text('Change date'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Column(
                  children: [
                    Icon(
                      Icons.badge_outlined,
                      size: 46,
                      color: Theme.of(
                        context,
                      ).colorScheme.primary.withValues(alpha: .6),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'No staff check-ins on this date',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              )
            else
              ...rows.map((row) {
                final staffName = (row['staff_name'] as String? ?? 'Staff')
                    .trim();
                final staffCode = (row['staff_code'] as String? ?? '').trim();
                final checkInRaw = (row['check_in'] as String? ?? '').trim();
                final checkOutRaw = (row['check_out'] as String? ?? '').trim();
                final checkInDt = checkInRaw.isEmpty
                    ? null
                    : DateTime.tryParse(checkInRaw)?.toLocal();
                final checkOutDt = checkOutRaw.isEmpty
                    ? null
                    : DateTime.tryParse(checkOutRaw)?.toLocal();
                final checkedOut = checkOutDt != null;
                final statusColor = checkedOut
                    ? gymAccent
                    : const Color(0xFF10B981);

                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: dark ? const Color(0xFF151E2D) : Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: dark
                          ? const Color(0xFF293950)
                          : const Color(0xFFDCE6F5),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: statusColor.withValues(alpha: .14),
                            child: Icon(
                              checkedOut
                                  ? Icons.verified_rounded
                                  : Icons.login_rounded,
                              color: statusColor,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  staffName,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                if (staffCode.isNotEmpty)
                                  Text(
                                    staffCode,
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
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: statusColor.withValues(alpha: .14),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              checkedOut ? 'Checked out' : 'Checked in',
                              style: TextStyle(
                                color: statusColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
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
                                color: dark
                                    ? const Color(0xFF1A2639)
                                    : const Color(0xFFF6F9FF),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: dark
                                      ? const Color(0xFF34445D)
                                      : const Color(0xFFDCE6F5),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'CHECK-IN',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    checkInDt == null
                                        ? '—'
                                        : DateFormat(
                                            'h:mm a',
                                          ).format(checkInDt),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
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
                                color: dark
                                    ? const Color(0xFF1A2639)
                                    : const Color(0xFFF6F9FF),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: dark
                                      ? const Color(0xFF34445D)
                                      : const Color(0xFFDCE6F5),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'CHECK-OUT',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    checkOutDt == null
                                        ? 'Active'
                                        : DateFormat(
                                            'h:mm a',
                                          ).format(checkOutDt),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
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
                );
              }),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(gymStoreProvider);
    ref.watch(refreshProvider);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Staffs'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Check-in / Check-out'),
              Tab(text: 'Staff accounts'),
            ],
          ),
          actions: const [GymPulseRefreshAction()],
        ),
        body: TabBarView(
          children: [
            _buildStaffAttendanceTab(store),
            Builder(
              builder: (context) {
                final tenantId =
                    ref.watch(firestoreSyncProvider).tenantId ?? store.tenantId;
                return FutureBuilder<List<Map<String, Object?>>>(
                  future: _loadAllStaffAccounts(store, tenantId),
                  builder: (context, snapshot) {
                    final staffAccounts = snapshot.data ?? const [];
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                      children: [
                        GymCard(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 46,
                                      height: 46,
                                      decoration: BoxDecoration(
                                        color: gymLimeSoft,
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: const Icon(
                                        Icons.group_add_rounded,
                                        color: gymNight,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        'Create staff access',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 18),
                                TextField(
                                  controller: name,
                                  maxLength: 100,
                                  decoration: const InputDecoration(
                                    labelText: 'Staff name',
                                    prefixIcon: Icon(
                                      Icons.person_outline_rounded,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: email,
                                  keyboardType: TextInputType.emailAddress,
                                  autocorrect: false,
                                  decoration: const InputDecoration(
                                    labelText: 'Staff email',
                                    prefixIcon: Icon(
                                      Icons.alternate_email_rounded,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: password,
                                  obscureText: true,
                                  decoration: const InputDecoration(
                                    labelText:
                                        'Temporary password · 8+ characters',
                                    prefixIcon: Icon(
                                      Icons.lock_outline_rounded,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: pin,
                                  obscureText: true,
                                  maxLength: 6,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  decoration: const InputDecoration(
                                    labelText: '6-digit device PIN',
                                    prefixIcon: Icon(Icons.pin_outlined),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Staff sign in with this email and password on any phone. Each device uses its own PIN.',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                ),
                                const SizedBox(height: 16),
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.icon(
                                    onPressed: busy
                                        ? null
                                        : () => _addStaff(store),
                                    icon: busy
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.person_add_alt_1_rounded,
                                          ),
                                    label: Text(
                                      busy
                                          ? 'Creating secure account…'
                                          : 'Add staff account',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Team members',
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                            ),
                            if (snapshot.hasData)
                              Text(
                                '${staffAccounts.length}',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (snapshot.connectionState == ConnectionState.waiting)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 20),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else if (snapshot.hasError)
                          GymCard(
                            child: ListTile(
                              leading: const Icon(Icons.cloud_off_outlined),
                              title: const Text('Staff list unavailable'),
                              subtitle: const Text(
                                'Confirm this phone is signed in as the gym owner and try again.',
                              ),
                            ),
                          )
                        else if (staffAccounts.isEmpty)
                          const GymCard(
                            child: Padding(
                              padding: EdgeInsets.all(18),
                              child: Text('No staff accounts yet.'),
                            ),
                          )
                        else
                          ...staffAccounts.map((account) {
                            final uid = account['uid'] as String? ?? '';
                            final localId = account['localId'] as int?;
                            final active = account['active'] == true;
                            final staffEmail =
                                account['email'] as String? ?? '';
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: GymCard(
                                margin: EdgeInsets.zero,
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 6,
                                  ),
                                  leading: const CircleAvatar(
                                    backgroundColor: gymLimeSoft,
                                    child: Icon(
                                      Icons.badge_outlined,
                                      color: gymNight,
                                    ),
                                  ),
                                  title: Text(
                                    '${account['name'] ?? 'Staff'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  subtitle: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (staffEmail.isNotEmpty)
                                        Text(staffEmail),
                                      if (uid.isNotEmpty)
                                        Text(
                                          'Staff ID: $uid',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                    ],
                                  ),
                                  trailing: VaultToggleSwitch(
                                    value: active,
                                    onChanged: (enabled) async {
                                      try {
                                        if (uid.isNotEmpty &&
                                            tenantId.isNotEmpty &&
                                            tenantId != 'local') {
                                          await FirebaseAccountService()
                                              .setStaffActive(
                                                tenantId: tenantId,
                                                staffUid: uid,
                                                active: enabled,
                                              );
                                          await store.setStaffEnabledByCloudUid(
                                            uid,
                                            enabled,
                                          );
                                        } else if (localId != null) {
                                          await store.db.update(
                                            'users',
                                            {'enabled': enabled ? 1 : 0},
                                            where: 'id=?',
                                            whereArgs: [localId],
                                          );
                                        }
                                        if (context.mounted) setState(() {});
                                      } catch (error) {
                                        if (context.mounted) {
                                          showMessage(
                                            context,
                                            error.toString(),
                                          );
                                        }
                                      }
                                    },
                                  ),
                                ),
                              ),
                            );
                          }),
                      ],
                    );
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showGymUpiQrDialog(
  BuildContext context,
  GymStore store, {
  int? amountRupees,
}) async {
  final profile = await store.gymProfile();
  final upiId = (await store.setting('gym.upi_id.v1', '')).trim();
  final upiQrValue = (await store.setting('gym.upi_qr_image.v1', '')).trim();
  Uint8List? qrImageBytes;
  try {
    qrImageBytes = await R2AssetService().loadImage(upiQrValue);
  } catch (error) {
    debugPrint('GymPulse could not load the UPI QR from R2: $error');
  }
  final gymName = (profile['name'] as String? ?? 'Gym').trim();
  if (!context.mounted) return;
  final upiUri = upiId.isEmpty
      ? ''
      : 'upi://pay?pa=${Uri.encodeComponent(upiId)}&pn=${Uri.encodeComponent(gymName)}${amountRupees != null && amountRupees > 0 ? '&am=$amountRupees' : ''}&cu=INR';
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(gymName.isEmpty ? 'Gym UPI QR' : '$gymName · UPI QR'),
      content: (upiId.isEmpty && qrImageBytes == null)
          ? const Text(
              'Gym UPI ID or QR image is not configured yet. Ask the admin to add it in Profile → Gym profile.',
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFFDCE6F5)),
                  ),
                  child: qrImageBytes != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(
                            qrImageBytes,
                            width: 210,
                            height: 210,
                            fit: BoxFit.contain,
                          ),
                        )
                      : QrImageView(
                          data: upiUri,
                          size: 210,
                          backgroundColor: Colors.white,
                        ),
                ),
                if (upiId.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  SelectableText(
                    upiId,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ],
                if (amountRupees != null && amountRupees > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Amount: ₹$amountRupees',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: gymAccent,
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  'Scan with any UPI app to pay',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ],
            ),
      actions: [
        if (upiId.isNotEmpty)
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: upiId));
              Navigator.pop(ctx);
              showMessage(context, 'UPI ID copied');
            },
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('Copy UPI ID'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

class StaffAccountPage extends ConsumerStatefulWidget {
  const StaffAccountPage({super.key});

  @override
  ConsumerState<StaffAccountPage> createState() => _StaffAccountPageState();
}

class _StaffAccountPageState extends ConsumerState<StaffAccountPage> {
  Future<void> _changeDevicePin(int id) async {
    final form = GlobalKey<FormState>();
    final pin = TextEditingController();
    final confirm = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Change this device PIN'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: pin,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: 'New 6-digit PIN'),
                validator: (value) =>
                    value == null || !RegExp(r'^\d{6}$').hasMatch(value)
                    ? 'Use a 6-digit PIN.'
                    : null,
              ),
              TextFormField(
                controller: confirm,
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
    confirm.dispose();
    if (accepted != true || !mounted) return;
    try {
      await ref.read(gymStoreProvider).updateStaffPin(id, value);
      if (mounted) showMessage(context, 'Device PIN updated.');
    } catch (error) {
      if (mounted) showMessage(context, error.toString());
    }
  }

  bool _attendanceBusy = false;

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(gymStoreProvider);
    ref.watch(refreshProvider);
    final session = ref.watch(sessionProvider);
    final cloudUser = FirebaseAuth.instance.currentUser;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return FutureBuilder<
      ({List<Map<String, Object?>> staff, Map<String, Object?>? today})
    >(
      future: () async {
        final staffRows = await store.staff();
        final todayRow = session == null
            ? null
            : await store.todayStaffAttendance(session.id);
        return (staff: staffRows, today: todayRow);
      }(),
      builder: (context, snapshot) {
        final profiles = snapshot.data?.staff ?? const [];
        final todayVisit = snapshot.data?.today;
        final profile = profiles.cast<Map<String, Object?>?>().firstWhere(
          (item) => item?['id'] == session?.id,
          orElse: () => null,
        );
        final staffNumericId = (session?.id ?? profile?['id'] as int? ?? 1);
        final staffCode = 'STF-${staffNumericId.toString().padLeft(2, '0')}';
        final staffName =
            session?.name ?? (profile?['name'] as String? ?? 'Staff');
        final email = cloudUser?.email ?? profile?['email'] as String? ?? '';
        final initials = staffName
            .trim()
            .split(RegExp(r'\s+'))
            .where((p) => p.isNotEmpty)
            .take(2)
            .map((p) => p[0].toUpperCase())
            .join();

        final checkInRaw = (todayVisit?['check_in'] as String? ?? '').trim();
        final checkOutRaw = (todayVisit?['check_out'] as String? ?? '').trim();
        final checkInDt = checkInRaw.isEmpty
            ? null
            : DateTime.tryParse(checkInRaw)?.toLocal();
        final checkOutDt = checkOutRaw.isEmpty
            ? null
            : DateTime.tryParse(checkOutRaw)?.toLocal();
        final isCheckedIn = checkInDt != null && checkOutDt == null;
        final isCheckedOut = checkInDt != null && checkOutDt != null;

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
          children: [
            // Modern Staff ID Card
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [gymAccent, gymNavAccent],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: gymAccent.withValues(alpha: .28),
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
                      CircleAvatar(
                        radius: 28,
                        backgroundColor: Colors.white.withValues(alpha: .2),
                        child: Text(
                          initials.isEmpty ? 'ST' : initials,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 20,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              staffName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w900,
                                  ),
                            ),
                            const SizedBox(height: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: .2),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Text(
                                'STAFF',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: .8,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .15),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: .22),
                      ),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Text(
                              'Staff ID',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: .82),
                                fontSize: 12,
                              ),
                            ),
                            const Spacer(),
                            SelectableText(
                              staffCode,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
                                fontSize: 15,
                                letterSpacing: .8,
                              ),
                            ),
                          ],
                        ),
                        if (email.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Text(
                                'Email',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: .82),
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: SelectableText(
                                  email,
                                  textAlign: TextAlign.end,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Staff Check-in / Check-out Card
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF151E2D) : Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: dark
                      ? const Color(0xFF293950)
                      : const Color(0xFFDCE6F5),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.access_time_filled_rounded,
                        color: gymAccent,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Staff Attendance',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color:
                              (isCheckedIn
                                      ? const Color(0xFF10B981)
                                      : (isCheckedOut
                                            ? gymAccent
                                            : const Color(0xFFF59E0B)))
                                  .withValues(alpha: .14),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          isCheckedIn
                              ? 'Checked in'
                              : (isCheckedOut
                                    ? 'Checked out'
                                    : 'Not checked in'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: isCheckedIn
                                ? const Color(0xFF10B981)
                                : (isCheckedOut
                                      ? gymAccent
                                      : const Color(0xFFD97706)),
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
                            color: dark
                                ? const Color(0xFF1A2639)
                                : const Color(0xFFF6F9FF),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: dark
                                  ? const Color(0xFF34445D)
                                  : const Color(0xFFDCE6F5),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'CHECK-IN',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: .6,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                checkInDt == null
                                    ? '—'
                                    : DateFormat('h:mm a').format(checkInDt),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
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
                            color: dark
                                ? const Color(0xFF1A2639)
                                : const Color(0xFFF6F9FF),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: dark
                                  ? const Color(0xFF34445D)
                                  : const Color(0xFFDCE6F5),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'CHECK-OUT',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: .6,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                checkOutDt == null
                                    ? (isCheckedIn ? 'Active' : '—')
                                    : DateFormat('h:mm a').format(checkOutDt),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed:
                          (_attendanceBusy || isCheckedOut || session == null)
                          ? null
                          : () async {
                              setState(() => _attendanceBusy = true);
                              try {
                                if (isCheckedIn) {
                                  await store.staffCheckOut(staffNumericId);
                                  if (mounted) {
                                    showMessage(context, 'Staff checked out.');
                                  }
                                } else {
                                  await store.staffCheckIn(
                                    staffNumericId,
                                    staffName: staffName,
                                    staffCode: staffCode,
                                  );
                                  if (mounted) {
                                    showMessage(context, 'Staff checked in.');
                                  }
                                }
                                ref.read(refreshProvider.notifier).state++;
                              } catch (e) {
                                if (mounted) {
                                  showMessage(context, e.toString());
                                }
                              } finally {
                                if (mounted) {
                                  setState(() => _attendanceBusy = false);
                                }
                              }
                            },
                      icon: Icon(
                        isCheckedIn
                            ? Icons.logout_rounded
                            : Icons.login_rounded,
                      ),
                      label: Text(
                        isCheckedIn
                            ? 'Check out'
                            : (isCheckedOut
                                  ? 'Completed for today'
                                  : 'Check in'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Actions Card (UPI QR, Change PIN, Sign out)
            Container(
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF151E2D) : Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: dark
                      ? const Color(0xFF293950)
                      : const Color(0xFFDCE6F5),
                ),
              ),
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(
                      Icons.qr_code_2_rounded,
                      color: gymAccent,
                    ),
                    title: const Text('Gym UPI QR'),
                    subtitle: const Text('Show QR code for fee payments'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => showGymUpiQrDialog(context, store),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.password_rounded),
                    title: const Text('Change device PIN'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: profile == null
                        ? null
                        : () => _changeDevicePin(profile['id'] as int),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(
                      Icons.logout_rounded,
                      color: Color(0xFFEF4444),
                    ),
                    title: const Text(
                      'Sign out',
                      style: TextStyle(color: Color(0xFFEF4444)),
                    ),
                    onTap: () async {
                      await FirebaseAccountService().signOut();
                      await ref.read(gymStoreProvider).clearRememberedSession();
                      ref.read(sessionProvider.notifier).state = null;
                      ref.read(refreshProvider.notifier).state++;
                    },
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class PlansPage extends ConsumerStatefulWidget {
  const PlansPage({super.key});
  @override
  ConsumerState<PlansPage> createState() => _PlansPageState();
}

class _EditPlanDialog extends StatefulWidget {
  const _EditPlanDialog({this.plan});

  final Map<String, Object?>? plan;

  @override
  State<_EditPlanDialog> createState() => _EditPlanDialogState();
}

class _EditPlanDialogState extends State<_EditPlanDialog> {
  late final bool isNew;
  late final TextEditingController name;
  late final TextEditingController days;
  late final TextEditingController price;
  late final TextEditingController admission;
  late final TextEditingController discount;
  late final TextEditingController description;
  final form = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    final plan = widget.plan;
    isNew = plan == null;
    name = TextEditingController(text: plan?['name'] as String? ?? '');
    days = TextEditingController(
      text: isNew || plan == null ? '' : '${plan['duration_days'] ?? ''}',
    );
    price = TextEditingController(
      text: isNew || plan == null
          ? ''
          : '${((plan['price_minor'] as int? ?? 0) / 100).round()}',
    );
    admission = TextEditingController(
      text: isNew || plan == null
          ? ''
          : '${((plan['admission_minor'] as int? ?? 0) / 100).round()}',
    );
    discount = TextEditingController(
      text: isNew || plan == null ? '' : '${plan['discount_percent'] ?? 0}',
    );
    final savedDescription = (plan?['description'] as String? ?? '').trim();
    description = TextEditingController(text: isNew ? '' : savedDescription);
  }

  @override
  void dispose() {
    name.dispose();
    days.dispose();
    price.dispose();
    admission.dispose();
    discount.dispose();
    description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.plan == null ? 'Add membership plan' : 'Edit plan'),
      content: Form(
        key: form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: name,
                maxLength: 60,
                decoration: const InputDecoration(
                  labelText: 'Plan name *',
                  hintText: 'e.g. 1 Month Standard, Annual Gold',
                ),
                validator: (v) => (v ?? '').trim().length < 2
                    ? 'Enter at least 2 characters.'
                    : null,
              ),
              const SizedBox(height: 8),
              Text(
                'Quick Duration:',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ActionChip(
                    label: const Text('1 Mo (30d)'),
                    onPressed: () {
                      days.text = '30';
                      setState(() {});
                    },
                  ),
                  ActionChip(
                    label: const Text('3 Mo (90d)'),
                    onPressed: () {
                      days.text = '90';
                      setState(() {});
                    },
                  ),
                  ActionChip(
                    label: const Text('6 Mo (180d)'),
                    onPressed: () {
                      days.text = '180';
                      setState(() {});
                    },
                  ),
                  ActionChip(
                    label: const Text('1 Yr (365d)'),
                    onPressed: () {
                      days.text = '365';
                      setState(() {});
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: days,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Duration (days) *',
                  suffixText: 'days',
                ),
                validator: (v) {
                  final n = int.tryParse(v ?? '');
                  return n == null || n < 1 || n > 3650
                      ? 'Enter 1–3650 days.'
                      : null;
                },
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: price,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Plan fee (₹) *',
                  prefixText: '₹ ',
                ),
                validator: (v) {
                  final n = int.tryParse(v ?? '');
                  return n == null || n < 0 || n > 100000000
                      ? 'Enter a valid amount.'
                      : null;
                },
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: admission,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Admission fee (₹)',
                  prefixText: '₹ ',
                ),
                validator: (v) {
                  final trimmed = (v ?? '').trim();
                  if (trimmed.isEmpty) return null;
                  final n = int.tryParse(trimmed);
                  return n == null || n < 0 || n > 100000000
                      ? 'Enter a valid amount.'
                      : null;
                },
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: discount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Discount (%)',
                  suffixText: '%',
                ),
                validator: (v) {
                  final trimmed = (v ?? '').trim();
                  if (trimmed.isEmpty) return null;
                  final n = double.tryParse(trimmed);
                  return n == null || n < 0 || n > 100 ? 'Enter 0–100%.' : null;
                },
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: description,
                maxLength: 240,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Plan description *',
                  hintText: 'Explain what members get with this plan',
                  alignLabelWithHint: true,
                ),
                validator: (value) {
                  final text = (value ?? '').trim();
                  if (text.length < 12) {
                    return 'Add a short description (12+ characters).';
                  }
                  if (text.length > 240) {
                    return 'Description must be 240 characters or fewer.';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!form.currentState!.validate()) return;
            Navigator.pop(context, <String, dynamic>{
              'name': name.text.trim(),
              'duration_days': int.parse(days.text.trim()),
              'price_minor': int.parse(price.text.trim()) * 100,
              'admission_minor':
                  (int.tryParse(admission.text.trim()) ?? 0) * 100,
              'discount_percent': double.tryParse(discount.text.trim()) ?? 0,
              'description': description.text.trim(),
              'enabled': widget.plan?['enabled'] as int? ?? 1,
            });
          },
          child: const Text('Save Plan'),
        ),
      ],
    );
  }
}

class _PlansPageState extends ConsumerState<PlansPage> {
  Future<void> _setPlanEnabled(
    BuildContext context,
    GymStore store,
    Map<String, Object?> plan,
    bool enabled,
  ) async {
    try {
      await store.setPlanEnabled(plan['id']! as int, enabled);
      if (mounted) setState(() {});
    } catch (error) {
      if (context.mounted)
        showMessage(context, 'Could not update plan: $error');
    }
  }

  Future<void> _deletePlan(
    BuildContext context,
    GymStore store,
    Map<String, Object?> plan,
  ) async {
    final impact = await store.planDeletionImpact(plan['id']! as int);
    final hasLinkedRecords = impact.values.any((count) => count > 0);
    var acknowledged = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          icon: const Icon(Icons.delete_outline_rounded),
          title: const Text('Delete membership plan?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Delete “${plan['name']}”? This cannot be undone.'),
              if (hasLinkedRecords) ...[
                const SizedBox(height: 12),
                Text(
                  'The following linked data will also be permanently deleted:',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  '${impact['members']} member profiles, ${impact['payments']} payments, ${impact['history']} membership history records, and ${impact['attendance']} attendance records. Related member access and notification records will also be removed.',
                ),
              ] else ...[
                const SizedBox(height: 8),
                const Text('This plan has no linked records.'),
              ],
              const SizedBox(height: 12),
              CheckboxListTile(
                value: acknowledged,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(
                  hasLinkedRecords
                      ? 'I understand linked members, payments, attendance, and history will be deleted'
                      : 'I understand this deletion cannot be undone',
                ),
                onChanged: (value) =>
                    setDialogState(() => acknowledged = value ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFB42318),
              ),
              onPressed: acknowledged
                  ? () => Navigator.pop(dialogContext, true)
                  : null,
              child: Text(
                hasLinkedRecords
                    ? 'Delete plan and linked data'
                    : 'Delete plan',
              ),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    if (!context.mounted) return;
    try {
      await store.deletePlan(
        plan['id']! as int,
        deleteLinkedRecords: hasLinkedRecords,
      );
      if (context.mounted) {
        setState(() {});
        showMessage(
          context,
          hasLinkedRecords
              ? 'Membership plan and linked data deleted.'
              : 'Membership plan deleted.',
        );
      }
    } catch (error) {
      final message = error.toString().replaceFirst('Bad state: ', '');
      if (context.mounted) showMessage(context, message);
    }
  }

  Future<void> _edit(
    BuildContext context,
    GymStore store, {
    Map<String, Object?>? plan,
  }) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _EditPlanDialog(plan: plan),
    );
    if (result != null) {
      final nameStr = result['name'] as String;
      final normalized = nameStr.toLowerCase();
      final existing = await store.plans();
      final duplicate = existing.any(
        (row) =>
            (row['id'] as int?) != plan?['id'] &&
            (row['name'] as String).trim().toLowerCase() == normalized,
      );
      if (duplicate) {
        if (context.mounted)
          showMessage(context, 'That plan name already exists.');
      } else {
        try {
          await store.savePlan(result, id: plan?['id'] as int?);
          if (mounted) setState(() {});
        } catch (error) {
          if (context.mounted)
            showMessage(context, 'Could not save plan: $error');
        }
      }
    }
  }

  String _defaultPlanDescription(int durationDays) {
    final duration = durationDays == 30
        ? 'Monthly'
        : durationDays == 365
        ? 'Annual'
        : '$durationDays-day';
    return '$duration membership with renewal dates calculated from each member’s join date. Track the plan fee, payment history and upcoming dues in GymPulse.';
  }

  List<String> _planFeaturePoints(String description, int durationDays) {
    if (description.trim().isEmpty) {
      return [
        'Access for $durationDays days',
        'Renewal date follows the member’s join date',
        'Track plan fees, payments and upcoming dues',
      ];
    }
    final points = description
        .replaceAll('•', '\n')
        .replaceAll(RegExp(r'[.!?]\s*'), '\n')
        .split(RegExp(r'[\n;]+'))
        .map((point) => point.trim().replaceAll(RegExp(r'^[,\s]+|[,\s]+$'), ''))
        .where((point) => point.isNotEmpty)
        .toList();
    if (points.length == 1 && points.first.length > 90) {
      final clauses = points.first
          .split(RegExp(r',\s+'))
          .map((point) => point.trim())
          .where((point) => point.isNotEmpty)
          .toList();
      if (clauses.length > 1) return clauses.take(4).toList();
    }
    return points.take(4).toList();
  }

  Widget _planFeature(BuildContext context, IconData icon, String label) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: scheme.primary),
          const SizedBox(width: 6),
          Text(label, style: Theme.of(context).textTheme.labelMedium),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(gymStoreProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Membership plans'),
        actions: const [GymPulseRefreshAction()],
      ),
      floatingActionButton: DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [gymAccent, gymNavAccent],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: gymAccent.withValues(alpha: 0.35),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: FloatingActionButton.extended(
          onPressed: () => _edit(context, store),
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          elevation: 0,
          highlightElevation: 0,
          icon: const Icon(Icons.add_rounded),
          label: const Text(
            'Add plan',
            style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.2),
          ),
        ),
      ),
      body: FutureBuilder<List<Map<String, Object?>>>(
        future: store.plans(enabledOnly: false),
        builder: (context, s) {
          if (!s.hasData) return const Center(child: GymPulseLoader());
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
            itemCount: s.data!.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final p = s.data![index];
              final days = p['duration_days'] as int? ?? 30;
              final amount = p['price_minor'] as int? ?? 0;
              final admission = p['admission_minor'] as int? ?? 0;
              final discount = (p['discount_percent'] as num?)?.toDouble() ?? 0;
              final description = (p['description'] as String? ?? '').trim();
              final featurePoints = _planFeaturePoints(description, days);
              final icon = days >= 365
                  ? Icons.workspace_premium_outlined
                  : days >= 90
                  ? Icons.bolt_rounded
                  : Icons.fitness_center_rounded;
              return GymCard(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: gymLimeSoft,
                              borderRadius: BorderRadius.circular(15),
                            ),
                            child: Icon(icon, color: gymNight),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${p['name']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '${inr(amount)} · $days days',
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        color: gymAmber,
                                        fontWeight: FontWeight.w800,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                (p['enabled'] as int? ?? 1) == 1
                                    ? 'Active'
                                    : 'Inactive',
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                              Switch.adaptive(
                                value: (p['enabled'] as int? ?? 1) == 1,
                                onChanged: (enabled) =>
                                    _setPlanEnabled(context, store, p, enabled),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: featurePoints
                            .map(
                              (point) => Padding(
                                padding: const EdgeInsets.only(bottom: 7),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Padding(
                                      padding: EdgeInsets.only(top: 2),
                                      child: Icon(
                                        Icons.check_circle_rounded,
                                        size: 17,
                                        color: memberMint,
                                      ),
                                    ),
                                    const SizedBox(width: 9),
                                    Expanded(
                                      child: Text(
                                        point,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.copyWith(
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.onSurfaceVariant,
                                              height: 1.25,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                            .toList(),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _planFeature(
                            context,
                            Icons.calendar_month_outlined,
                            '$days days',
                          ),
                          _planFeature(
                            context,
                            Icons.payments_outlined,
                            'Plan ${inr(amount)}',
                          ),
                          _planFeature(
                            context,
                            Icons.add_card_outlined,
                            admission > 0
                                ? 'Admission ${inr(admission)}'
                                : 'No admission fee',
                          ),
                          if (discount > 0)
                            _planFeature(
                              context,
                              Icons.sell_outlined,
                              '${discount.toStringAsFixed(discount % 1 == 0 ? 0 : 1)}% off',
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _edit(context, store, plan: p),
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              label: const Text('Edit'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _deletePlan(context, store, p),
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 18,
                              ),
                              label: const Text('Delete'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFB42318),
                                side: const BorderSide(
                                  color: Color(0xFFE9B6B2),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
