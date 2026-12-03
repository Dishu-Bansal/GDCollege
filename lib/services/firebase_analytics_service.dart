import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:gd_college/providers.dart';
import 'package:gd_college/utils/timestamps.dart';
import '../models/home_analytics.dart';
import '../repositories/analytics_repository.dart';

class FirebaseAnalyticsRepository implements AnalyticsRepository {
  final FirebaseFirestore _db = db;

  static const Duration _istOffset = Duration(hours: 5, minutes: 30);

  /// The IST calendar day containing [instant], as a pair of real instants:
  /// IST midnight boundaries expressed in UTC.
  static ({DateTime start, DateTime end}) _istDayOf(DateTime instant) {
    final ist = instant.toUtc().add(_istOffset);
    final startUtc =
        DateTime.utc(ist.year, ist.month, ist.day).subtract(_istOffset);
    return (start: startUtc, end: startUtc.add(const Duration(days: 1)));
  }

  /// The IST calendar day described by the y/m/d of [istDay].
  static ({DateTime start, DateTime end}) _istDayRange(DateTime istDay) {
    final startUtc =
        DateTime.utc(istDay.year, istDay.month, istDay.day)
            .subtract(_istOffset);
    return (start: startUtc, end: startUtc.add(const Duration(days: 1)));
  }

  /// True when [raw] (a stored timestamp of any supported shape) falls inside
  /// the [start]..[end) UTC window.
  ///
  /// [parseStoredInstant] is deliberately used instead of [parseTimestamp]:
  /// it reads legacy zone-less strings as IST wall-clock time, so the day a
  /// row is counted in does not depend on the operator device's timezone.
  static bool _inWindow(Object? raw, DateTime start, DateTime end) {
    final at = parseStoredInstant(raw);
    return at != null && !at.isBefore(start) && at.isBefore(end);
  }

  /// Runs [base] as two range queries over the same window.
  ///
  /// Each query bounds the field with one stored shape — a native
  /// [Timestamp] (every write since the native-timestamp switch) and the
  /// legacy ISO string (rows written before it) — because a Firestore range
  /// filter never matches across types. Both are widened by a day so a legacy
  /// zone-less string, which compares lexicographically against the UTC
  /// bounds, cannot be cut off at the window edge; the caller still applies
  /// the exact [_inWindow] filter. Results are deduped by document id.
  Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _getInBounds(
    Query<Map<String, dynamic>> base,
    String field,
    DateTime start,
    DateTime end,
  ) async {
    const pad = Duration(days: 1);
    final from = start.subtract(pad);
    final to = end.add(pad);
    final tsQuery = base
        .where(field, isGreaterThanOrEqualTo: Timestamp.fromDate(from))
        .where(field, isLessThan: Timestamp.fromDate(to))
        .orderBy(field, descending: true)
        .get();
    final legacyQuery = base
        .where(field, isGreaterThanOrEqualTo: from.toIso8601String())
        .where(field, isLessThan: to.toIso8601String())
        .orderBy(field, descending: true)
        .get();
    final snaps = await Future.wait([tsQuery, legacyQuery]);
    final seen = <String>{};
    final out = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
    for (final snap in snaps) {
      for (final d in snap.docs) {
        if (seen.add(d.id)) out.add(d);
      }
    }
    return out;
  }

  /// Email of the user who performed the activity, or '' when unknown.
  String _actorOf(QueryDocumentSnapshot<Map<String, dynamic>> doc) =>
      (doc.data()['changedBy'] as String?) ?? '';

  static void _add(Map<String, int> tally, String account, int amount) {
    tally[account] = (tally[account] ?? 0) + amount;
  }

  static int _sum(Map<String, int> tally) =>
      tally.values.fold(0, (a, b) => a + b);

  /// Folds the difference between [total] and what [tally] already accounts
  /// for into the '' (unknown-account) bucket, so breakdowns always add up
  /// to their total even when part of the source data lacks an actor.
  static void _foldUnattributed(Map<String, int> tally, int total) {
    final rest = total - _sum(tally);
    if (rest > 0) _add(tally, '', rest);
  }

