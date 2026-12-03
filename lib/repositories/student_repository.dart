import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../constants.dart';
import '../student_management/models/student_facets.dart';
import '../student_management/models/student_model.dart';
import '../models/audit_log.dart';

abstract class StudentRepository {
  static const int pageSize = 20;

  Stream<int> watchTotalCount();

  Future<String> create(StudentModel student);
  Future<void> update(String id, StudentModel student, {bool writeLog = true});
  Future<void> delete(String id);

  /// Marks the student verified (who + when stamped, logged). Any later
  /// update() auto-revokes.
  Future<void> verifyStudent(String id);

  /// Clears verification (logged with optional [reason]).
  Future<void> unverifyStudent(String id, {String reason});

  Future<({List<StudentModel> students, DocumentSnapshot? lastDoc})> fetchPage({
    DocumentSnapshot? startAfter,
  });

  /// Fetches every student document at once. Used by the student records
  /// screen, which splits the students into course-group tabs and filters,
  /// sorts and paginates them client-side.
  Future<List<StudentModel>> fetchAllStudents();

  Future<List<StudentModel>> search({
    required String query,
    Set<String>? years,
    Set<String>? courses,
  });

  // ── Group-scoped (one tab) ────────────────────────────────────────────
  // Each student tab queries exactly its own course group server-side, so
  // pages are always full and totals/chips reflect the database, not the
  // loaded pages.

  /// One page of [group]'s students in [orderBy]/[descending] order
  /// (server-side, so sorting spans the whole group, not just the page).
  /// Each field needs its composite index in firestore.indexes.*.
  static const groupSortFields = {
    'createdAt',
    'studentId',
    'name',
    'yearOfAdmission',
    'nameOfCourse',
  };

  Future<({List<StudentModel> students, DocumentSnapshot? lastDoc})>
  fetchGroupPage({
    required StudentGroup group,
    DocumentSnapshot? startAfter,
    String orderBy = 'createdAt',
    bool descending = true,
  });

  /// Whole-collection search restricted to [group] (n-gram text index plus
  /// chip filters, all equality filters so no composite index is needed).
  Future<List<StudentModel>> searchInGroup({
    required StudentGroup group,
    required String query,
    Set<String>? years,
    Set<String>? courses,
  });

  /// Exact number of [group]'s students in the database (aggregate query).
  Future<int> countGroup(StudentGroup group);

  /// Whole-collection filter options per group (one small meta read).
  Future<StudentFacets> fetchStudentFacets();

  /// Live students of one Fees batch (college + course + year), masked to the
  /// fields the Fees screens read. [year] null means every admission year.
  Stream<List<StudentModel>> watchFeeBatch({
    required StudentGroup group,
    required String course,
    int? year,
  });

  Future<void> uploadFiles(
    StudentModel student,
    String studentId, {
    void Function(String label, double progress)? onProgress,
  });

  Future<String?> uploadFile({
    required Uint8List localPath,
    required String storagePath,
    void Function(double progress)? onProgress,
  });

  // ── Logs ──
  Stream<List<AuditLog>> watchStudentLogs(String studentId);
  Stream<List<AuditLog>> watchAllStudentLogs();

  /// Every student flagged with missing required documents
  /// (denormalized `missingDocsCount > 0`; single-field range query).
  Future<List<StudentModel>> fetchIncompleteStudents();

  /// Students with no missing documents (missingDocsCount == 0).
  ///
  /// Rows created before the flags existed are stamped by the Helper backfill,
  /// so run it once to include them.
  Future<List<StudentModel>> fetchCompleteStudents();

  /// Every verified student (`isVerified == true`; single-field query).
  Future<List<StudentModel>> fetchVerifiedStudents();

  /// Every unverified student (`isVerified == false`; single-field query).
  /// Valid because every write stamps the flag and the Helper backfill
  /// covered pre-feature docs.
  Future<List<StudentModel>> fetchUnverifiedStudents();

  /// One-time backfill stamping `isVerified: false` on pre-feature docs
  /// (Helper screen). Safe to re-run; returns docs touched.
  Future<int> backfillVerificationFlags();

  // ── Migration ──
  Future<int> migrateStudentAuditLogs();

  /// Stamps missingDocs/missingDocsCount on every student doc (Helper
  /// backfill for pre-flag records). Safe to re-run.
  Future<int> backfillDocsFlags();

  /// Converts legacy ISO-8601 string audit instants (`createdAt`,
  /// `updatedAt`, log `timestamp`) to native Timestamps. Safe to re-run.
}
