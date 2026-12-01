import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:gd_college/providers.dart' as providers;
import 'package:gd_college/utils/timestamps.dart';

/// One collection (or collection group) that holds date/time fields, together
/// with the exact fields the conversion is allowed to touch.
class TimestampBackfillTarget {
  /// Human label used in the report.
  final String label;

  /// The query to walk: a collection, or a collection group.
  final Query<Map<String, dynamic>> collection;

  /// Instant fields (top level) that must become native [Timestamp]s.
  final List<String> instants;

  /// Calendar-date fields (top level) that must become `yyyy-MM-dd` strings.
  final List<String> dates;

  /// Nested maps holding instants, e.g. `docRecords.*.fileUploadedAt`.
  /// Key: map field name, value: instant field names inside each entry.
  final Map<String, List<String>> mapInstants;

  /// Lists of maps holding calendar dates, e.g. `increments[].date`.
  final Map<String, List<String>> listDates;

  const TimestampBackfillTarget({
    required this.label,
    required this.collection,
    this.instants = const [],
    this.dates = const [],
    this.mapInstants = const {},
    this.listDates = const {},
  });
}

/// Outcome of one conversion pass.
class TimestampBackfillReport {
  final bool dryRun;

  /// Documents that had at least one field rewritten (or would be, on a dry
  /// run), per target label.
  final Map<String, int> convertedDocs;

  /// Individual field values rewritten, per target label.
  final Map<String, int> convertedFields;

  /// Values that look like timestamps but could not be parsed; they are left
  /// untouched and reported so nothing is silently dropped.
  final Map<String, int> skippedValues;

  /// Sample document paths with the values that were skipped (capped).
  final List<String> problems;

  /// After a real (non-dry) pass: values that are STILL in a legacy shape.
  /// Empty means the collection is fully native.
  final Map<String, int> remaining;

  /// Top-level docs that the report covers.
  final Map<String, int> scannedDocs;

  const TimestampBackfillReport({
    required this.dryRun,
    required this.convertedDocs,
    required this.convertedFields,
    required this.skippedValues,
    required this.problems,
    required this.remaining,
    required this.scannedDocs,
  });

  int get totalConvertedDocs =>
      convertedDocs.values.fold(0, (a, b) => a + b);
  int get totalConvertedFields =>
      convertedFields.values.fold(0, (a, b) => a + b);
  int get totalSkipped => skippedValues.values.fold(0, (a, b) => a + b);
  int get totalRemaining => remaining.values.fold(0, (a, b) => a + b);
  bool get isClean => totalRemaining == 0;

  /// One-line summary for the UI / logs.
  String get summary {
    final parts = <String>[];
    for (final e in convertedDocs.entries) {
      if (e.value > 0) parts.add('${e.key}: ${e.value}');
    }
    final head = dryRun
        ? 'Would convert ${totalConvertedFields} field(s) in '
            '${totalConvertedDocs} document(s)'
        : 'Converted ${totalConvertedFields} field(s) in '
            '${totalConvertedDocs} document(s)';
    final tail = <String>[
      if (parts.isNotEmpty) parts.join(', '),
      if (totalSkipped > 0) 'skipped $totalSkipped unparsable value(s)',
      if (!dryRun)
        isClean ? 'verified: no legacy values left' : 'WARNING: $totalRemaining legacy value(s) remain',
    ];
    return tail.isEmpty ? head : '$head — ${tail.join('; ')}';
  }
}

/// One-time maintenance: makes every stored date/time use the app's canonical
/// shapes.
///
/// * Instants (`createdAt`, `updatedAt`, log times, …) become native Firestore
///   [Timestamp]s, preserving the exact moment.
/// * Calendar dates (`dob`, joining date, bill date, …) become `yyyy-MM-dd`
///   strings (they carry no timezone, so they never become Timestamps).
///
/// Safety properties:
///
/// * **Declarative.** Only the fields listed in [targets] are ever written;
///   nothing else on a document is touched.
/// * **Idempotent.** A value that is already native (or already `yyyy-MM-dd`)
///   is skipped, so the pass can be re-run any number of times.
/// * **Deterministic.** Legacy *zone-less* strings are read as IST wall-clock
///   time (see [parseStoredInstant]), so the result does not depend on the
///   timezone of the machine running the backfill.
/// * **No silent loss.** Unparsable values are left untouched and reported in
///   [TimestampBackfillReport.problems] / `skippedValues`.
/// * **Dry run first.** `dryRun: true` reports exactly what would change
///   without writing anything.
/// * **Self-verifying.** After a real pass it re-scans every target and
///   reports any value still in a legacy shape, so "done" is provable rather
///   than assumed.
class TimestampBackfill {
  final FirebaseFirestore db;

