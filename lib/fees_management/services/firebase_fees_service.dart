import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;

import 'package:gd_college/models/user_session.dart';
import 'package:gd_college/providers.dart';
import 'package:gd_college/student_management/models/student_model.dart';
import 'package:gd_college/utils/timestamps.dart';
import 'package:printing/printing.dart';
import '../models/receipt_identity.dart';
import '../models/receipt_model.dart';
import '../models/student_fee_structure.dart';
import '../repositories/fees_repository.dart';
import 'receipt_pdf.dart';

class FirebaseFeesService implements FeesRepository {
  FirebaseFirestore get _db => db;
  final FirebaseStorage _storage = FirebaseStorage.instance;

  static const _students = 'students';
  static const _receipts = 'receipts';
  static const _receiptLogs = 'receiptLogs';
  static const _counters = 'counters';

  /// Fee heads that drive the two status flags on the student document. A
  /// student "has" a head when at least one non-cancelled receipt carries it.
  static const _headPractical = 'Practical';
  static const _headExam = 'Exam';

  /// Student-document flag field for a receipt fee head, or null when the head
  /// has no flag.
  static String? _flagFieldFor(String feeHead) {
    final head = feeHead.trim();
    if (head == _headPractical) return 'hasPracticalReceipt';
    if (head == _headExam) return 'hasExamReceipt';
    return null;
  }

  String get _currentUser => UserSession().currentUser?.email ?? '';

  // Cached server-clock offset (serverUtc − deviceUtc), re-probed every
  // 10 minutes. Lets FY numbering follow the server's date in IST even if
  // the cashier's device clock is wrong.
  Duration? _serverOffset;
  DateTime _offsetProbedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Server time rendered as an IST wall-clock reading (UTC+5:30, no DST).
  /// Falls back to the device clock shifted to IST when the probe fails —
  /// still the right calendar date unless the device clock itself is off.
  Future<DateTime> _serverNowIst() async {
    final now = DateTime.now();
    try {
      if (_serverOffset == null ||
          now.difference(_offsetProbedAt).inMinutes >= 10) {
        final probeRef = _db.collection(_counters).doc('clock-sync');
        await probeRef.set(
          {'at': FieldValue.serverTimestamp()},
          SetOptions(merge: true),
        );
        final snap = await probeRef.get();
        final serverAt = parseTimestamp(snap.data()?['at']);
        if (serverAt != null) {
          _serverOffset = serverAt.toUtc().difference(now.toUtc());
          _offsetProbedAt = now;
        }
      }
    } catch (_) {
      // Offline or denied probe: carry on with the device clock.
    }
    final utc = DateTime.now().toUtc().add(_serverOffset ?? Duration.zero);
    return utc.add(const Duration(hours: 5, minutes: 30));
  }

  @override
  @override
  Stream<List<ReceiptModel>> watchCollegeReceipts(String college) {
    // Equality filter only (no orderBy), so it needs no composite index; the
    // screens sort the handful of rows themselves.
    return _db
        .collection(_receipts)
        .where('college', isEqualTo: college)
        .snapshots()
        .map((snap) => snap.docs
            .map((d) => ReceiptModel.fromFirestore(d.id, d.data()))
            .toList())
        .handleError((_) => <ReceiptModel>[]);
  }

  @override
  Stream<List<ReceiptModel>> watchStudentReceipts(String studentId) {
    return _db
        .collection(_receipts)
        .where('studentId', isEqualTo: studentId)
        .snapshots()
        .map((snap) => snap.docs
            .map((d) => ReceiptModel.fromFirestore(d.id, d.data()))
            .toList())
        .handleError((_) => <ReceiptModel>[]);
  }

  @override
  Stream<List<ReceiptLog>> watchAllLogs() {
    return _db
        .collection(_receiptLogs)
        .orderBy('timestamp', descending: true)
        .limit(300)
        .snapshots()
        .map((snap) => snap.docs
            .map((d) => ReceiptLog.fromFirestore(d.id, d.data()))
            .toList())
        .handleError((_) => <ReceiptLog>[]);
  }

