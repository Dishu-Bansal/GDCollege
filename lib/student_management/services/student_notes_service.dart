import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:gd_college/models/user_session.dart';
import 'package:gd_college/providers.dart';
import '../models/student_note.dart';

/// Private notes on a student record.
///
/// Notes live in `students/{docId}/privateNotes` (one doc per note: `text`,
/// `by` = the author's email, `at` = server timestamp). They are deliberately
/// separate from the audit log — the log is a change history, these are memos.
///
/// Only [visibleToEmail] may see or write them; the UI hides the section for
/// every other account, and [addNote] refuses a write from anyone else.
class StudentNotesService {
  /// The account allowed to read and write private notes.
  static const String visibleToEmail = 'dishubansal@lklms.com';

  /// True when [email] may see the private-notes section.
  static bool canViewNotes(String? email) =>
      (email ?? '').trim().toLowerCase() == visibleToEmail;

  FirebaseFirestore get _db => db;

  CollectionReference<Map<String, dynamic>> _notes(String studentId) => _db
      .collection('students')
      .doc(studentId)
      .collection('privateNotes');

  /// Newest first.
  Stream<List<StudentNote>> watchNotes(String studentId) => _notes(studentId)
      .orderBy('at', descending: true)
      .snapshots()
      .map((snap) => snap.docs
          .map((d) => StudentNote.fromMap(d.id, d.data()))
          .toList())
      .handleError((_) => <StudentNote>[]);

  /// Appends a note attributed to the signed-in account, stamped by the
  /// server clock. Throws when the account is not allowed to write notes.
  Future<void> addNote(String studentId, String text) async {
    final author = UserSession().currentUser?.email ?? '';
    if (!canViewNotes(author)) {
      throw StateError('Private notes are restricted to $visibleToEmail');
    }
    final body = text.trim();
    if (body.isEmpty) return;
    await _notes(studentId).add({
      'text': body,
      'by': author,
      'at': FieldValue.serverTimestamp(),
    });
  }
}