  /// [firestore] defaults to the app's routed database (test-db in debug).
  TimestampBackfill({FirebaseFirestore? firestore})
      : db = firestore ?? providers.db;

  /// Collections/groups this backfill is responsible for.
  static List<TimestampBackfillTarget> targetsFor(FirebaseFirestore db) => [
        // ── People ────────────────────────────────────────────────────────
        TimestampBackfillTarget(
          label: 'students',
          collection: db.collection('students'),
          instants: const ['createdAt', 'updatedAt', 'verifiedAt'],
          dates: const ['dob'],
          // Student Docs records are nested: docRecords.<slot>.fileUploadedAt
          mapInstants: const {
            'docRecords': ['fileUploadedAt', 'collectedAt'],
          },
        ),
        TimestampBackfillTarget(
          label: 'studentLogs',
          collection: db.collectionGroup('studentLogs'),
          instants: const ['timestamp'],
        ),
        TimestampBackfillTarget(
          label: 'staff',
          collection: db.collection('staff'),
          instants: const ['createdAt', 'updatedAt'],
          dates: const ['dob', 'dateOfJoining', 'dateOfRelieving'],
          listDates: const {
            'increments': ['date'],
          },
        ),
        TimestampBackfillTarget(
          label: 'staffLogs',
          collection: db.collectionGroup('staffLogs'),
          instants: const ['timestamp'],
        ),
        // ── Leads / bills ─────────────────────────────────────────────────
        TimestampBackfillTarget(
          label: 'leads',
          collection: db.collection('leads'),
          instants: const ['createdAt', 'updatedAt'],
          dates: const ['followUpAt'],
          listDates: const {
            'followUps': ['date'],
          },
        ),
        TimestampBackfillTarget(
          label: 'leadLogs',
          collection: db.collection('leadLogs'),
          instants: const ['timestamp'],
        ),
        TimestampBackfillTarget(
          label: 'bills',
          collection: db.collection('bills'),
          instants: const ['createdAt', 'updatedAt'],
          dates: const [
            'billDate',
            'receivedDate',
            'paymentDate',
            'reimbursementDate',
          ],
        ),
        TimestampBackfillTarget(
          label: 'billLogs',
          collection: db.collection('billLogs'),
          instants: const ['timestamp'],
        ),
        // ── Visitors ──────────────────────────────────────────────────────
        TimestampBackfillTarget(
          label: 'visits',
          collection: db.collection('visits'),
          instants: const ['checkInAt', 'checkOutAt'],
        ),
        TimestampBackfillTarget(
          label: 'visitors',
          collection: db.collection('visitors'),
          instants: const [
            'firstVisitAt',
            'lastVisitAt',
            'lastCheckOutAt',
          ],
        ),
        TimestampBackfillTarget(
          label: 'visitEvents',
          collection: db.collection('visitEvents'),
          instants: const ['at', 'createdAt', 'outAt'],
        ),
        // ── Student docs ──────────────────────────────────────────────────
        TimestampBackfillTarget(
          label: 'docLogs',
          collection: db.collection('docLogs'),
          instants: const ['timestamp'],
        ),
        // ── Fees ──────────────────────────────────────────────────────────
        TimestampBackfillTarget(
          label: 'receipts',
          collection: db.collection('receipts'),
          instants: const ['createdAt'],
        ),
        TimestampBackfillTarget(
          label: 'receiptLogs',
          collection: db.collection('receiptLogs'),
          instants: const ['timestamp'],
        ),
        TimestampBackfillTarget(
          label: 'feeCounters',
          collection: db.collection('counters'),
          instants: const ['updatedAt'],
        ),
        // ── Access / sessions ─────────────────────────────────────────────
        TimestampBackfillTarget(
          label: 'users',
          collection: db.collection('users'),
          instants: const ['createdAt', 'updatedAt'],
        ),
        TimestampBackfillTarget(
          label: 'userSessions',
          collection: db.collection('userSessions'),
          instants: const ['loginAt', 'lastActiveAt', 'endAt'],
        ),
        // ── Stock tree ────────────────────────────────────────────────────
        TimestampBackfillTarget(
          label: 'buildings',
          collection: db.collection('buildings'),
          instants: const ['createdAt'],
        ),
        TimestampBackfillTarget(
          label: 'floors',
          collection: db.collectionGroup('floors'),
          instants: const ['createdAt'],
        ),
        TimestampBackfillTarget(
          label: 'rooms',
          collection: db.collectionGroup('rooms'),
          instants: const [
            'createdAt',
            'lastMediaUploadedAt',
            'lastInspectedAt',
          ],
        ),
        TimestampBackfillTarget(
          label: 'roomItems',
          collection: db.collectionGroup('items'),
          instants: const ['createdAt', 'updatedAt'],
        ),
        TimestampBackfillTarget(
          label: 'itemsCatalog',
          collection: db.collection('itemsCatalog'),
          instants: const ['createdAt', 'updatedAt'],
        ),
        TimestampBackfillTarget(
          label: 'priceHistory',
          collection: db.collectionGroup('priceHistory'),
          instants: const ['timestamp'],
        ),
        TimestampBackfillTarget(
          label: 'stockLogs',
          collection: db.collectionGroup('stockLogs'),
          instants: const ['timestamp'],
        ),
        TimestampBackfillTarget(
          label: 'inspections',
          collection: db.collectionGroup('inspections'),
          instants: const ['startedAt', 'completedAt'],
        ),
        TimestampBackfillTarget(
          label: 'stockTransfers',
          collection: db.collection('stockTransfers'),
          instants: const ['transferredAt'],
        ),
        TimestampBackfillTarget(
          label: 'consumableAssignments',
          collection: db.collection('consumableAssignments'),
          instants: const ['assignedAt', 'returnedAt'],
        ),
      ];