  /// Creates a receipt for [studentId] with a server-minted identity: a
  /// per-college-per-FY serial (`GD/2026-27/0143`) plus a random 12-digit
  /// verification code that becomes the receipt's doc id.
  ///
  /// Counter bump, code-uniqueness check and all writes happen in ONE
  /// transaction, so serials stay gap-free and codes stay unique even with
  /// two cashiers collecting at once. Returns the minted receipt.
  @override
  Future<ReceiptModel> createReceipt({
    required String studentId,
    required double amount,
    required String mode,
    String photoUrl = '',
    String feeHead = 'Tuition Fee',
    String remarks = '',
  }) async {
    if (amount <= 0) throw ArgumentError('Amount must be positive');
    final cleanRemarks = remarks.trim();

    final now = DateTime.now();
    // FY follows the SERVER date in IST (not the device, not UTC): a
    // receipt at 1 AM IST on April 1st belongs to the new FY, while UTC
    // still says March 31st. December 31st never rolls the year — only
    // April 1st does, per finYearOf.
    final finYear = finYearOf(await _serverNowIst());

    // Allocation inputs (plain reads — transactions only allow doc gets).
    // Two cashiers collecting for the same student at the same instant
    // could double-fill a head; the serial/code guarantees below are
    // unaffected and any overlap lands in Advance.
    final studentSnap =
        await _db.collection(_students).doc(studentId).get();
    final student = StudentModel.fromFirestore(
        studentId, studentSnap.data() ?? {});
    final college = collegeLabelOf(student);
    final fees = feeEntriesOf(student);
    final existing = await _db
        .collection(_receipts)
        .where('studentId', isEqualTo: studentId)
        .get();
    final paidByType = FeesCalc.paidByType(existing.docs
        .map((d) => ReceiptModel.fromFirestore(d.id, d.data()))
        .toList());

    // Allocate the amount across the fee heads in order, only filling
    // the still-pending part of each type.
    var remaining = amount;
    final allocations = <ReceiptAllocation>[];
    for (final fee in fees) {
      if (remaining <= 0) break;
      final pending = (fee.amount - (paidByType[fee.type] ?? 0))
          .clamp(0.0, double.infinity);
      final take = pending < remaining ? pending : remaining;
      if (take > 0) {
        allocations.add(ReceiptAllocation(type: fee.type, amount: take));
        remaining -= take;
      }
    }
    // Anything left over (overpayment) is recorded as an advance.
    if (remaining > 0) {
      allocations
          .add(ReceiptAllocation(type: 'Advance', amount: remaining));
    }

    return _db.runTransaction((tx) async {
      // ALL reads first: Firestore transactions forbid reads after writes.
      // Mint the serial: bump the per-college-per-FY counter.
      final prefix = serialPrefixOf(college);
      final counterRef =
          _db.collection(_counters).doc('receipts-$prefix-$finYear');
      final counterSnap = await tx.get(counterRef);
      final seq = ((counterSnap.data()?['next'] ?? 0) as num).toInt() + 1;
      final serial = formatSerial(prefix, finYear, seq);

      // Mint the code: the receipt doc id itself, so creation IS the
      // uniqueness check. Regenerate on the (near-impossible) collision.
      var code = generateReceiptCode();
      for (var attempt = 0; attempt < 5; attempt++) {
        final probe = await tx.get(_db.collection(_receipts).doc(code));
        if (!probe.exists) break;
        code = generateReceiptCode();
      }

      // ...then all writes. The collection instant comes from the server,
      // never the cashier's device clock.
      tx.set(counterRef, {
        'next': seq,
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': _currentUser,
      });

      final receipt = ReceiptModel(
        id: code,
        receiptNumber: serial,
        code: code,
        finYear: finYear,
        status: 'active',
        studentId: studentId,
        studentName: student.name,
        rollNo: student.studentId,
        fatherName: student.fatherName,
        aadharNumber: student.aadharNumber,
        college: college,
        course: student.nameOfCourse,
        admissionYear: student.yearOfAdmission ?? 0,
        amount: amount,
        mode: mode.trim(),
        feeHead: feeHead.trim().isEmpty ? 'Tuition Fee' : feeHead.trim(),
        photoUrl: photoUrl,
        allocations: allocations,
        createdAt: now,
        createdBy: _currentUser,
        remarks: cleanRemarks,
      );
      final receiptData = receipt.toFirestore()
        ..['createdAt'] = FieldValue.serverTimestamp()
        // Labels which layout the frozen file uses (informational; printing
        // always uses the frozen file).
        ..['pdfLayoutVersion'] = receiptPdfLayoutVersion;
      receipt.pdfLayoutVersion = receiptPdfLayoutVersion;
      tx.set(_db.collection(_receipts).doc(code), receiptData);
      // The log reads as the fee head the collector picked. "Advance" is the
      // internal overpayment bucket, so it is folded back into that head (and
      // merged, so a partial head + its overflow show as one line).
      final allocationSummary = () {
        final byLabel = <String, double>{};
        for (final a in allocations) {
          final label = a.type == 'Advance'
              ? (feeHead.trim().isEmpty ? 'Advance' : feeHead.trim())
              : a.type;
          byLabel[label] = (byLabel[label] ?? 0) + a.amount;
        }
        return byLabel.entries
            .map((e) => '${e.key}: ${e.value.toStringAsFixed(0)}')
            .join(', ');
      }();

      final logData = ReceiptLog(
        receiptNumber: serial,
        studentName: student.name,
        college: college,
        action: 'create',
        changedBy: _currentUser,
        detail: 'Receipt $serial (code $code) for ${student.name} — '
            '₹${amount.toStringAsFixed(0)} ($mode)'
            '${allocations.isNotEmpty ? ' → $allocationSummary' : ''}'
            '${cleanRemarks.isEmpty ? '' : ' · Remarks: $cleanRemarks'}',
        timestamp: now,
      ).toFirestore()
        ..['timestamp'] = FieldValue.serverTimestamp();
      tx.set(_db.collection(_receiptLogs).doc(), logData);
      // Denormalized fee-head flag: the Fees list reads it straight off the
      // student document instead of scanning receipts per student.
      final flagField = _flagFieldFor(feeHead);
      if (flagField != null && studentSnap.exists) {
        tx.update(_db.collection(_students).doc(studentId), {flagField: true});
      }
      return receipt;
    }).then((receipt) async {
      // Refresh the in-memory receipt with the server's collection instant.
      final fresh =
          await _db.collection(_receipts).doc(receipt.id).get();
      receipt.createdAt =
          parseTimestamp(fresh.data()?['createdAt']) ?? receipt.createdAt;
      // Freeze the receipt: generate the PDF once, store it, and point the
      // row at the file. Printing always uses this file — never a
      // regeneration. A failed freeze must not fail the collection: rows
      // without a file fall back to one-time generation at print.
      try {
        final pdfBytes = await buildReceiptPdf(receipt);
        final pdfRef = _storage
            .ref(storageKey('receipt_pdfs/${receipt.code}.pdf'));
        await pdfRef.putData(
          Uint8List.fromList(pdfBytes),
          SettableMetadata(contentType: 'application/pdf'),
        );
        receipt.pdfUrl = await pdfRef.getDownloadURL();
        await _db.collection(_receipts).doc(receipt.id).update({
          'pdfUrl': receipt.pdfUrl,
        });
      } catch (_) {
        // Print falls back to on-the-fly generation for this row.
      }
      return receipt;
    });
  }

