import 'package:flutter/material.dart';

import '../models/receipt_model.dart';

/// Confirmation dialog for cancelling [receipt], with an optional remarks box
/// for the reason.
///
/// Returns `null` when the receipt is kept, otherwise the trimmed remarks —
/// an empty string when the admin cancelled without typing a reason.
Future<String?> showCancelReceiptDialog(
    BuildContext context, ReceiptModel receipt) {
  return showDialog<String?>(
    context: context,
    builder: (_) => _CancelReceiptDialog(receipt: receipt),
  );
}

class _CancelReceiptDialog extends StatefulWidget {
  final ReceiptModel receipt;

  const _CancelReceiptDialog({required this.receipt});

  @override
  State<_CancelReceiptDialog> createState() => _CancelReceiptDialogState();
}

class _CancelReceiptDialogState extends State<_CancelReceiptDialog> {
  final _remarksCtrl = TextEditingController();

  @override
  void dispose() {
    _remarksCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.receipt;
    return AlertDialog(
      title: const Text('Cancel receipt?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Receipt ${r.receiptNumber.isEmpty ? '' : '${r.receiptNumber} '}'
            'for ${r.studentName} (₹${r.amount.toStringAsFixed(0)}) will stay '
            'on record as CANCELLED and will no longer count as payment. '
            'Collect again to issue a fresh serial.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _remarksCtrl,
            autofocus: true,
            minLines: 1,
            maxLines: 3,
            maxLength: 200,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Remarks (optional)',
              hintText: 'e.g. wrong amount, duplicate entry',
              border: OutlineInputBorder(),
              counterText: '',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Keep'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
          onPressed: () => Navigator.pop(context, _remarksCtrl.text.trim()),
          child: const Text('Cancel receipt'),
        ),
      ],
    );
  }
}
