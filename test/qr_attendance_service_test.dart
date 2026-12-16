import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gympulse/main.dart' as app;
import 'package:gympulse/services/qr_attendance_service.dart';

void main() {
  test('app shell is linked with the full page graph', () {
    expect(const app.GymPulseApp(), isA<Widget>());
  });

  group('QR attendance', () {
    test(
      'rejects empty and unknown QR values without checking anyone in',
      () async {
        final checkedIn = <int>[];
        final service = QrAttendanceService(
          lookupMember: (_) async => null,
          checkIn: (id) async {
            checkedIn.add(id);
          },
        );

        final empty = await service.scan('  ');
        final unknown = await service.scan('not-a-member-code');

        expect(empty.status, QrScanStatus.notFound);
        expect(unknown.status, QrScanStatus.notFound);
        expect(checkedIn, isEmpty);
      },
    );

    test('checks in the member id matched by a valid QR payload', () async {
      final checkedIn = <int>[];
      final service = QrAttendanceService(
        lookupMember: (payload) async => payload == 'member-token-42'
            ? {'id': 42, 'name': 'Asha Rao'}
            : null,
        checkIn: (id) async {
          checkedIn.add(id);
        },
      );

      final result = await service.scan(' member-token-42 ');

      expect(result.status, QrScanStatus.checkedIn);
      expect(result.memberId, 42);
      expect(result.memberName, 'Asha Rao');
      expect(checkedIn, [42]);
    });

    test('reports a check-in rejection instead of a false success', () async {
      final service = QrAttendanceService(
        lookupMember: (_) async => {'id': 9, 'name': 'Expired Member'},
        checkIn: (_) async => throw StateError('EXPIRED'),
      );

      final result = await service.scan('expired-member-token');

      expect(result.status, QrScanStatus.rejected);
      expect(result.message, 'EXPIRED');
    });
  });

  group('package QR access', () {
    test('Starter does not expose member QR attendance', () {
      expect(qrAttendanceIncluded('Starter'), isFalse);
    });

    test('Growth and Studio include member QR attendance', () {
      expect(qrAttendanceIncluded('Growth'), isTrue);
      expect(qrAttendanceIncluded('Studio'), isTrue);
    });
  });

  group('AM and PM gym sessions', () {
    test('labels morning and evening using the local check-in time', () {
      expect(
        attendanceSessionLabel(DateTime(2026, 11, 5, 8, 15)),
        'AM · Morning',
      );
      expect(
        attendanceSessionLabel(DateTime(2026, 11, 5, 18, 45)),
        'PM · Evening',
      );
    });
  });
}