  /// Sends the frozen receipt PDF to the print dialog. Downloads the stored
  /// file; rows frozen before this feature (no `pdfUrl`) generate once from
  /// their row data instead.
  ///
  /// The frozen file is the receipt: once a row has one, printing always uses
  /// it verbatim, so a reprint is the same document that was issued — even if
  /// the layout has since changed. Regeneration only happens for rows that
  /// never got an archived file.
  ///
  /// On a **phone browser** the PDF is saved in-page instead of printed: the
  /// printing plugin only uses an in-page print iframe on desktop and opens
  /// the PDF in a NEW TAB on mobile, which backgrounds this tab and often
  /// makes the browser discard/reload the Flutter app — losing the page the
  /// cashier was on. The file lands in Downloads, where it can be opened and
  /// printed/shared without touching the app page.
  @override
  Future<void> printReceipt(ReceiptModel receipt) async {
    Uint8List? bytes;
    if (receipt.pdfUrl.isNotEmpty) {
      try {
        bytes = await _storage.refFromURL(receipt.pdfUrl).getData();
      } catch (_) {
        bytes = null;
      }
    }
    bytes ??= Uint8List.fromList(await buildReceiptPdf(receipt));
    final name = 'Receipt-${receipt.receiptNumber.replaceAll('/', '-')}';
    if (_mobileWeb) {
      // sharePdf on web saves the file through an in-page `<a download>` —
      // no new tab, no app reload.
      await Printing.sharePdf(bytes: bytes, filename: '$name.pdf');
      return;
    }
    await Printing.layoutPdf(
      onLayout: (_) async => bytes!,
      name: name,
    );
  }

