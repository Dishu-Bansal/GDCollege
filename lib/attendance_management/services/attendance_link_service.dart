import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:gd_college/models/user_session.dart';
import 'package:gd_college/providers.dart';
import 'package:gd_college/staff_management/models/staff_model.dart';

import '../models/attendance_link.dart';
import '../models/attendance_models.dart';

/// Stores the link between an attendance-system staff identity (the bridge's
/// numeric id + email) and this app's staff record, plus the "comes to campus
/// every day" flag.
///
/// One document per attendance identity, keyed by its id. A staff record is
/// kept on at most one link: linking a staff member to a different attendance
/// identity removes the previous link, and re-linking an attendance identity
/// to another staff member replaces the old one.
class AttendanceLinkService {
  static const String collection = 'attendanceLinks';

  FirebaseFirestore get _db => db;

  Stream<List<AttendanceLink>> watchAll() {
    return _db.collection(collection).snapshots().map(
          (snap) => [
            for (final doc in snap.docs)
              AttendanceLink.fromFirestore(doc.id, doc.data()),
          ],
        );
  }

  /// Links [attendance] to the Flutter [staff] record and sets whether the
  /// staff member must attend every day.
  Future<void> link({
    required Staff attendance,
    required StaffModel staff,
    bool expected = true,
  }) async {
    final staffDocId = staff.docId ?? '';
    if (staffDocId.isEmpty) {
      throw ArgumentError('The staff record has no document id.');
    }
    final attendanceId = '${attendance.id}';
    final batch = _db.batch();
    // A staff record belongs to at most one attendance identity: drop any
    // earlier link this same staff record had.
    final previous = await _db
        .collection(collection)
        .where('staffDocId', isEqualTo: staffDocId)
        .get();
    for (final doc in previous.docs) {
      if (doc.id != attendanceId) batch.delete(doc.reference);
    }
    batch.set(_db.collection(collection).doc(attendanceId), {
      'attendanceId': attendance.id,
      'attendanceName': attendance.name,
      'attendanceEmail': attendance.email,
      'staffDocId': staffDocId,
      'staffName': staff.name,
      'staffCode': staff.staffId,
      'expected': expected,
      // Linking a previously hidden identity brings it back into view.
      'ignored': false,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': UserSession().currentUser?.email ?? '',
    });
    await batch.commit();
  }

  /// Marks/unmarks a linked staff member as "comes to campus every day".
  Future<void> setExpected(String attendanceId, bool expected) async {
    await _db.collection(collection).doc(attendanceId).update({
      'expected': expected,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': UserSession().currentUser?.email ?? '',
    });
  }

  /// Removes the link; the attendance identity becomes unlinked again.
  Future<void> unlink(String attendanceId) async {
    await _db.collection(collection).doc(attendanceId).delete();
  }

  /// Hides an attendance identity (inactive / not required): the attendance
  /// system keeps reporting it, but the app no longer shows it anywhere — not
  /// on the Today board, not in the counts, not in the unlinked lists.
  /// Hidden means "not staff": any link it had is dropped.
  Future<void> hide(Staff attendance) async {
    await _db.collection(collection).doc('${attendance.id}').set({
      'attendanceId': attendance.id,
      'attendanceName': attendance.name,
      'attendanceEmail': attendance.email,
      'staffDocId': '',
      'staffName': '',
      'staffCode': '',
      'expected': false,
      'ignored': true,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': UserSession().currentUser?.email ?? '',
    });
  }

  /// Restores a hidden attendance identity: it reappears in the unlinked list
  /// of the roster screen (and on the board when no roster is set yet).
  Future<void> restore(String attendanceId) async {
    await _db.collection(collection).doc(attendanceId).delete();
  }
}

/// Shared app-wide instance.
final AttendanceLinkService attendanceLinkService = AttendanceLinkService();