  @override
  Future<HomeAnalytics> fetchPreviousDayAnalytics() async {
    final today = _istDayOf(DateTime.now());
    final previousDayStart = today.start.subtract(const Duration(days: 1));
    return _fetchForRange(previousDayStart, today.start);
  }

  @override
  Future<HomeAnalytics> fetchDayAnalytics(DateTime istDay) async {
    final day = _istDayRange(istDay);
    return _fetchForRange(day.start, day.end);
  }

  Future<HomeAnalytics> _fetchForRange(DateTime start, DateTime end) async {
    final inspectionsFuture = _countCompletedInspections(start, end);
    // The range filters order by the same field, descending, so the queries
    // reuse the existing single-field DESCENDING indexes (the ones the
    // app's global-log screens already rely on). docLogs is a top-level
    // collection: range + orderBy on the single `timestamp` field needs no
    // composite index.
    final results = await Future.wait([
      _getInBounds(_db.collectionGroup('studentLogs'), 'timestamp', start, end),
      _getInBounds(_db.collectionGroup('staffLogs'), 'timestamp', start, end),
      _getInBounds(_db.collectionGroup('stockLogs'), 'timestamp', start, end),
      _getInBounds(
          _db.collection('consumableAssignments'), 'assignedAt', start, end),
      _getInBounds(_db.collection('docLogs'), 'timestamp', start, end),
      _getInBounds(_db.collection('receipts'), 'createdAt', start, end),
    ]);
    final inspectionsDone = await inspectionsFuture;

    final studentLogs = results[0]
        .where((d) => _inWindow(d.data()['timestamp'], start, end))
        .toList();
    final staffLogs = results[1]
        .where((d) => _inWindow(d.data()['timestamp'], start, end))
        .toList();
    final stockLogs = results[2]
        .where((d) => _inWindow(d.data()['timestamp'], start, end))
        .toList();
    final assignments = results[3]
        .where((d) => _inWindow(d.data()['assignedAt'], start, end))
        .toList();
    final docLogs = results[4]
        .where((d) => _inWindow(d.data()['timestamp'], start, end))
        .toList();

    // ── Students: tally each create/update/delete by the acting account ──
    final studentsCreatedBy = <String, int>{};
    final studentsUpdatedBy = <String, int>{};
    final studentsDeletedBy = <String, int>{};
    for (final d in studentLogs) {
      final actor = _actorOf(d);
      switch (d.data()['action']) {
        case 'create':
          _add(studentsCreatedBy, actor, 1);
        case 'update':
          _add(studentsUpdatedBy, actor, 1);
        case 'delete':
          _add(studentsDeletedBy, actor, 1);
        default:
          break;
      }
    }

    // ── Staff: same as students ──────────────────────────────────────────
    final staffCreatedBy = <String, int>{};
    final staffUpdatedBy = <String, int>{};
    final staffDeletedBy = <String, int>{};
    for (final d in staffLogs) {
      final actor = _actorOf(d);
      switch (d.data()['action']) {
        case 'create':
          _add(staffCreatedBy, actor, 1);
        case 'update':
          _add(staffUpdatedBy, actor, 1);
        case 'delete':
          _add(staffDeletedBy, actor, 1);
        default:
          break;
      }
    }

    // ── Stock ────────────────────────────────────────────────────────────
    // The stockLogs of a day carry every item increase/decrease (each log
    // records the acting account). Inspection completions, consumable
    // assignments and item deletions also write a dedicated stock log
    // entry, which lets us attribute those activities to an account too.
    //
    // Items Added / Items Removed count events (log entries), not units:
    // adding 50 notebooks in one action contributes 1, not 50.
    final itemsAddedBy = <String, int>{};
    final itemsRemovedBy = <String, int>{};
    final inspectionsLoggedBy = <String, int>{};
    final assignmentsLoggedBy = <String, int>{};
    final itemsDeletedBy = <String, int>{};
    for (final d in stockLogs) {
      final data = d.data();
      final actor = _actorOf(d);
      final type = data['type'];
      final qty = (data['quantity'] as num?)?.toInt() ?? 0;
      final note = (data['note'] as String?) ?? '';
      if (type == 'increase' && qty > 0) {
        _add(itemsAddedBy, actor, 1);
      } else if (type == 'decrease' && qty > 0) {
        _add(itemsRemovedBy, actor, 1);
      }
      if (type == 'inspection' && note.startsWith('Inspection completed')) {
        _add(inspectionsLoggedBy, actor, 1);
      } else if (type == 'decrease' && note.startsWith('Assigned to ')) {
        _add(assignmentsLoggedBy, actor, 1);
      } else if (type == 'decrease' &&
          note.startsWith('Item removed from room')) {
        // Item deletions write a 'decrease' log with this note (quantity
        // is whatever the item held, possibly 0), so they are detected by
        // note rather than by quantity.
        _add(itemsDeletedBy, actor, 1);
      }
    }

    // Inspections/assignments totals come from their own collections (which
    // do not always record an actor); attribute what the daily logs explain
    // and fold any remainder into the unknown-account bucket.
    final inspectionsBy = Map<String, int>.of(inspectionsLoggedBy);
    _foldUnattributed(inspectionsBy, inspectionsDone);
    final assignmentsBy = Map<String, int>.of(assignmentsLoggedBy);
    _foldUnattributed(assignmentsBy, assignments.length);

    // ── Fees: active receipts in the window, tallied by fee head, by payment
    // mode and by head × mode. Cancelled rows are void — excluded. ──────
    var feesReceived = 0.0;
    final feesByMode = <String, double>{};
    final feesModeCounts = <String, int>{};
    final feesByHead = <String, double>{};
    final feesHeadCounts = <String, int>{};
    final feesHeadMode = <String, Map<String, double>>{};
    final feesHeadModeCounts = <String, Map<String, int>>{};
    for (final d in results[5]) {
      final data = d.data();
      if (!_inWindow(data['createdAt'], start, end)) continue;
      if ((data['status'] ?? 'active') == 'cancelled') continue;
      final amount = (data['amount'] as num?)?.toDouble() ?? 0;
      if (amount <= 0) continue;
      final mode = ((data['mode'] as String?) ?? '').trim();
      final head = ((data['feeHead'] as String?) ?? '').trim();
      final headLabel = head.isEmpty ? 'Tuition Fee' : head;
      feesReceived += amount;
      feesByMode[mode] = (feesByMode[mode] ?? 0) + amount;
      feesModeCounts[mode] = (feesModeCounts[mode] ?? 0) + 1;
      feesByHead[headLabel] = (feesByHead[headLabel] ?? 0) + amount;
      feesHeadCounts[headLabel] = (feesHeadCounts[headLabel] ?? 0) + 1;
      final byMode = feesHeadMode.putIfAbsent(headLabel, () => <String, double>{});
      byMode[mode] = (byMode[mode] ?? 0) + amount;
      final modeCounts =
          feesHeadModeCounts.putIfAbsent(headLabel, () => <String, int>{});
      modeCounts[mode] = (modeCounts[mode] ?? 0) + 1;
    }
    final feesReceipts =
        feesModeCounts.values.fold(0, (a, b) => a + b);
    // over to collectors (issued), each attributed to the acting account ──
    // ── Student Docs: DMC/Degree scans arriving (stocked) vs handed
    // over to collectors (issued), each attributed to the acting account ──
    final docsStockedBy = <String, int>{};
    final docsIssuedBy = <String, int>{};
    for (final d in docLogs) {
      final data = d.data();
      final actor = (data['changedBy'] as String?) ?? '';
      switch (data['action']) {
        case 'stocked':
          _add(docsStockedBy, actor, 1);
        case 'issued':
          _add(docsIssuedBy, actor, 1);
        default:
          break;
      }
    }

    // The UI compares [HomeAnalytics.day] against today's (and yesterday's)
    // calendar date, so report the IST calendar day of the window rather than
    // the UTC instant that starts it.
    final istStart = start.toUtc().add(_istOffset);
    return HomeAnalytics(
      day: DateTime(istStart.year, istStart.month, istStart.day),
      studentsCreated: _sum(studentsCreatedBy),
      studentsUpdated: _sum(studentsUpdatedBy),
      studentsDeleted: _sum(studentsDeletedBy),
      staffCreated: _sum(staffCreatedBy),
      staffUpdated: _sum(staffUpdatedBy),
      staffDeleted: _sum(staffDeletedBy),
      inspectionsDone: inspectionsDone,
      itemsAdded: _sum(itemsAddedBy),
      itemsRemoved: _sum(itemsRemovedBy),
      itemsDeleted: _sum(itemsDeletedBy),
      assignmentsDone: assignments.length,
      docsStocked: _sum(docsStockedBy),
      docsIssued: _sum(docsIssuedBy),
      feesReceived: feesReceived,
      feesReceipts: feesReceipts,
      feesByMode: Map<String, double>.unmodifiable(feesByMode),
      feesModeCounts: Map<String, int>.unmodifiable(feesModeCounts),
      feesByHead: Map<String, double>.unmodifiable(feesByHead),
      feesHeadCounts: Map<String, int>.unmodifiable(feesHeadCounts),
      feesHeadMode: Map<String, Map<String, double>>.unmodifiable({
        for (final e in feesHeadMode.entries)
          e.key: Map<String, double>.unmodifiable(e.value),
      }),
      feesHeadModeCounts: Map<String, Map<String, int>>.unmodifiable({
        for (final e in feesHeadModeCounts.entries)
          e.key: Map<String, int>.unmodifiable(e.value),
      }),
      studentsCreatedAccounts: accountSharesFromTally(studentsCreatedBy),
      studentsUpdatedAccounts: accountSharesFromTally(studentsUpdatedBy),
      studentsDeletedAccounts: accountSharesFromTally(studentsDeletedBy),
      staffCreatedAccounts: accountSharesFromTally(staffCreatedBy),
      staffUpdatedAccounts: accountSharesFromTally(staffUpdatedBy),
      staffDeletedAccounts: accountSharesFromTally(staffDeletedBy),
      inspectionsAccounts: accountSharesFromTally(inspectionsBy),
      itemsAddedAccounts: accountSharesFromTally(itemsAddedBy),
      itemsRemovedAccounts: accountSharesFromTally(itemsRemovedBy),
      itemsDeletedAccounts: accountSharesFromTally(itemsDeletedBy),
      assignmentsAccounts: accountSharesFromTally(assignmentsBy),
      docsStockedAccounts: accountSharesFromTally(docsStockedBy),
      docsIssuedAccounts: accountSharesFromTally(docsIssuedBy),

    );
  }

