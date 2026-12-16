import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../core/branding.dart' show customGymLogoBytes;
import 'r2_asset_service.dart';

class ReportService {
  static pw.Widget _receiptLabel(String text) => pw.Text(
    text,
    style: pw.TextStyle(
      fontSize: 8,
      fontWeight: pw.FontWeight.bold,
      letterSpacing: 1,
      color: PdfColor.fromHex('#60747A'),
    ),
  );

  static pw.Widget _receiptDetail(String label, String value) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 5),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(width: 94, child: _receiptLabel(label.toUpperCase())),
        pw.Expanded(
          child: pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: 9,
              color: PdfColor.fromHex('#24363C'),
            ),
          ),
        ),
      ],
    ),
  );

  static Future<void> receipt(
    Database db,
    int paymentId,
    String gymName, {
    bool shareViaWhatsApp = false,
  }) async {
    final rows = await db.rawQuery(
      '''SELECT p.*,m.name,m.phone,m.email,m.address,m.member_code,m.due_date,m.join_date,
      pl.name AS plan_name,pl.duration_days
      FROM payments p
      JOIN members m ON m.id=p.member_id
      JOIN plans pl ON pl.id=p.plan_id
      WHERE p.id=?''',
      [paymentId],
    );
    if (rows.isEmpty) throw StateError('Payment receipt not found.');
    final r = rows.first;
    final motoRows = await db.query(
      'settings',
      columns: ['value'],
      where: 'key=?',
      whereArgs: ['gym.moto.v1'],
      limit: 1,
    );
    final gymMoto =
        (motoRows.isNotEmpty ? (motoRows.first['value'] as String? ?? '') : '')
            .trim();
    final gymRows = await db.query('gym_profile', where: 'id=1', limit: 1);
    final gymProfile = gymRows.isEmpty ? <String, Object?>{} : gymRows.first;
    final gymAddress = (gymProfile['address'] as String? ?? '').trim();
    final gymPhone = (gymProfile['phone'] as String? ?? '').trim();
    final customLogoRows = await db.query(
      'settings',
      where: 'key=?',
      whereArgs: ['gym.logo_image.v1'],
      limit: 1,
    );
    Uint8List? customLogo;
    if (customLogoRows.isNotEmpty) {
      final raw = (customLogoRows.first['value'] as String? ?? '').trim();
      if (raw.isNotEmpty) {
        try {
          customLogo = await R2AssetService().loadImage(raw);
        } catch (_) {}
      }
    }
    Uint8List? logoBytes = customLogo ?? customGymLogoBytes.value;
    if (logoBytes == null || logoBytes.isEmpty) {
      try {
        logoBytes = (await rootBundle.load('assets/images/gympulse_logo.png'))
            .buffer
            .asUint8List();
      } catch (_) {}
    }
    final logo = logoBytes != null && logoBytes.isNotEmpty
        ? pw.MemoryImage(logoBytes)
        : null;
    final techGajanaLogo = pw.MemoryImage(
      (await rootBundle.load(
        'assets/images/techgajana_logo.png',
      )).buffer.asUint8List(),
    );
    final invoiceTheme = pw.ThemeData.withFont(
      base: pw.Font.ttf(
        await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'),
      ),
      bold: pw.Font.ttf(
        await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'),
      ),
    );
    final money = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final paidAt = DateTime.parse(r['paid_at']! as String).toLocal();
    final amountMinor = (r['amount_minor'] as num).toInt();
    final receiptNumber = (r['receipt_no'] as String? ?? '').trim();
    final memberAddress = (r['address'] as String? ?? '').trim();
    final memberEmail = (r['email'] as String? ?? '').trim();
    final dueDate = (r['period_due_date'] as String? ?? '').trim();
    final navy = PdfColor.fromHex('#10264A');
    final ink = PdfColor.fromHex('#1E293B');
    final muted = PdfColor.fromHex('#64748B');
    final line = PdfColor.fromHex('#D8E0EA');
    final pale = PdfColor.fromHex('#F4F7FB');
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        theme: invoiceTheme,
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.all(20),
              decoration: pw.BoxDecoration(
                color: navy,
                borderRadius: pw.BorderRadius.circular(14),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Container(
                    width: 62,
                    height: 62,
                    padding: const pw.EdgeInsets.all(7),
                    decoration: pw.BoxDecoration(
                      color: PdfColors.white,
                      borderRadius: pw.BorderRadius.circular(10),
                    ),
                    child: logo != null
                        ? pw.Image(logo, fit: pw.BoxFit.contain)
                        : pw.SizedBox(),
                  ),
                  pw.SizedBox(width: 16),
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          gymName,
                          maxLines: 1,
                          style: pw.TextStyle(
                            fontSize: 20,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.white,
                          ),
                        ),
                        pw.SizedBox(height: 3),
                        pw.Text(
                          gymAddress.isNotEmpty
                              ? gymAddress
                              : (gymMoto.isNotEmpty
                                    ? gymMoto
                                    : 'GYM MEMBERSHIP & FITNESS'),
                          maxLines: 2,
                          style: pw.TextStyle(
                            fontSize: 9,
                            color: PdfColor.fromHex('#D9E4F5'),
                          ),
                        ),
                        if (gymPhone.isNotEmpty) ...[
                          pw.SizedBox(height: 3),
                          pw.Text(
                            'Phone: $gymPhone',
                            style: const pw.TextStyle(
                              fontSize: 8,
                              color: PdfColors.white,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 12),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        'INVOICE',
                        style: pw.TextStyle(
                          fontSize: 22,
                          fontWeight: pw.FontWeight.bold,
                          letterSpacing: 1.2,
                          color: PdfColors.white,
                        ),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        'PAYMENT RECEIPT',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColor.fromInt(0xFFD9E4F5),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 24),
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      _receiptLabel('INVOICE NUMBER'),
                      pw.SizedBox(height: 5),
                      pw.Text(
                        receiptNumber.isEmpty ? '—' : receiptNumber,
                        style: pw.TextStyle(
                          fontSize: 12,
                          fontWeight: pw.FontWeight.bold,
                          color: ink,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      _receiptLabel('ISSUED ON'),
                      pw.SizedBox(height: 5),
                      pw.Text(
                        DateFormat('dd MMM yyyy').format(paidAt),
                        style: pw.TextStyle(
                          fontSize: 11,
                          fontWeight: pw.FontWeight.bold,
                          color: ink,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#DCFCE7'),
                    borderRadius: pw.BorderRadius.circular(20),
                  ),
                  child: pw.Text(
                    'PAID',
                    style: pw.TextStyle(
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 1,
                      color: PdfColor.fromHex('#166534'),
                    ),
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 22),
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Container(
                    padding: const pw.EdgeInsets.all(14),
                    decoration: pw.BoxDecoration(
                      color: pale,
                      border: pw.Border.all(color: line),
                      borderRadius: pw.BorderRadius.circular(10),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        _receiptLabel('BILLED TO'),
                        pw.SizedBox(height: 9),
                        pw.Text(
                          (r['name'] as String? ?? 'Member').trim(),
                          style: pw.TextStyle(
                            fontSize: 13,
                            fontWeight: pw.FontWeight.bold,
                            color: ink,
                          ),
                        ),
                        pw.SizedBox(height: 5),
                        pw.Text(
                          'Member ID: ${r['member_code'] ?? '—'}',
                          style: pw.TextStyle(fontSize: 9, color: muted),
                        ),
                        if ((r['phone'] as String? ?? '').trim().isNotEmpty)
                          pw.Text(
                            'Phone: ${r['phone']}',
                            style: pw.TextStyle(fontSize: 9, color: muted),
                          ),
                        if (memberEmail.isNotEmpty)
                          pw.Text(
                            memberEmail,
                            style: pw.TextStyle(fontSize: 9, color: muted),
                          ),
                        if (memberAddress.isNotEmpty)
                          pw.Text(
                            memberAddress,
                            maxLines: 2,
                            style: pw.TextStyle(fontSize: 9, color: muted),
                          ),
                      ],
                    ),
                  ),
                ),
                pw.SizedBox(width: 14),
                pw.Expanded(
                  child: pw.Container(
                    padding: const pw.EdgeInsets.all(14),
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(color: line),
                      borderRadius: pw.BorderRadius.circular(10),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        _receiptLabel('PAYMENT DETAILS'),
                        pw.SizedBox(height: 9),
                        _receiptDetail('Method', '${r['mode']}'),
                        _receiptDetail(
                          'Paid at',
                          DateFormat('dd MMM yyyy, h:mm a').format(paidAt),
                        ),
                        if (dueDate.isNotEmpty)
                          _receiptDetail(
                            'Membership due',
                            DateFormat(
                              'dd MMM yyyy',
                            ).format(DateTime.parse(dueDate)),
                          ),
                        if ((r['reference'] as String? ?? '').trim().isNotEmpty)
                          _receiptDetail('Reference', '${r['reference']}'),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 25),
            pw.Table(
              border: pw.TableBorder(
                horizontalInside: pw.BorderSide(color: line),
                bottom: pw.BorderSide(color: line),
              ),
              columnWidths: const {
                0: pw.FlexColumnWidth(4),
                1: pw.FlexColumnWidth(1),
                2: pw.FlexColumnWidth(1.5),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(10),
                      child: pw.Text(
                        'DESCRIPTION',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(10),
                      child: pw.Text(
                        'QTY',
                        textAlign: pw.TextAlign.center,
                        style: const pw.TextStyle(
                          fontSize: 8,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(10),
                      child: pw.Text(
                        'AMOUNT',
                        textAlign: pw.TextAlign.right,
                        style: const pw.TextStyle(
                          fontSize: 8,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                pw.TableRow(
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 14,
                      ),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'Membership · ${r['plan_name']}',
                            style: pw.TextStyle(
                              fontSize: 10,
                              fontWeight: pw.FontWeight.bold,
                              color: ink,
                            ),
                          ),
                          pw.SizedBox(height: 4),
                          pw.Text(
                            '${r['duration_days']} day membership',
                            style: pw.TextStyle(fontSize: 8, color: muted),
                          ),
                        ],
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(10),
                      child: pw.Text('1', textAlign: pw.TextAlign.center),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(10),
                      child: pw.Text(
                        money.format(amountMinor / 100),
                        textAlign: pw.TextAlign.right,
                        style: pw.TextStyle(
                          fontSize: 10,
                          fontWeight: pw.FontWeight.bold,
                          color: ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 16),
            pw.Container(
              padding: const pw.EdgeInsets.all(18),
              decoration: pw.BoxDecoration(
                color: pale,
                borderRadius: pw.BorderRadius.circular(10),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.end,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      _receiptLabel('TOTAL PAID'),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        money.format(amountMinor / 100),
                        style: pw.TextStyle(
                          fontSize: 24,
                          fontWeight: pw.FontWeight.bold,
                          color: navy,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 28),
            pw.Divider(color: line),
            pw.Text(
              'Thank you for choosing $gymName. This document confirms payment received for the membership listed above.',
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 8, color: muted),
            ),
            if ((r['note'] as String? ?? '').trim().isNotEmpty) ...[
              pw.SizedBox(height: 5),
              pw.Text(
                'Note: ${r['note']}',
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(fontSize: 8, color: muted),
              ),
            ],
            pw.SizedBox(height: 12),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.center,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Image(techGajanaLogo, width: 34, height: 34),
                pw.SizedBox(width: 5),
                pw.Text(
                  'Powered by TechGajana Private Limited',
                  style: pw.TextStyle(
                    fontSize: 8,
                    fontWeight: pw.FontWeight.bold,
                    color: muted,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    final pdfBytes = await doc.save();
    if (!shareViaWhatsApp) {
      await Printing.layoutPdf(onLayout: (_) async => pdfBytes);
      return;
    }
    final phone = (r['phone'] as String? ?? '').trim();
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 7 || digits.length > 15) {
      throw StateError(
        'Add a valid member phone number before sharing an invoice.',
      );
    }
    final memberName = (r['name'] as String? ?? 'Member').trim();
    final amountText = money.format((r['amount_minor']! as int) / 100);
    final safeReceipt = '${r['receipt_no']}'.replaceAll(
      RegExp(r'[^A-Za-z0-9_-]'),
      '-',
    );
    if (kIsWeb) {
      await SharePlus.instance.share(
        ShareParams(
          title: 'Share invoice to WhatsApp',
          subject: '$gymName payment receipt',
          text:
              'Hello $memberName, here is your $gymName payment receipt for '
              '$amountText. Member phone: $phone.',
          files: [
            XFile.fromData(
              pdfBytes,
              name: 'gympulse-$safeReceipt.pdf',
              mimeType: 'application/pdf',
            ),
          ],
        ),
      );
      return;
    }
    final dir = await getTemporaryDirectory();
    final file = File(p.join(dir.path, 'gympulse-$safeReceipt.pdf'));
    await file.writeAsBytes(pdfBytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        title: 'Share invoice to WhatsApp',
        subject: '$gymName payment receipt',
        text:
            'Hello $memberName, here is your $gymName payment receipt for '
            '$amountText. Member phone: $phone.',
        files: [XFile(file.path, mimeType: 'application/pdf')],
      ),
    );
  }

  static Future<void> exportMembersCsv(List<Map<String, Object?>> rows) async {
    String q(Object? v) => '"${(v ?? '').toString().replaceAll('"', '""')}"';
    final text = <String>[
      'member_code,name,phone,email,plan_id,plan_name,join_date,due_date',
    ];
    for (final row in rows) {
      text.add(
        [
          row['member_code'],
          row['name'],
          row['phone'],
          row['email'],
          row['plan_id'],
          row['plan_name'],
          row['join_date'],
          row['due_date'],
        ].map(q).join(','),
      );
    }
    final fileName =
        'gympulse-members-${DateTime.now().millisecondsSinceEpoch}.csv';
    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(text.join('\r\n'))];
    if (kIsWeb) {
      await FilePicker.saveFile(
        fileName: fileName,
        bytes: Uint8List.fromList(bytes),
        mimeType: 'text/csv',
        dialogTitle: 'Export GymPulse members',
      );
      return;
    }
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(text: 'GymPulse members CSV', files: [XFile(file.path)]),
    );
  }

  static Future<void> exportAttendanceCalendarCsv(
    Database db, {
    required String gymName,
    required DateTime month,
  }) async {
    String quote(Object? value) =>
        '"${(value ?? '').toString().replaceAll('"', '""')}"';
    String time(Object? value) {
      if (value is! String || value.isEmpty) return '';
      return DateFormat('h:mm a').format(DateTime.parse(value).toLocal());
    }

    String session(Object? value) {
      if (value is! String || value.isEmpty) return '';
      return DateTime.parse(value).toLocal().hour < 12
          ? 'AM Morning'
          : 'PM Evening';
    }

    final first = DateTime(month.year, month.month, 1);
    final last = DateTime(month.year, month.month + 1, 0);
    final from = DateFormat('yyyy-MM-dd').format(first);
    final until = DateFormat('yyyy-MM-dd').format(last);
    final members = await db.query(
      'members',
      where: "status!='INACTIVE'",
      orderBy: 'name',
    );
    final visits = await db.rawQuery(
      '''SELECT member_id,substr(check_in,1,10) AS day,
      MIN(check_in) AS first_in,MAX(NULLIF(check_out,'')) AS last_out
      FROM attendance WHERE substr(check_in,1,10)>=? AND substr(check_in,1,10)<=?
      GROUP BY member_id,substr(check_in,1,10)''',
      [from, until],
    );
    final byMemberDay = <String, Map<String, Object?>>{
      for (final visit in visits)
        '${visit['member_id']}|${visit['day']}': visit,
    };
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final rows = <String>[
      [
        'gym_name',
        'member_code',
        'member_name',
        'date',
        'status',
        'check_in',
        'session',
        'check_out',
      ].map(quote).join(','),
    ];

    for (final member in members) {
      final joined = DateTime.tryParse(member['join_date'] as String? ?? '');
      final firstDay = joined != null && joined.isAfter(first) ? joined : first;
      for (
        var day = DateTime(firstDay.year, firstDay.month, firstDay.day);
        !day.isAfter(last) && !day.isAfter(today);
        day = day.add(const Duration(days: 1))
      ) {
        final date = DateFormat('yyyy-MM-dd').format(day);
        final visit = byMemberDay['${member['id']}|$date'];
        rows.add(
          [
            gymName,
            member['member_code'],
            member['name'],
            date,
            visit == null ? 'Absent' : 'Present',
            time(visit?['first_in']),
            session(visit?['first_in']),
            time(visit?['last_out']),
          ].map(quote).join(','),
        );
      }
    }

    final fileName =
        'gympulse-attendance-${DateFormat('yyyy-MM').format(first)}.csv';
    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(rows.join('\r\n'))];
    if (kIsWeb) {
      await FilePicker.saveFile(
        fileName: fileName,
        bytes: Uint8List.fromList(bytes),
        mimeType: 'text/csv',
        dialogTitle: 'Export GymPulse attendance',
      );
      return;
    }
    final directory = await getApplicationSupportDirectory();
    final file = File(p.join(directory.path, fileName));
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        text: 'Attendance calendar · ${DateFormat('MMMM yyyy').format(first)}',
        files: [XFile(file.path)],
      ),
    );
  }

  static Future<void> importMembersCsv(Database db, List<int> bytes) async {
    final text = utf8.decode(bytes, allowMalformed: false);
    final records = _parseCsv(text);
    if (records.isEmpty) throw const FormatException('The CSV file is empty.');
    final headers = records.first.map((s) => s.trim().toLowerCase()).toList();
    final required = [
      'name',
      'phone',
      'email',
      'plan_id',
      'join_date',
      'due_date',
    ];
    if (required.any((h) => !headers.contains(h))) {
      throw const FormatException(
        'CSV headers must include name, phone, email, plan_id, join_date and due_date.',
      );
    }
    if (records.length > 5001) {
      throw const FormatException(
        'Import is limited to 5,000 members per file.',
      );
    }
    final ix = {for (var i = 0; i < headers.length; i++) headers[i]: i};
    await db.transaction((txn) async {
      for (final fields in records.skip(1)) {
        if (fields.length != headers.length) continue;
        final name = fields[ix['name']!].trim(),
            phone = fields[ix['phone']!].trim();
        if (name.length < 2 || phone.replaceAll(RegExp(r'\D'), '').length < 7) {
          continue;
        }
        final planId = int.tryParse(fields[ix['plan_id']!]);
        if (planId == null) continue;
        final id = math.Random.secure().nextInt(1 << 52) + 1;
        final suffix = math.Random.secure().nextInt(1 << 52).toRadixString(36);
        await txn.insert('members', {
          'id': id,
          'member_code':
              'GP-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-$suffix',
          'name': name,
          'phone': phone,
          'email': fields[ix['email']!].trim(),
          'join_date': fields[ix['join_date']!].trim(),
          'due_date': fields[ix['due_date']!].trim(),
          'plan_id': planId,
          'qr_payload': 'GP-${DateTime.now().microsecondsSinceEpoch}-$suffix',
          'created_at': DateTime.now().toIso8601String(),
        });
      }
    });
  }

  static List<List<String>> _parseCsv(String value) {
    final input = value.replaceFirst('\uFEFF', '');
    final rows = <List<String>>[];
    var row = <String>[];
    var field = StringBuffer();
    var quoted = false;
    for (var i = 0; i < input.length; i++) {
      final c = input[i];
      if (c == '"') {
        if (quoted && i + 1 < input.length && input[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          quoted = !quoted;
        }
      } else if (c == ',' && !quoted) {
        row.add(field.toString());
        field = StringBuffer();
      } else if ((c == '\n' || c == '\r') && !quoted) {
        if (c == '\r' && i + 1 < input.length && input[i + 1] == '\n') i++;
        row.add(field.toString());
        rows.add(row);
        row = <String>[];
        field = StringBuffer();
      } else {
        field.write(c);
      }
    }
    if (field.length > 0 || row.isNotEmpty) {
      row.add(field.toString());
      rows.add(row);
    }
    return rows;
  }

  static Future<void> gymAttendanceQrPoster({
    required String gymName,
    required String qrData,
  }) async {
    final doc = pw.Document();
    pw.MemoryImage? logoImage;
    pw.MemoryImage? techGajanaLogo;
    try {
      final custom = customGymLogoBytes.value;
      if (custom != null && custom.isNotEmpty) {
        logoImage = pw.MemoryImage(custom);
      } else {
        final logoBytes = await rootBundle.load(
          'assets/images/gympulse_logo.png',
        );
        logoImage = pw.MemoryImage(logoBytes.buffer.asUint8List());
      }
    } catch (_) {}
    try {
      final tgBytes = await rootBundle.load(
        'assets/images/techgajana_logo.png',
      );
      techGajanaLogo = pw.MemoryImage(tgBytes.buffer.asUint8List());
    } catch (_) {}

    final safeTitle = gymName.trim().isEmpty ? 'GymPulse' : gymName.trim();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a5,
        margin: const pw.EdgeInsets.all(28),
        build: (_) => pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(24),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: PdfColor.fromHex('#002B73'), width: 2),
            borderRadius: pw.BorderRadius.circular(18),
          ),
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Column(
                children: [
                  if (logoImage != null) ...[
                    pw.Image(logoImage, width: 72, height: 72),
                    pw.SizedBox(height: 10),
                  ],
                  pw.Text(
                    safeTitle,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      fontSize: 22,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColor.fromHex('#002B73'),
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    'SCAN TO MARK ATTENDANCE',
                    style: pw.TextStyle(
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 1.5,
                      color: PdfColor.fromHex('#4986FF'),
                    ),
                  ),
                ],
              ),
              pw.Container(
                padding: const pw.EdgeInsets.all(16),
                decoration: pw.BoxDecoration(
                  color: PdfColors.white,
                  borderRadius: pw.BorderRadius.circular(14),
                  border: pw.Border.all(color: PdfColor.fromHex('#DCE6F5')),
                ),
                child: pw.BarcodeWidget(
                  barcode: pw.Barcode.qrCode(),
                  data: qrData,
                  width: 200,
                  height: 200,
                  drawText: false,
                ),
              ),
              pw.Column(
                children: [
                  pw.Divider(color: PdfColor.fromHex('#E2E8F0')),
                  pw.SizedBox(height: 6),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      if (techGajanaLogo != null) ...[
                        pw.Image(techGajanaLogo, width: 24, height: 24),
                        pw.SizedBox(width: 8),
                      ],
                      pw.Text(
                        'Powered by TechGajana Private Limited',
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(
                          fontSize: 10,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromHex('#64748B'),
                        ),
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

    final bytes = await doc.save();
    await Printing.sharePdf(
      bytes: bytes,
      filename:
          '${safeTitle.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')}_Attendance_QR.pdf',
    );
  }
}
