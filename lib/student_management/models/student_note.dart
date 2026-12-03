import 'package:gd_college/utils/timestamps.dart';

/// One private, owner-only note on a student.
///
/// Notes are stored under `students/{docId}/privateNotes` so they travel with
/// the record, and are surfaced only to the account in
/// [StudentNotesService.visibleToEmail].
class StudentNote {
  final String id;
  final String text;

  /// Email of the account that wrote the note.
  final String by;

  /// When it was written (server time).
  final DateTime at;

  const StudentNote({
    required this.id,
    required this.text,
    required this.by,
    required this.at,
  });

  factory StudentNote.fromMap(String id, Map<String, dynamic> m) =>
      StudentNote(
        id: id,
        text: (m['text'] ?? '').toString(),
        by: (m['by'] ?? '').toString(),
        at: parseTimestamp(m['at']) ?? DateTime.now(),
      );
}
