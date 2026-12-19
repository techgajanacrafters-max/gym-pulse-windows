typedef MemberByQrLookup =
    Future<Map<String, Object?>?> Function(String payload);
typedef MemberCheckIn = Future<void> Function(int memberId);
typedef MemberQrAttendanceToggle = Future<bool> Function(int memberId);

enum QrScanStatus { notFound, checkedIn, checkedOut, rejected }

class QrScanResult {
  const QrScanResult._({
    required this.status,
    this.memberId,
    this.memberName,
    this.message,
  });

  const QrScanResult.notFound()
    : this._(status: QrScanStatus.notFound, message: 'QR not found');

  const QrScanResult.checkedIn({required int memberId, required String name})
    : this._(
        status: QrScanStatus.checkedIn,
        memberId: memberId,
        memberName: name,
        message: 'Check-in complete',
      );

  const QrScanResult.checkedOut({required int memberId, required String name})
    : this._(
        status: QrScanStatus.checkedOut,
        memberId: memberId,
        memberName: name,
        message: 'Check-out complete',
      );

  const QrScanResult.rejected(String message)
    : this._(status: QrScanStatus.rejected, message: message);

  final QrScanStatus status;
  final int? memberId;
  final String? memberName;
  final String? message;
}

class QrAttendanceService {
  const QrAttendanceService({
    required this.lookupMember,
    this.checkIn,
    this.toggleAttendance,
  }) : assert(checkIn != null || toggleAttendance != null);

  final MemberByQrLookup lookupMember;
  final MemberCheckIn? checkIn;
  final MemberQrAttendanceToggle? toggleAttendance;

  Future<QrScanResult> scan(String? rawValue) async {
    final payload = rawValue?.trim() ?? '';
    if (payload.isEmpty) return const QrScanResult.notFound();

    final member = await lookupMember(payload);
    if (member == null) return const QrScanResult.notFound();

    final id = member['id'];
    final name = member['name'];
    if (id is! int || name is! String || name.trim().isEmpty) {
      return const QrScanResult.notFound();
    }
    try {
      final toggle = toggleAttendance;
      if (toggle != null) {
        final checkedOut = await toggle(id);
        if (checkedOut)
          return QrScanResult.checkedOut(memberId: id, name: name);
      } else {
        await checkIn!(id);
      }
      return QrScanResult.checkedIn(memberId: id, name: name);
    } catch (error) {
      return QrScanResult.rejected(
        error.toString().replaceFirst('Bad state: ', ''),
      );
    }
  }
}

bool qrAttendanceIncluded(String package) =>
    package == 'Growth' || package == 'Studio';

String attendanceSessionLabel(DateTime checkIn) =>
    checkIn.toLocal().hour < 12 ? 'AM · Morning' : 'PM · Evening';
