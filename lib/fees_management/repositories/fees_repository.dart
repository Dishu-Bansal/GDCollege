import 'dart:typed_data';

import '../models/receipt_model.dart';
import '../models/student_fee_structure.dart';

abstract class FeesRepository {
  /// Receipts belonging to one college ('GD College' / 'MLSN').
  ///
  /// Scoped per college so a collection in one college cannot rebuild the
  /// other college's tabs, and unbounded so Paid/Pending totals count every
  /// receipt ever issued (the old global stream was capped at 500 rows).
  Stream<List<ReceiptModel>> watchCollegeReceipts(String college);

  /// Every receipt of one student, for the pending-fees preview and the
  /// student's fees page.
  Stream<List<ReceiptModel>> watchStudentReceipts(String studentId);

  /// Receipt log, newest first.
  Stream<List<ReceiptLog>> watchAllLogs();

  /// Creates a receipt for [studentId], minting its serial + code on the
  /// server. The amount is allocated across the student's fee entries in
  /// order — 1st Year, then 2nd Year, then 3rd Year, then other fees —
  /// based on what is still pending on each type. Returns the minted
  /// receipt. [feeHead] names which fee head the collection is for and is
  /// recorded on the receipt/PDF. [remarks] is an optional free-text note
  /// saved with the receipt (also echoed into the audit log).
  Future<ReceiptModel> createReceipt({
    required String studentId,
    required double amount,
    required String mode,
    String photoUrl,
    String feeHead = 'Tuition Fee',
    String remarks = '',
  });

  /// Uploads a receipt photo and returns its download URL.
  Future<String> uploadReceiptPhoto(Uint8List bytes, String fileName);

  /// Prints the frozen receipt PDF (stored file, or one-time generation
  /// for rows frozen before that feature).
  Future<void> printReceipt(ReceiptModel receipt);

  /// True when [printReceipt] saves the PDF in-page (phone browsers) instead
  /// of opening the system print dialog. Callers use it to show the right
  /// confirmation message.
  bool get printsInPage;

  /// Cancels a receipt (status only — never edits). Re-collect to reissue
  /// with the next serial. Also recomputes the student's fee-head flags.
  /// [remarks] is an optional reason saved on the row as `cancelRemarks` and
  /// echoed into the audit log.
  Future<void> cancelReceipt(ReceiptModel receipt, {String remarks = ''});

  /// One-time repair of the denormalized Practical/Exam flags on every
  /// student document, derived from non-cancelled receipts. Idempotent.
  Future<Map<String, int>> backfillFeeHeadFlags();
}

/// Helpers to compute pending fees from fee entries and receipts.
class FeesCalc {
  /// Total paid per fee type, from the given receipts' allocations.
  static Map<String, double> paidByType(List<ReceiptModel> receipts) {
    final map = <String, double>{};
    for (final r in receipts) {
      for (final a in r.allocations) {
        map[a.type] = (map[a.type] ?? 0) + a.amount;
      }
    }
    return map;
  }

  /// Total amount paid for a student across receipts.
  static double paidTotal(List<ReceiptModel> receipts) =>
      receipts.fold(0, (sum, r) => sum + r.amount);

  /// Pending (due − paid) per fee type for a student.
  static Map<String, double> pendingByType(
      List<FeeEntry> fees, List<ReceiptModel> receipts) {
    final paid = paidByType(receipts);
    final map = <String, double>{};
    for (final f in fees) {
      final pending = (f.amount - (paid[f.type] ?? 0)).clamp(0.0, double.infinity);
      map[f.type] = pending;
    }
    return map;
  }

  /// Total pending for a student.
  static double pendingTotal(List<FeeEntry> fees, List<ReceiptModel> receipts) {
    var total = 0.0;
    pendingByType(fees, receipts).forEach((_, v) => total += v);
    return total;
  }
}
