import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'constants.dart';
import 'fees_management/models/receipt_model.dart';
import 'models/home_analytics.dart';
import 'student_management/models/student_facets.dart';
import 'bill_management/models/bill_models.dart';
import 'repositories/student_repository.dart';
import 'repositories/staff_repository.dart';
import 'repositories/stock_repository.dart';
import 'repositories/analytics_repository.dart';
import 'repositories/bill_repository.dart';
import 'visitor_management/repositories/visitor_repository.dart';
import 'fees_management/repositories/fees_repository.dart';
import 'student_management/models/student_model.dart';
import 'student_management/services/student_notes_service.dart';
import 'lead_management/models/lead_model.dart';
import 'lead_management/repositories/lead_repository.dart';
import 'lead_management/services/firebase_lead_service.dart';
import 'services/firebase_student_service.dart';
import 'services/firebase_staff_service.dart';
import 'services/stock_service.dart';
import 'services/firebase_analytics_service.dart';
import 'services/firebase_bill_service.dart';
import 'visitor_management/services/firebase_visitor_service.dart';
import 'fees_management/services/firebase_fees_service.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';

final studentRepositoryProvider = Provider<StudentRepository>((ref) {
  return FirebaseStudentRepository();
});

final staffRepositoryProvider = Provider<StaffRepository>((ref) {
  return FirebaseStaffRepository();
});

final stockRepositoryProvider = Provider<StockRepository>((ref) {
  return FirebaseStockRepository();
});

final analyticsRepositoryProvider = Provider<AnalyticsRepository>((ref) {
  return FirebaseAnalyticsRepository();
});

/// The IST calendar day the Daily Activity card shows.
///
/// `null` means the default: yesterday (previous IST calendar day).
/// Only the year/month/day components are used.
final selectedAnalyticsDateProvider = StateProvider<DateTime?>((ref) => null);

final homeAnalyticsProvider = FutureProvider<HomeAnalytics>((ref) {
  final selected = ref.watch(selectedAnalyticsDateProvider);
  final repo = ref.read(analyticsRepositoryProvider);
  if (selected == null) return repo.fetchPreviousDayAnalytics();
  return repo.fetchDayAnalytics(selected);
});

/// Global getter that automatically routes to the correct database
FirebaseFirestore get db {
  if (kDebugMode) {
    // Route to the new test database during development
    return FirebaseFirestore.instanceFor(
      app: Firebase.app(),
      databaseId: 'test-db',
    );
  }
  // Route to the production '(default)' database in release mode
  return FirebaseFirestore.instance;
}

/// Storage has no test bucket — debug builds share the prod bucket, so
/// they upload under `test/` to keep trial files out of the live paths.
/// Release builds use the root. Reads/deletes use stored download URLs
/// and are unaffected.
FirebaseStorage get storage => FirebaseStorage.instance;

String storageKey(String path) =>
    kDebugMode ? 'test/$path' : path;

final billRepositoryProvider = Provider<BillRepository>((ref) {
  return FirebaseBillRepository(
    stockRepository: ref.read(stockRepositoryProvider),
  );
});

final billsStreamProvider =
    StreamProvider<List<BillModel>>((ref) => ref.watch(billRepositoryProvider).watchBills());

final billLogsStreamProvider = StreamProvider<List<BillLog>>(
    (ref) => ref.watch(billRepositoryProvider).watchAllBillLogs());

final visitorRepositoryProvider = Provider<VisitorRepository>((ref) {
  return FirebaseVisitorRepository();
});

final feesRepositoryProvider = Provider<FeesRepository>((ref) {
  return FirebaseFeesService();
});

/// Private (owner-only) notes on student records.
final studentNotesServiceProvider = Provider<StudentNotesService>((ref) {
  return StudentNotesService();
});

/// Identifies one Fees batch: a college's course, optionally one admission
/// year (null = every year).
@immutable
class FeeBatchRequest {
  final StudentGroup group;
  final String course;
  final int? year;

  const FeeBatchRequest({
    required this.group,
    required this.course,
    this.year,
  });

  @override
  bool operator ==(Object other) =>
      other is FeeBatchRequest &&
      other.group == group &&
      other.course == course &&
      other.year == year;

  @override
  int get hashCode => Object.hash(group, course, year);
}

/// Live, server-filtered students of one Fees batch.
///
/// The batch is queried server-side (college + course + optional year), so a
/// tab loads a few hundred documents instead of the whole collection. Because
/// it is a stream, a receipt write that flips the Practical/Exam flags shows up
/// without re-downloading anything.
final feeBatchProvider = StreamProvider.autoDispose
    .family<List<StudentModel>, FeeBatchRequest>((ref, request) {
  return ref.watch(studentRepositoryProvider).watchFeeBatch(
        group: request.group,
        course: request.course,
        year: request.year,
      );
});

/// Admission years per college, from the small _meta/students document — the
/// batch-year dropdown no longer has to scan students to build its options.
final studentFacetsProvider = FutureProvider<StudentFacets>((ref) {
  return ref.watch(studentRepositoryProvider).fetchStudentFacets();
});

/// Receipts of one college. A per-college listener means a GD collection
/// cannot rebuild the MLSN tab (and the other way round).
final collegeReceiptsProvider = StreamProvider.autoDispose
    .family<List<ReceiptModel>, String>((ref, college) {
  return ref.watch(feesRepositoryProvider).watchCollegeReceipts(college);
});

/// Every receipt of one student (pending-fees preview, student fees page).
final studentReceiptsProvider = StreamProvider.autoDispose
    .family<List<ReceiptModel>, String>((ref, studentId) {
  return ref.watch(feesRepositoryProvider).watchStudentReceipts(studentId);
});

/// Whole-collection student fetch. Kept for the one-off Tools audit; the Fees
/// screens use [feeBatchProvider] instead (it is ~47 MB smaller).
final allStudentsProvider = FutureProvider<List<StudentModel>>((ref) {
  return ref.watch(studentRepositoryProvider).fetchAllStudents();
});

final leadRepositoryProvider = Provider<LeadRepository>((ref) {
  return FirebaseLeadRepository();
});

final leadsStreamProvider = StreamProvider<List<LeadModel>>(
    (ref) => ref.watch(leadRepositoryProvider).watchLeads());

final leadLogsStreamProvider = StreamProvider<List<LeadLog>>(
    (ref) => ref.watch(leadRepositoryProvider).watchAllLeadLogs());