  Future<TimestampBackfillReport> run({
    bool dryRun = false,
    void Function(String label, int done, int total)? onProgress,
  }) async {
    final convertedDocs = <String, int>{};
    final convertedFields = <String, int>{};
    final skippedValues = <String, int>{};
    final scannedDocs = <String, int>{};
    final problems = <String>[];

    var batch = db.batch();
    var pending = 0;

    Future<void> flush() async {
      if (pending == 0) return;
      await batch.commit();
      batch = db.batch();
      pending = 0;
    }

    for (final target in targetsFor(db)) {
      QuerySnapshot<Map<String, dynamic>> snap;
      try {
        snap = await target.collection.get();
      } catch (e) {
        problems.add('${target.label}: could not read collection ($e)');
        continue;
      }
      final docs = snap.docs;
      scannedDocs[target.label] = docs.length;
      var done = 0;
      for (final doc in docs) {
        done++;
        onProgress?.call(target.label, done, docs.length);
        final data = doc.data();
        final patch = <String, dynamic>{};

        void noteSkip(String detail) {
          skippedValues[target.label] = (skippedValues[target.label] ?? 0) + 1;
          if (problems.length < 40) {
            problems.add('${doc.reference.path}#$detail');
          }
        }

        for (final field in target.instants) {
          final raw = data[field];
          if (raw is String) {
            final native = _asNative(raw);
            if (native == null) {
              noteSkip(field);
            } else {
              patch[field] = native;
            }
          }
        }

        for (final field in target.dates) {
          final raw = data[field];
          if (raw == null) continue;
          final normalized = normalizeDate(raw);
          if (normalized == null) {
            noteSkip(field);
          } else if (raw is! String || normalized != raw) {
            patch[field] = normalized;
          }
        }

        for (final entry in target.mapInstants.entries) {
          final rawMap = data[entry.key];
          if (rawMap is! Map) continue;
          final converted = <String, dynamic>{};
          var changed = false;
          rawMap.forEach((key, value) {
            if (value is! Map) {
              converted[key.toString()] = value;
              return;
            }
            final child = <String, dynamic>{};
            value.forEach((k, v) => child[k.toString()] = v);
            for (final field in entry.value) {
              final raw = child[field];
              if (raw is String) {
                final native = _asNative(raw);
                if (native == null) {
                  noteSkip('${entry.key}.$key.$field');
                } else {
                  child[field] = native;
                  changed = true;
                }
              }
            }
            converted[key.toString()] = child;
          });
          if (changed) patch[entry.key] = converted;
        }

        for (final entry in target.listDates.entries) {
          final rawList = data[entry.key];
          if (rawList is! List) continue;
          final converted = <dynamic>[];
          var changed = false;
          for (final item in rawList) {
            if (item is! Map) {
              converted.add(item);
              continue;
            }
            final child = <String, dynamic>{};
            item.forEach((k, v) => child[k.toString()] = v);
            for (final field in entry.value) {
              final raw = child[field];
              if (raw is String) {
                final normalized = normalizeDate(raw);
                if (normalized == null) {
                  noteSkip('${entry.key}[].$field');
                } else if (normalized != raw) {
                  child[field] = normalized;
                  changed = true;
                }
              }
            }
            converted.add(child);
          }
          if (changed) patch[entry.key] = converted;
        }

        if (patch.isEmpty) continue;
        convertedDocs[target.label] = (convertedDocs[target.label] ?? 0) + 1;
        convertedFields[target.label] =
            (convertedFields[target.label] ?? 0) + patch.length;
        if (!dryRun) {
          batch.update(doc.reference, patch);
          pending++;
          if (pending >= 400) await flush();
        }
      }
    }
    await flush();

    final remaining = <String, int>{};
    if (!dryRun) {
      final verification = await verify();
      remaining.addAll(verification.remaining);
    }

    return TimestampBackfillReport(
      dryRun: dryRun,
      convertedDocs: convertedDocs,
      convertedFields: convertedFields,
      skippedValues: skippedValues,
      problems: problems,
      remaining: remaining,
      scannedDocs: scannedDocs,
    );
  }