  /// True on a phone browser, where [printReceipt] saves the PDF in-page.
  static bool get _mobileWeb =>
      kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  bool get printsInPage => _mobileWeb;

  /// Cancels a receipt. The row stays on record as `cancelled` (and keeps
  /// failing verification as valid); collecting again mints a fresh serial.
  /// Nothing on the row is ever edited.
  ///
  /// The student's fee-head flags are recomputed in the same batch: cancelling
  /// the last valid Practical/Exam receipt clears that flag.
  ///
  /// [remarks] (optional) is stored on the row as `cancelRemarks` and echoed
  /// into the audit log — the row itself is still never edited otherwise.
  @override
  Future<void> cancelReceipt(ReceiptModel receipt, {String remarks = ''}) async {
    if (receipt.id == null || receipt.id!.isEmpty) return;
    if (receipt.status == 'cancelled') return;
    final cleanRemarks = remarks.trim();
    final batch = _db.batch();
    batch.update(_db.collection(_receipts).doc(receipt.id!), {
      'status': 'cancelled',
      if (cleanRemarks.isNotEmpty) 'cancelRemarks': cleanRemarks,
    });
    batch.set(
      _db.collection(_receiptLogs).doc(),
      ReceiptLog(
        receiptNumber: receipt.receiptNumber,
        studentName: receipt.studentName,
        college: receipt.college,
        action: 'cancel',
        changedBy: _currentUser,
        detail:
            'Receipt ${receipt.receiptNumber} (code ${receipt.code}) cancelled.'
            '${cleanRemarks.isEmpty ? '' : ' Reason: $cleanRemarks'}',
        timestamp: DateTime.now(),
      ).toFirestore()
        ..['timestamp'] = FieldValue.serverTimestamp(),
    );
    if (receipt.studentId.isNotEmpty) {
      final flags =
          await _activeFeeHeadFlags(receipt.studentId, cancelledId: receipt.id);
      // Cancelling must still work if the student document is gone; only the
      // flag write depends on it.
      final studentRef = _db.collection(_students).doc(receipt.studentId);
      final studentSnap = await studentRef.get();
      if (studentSnap.exists) batch.update(studentRef, flags);
    }
    await batch.commit();
    receipt.status = 'cancelled';
    receipt.cancelRemarks = cleanRemarks;
  }

  /// Which fee-head flags a student should have, given their receipts other
  /// than [cancelledId] (the row being cancelled is still stored as active at
  /// the time this is called).
  Future<Map<String, bool>> _activeFeeHeadFlags(
    String studentId, {
    String? cancelledId,
  }) async {
    final snap = await _db
        .collection(_receipts)
        .where('studentId', isEqualTo: studentId)
        .get();
    var practical = false;
    var exam = false;
    for (final doc in snap.docs) {
      if (doc.id == cancelledId) continue;
      final data = doc.data();
      if ((data['status'] ?? 'active').toString() == 'cancelled') continue;
      final head = (data['feeHead'] ?? '').toString().trim();
      if (head == _headPractical) practical = true;
      if (head == _headExam) exam = true;
    }
    return {
      'hasPracticalReceipt': practical,
      'hasExamReceipt': exam,
    };
  }