  /// Counts inspections completed during the [start]..[end) window.
  ///
  /// Inspections live in `rooms/{roomId}/inspections` subcollections and are
  /// stamped `status: 'completed'` with `completedAt` on completion, so we
  /// walk the building → floor → room tree and read each room's inspections.
  /// Candidate rows come from both stored shapes and are filtered on the true
  /// instant, so legacy strings and native Timestamps both count correctly.
  Future<int> _countCompletedInspections(
      DateTime start, DateTime end) async {
    final buildings = await _db.collection('buildings').get();
    final roomQueries = <Future<int>>[];
    for (final b in buildings.docs) {
      final floors = await _db
          .collection('buildings')
          .doc(b.id)
          .collection('floors')
          .get();
      for (final f in floors.docs) {
        final rooms = await _db
            .collection('buildings')
            .doc(b.id)
            .collection('floors')
            .doc(f.id)
            .collection('rooms')
            .get();
        for (final r in rooms.docs) {
          final base = _db
              .collection('buildings')
              .doc(b.id)
              .collection('floors')
              .doc(f.id)
              .collection('rooms')
              .doc(r.id)
              .collection('inspections');
          roomQueries.add(
            _getInBounds(base, 'completedAt', start, end).then(
              (docs) => docs
                  .where((d) =>
                      d.data()['status'] == 'completed' &&
                      _inWindow(d.data()['completedAt'], start, end))
                  .length,
            ),
          );
        }
      }
    }

    final counts = await Future.wait(roomQueries);
    var inspectionsDone = 0;
    for (final c in counts) {
      inspectionsDone += c;
    }
    return inspectionsDone;
  }
}
