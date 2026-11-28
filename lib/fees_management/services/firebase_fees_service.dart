import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';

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
  Stream<List<ReceiptModel>> watchAllReceipts() {
    return _db
        .collection(_receipts)
        .orderBy('createdAt', descending: true)
        .limit(500)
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
  }) async {
    if (amount <= 0) throw ArgumentError('Amount must be positive');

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
      );
      final receiptData = receipt.toFirestore()
        ..['createdAt'] = FieldValue.serverTimestamp();
      tx.set(_db.collection(_receipts).doc(code), receiptData);
      final logData = ReceiptLog(
        receiptNumber: serial,
        studentName: student.name,
        action: 'create',
        changedBy: _currentUser,
        detail: 'Receipt $serial (code $code) for ${student.name} — '
            '₹${amount.toStringAsFixed(0)} ($mode)'
            '${allocations.isNotEmpty ? ' → ${allocations.map((a) => '${a.type}: ${a.amount.toStringAsFixed(0)}').join(', ')}' : ''}',
        timestamp: now,
      ).toFirestore()
        ..['timestamp'] = FieldValue.serverTimestamp();
      tx.set(_db.collection(_receiptLogs).doc(), logData);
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
        final pdfRef = _storage.ref('receipt_pdfs/${receipt.code}.pdf');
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
    await Printing.layoutPdf(
      onLayout: (_) async => bytes!,
      name: 'Receipt-${receipt.receiptNumber.replaceAll('/', '-')}',
    );
  }

  /// Cancels a receipt. The row stays on record as `cancelled` (and keeps
  /// failing verification as valid); collecting again mints a fresh serial.
  /// Nothing on the row is ever edited.
  Future<void> cancelReceipt(ReceiptModel receipt) async {
    if (receipt.id == null || receipt.id!.isEmpty) return;
    if (receipt.status == 'cancelled') return;
    final batch = _db.batch();
    batch.update(_db.collection(_receipts).doc(receipt.id!), {
      'status': 'cancelled',
    });
    batch.set(
      _db.collection(_receiptLogs).doc(),
      ReceiptLog(
        receiptNumber: receipt.receiptNumber,
        studentName: receipt.studentName,
        action: 'cancel',
        changedBy: _currentUser,
        detail:
            'Receipt ${receipt.receiptNumber} (code ${receipt.code}) cancelled.',
        timestamp: DateTime.now(),
      ).toFirestore()
        ..['timestamp'] = FieldValue.serverTimestamp(),
    );
    await batch.commit();
    receipt.status = 'cancelled';
  }

  @override
  Stream<List<String>> watchSavedAccounts() {
    return _db
        .collection('_meta')
        .doc('paymentModes')
        .snapshots()
        .map((snap) {
      final list = snap.data()?['accounts'];
      if (list is! List) return const <String>[];
      final out = list
          .whereType<String>()
          .map((s) => s.trim())
          .where((s) => RegExp(r'^\d{4}$').hasMatch(s))
          .toSet()
          .toList()
        ..sort();
      return out;
    }).handleError((_) => const <String>[]);
  }

  @override
  Future<void> saveAccount(String last4) async {
    final digits = last4.trim();
    if (!RegExp(r'^\d{4}$').hasMatch(digits)) {
      throw ArgumentError('Account must be exactly 4 digits');
    }
    await _db.collection('_meta').doc('paymentModes').set({
      'accounts': FieldValue.arrayUnion([digits]),
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': _currentUser,
    }, SetOptions(merge: true));
  }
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
    final ref = _storage.ref('receipts/$fileName');
    await ref.putData(bytes);
    return ref.getDownloadURL();
  }
}
