// Models for the LKLMS attendance bridge (bridge.lklms.com).
//
// The bridge fronts the existing admin portal and republishes its
// attendance export as read-only JSON. Absent days are included in the data,
// so a month request yields a complete calendar with no gap-filling needed.

class Staff {
  final int id;
  final String name;
  final String email;
  final String mobile;

  const Staff({
    required this.id,
    required this.name,
    required this.email,
    required this.mobile,
  });

  factory Staff.fromJson(Map<String, dynamic> json) => Staff(
        id: (json['id'] as num?)?.toInt() ?? 0,
        name: (json['name'] ?? '').toString(),
        email: (json['email'] ?? '').toString(),
        mobile: (json['mobile'] ?? '').toString(),
      );
}

/// One staff-member day row.
class AttendanceDay {
  final int staffId;
  final String name;
  final String email;
  final String mobile;

  /// `YYYY-MM-DD`.
  final String date;

  /// `YYYY-MM-DD HH:MM:SS` in **IST with no timezone suffix**, or null.
  /// Never convert it — take characters 11-16 for the `HH:MM` display.
  final String? clockIn;
  final String? clockOut;

  /// `present` or `absent` only. Lateness is the separate [late] flag.
  final String status;

  /// Pre-formatted by the API (`8 h 27 m`, `1 h`, `45 m`, `0 m`) — shown
  /// as-is, never recomputed.
  final String worked;

  /// `true` / `false` / **null** = unknown (office settings unavailable).
  /// null is rendered as "—", never as "on time".
  final bool? late;

  const AttendanceDay({
    required this.staffId,
    required this.name,
    required this.email,
    required this.mobile,
    required this.date,
    required this.clockIn,
    required this.clockOut,
    required this.status,
    required this.worked,
    required this.late,
  });

  factory AttendanceDay.fromJson(Map<String, dynamic> json) {
    final rawLate = json['late'];
    return AttendanceDay(
      staffId: (json['staff_id'] as num?)?.toInt() ?? 0,
      name: (json['name'] ?? '').toString(),
      email: (json['email'] ?? '').toString(),
      mobile: (json['mobile'] ?? '').toString(),
      date: (json['date'] ?? '').toString(),
      clockIn: json['clock_in']?.toString(),
      clockOut: json['clock_out']?.toString(),
      status: (json['status'] ?? '').toString(),
      worked: (json['worked'] ?? '').toString(),
      late: rawLate is bool ? rawLate : null,
    );
  }

  bool get isPresent => status == 'present';
  bool get isAbsent => status == 'absent';
  bool get isLate => late == true;

  /// `HH:MM` from the IST stamp (no timezone conversion), or null.
  String? get clockInTime => _hhmm(clockIn);
  String? get clockOutTime => _hhmm(clockOut);

  /// True while the person is still clocked in (in-progress day).
  bool get stillClockedIn =>
      isPresent && (clockOut == null || clockOut!.trim().isEmpty);

  /// What to show for the late flag: never "on time" when unknown.
  String get lateText => late == null ? '—' : (late! ? 'Late' : 'On time');

  static String? _hhmm(String? stamp) =>
      (stamp != null && stamp.length >= 16) ? stamp.substring(11, 16) : null;
}

class AttendanceCounts {
  final int present;
  final int absent;
  final int late;

  const AttendanceCounts({
    this.present = 0,
    this.absent = 0,
    this.late = 0,
  });
}

/// One `/attendance` (or `/staff`) response.
class AttendanceResult {
  /// `cache` (bridge snapshot, fast) or `live` (read from the portal).
  final String source;

  /// ISO-8601 UTC instant the data was fetched by the bridge.
  final DateTime? lastSyncedAt;

  final String rangeStart;
  final String rangeEnd;
  final int daysInRange;

  final List<Staff> staff;
  final List<AttendanceDay> days;
  final AttendanceCounts counts;

  const AttendanceResult({
    this.source = '',
    this.lastSyncedAt,
    this.rangeStart = '',
    this.rangeEnd = '',
    this.daysInRange = 0,
    this.staff = const [],
    this.days = const [],
    this.counts = const AttendanceCounts(),
  });

  factory AttendanceResult.fromJson(Map<String, dynamic> json) {
    final range = json['range'] is Map
        ? (json['range'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final counts = json['counts'] is Map
        ? (json['counts'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final rawSynced = json['last_synced_at'];
    final staffRaw = json['staff'];
    final daysRaw = json['days'];
    return AttendanceResult(
      source: (json['source'] ?? '').toString(),
      lastSyncedAt:
          rawSynced == null ? null : DateTime.tryParse(rawSynced.toString()),
      rangeStart: (range['start'] ?? '').toString(),
      rangeEnd: (range['end'] ?? '').toString(),
      daysInRange: (range['days'] as num?)?.toInt() ?? 0,
      staff: [
        if (staffRaw is List)
          for (final s in staffRaw)
            if (s is Map) Staff.fromJson(s.cast<String, dynamic>()),
      ],
      days: [
        if (daysRaw is List)
          for (final d in daysRaw)
            if (d is Map) AttendanceDay.fromJson(d.cast<String, dynamic>()),
      ],
      counts: AttendanceCounts(
        present: (counts['present'] as num?)?.toInt() ?? 0,
        absent: (counts['absent'] as num?)?.toInt() ?? 0,
        late: (counts['late'] as num?)?.toInt() ?? 0,
      ),
    );
  }

  bool get isLive => source == 'live';
}

/// Error surfaced to the UI. [code] is the bridge's machine error string
/// (`invalid_credentials`, `not_authorised`, `portal_refused`, …).
class BridgeException implements Exception {
  final int httpStatus;
  final String code;
  final String message;

  const BridgeException(this.httpStatus, this.code, this.message);

  @override
  String toString() => message;
}

/// "Updated 8 min ago" style relative time from a UTC instant.
String relativeAgo(DateTime? instant, {DateTime? now}) {
  if (instant == null) return '—';
  final diff = (now ?? DateTime.now().toUtc()).difference(instant.toUtc());
  if (diff.isNegative || diff.inSeconds < 45) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  return '${diff.inDays} d ago';
}
