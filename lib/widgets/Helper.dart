import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers.dart';
import '../services/timestamp_backfill.dart';
import '../student_management/models/student_model.dart';
import 'drawer.dart';

/// Maintenance screen: the document-completeness tools plus the canonical
/// timestamp conversion (run once per database).
class Helper extends ConsumerStatefulWidget {
  const Helper({super.key});

  @override
  ConsumerState<Helper> createState() => _HelperState();
}

class _HelperState extends ConsumerState<Helper> {
  String _docsMsg = 'Audit Student Documents';
  String _backfillMsg = 'Backfill Document Flags';
  String _feeFlagsMsg = 'Backfill Fee-Head Flags';
  String _previewMsg = 'Preview Timestamp Conversion';
  String _convertMsg = 'Convert Timestamps to Native';
  bool _running = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: getSideDrawer(context),
      appBar: AppBar(
        title: const Text('Tools',
            style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildButton(_docsMsg, _runDocsAudit),
              const SizedBox(height: 16),
              _buildButton(_backfillMsg, () => _runMigration(
                ref.read(studentRepositoryProvider).backfillDocsFlags(),
                'Docs flags',
                (s) => _backfillMsg = s,
                unit: 'record(s)',
              )),
              const SizedBox(height: 16),
              _buildButton(_feeFlagsMsg, _runFeeFlagsBackfill),
              const SizedBox(height: 12),
              Text(
                'Rules: Aadhar number + card for 2016+ admissions; 10th & 12th '
                'files; caste certificates; Haryana Family ID + residence; ABC '
                'ID for 2024+ admissions. PAN number/card is optional and is '
                'never counted as a missing document.\n\n'
                'The documents audit is read-only; the backfill stamps the '
                'filter flags (every later edit recomputes them automatically).\n\n'
                'Fee-head flags drive the Practical / Exam ticks in Fees. They '
                'are maintained automatically when a receipt is collected or '
                'cancelled; run this once to set them from the existing '
                'receipts (it can also clear stale ticks; safe to re-run).',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 24),
              const Divider(),
              const SizedBox(height: 8),
              _buildButton(_previewMsg,
                  () => _runTimeStamps(dryRun: true)),
              const SizedBox(height: 16),
              _buildButton(_convertMsg, () => _runTimeStamps(dryRun: false)),
              const SizedBox(height: 12),
              Text(
                'One-time: turns every stored instant (created/updated/log/'
                'visit times) into a native Firestore Timestamp and every '
                'calendar date into yyyy-MM-dd, preserving the exact moment. '
                'Only the listed fields are written; unparsable values are '
                'reported and left untouched; running it twice is harmless.\n\n'
                'Preview reports what would change without writing anything. '
                'Convert writes, then re-scans every collection and warns if '
                'anything is still in a legacy shape. Run it once per database '
                '(test-db and production).',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildButton(String label, VoidCallback onTap) {
    return ElevatedButton(
      onPressed: _running ? null : onTap,
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.blue,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      ),
      child: Text(label, style: const TextStyle(fontSize: 14)),
    );
  }

  Future<void> _runMigration(
    Future<int> future,
    String kind,
    void Function(String) setMsg, {
    String unit = 'log(s)',
  }) async {
    setState(() => _running = true);
    setMsg('Migrating $kind...');
    try {
      final count = await future;
      setMsg('$kind: Done! Updated $count $unit.');
    } catch (e) {
      setMsg('$kind: Error — $e');
    }
    setState(() => _running = false);
  }

  /// Recomputes the denormalized Practical/Exam flags on every student from
  /// their non-cancelled receipts (one-time repair; safe to re-run).
  Future<void> _runFeeFlagsBackfill() async {
    if (_running) return;
    setState(() {
      _running = true;
      _feeFlagsMsg = 'Recomputing fee-head flags...';
    });
    try {
      final counts = await ref
          .read(feesRepositoryProvider)
          .backfillFeeHeadFlags();
      if (!mounted) return;
      setState(() {
        _running = false;
        _feeFlagsMsg =
            'Backfill Fee-Head Flags — ${counts['students'] ?? 0} student(s): '
            '${counts['practical'] ?? 0} practical, '
            '${counts['exam'] ?? 0} exam, '
            '${counts['cleared'] ?? 0} cleared'
            '${(counts['skipped'] ?? 0) > 0 ? ', ${counts['skipped']} skipped (student not found)' : ''}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _feeFlagsMsg = 'Backfill Fee-Head Flags';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Fee-head flag backfill failed: $e')),
      );
    }
  }

  /// Runs the canonical timestamp conversion (or a dry-run preview of it) and
  /// shows the per-collection report.
  Future<void> _runTimeStamps({required bool dryRun}) async {
    if (_running) return;
    setState(() {
      _running = true;
      if (dryRun) {
        _previewMsg = 'Scanning...';
      } else {
        _convertMsg = 'Converting...';
      }
    });
    try {
      final report = await TimestampBackfill().run(dryRun: dryRun);
      if (!mounted) return;
      setState(() {
        _running = false;
        if (dryRun) {
          _previewMsg = 'Preview Timestamp Conversion';
        } else {
          _convertMsg = 'Convert Timestamps to Native';
        }
      });
      _showBackfillReport(report);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _running = false;
        if (dryRun) {
          _previewMsg = 'Preview Timestamp Conversion';
        } else {
          _convertMsg = 'Convert Timestamps to Native';
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Timestamp conversion failed: $e')),
      );
    }
  }

  void _showBackfillReport(TimestampBackfillReport report) {
    final labels = <String>{
      ...report.convertedDocs.keys,
      ...report.skippedValues.keys,
      ...report.remaining.keys,
    }.where((l) =>
        (report.convertedDocs[l] ?? 0) > 0 ||
        (report.skippedValues[l] ?? 0) > 0 ||
        (report.remaining[l] ?? 0) > 0).toList()
      ..sort();

    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(
          report.dryRun ? 'Timestamp conversion preview' : 'Timestamp conversion',
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  report.summary,
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                if (labels.isEmpty)
                  const Text('Nothing to convert — every field already uses '
                      'the canonical format.',
                      style: TextStyle(fontSize: 12, color: Colors.grey))
                else
                  Table(
                    border: TableBorder.all(color: Colors.grey.shade300),
                    columnWidths: const {
                      0: FlexColumnWidth(3),
                      1: FlexColumnWidth(2),
                    },
                    children: [
                      const TableRow(
                        children: [
                          Padding(
                            padding: EdgeInsets.all(6),
                            child: Text('Collection',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 12)),
                          ),
                          Padding(
                            padding: EdgeInsets.all(6),
                            child: Text('Docs / skipped / left',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 12)),
                          ),
                        ],
                      ),
                      for (final label in labels)
                        TableRow(children: [
                          Padding(
                            padding: const EdgeInsets.all(6),
                            child: Text(label,
                                style: const TextStyle(fontSize: 12)),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(6),
                            child: Text(
                              '${report.convertedDocs[label] ?? 0} / '
                              '${report.skippedValues[label] ?? 0} / '
                              '${report.remaining[label] ?? 0}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ]),
                    ],
                  ),
                if (report.problems.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Needs attention (${report.problems.length}):',
                    style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                        color: Colors.red.shade700),
                  ),
                  const SizedBox(height: 4),
                  for (final p in report.problems.take(20))
                    Text(
                      p,
                      style: TextStyle(
                          fontSize: 11, color: Colors.red.shade700),
                    ),
                ],
                if (!report.dryRun && !report.isClean) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Some fields are still in a legacy shape — run Convert '
                    'again; the pass is idempotent. If they persist, the '
                    'reported documents hold values that are not parsable.',
                    style: TextStyle(fontSize: 11, color: Colors.red.shade700),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  /// Read-only completeness audit over every student, driven by the stored
  /// denormalized flags (run the backfill first for pre-flag records).
  Future<void> _runDocsAudit() async {
    if (_running) return;
    setState(() {
      _running = true;
      _docsMsg = 'Auditing documents...';
    });
    try {
      final all =
          await ref.read(studentRepositoryProvider).fetchAllStudents();
      final incomplete = <MapEntry<StudentModel, List<String>>>[];
      for (final s in all) {
        if (s.missingDocsCount > 0) {
          incomplete.add(MapEntry(s, s.missingDocs));
        }
      }
      incomplete.sort((a, b) => a.key.name.compareTo(b.key.name));
      if (!mounted) return;
      setState(() {
        _running = false;
        _docsMsg =
            'Audit Student Documents (${incomplete.length}/${all.length} incomplete)';
      });
      _showAuditDialog(all.length, incomplete);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _docsMsg = 'Audit Student Documents';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Audit failed: $e')),
      );
    }
  }

  void _showAuditDialog(int total,
      List<MapEntry<StudentModel, List<String>>> incomplete) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text(
          '${incomplete.length} of $total students\nmissing documents',
          style:
              const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: incomplete.isEmpty
              ? const Text('All complete.',
                  style: TextStyle(color: Colors.grey))
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: incomplete.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final s = incomplete[i].key;
                    final missing = incomplete[i].value;
                    final name =
                        s.name.isEmpty ? '(unnamed)' : s.name;
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(name,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13)),
                      subtitle: Text(
                        missing.join(', '),
                        style: TextStyle(
                            fontSize: 12,
                            color: Colors.red.shade700),
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