  /// One-time repair: recomputes every student's Practical/Exam flags from
  /// their non-cancelled receipts. Safe to re-run (it sets flags to exactly
  /// what the receipts say, including clearing stale ones). Rows whose student
  /// document no longer exists are skipped and counted.
  Future<Map<String, int>> backfillFeeHeadFlags() async {
    final practical = <String>{};
    final exam = <String>{};
    final receipts = await _db.collection(_receipts).get();
    for (final doc in receipts.docs) {
      final data = doc.data();
      if ((data['status'] ?? 'active').toString() == 'cancelled') continue;
      final studentId = (data['studentId'] ?? '').toString();
      if (studentId.isEmpty) continue;
      final head = (data['feeHead'] ?? '').toString().trim();
      if (head == _headPractical) practical.add(studentId);
      if (head == _headExam) exam.add(studentId);
    }

    final flaggedPractical = <String>{};
    final flaggedExam = <String>{};
    for (final doc in (await _db
            .collection(_students)
            .where('hasPracticalReceipt', isEqualTo: true)
            .get())
        .docs) {
      flaggedPractical.add(doc.id);
    }
    for (final doc in (await _db
            .collection(_students)
            .where('hasExamReceipt', isEqualTo: true)
            .get())
        .docs) {
      flaggedExam.add(doc.id);
    }

    final counts = <String, int>{
      'practical': 0,
      'exam': 0,
      'cleared': 0,
      'skipped': 0,
    };

    Future<void> apply(Map<String, Map<String, bool>> byStudent) async {
      final entries = byStudent.entries.toList();
      for (var i = 0; i < entries.length; i += 400) {
        final part = entries.sublist(
            i, i + 400 > entries.length ? entries.length : i + 400);
        final batch = _db.batch();
        for (final entry in part) {
          batch.update(_db.collection(_students).doc(entry.key), entry.value);
        }
        try {
          await batch.commit();
          for (final entry in part) {
            entry.value.forEach((field, value) {
              if (field == 'hasPracticalReceipt' && value) counts['practical'] = counts['practical']! + 1;
              if (field == 'hasExamReceipt' && value) counts['exam'] = counts['exam']! + 1;
              if (!value) counts['cleared'] = counts['cleared']! + 1;
            });
          }
        } catch (_) {
          // A missing student document fails the whole batch; retry one by
          // one so one stale reference cannot block the rest.
          for (final entry in part) {
            try {
              await _db
                  .collection(_students)
                  .doc(entry.key)
                  .update(entry.value);
              entry.value.forEach((field, value) {
                if (!value) counts['cleared'] = counts['cleared']! + 1;
                if (field == 'hasPracticalReceipt' && value) counts['practical'] = counts['practical']! + 1;
                if (field == 'hasExamReceipt' && value) counts['exam'] = counts['exam']! + 1;
              });
            } catch (_) {
              counts['skipped'] = counts['skipped']! + 1;
            }
          }
        }
      }
    }

    // Only students whose stored flag disagrees with the receipts.
    final updates = <String, Map<String, bool>>{};
    for (final id in practical.difference(flaggedPractical)) {
      updates.putIfAbsent(id, () => {})['hasPracticalReceipt'] = true;
    }
    for (final id in flaggedPractical.difference(practical)) {
      updates.putIfAbsent(id, () => {})['hasPracticalReceipt'] = false;
    }
    for (final id in exam.difference(flaggedExam)) {
      updates.putIfAbsent(id, () => {})['hasExamReceipt'] = true;
    }
    for (final id in flaggedExam.difference(exam)) {
      updates.putIfAbsent(id, () => {})['hasExamReceipt'] = false;
    }
    await apply(updates);
    counts['students'] = updates.length;
    return counts;
  }

  /// Public lookup for the verify page: the receipt whose doc id is the
  /// 12-digit [code], or null. Needs the public single-doc read rule.
  Future<ReceiptModel?> fetchReceiptByCode(String code) async {
    if (code.trim().isEmpty) return null;
    final snap =
        await _db.collection(_receipts).doc(code.trim()).get();
    if (!snap.exists) return null;
    return ReceiptModel.fromFirestore(snap.id, snap.data() ?? {});
  }

  @override
  Future<String> uploadReceiptPhoto(Uint8List bytes, String fileName) async {
    final ref = _storage.ref(storageKey('receipts/$fileName'));
    await ref.putData(bytes);
    return ref.getDownloadURL();
  }
}