  /// Re-scans every target and reports values still in a legacy shape.
  ///
  /// This is the proof that the conversion finished: `isClean` must be true
  /// (ignoring the reported `problems`, which are values that were never
  /// parsable and therefore intentionally left alone).
  Future<TimestampBackfillReport> verify() async {
    final remaining = <String, int>{};
    final scanned = <String, int>{};
    final problems = <String>[];
    for (final target in targetsFor(db)) {
      QuerySnapshot<Map<String, dynamic>> snap;
      try {
        snap = await target.collection.get();
      } catch (e) {
        problems.add('${target.label}: could not read collection ($e)');
        continue;
      }
      scanned[target.label] = snap.docs.length;
      var left = 0;
      for (final doc in snap.docs) {
        final data = doc.data();
        for (final field in target.instants) {
          if (isLegacyInstantString(data[field])) left++;
        }
        for (final field in target.dates) {
          final raw = data[field];
          if (raw == null) continue;
          if (raw is! String || normalizeDate(raw) != raw) left++;
        }
        for (final entry in target.mapInstants.entries) {
          final rawMap = data[entry.key];
          if (rawMap is! Map) continue;
          rawMap.forEach((_, value) {
            if (value is! Map) return;
            for (final field in entry.value) {
              if (isLegacyInstantString(value[field])) left++;
            }
          });
        }
        for (final entry in target.listDates.entries) {
          final rawList = data[entry.key];
          if (rawList is! List) continue;
          for (final item in rawList) {
            if (item is! Map) continue;
            for (final field in entry.value) {
              final raw = item[field];
              if (raw is String && normalizeDate(raw) != raw) left++;
            }
          }
        }
      }
      if (left > 0) {
        remaining[target.label] = left;
        if (problems.length < 40) {
          problems.add('${target.label}: $left legacy value(s) remain');
        }
      }
    }
    return TimestampBackfillReport(
      dryRun: false,
      convertedDocs: const {},
      convertedFields: const {},
      skippedValues: const {},
      problems: problems,
      remaining: remaining,
      scannedDocs: scanned,
    );
  }

  /// Native [Timestamp] for a legacy instant string, or null when the string
  /// already means a calendar date or cannot be parsed.
  static Timestamp? _asNative(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    // A pure calendar date is not an instant — leave it to the date pass.
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) return null;
    final instant = parseStoredInstant(text);
    return instant == null ? null : Timestamp.fromDate(instant);
  }

  /// `yyyy-MM-dd` for a stored date value, or null when it cannot be parsed.
  ///
  /// Accepts a legacy ISO string (read as IST wall-clock, the zone historic
  /// writes happened in) or a native [Timestamp]; both resolve to the same
  /// calendar day.
  static String? normalizeDate(Object? raw) {
    if (raw == null) return null;
    DateTime? instant;
    if (raw is Timestamp) {
      instant = raw.toDate().toUtc();
    } else if (raw is String) {
      final text = raw.trim();
      if (text.isEmpty) return null;
      instant = parseStoredInstant(text);
    }
    if (instant == null) return null;
    final ist = instant.add(kLegacyIstOffset);
    return dateToWire(DateTime.utc(ist.year, ist.month, ist.day));
  }
}
