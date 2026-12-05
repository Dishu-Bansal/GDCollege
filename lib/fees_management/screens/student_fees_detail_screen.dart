import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:gd_college/access/access_service.dart';
import 'package:gd_college/models/user_session.dart';
import 'package:gd_college/providers.dart';
import 'package:gd_college/student_management/models/student_model.dart';
import '../models/receipt_model.dart';
import '../models/student_fee_structure.dart';
import '../repositories/fees_repository.dart';
import '../widgets/cancel_receipt_dialog.dart';

/// Fees view for one student: fee heads with totals, each receipt, and the
/// current pending amount per head.
class StudentFeesDetailScreen extends ConsumerWidget {
  final StudentModel student;

  /// False hides all amounts (paid/pending) — collection still works.
  final bool showAmounts;

  const StudentFeesDetailScreen(
      {super.key, required this.student, this.showAmounts = false});

  String _fmtDateTime(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}  '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  String _money(double v) => '₹${v.toStringAsFixed(0)}';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.read(feesRepositoryProvider);
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6FA),
      appBar: AppBar(title: const Text('Student Fees')),
      body: StreamBuilder<List<ReceiptModel>>(
        // This student's receipts only — the old global stream downloaded
        // every receipt (and capped at 500) just to show one student.
        stream: service.watchStudentReceipts(student.docId ?? ''),
        builder: (context, snap) {
          final receipts = (snap.data ?? [])
              .where((r) => r.studentId == student.docId)
              .toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

          // Cancelled receipts are void: pending/paid math uses active only.
          final active =
              receipts.where((r) => r.status != 'cancelled').toList();

          final fees = feeEntriesOf(student);
          final pending = FeesCalc.pendingByType(fees, active);
          final pendingTotal = FeesCalc.pendingTotal(fees, active);
          final paidTotal = FeesCalc.paidTotal(active);
          final total = totalFeesOf(student);

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              // Student header
              _card(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        CircleAvatar(
                          backgroundColor:
                              const Color(0xFF1A3C6E).withValues(alpha: 0.12),
                          child: Text(
                            student.name.isEmpty
                                ? '?'
                                : student.name.characters.first.toUpperCase(),
                            style: const TextStyle(
                                color: Color(0xFF1A3C6E),
                                fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(student.name,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 16)),
                                Text(
                                  '${student.nameOfCourse}  •  ${collegeLabelOf(student)}'
                                  '${student.yearOfAdmission != null ? '  •  Admitted ${student.yearOfAdmission}' : ''}'
                                  '${student.studentId.isNotEmpty ? '  •  ID ${student.studentId}' : ''}',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey.shade600),
                                ),
                              ]),
                        ),
                      ]),
                      const SizedBox(height: 12),
                      if (showAmounts)
                        Row(children: [
                          _stat('Total', _money(total),
                              Colors.grey.shade800),
                          _stat('Paid', _money(paidTotal),
                              const Color(0xFF2E7D32)),
                          _stat('Pending', _money(pendingTotal),
                              pendingTotal > 0
                                  ? Colors.red.shade700
                                  : const Color(0xFF2E7D32)),
                        ]),
                    ]),
              ),
              const SizedBox(height: 12),

              // Fee heads — one row per head with its total and pending.
              // Pending figures need the amounts flag; head names stay.
              _sectionTitle(
                  showAmounts ? 'Fee Heads vs Pending' : 'Fee Heads'),
              _card(
                child: fees.isEmpty
                    ? Text('No fee heads were set for this student.',
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey.shade500))
                    : Column(children: [
                        for (final f in fees)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(children: [
                              Expanded(
                                  child: Text(f.type,
                                      style: const TextStyle(fontSize: 13))),
                              Text(_money(f.amount),
                                  style: TextStyle(
                                      fontSize: 13,
                                      color: Colors.grey.shade600)),
                              if (showAmounts) ...[
                                const SizedBox(width: 18),
                                SizedBox(
                                  width: 70,
                                  child: Text(
                                    _money(pending[f.type] ?? 0),
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: (pending[f.type] ?? 0) > 0
                                            ? Colors.red.shade700
                                            : const Color(0xFF2E7D32)),
                                  ),
                                ),
                              ],
                            ]),
                          ),
                        const Divider(height: 12),
                        Row(children: [
                          const Expanded(
                              child: Text('Total',
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700))),
                          Text(_money(total),
                              style: TextStyle(
                                  fontSize: 13,
                                  color: Colors.grey.shade700)),
                          if (showAmounts) ...[
                            const SizedBox(width: 18),
                            SizedBox(
                              width: 70,
                              child: Text(
                                _money(pendingTotal),
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: pendingTotal > 0
                                        ? Colors.red.shade700
                                        : const Color(0xFF2E7D32)),
                              ),
                            ),
                          ],
                        ]),
                        if (showAmounts) ...[
                          const SizedBox(height: 4),
                          const Row(children: [
                            Expanded(
                                child: Text('Head total',
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.grey))),
                            Text('Pending',
                                style: TextStyle(
                                  fontSize: 11, color: Colors.grey)),
                          ]),
                        ],
                      ]),
              ),
              const SizedBox(height: 12),

              // Receipts
              _sectionTitle('Receipts (${receipts.length})'),
              if (receipts.isEmpty)
                _card(
                  child: Text('No receipts yet for this student.',
                      style:
                          TextStyle(fontSize: 12, color: Colors.grey.shade500)),
                )
              else
                for (final r in receipts)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _card(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              const Icon(Icons.receipt_long_outlined,
                                  size: 18, color: Color(0xFF1A3C6E)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  r.receiptNumber.isNotEmpty
                                      ? 'Receipt ${r.receiptNumber}'
                                      : 'Receipt',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13),
                                ),
                              ),
                              Text(_money(r.amount),
                                  style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF2E7D32))),
                              if (r.status == 'cancelled')
                                Container(
                                  margin:
                                      const EdgeInsets.only(left: 6),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.red.shade50,
                                    borderRadius:
                                        BorderRadius.circular(20),
                                    border: Border.all(
                                        color: Colors.red.shade200),
                                  ),
                                  child: Text('Cancelled',
                                      style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.red.shade700)),
                                ),
                              IconButton(
                                icon: const Icon(Icons.print_outlined,
                                    size: 18),
                                tooltip: 'Print receipt',
                                color: const Color(0xFF1A3C6E),
                                visualDensity: VisualDensity.compact,
                                onPressed: () =>
                                    _printReceipt(context, service, r),
                              ),
                              if (r.status != 'cancelled' &&
                                  AccessService.isAdminEmail(
                                      UserSession().currentUser?.email))
                                IconButton(
                                  icon: const Icon(
                                      Icons.cancel_outlined,
                                      size: 18),
                                  tooltip: 'Cancel receipt',
                                  color: Colors.red.shade700,
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _confirmCancel(
                                      context, service, r),
                                ),
                            ]),
                            const SizedBox(height: 4),
                            Text(
                              '${_fmtDateTime(r.createdAt)}  •  ${r.mode}'
                              '${r.createdBy.isNotEmpty ? '  •  by ${r.createdBy}' : ''}',
                              style: TextStyle(
                                  fontSize: 11, color: Colors.grey.shade500),
                            ),
                            const SizedBox(height: 6),
                            Wrap(spacing: 8, runSpacing: 3, children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1A3C6E)
                                      .withValues(alpha: 0.07),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  'Fee Head: ${r.feeHead.isEmpty ? 'Tuition Fee' : r.feeHead}',
                                  style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF1A3C6E)),
                                ),
                              ),
                            ]),
                            if (r.remarks.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text('Remarks: ${r.remarks}',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.grey.shade700)),
                            ],
                            if (r.status == 'cancelled' &&
                                r.cancelRemarks.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text('Cancelled: ${r.cancelRemarks}',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.red.shade700)),
                            ],
                            if (r.photoUrl.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              InkWell(
                                onTap: () => _openPhoto(context, r.photoUrl),
                                borderRadius: BorderRadius.circular(8),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.network(
                                    r.photoUrl,
                                    height: 120,
                                    // Decode for the box, not for the phone
                                    // photo's native resolution (x2 for
                                    // HiDPI); the full-size data is only
                                    // needed when the user taps the photo.
                                    cacheWidth: 640,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => Container(
                                      height: 120,
                                      width: double.infinity,
                                      color: Colors.grey.shade200,
                                      alignment: Alignment.center,
                                      child: Icon(
                                          Icons.image_not_supported_outlined,
                                          color: Colors.grey.shade500),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              const Text('Tap photo to open it',
                                  style: TextStyle(
                                      fontSize: 10,
                                      color: Colors.grey,
                                      fontStyle: FontStyle.italic)),
                            ],
                          ]),
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 2),
      child: Text(text,
          style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: Color(0xFF1A3C6E))),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: child,
    );
  }

  Widget _stat(String label, String value, Color color) {
    return Expanded(
      child: Column(children: [
        Text(value,
            style: TextStyle(
                fontSize: 16, fontWeight: FontWeight.w800, color: color)),
        Text(label,
            style:
                TextStyle(fontSize: 11, color: Colors.grey.shade500)),
      ]),
    );
  }

  Future<void> _openPhoto(BuildContext context, String url) async {
    try {
      await launchUrl(Uri.parse(url),
          mode: LaunchMode.externalApplication);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open photo: $e')),
        );
      }
    }
  }
}

Future<void> _printReceipt(
    BuildContext context, FeesRepository service, ReceiptModel r) async {
  try {
    await service.printReceipt(r);
    if (context.mounted && service.printsInPage) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Receipt PDF saved to your device — open it to print '
            'or share.'),
      ));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Print failed: $e')),
      );
    }
  }
}

Future<void> _confirmCancel(
    BuildContext context, FeesRepository service, ReceiptModel r) async {
  final remarks = await showCancelReceiptDialog(context, r);
  // null = the admin kept the receipt.
  if (remarks == null || !context.mounted) return;
  try {
    await service.cancelReceipt(r, remarks: remarks);
    // The Fees list follows the student document through its live batch
    // stream, so the recomputed flags arrive on their own.
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Receipt cancelled.')),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cancel failed: $e')),
      );
    }
  }
}