import 'package:gd_college/utils/timestamps.dart';

/// One fee type that a receipt's amount was applied to (Year 1 → 2 → 3 →
/// miscellaneous order).
class ReceiptAllocation {
  final String type;
  final double amount;

  const ReceiptAllocation({required this.type, required this.amount});

  factory ReceiptAllocation.fromMap(Map<String, dynamic> m) =>
      ReceiptAllocation(
        type: m['type'] ?? '',
        amount: (m['amount'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toMap() => {'type': type, 'amount': amount};
}

class ReceiptModel {
  String? id;
  String receiptNumber;

  /// Random 12-digit verification code (the receipt doc id). Empty for
  /// legacy rows written before coded receipts.
  String code;

  /// Financial year of payment (`2026-27`, April–March). Drives numbering.
  String finYear;

  /// 'active' | 'cancelled'. Corrections are cancel + re-issue, never edits.
  String status;

  /// Storage URL of the frozen receipt PDF, generated once at save time.
  /// Printing reuses this file while its layout is current.
  String pdfUrl;

  /// [receiptPdfLayoutVersion] the frozen PDF was rendered with (0 for rows
  /// frozen before versioning existed). Informational only: printing always
  /// uses the frozen file.
  int pdfLayoutVersion;
  String studentId;
  String studentName;

  /// Display roll number.
  String rollNo;

  /// Father name + Aadhaar snapshot, shown on the public verify page.
  String fatherName;
  String aadharNumber;
  String college;
  String course;
  int admissionYear;
  double amount;
  String mode; // 'Cash' | 'UPI' | 'Account-XXXX'

  /// Which fee head the collection is for (Tuition Fee, Practical, Exam,
  /// Hostel, Transportation, Other). Recorded on the receipt/PDF; allocation
  /// still follows the student's year-wise dues.
  String feeHead;
  String photoUrl;
  List<ReceiptAllocation> allocations;
  DateTime createdAt;
  String createdBy;

  /// Optional free-text note typed while collecting (kept for the record and
  /// the audit log; not printed on the frozen receipt).
  String remarks;

  /// Reason typed when the receipt was cancelled. Empty on active receipts
  /// and on cancellations saved without a reason.
  String cancelRemarks;

  ReceiptModel({
    this.id,
    this.receiptNumber = '',
    this.code = '',
    this.finYear = '',
    this.status = 'active',
    this.studentId = '',
    this.studentName = '',
    this.rollNo = '',
    this.fatherName = '',
    this.aadharNumber = '',
    this.college = '',
    this.course = '',
    this.admissionYear = 0,
    this.amount = 0,
    this.mode = 'Cash',
    this.feeHead = 'Tuition Fee',
    this.photoUrl = '',
    this.allocations = const [],
    DateTime? createdAt,
    this.createdBy = '',
    this.remarks = '',
    this.cancelRemarks = '',
    this.pdfUrl = '',
    this.pdfLayoutVersion = 0,
  }) : createdAt = createdAt ?? DateTime.now();

  factory ReceiptModel.fromFirestore(
      String id, Map<String, dynamic> d) =>
      ReceiptModel(
        id: id,
        receiptNumber: d['receiptNumber'] ?? '',
        code: d['code'] ?? id,
        finYear: d['finYear'] ?? '',
        status: d['status'] ?? 'active',
        studentId: d['studentId'] ?? '',
        studentName: d['studentName'] ?? '',
        rollNo: d['rollNo'] ?? '',
        fatherName: d['fatherName'] ?? '',
        aadharNumber: d['aadharNumber'] ?? '',
        college: d['college'] ?? '',
        course: d['course'] ?? '',
        admissionYear: (d['admissionYear'] as num?)?.toInt() ?? 0,
        amount: (d['amount'] as num?)?.toDouble() ?? 0,
        mode: d['mode'] ?? 'Cash',
        feeHead: d['feeHead'] ?? 'Tuition Fee',
        photoUrl: d['photoUrl'] ?? '',
        allocations: (d['allocations'] as List<dynamic>? ?? [])
            .map((a) => ReceiptAllocation.fromMap(
                (a as Map).cast<String, dynamic>()))
            .toList(),
        createdAt: parseTimestamp(d['createdAt']) ?? DateTime.now(),
        createdBy: d['createdBy'] ?? '',
        remarks: d['remarks'] ?? '',
        cancelRemarks: d['cancelRemarks'] ?? '',
        pdfUrl: d['pdfUrl'] ?? '',
        pdfLayoutVersion: (d['pdfLayoutVersion'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toFirestore() => {
    'receiptNumber': receiptNumber,
    'code': code,
    'finYear': finYear,
    'status': status,
    'studentId': studentId,
    'studentName': studentName,
    'rollNo': rollNo,
    'fatherName': fatherName,
    'aadharNumber': aadharNumber,
    'college': college,
    'course': course,
    'admissionYear': admissionYear,
    'amount': amount,
    'mode': mode,
    'feeHead': feeHead,
    'photoUrl': photoUrl,
    'allocations': allocations.map((a) => a.toMap()).toList(),
    'createdAt': toNativeTimestamp(createdAt),
    'createdBy': createdBy,
    'remarks': remarks,
    'cancelRemarks': cancelRemarks,
    'pdfUrl': pdfUrl,
    'pdfLayoutVersion': pdfLayoutVersion,
  };
}

/// Audit record for receipt actions.
class ReceiptLog {
  String? id;
  String receiptNumber;
  String studentName;

  /// Owning college label — newer logs carry it directly so the Logs tab
  /// never has to guess. Empty on rows written before this field.
  String college;
  String action; // 'create' | 'cancel'
  String changedBy;
  String detail;
  DateTime timestamp;

  ReceiptLog({
    this.id,
    this.receiptNumber = '',
    this.studentName = '',
    this.college = '',
    this.action = 'create',
    this.changedBy = '',
    this.detail = '',
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();

  factory ReceiptLog.fromFirestore(
      String id, Map<String, dynamic> d) =>
      ReceiptLog(
        id: id,
        receiptNumber: d['receiptNumber'] ?? '',
        studentName: d['studentName'] ?? '',
        college: d['college'] ?? '',
        action: d['action'] ?? 'create',
        changedBy: d['changedBy'] ?? '',
        detail: d['detail'] ?? '',
        timestamp: parseTimestamp(d['timestamp']) ?? DateTime.now(),
      );

  Map<String, dynamic> toFirestore() => {
    'receiptNumber': receiptNumber,
    'studentName': studentName,
    'college': college,
    'action': action,
    'changedBy': changedBy,
    'detail': detail,
    'timestamp': toNativeTimestamp(timestamp),
  };
}
