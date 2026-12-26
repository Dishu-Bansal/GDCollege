// Mapping between the attendance system's staff (bridge.lklms.com, keyed by
// email + numeric id) and this app's own staff records (`staff` collection,
// keyed by document id).
//
// The attendance export uses its own emails and includes people who are not
// in this app, while this app has staff who never come to campus. A link
// says which attendance identity belongs to which staff record; `expected`
// marks the staff who are supposed to attend every day — that is the daily
// roster the Today board shows.
//
// An attendance identity that is inactive / not required can be hidden
// (`ignored: true`, no staff link): the bridge keeps reporting it, but the app
// stops showing it anywhere — board, counts and lists — and it can be restored
// from the roster screen later.

class AttendanceLink {
  /// Attendance staff id as a string. Also the Firestore document id.
  final String attendanceId;
  final int attendanceNumericId;

  /// Name/email as the attendance system reported them when the link was
  /// made (kept so the link still reads correctly if the roster changes).
  final String attendanceName;
  final String attendanceEmail;

  /// The Flutter staff record (`staff` collection document id).
  final String staffDocId;
  final String staffName;
  final String staffCode;

  /// True when this staff member must come to campus every day.
  final bool expected;

  /// True when the attendance identity is hidden: inactive / not required,
  /// never shown on the board or in the lists.
  final bool ignored;

  const AttendanceLink({
    required this.attendanceId,
    required this.attendanceNumericId,
    required this.attendanceName,
    required this.attendanceEmail,
    this.staffDocId = '',
    this.staffName = '',
    this.staffCode = '',
    this.expected = false,
    this.ignored = false,
  });

  factory AttendanceLink.fromFirestore(String id, Map<String, dynamic> data) {
    return AttendanceLink(
      attendanceId: id,
      attendanceNumericId:
          (data['attendanceId'] as num?)?.toInt() ?? int.tryParse(id) ?? 0,
      attendanceName: (data['attendanceName'] ?? '').toString(),
      attendanceEmail: (data['attendanceEmail'] ?? '').toString(),
      staffDocId: (data['staffDocId'] ?? '').toString(),
      staffName: (data['staffName'] ?? '').toString(),
      staffCode: (data['staffCode'] ?? '').toString(),
      expected: data['expected'] == true,
      ignored: data['ignored'] == true,
    );
  }
}

/// Case/space/punctuation-insensitive name similarity used to suggest
/// likely matches (e.g. attendance "Kaur, Simran" ↔ staff "Simran Kaur").
/// 2 = same set of words in any order, 1 = some shared word, 0 = unrelated.
int attendanceNameScore(String a, String b) {
  Set<String> tokens(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toSet();
  final ta = tokens(a);
  final tb = tokens(b);
  if (ta.isEmpty || tb.isEmpty) return 0;
  if (ta.length == tb.length && ta.containsAll(tb)) return 2;
  return ta.intersection(tb).isEmpty ? 0 : 1;
}
