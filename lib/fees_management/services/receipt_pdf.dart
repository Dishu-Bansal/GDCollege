import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/receipt_model.dart';
import '../models/receipt_print_text.dart';

/// Version of the printed layout, stamped on the row when its PDF is frozen.
///
/// It only labels the archived file (e.g. to find receipts rendered with an old
/// layout); printing never regenerates a receipt that already has one. Version
/// 2 = the receipt occupies the top half of an A4 sheet only.
const int receiptPdfLayoutVersion = 2;

/// Printable fee receipt, laid out inside the **top half of an A4 sheet**:
/// letterhead, serial + verification code, student block, fee-head breakup,
/// total with amount in words, payment mode, a QR encoding the public verify
/// URL, and a received-by stamp.
///
/// The whole receipt lives inside a box that is exactly half the page's
/// content height, so the bottom half of the sheet stays blank — the receipt
/// prints as a compact document on the upper half of the paper instead of
/// stretching letterhead-to-footer across a full A4 page.
Future<List<int>> buildReceiptPdf(ReceiptModel r) async {
  final doc = pw.Document();
  final verifyUrl = verifyUrlFor(r.code);
  const navy = PdfColors.blue900;
  const green = PdfColors.green800;

  // A4 is 842pt tall; with 32pt margins the content box is 778pt, so the top
  // half is 389pt. The layout below is sized to fit that with headroom.
  const margin = 32.0;
  final topHalf = (PdfPageFormat.a4.height - margin * 2) / 2;

  String fmtDate(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  String collegeName(String college) {
    final c = college.toUpperCase();
    if (c.contains('MLSN') || c.contains('MANAV LAKSHYA')) {
      return 'Manav Lakshya School of Nursing';
    }
    if (c.contains('GD') || c.contains('DRONACHARYA')) {
      return 'Guru Dronacharya College of Education, Bhuna';
    }
    return college;
  }

  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(margin),
      build: (context) => pw.SizedBox(
        // Everything the receipt needs must fit this box; the rest of the
        // page is deliberately left blank.
        height: topHalf,
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            // ── Letterhead ──
            pw.Center(
              child: pw.Column(
                children: [
                  pw.Text(collegeName(r.college),
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(
                          fontSize: 14,
                          fontWeight: pw.FontWeight.bold,
                          color: navy)),
                  pw.SizedBox(height: 1),
                  pw.Text('Fee Receipt',
                      style: pw.TextStyle(
                          fontSize: 11,
                          fontWeight: pw.FontWeight.bold,
                          color: green)),
                ],
              ),
            ),
            pw.Divider(thickness: 2, color: navy),
            pw.SizedBox(height: 4),

            // ── Serial row ──
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('Receipt No: ${r.receiptNumber}',
                        style: pw.TextStyle(
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold)),
                    pw.Text('Verification Code: ${r.code}',
                        style: pw.TextStyle(fontSize: 10.5)),
                  ],
                ),
                pw.Text('Date: ${fmtDate(r.createdAt)}',
                    style: pw.TextStyle(fontSize: 10.5)),
              ],
            ),
            pw.SizedBox(height: 6),

            // ── Student block ──
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.grey400),
                borderRadius:
                    const pw.BorderRadius.all(pw.Radius.circular(6)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  _kv('Received from', r.studentName),
                  _kv('Roll No.', r.rollNo.isEmpty ? '-' : r.rollNo),
                  _kv('Session (admission year)',
                      r.admissionYear > 0 ? '${r.admissionYear}' : '-'),
                  _kv('Father Name',
                      r.fatherName.isEmpty ? '-' : r.fatherName),
                  _kv('Aadhaar No.',
                      r.aadharNumber.isEmpty ? '-' : r.aadharNumber),
                  _kv('Course', r.course.isEmpty ? '-' : r.course),
                ],
              ),
            ),
            pw.SizedBox(height: 6),

            // ── Breakup ──
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey400),
              columnWidths: {
                0: const pw.FlexColumnWidth(3),
                1: const pw.FlexColumnWidth(1),
              },
              children: [
                pw.TableRow(
                  decoration:
                      const pw.BoxDecoration(color: PdfColors.grey200),
                  children: [
                    _cell('Fee Head', bold: true),
                    _cell('Amount (Rs.)', bold: true, right: true),
                  ],
                ),
                // One row: the fee head chosen on the form with the full
                // collected amount. The year-wise application behind it
                // stays internal — it never prints (no 'Advance' rows).
                pw.TableRow(
                  children: [
                    _cell(r.feeHead.isEmpty ? 'Tuition Fee' : r.feeHead),
                    _cell(r.amount.toStringAsFixed(0), right: true),
                  ],
                ),
                pw.TableRow(
                  children: [
                    _cell('TOTAL', bold: true),
                    _cell('Rs. ${r.amount.toStringAsFixed(0)}',
                        bold: true, right: true),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 4),
            pw.Text('In words: ${amountInWords(r.amount)}',
                style: pw.TextStyle(
                    fontSize: 10.5,
                    fontStyle: pw.FontStyle.italic,
                    fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 3),
            pw.Text('Payment Mode: ${r.mode.isEmpty ? '-' : r.mode}',
                style: pw.TextStyle(fontSize: 10.5)),
            pw.SizedBox(height: 6),

            // ── QR + stamp ──
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Container(
                      width: 70,
                      height: 70,
                      child: pw.BarcodeWidget(
                        barcode: pw.Barcode.qrCode(),
                        data: verifyUrl,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text('Scan to verify this receipt',
                        style: pw.TextStyle(
                            fontSize: 8.5, color: PdfColors.grey600)),
                    pw.Text(verifyUrl,
                        style: pw.TextStyle(
                            fontSize: 7, color: PdfColors.grey600)),
                  ],
                ),
                pw.Spacer(),
                if (r.createdBy.isNotEmpty)
                  pw.Text('Received by: ${r.createdBy}',
                      style: pw.TextStyle(fontSize: 10)),
              ],
            ),
            pw.SizedBox(height: 6),
            pw.Divider(color: PdfColors.grey400),
            pw.Center(
              child: pw.Text(
                'Computer-generated receipt. Verify authenticity at the link above. '
                'Cancelled receipts are not valid proof of payment.',
                textAlign: pw.TextAlign.center,
                style:
                    pw.TextStyle(fontSize: 7.5, color: PdfColors.grey600),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  return doc.save();
}

pw.Widget _kv(String label, String value) {
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 1),
    child: pw.Row(
      children: [
        pw.SizedBox(
          width: 165,
          child: pw.Text(label,
              style: pw.TextStyle(
                  fontSize: 10.5, color: PdfColors.grey700)),
        ),
        pw.Expanded(
          child: pw.Text(value,
              style: pw.TextStyle(
                  fontSize: 10.5, fontWeight: pw.FontWeight.bold)),
        ),
      ],
    ),
  );
}

pw.Widget _cell(String text, {bool bold = false, bool right = false}) {
  return pw.Padding(
    padding: const pw.EdgeInsets.all(4),
    child: pw.Text(
      text,
      textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
      style: pw.TextStyle(
        fontSize: 10.5,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
      ),
    ),
  );
}
