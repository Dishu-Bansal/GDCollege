import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'models/home_analytics.dart';
import 'bill_management/models/bill_models.dart';
import 'repositories/student_repository.dart';
import 'repositories/staff_repository.dart';
import 'repositories/stock_repository.dart';
import 'repositories/analytics_repository.dart';
import 'repositories/bill_repository.dart';
import 'visitor_management/repositories/visitor_repository.dart';
import 'fees_management/repositories/fees_repository.dart';
import 'student_management/models/student_model.dart';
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

/// All students, fetched once per app session and shared by every consumer
/// (fees tabs, receipt picker, …). A plain [FutureProvider] (not
/// auto-dispose) caches the result, so tab switches and reopening the
/// receipt form cost no re-download. Invalidate to force a refresh.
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
