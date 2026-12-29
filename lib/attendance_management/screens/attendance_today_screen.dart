import 'dart:async';

import 'package:flutter/material.dart';

import '../../widgets/drawer.dart';
import '../models/attendance_link.dart';
import '../models/attendance_models.dart';
import '../services/attendance_link_service.dart';
import '../services/bridge_client.dart';
import 'attendance_login_screen.dart';
import 'attendance_roster_screen.dart';
import 'staff_month_screen.dart';

/// Attendance — Today board (default view).
///
/// `GET /attendance?start=<today>&end=<today>`: one row per staff member
/// with present/absent/late status, clock-in time and worked time. Tapping a
/// row opens that staff member's month calendar.
class AttendanceTodayScreen extends StatefulWidget {
  const AttendanceTodayScreen({super.key});

  @override
  State<AttendanceTodayScreen> createState() => _AttendanceTodayScreenState();
}

class _AttendanceTodayScreenState extends State<AttendanceTodayScreen> {
  final BridgeClient _client = bridgeClient;
  final _searchCtrl = TextEditingController();

  StreamSubscription<List<AttendanceLink>>? _linksSub;

  /// Attendance roster links: which attendance emails map to which staff
  /// records, and who is expected on campus every day.
  List<AttendanceLink> _links = const [];

  AttendanceResult? _data;
  String? _error;
  bool _loading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _client.restoreToken();
    _linksSub = attendanceLinkService.watchAll().listen((links) {
      if (mounted) setState(() => _links = links);
    });
    if (!_client.isSignedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _goLogin());
      return;
    }
    _load();
  }

  @override
  void dispose() {
    _linksSub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _goLogin({String? notice}) {
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
          builder: (_) => AttendanceLoginScreen(notice: notice)),
    );
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final today = istTodayString();
      // Never after today (IST) — the bridge clamps too, as a second guard.
      final res = await _client.attendance(start: today, end: today);
      if (!mounted) return;
      setState(() {
        _data = res;
        _loading = false;
      });
    } on BridgeException catch (e) {
      if (!mounted) return;
      if (e.httpStatus == 401) {
        _goLogin(notice: 'Your attendance session expired — sign in again.');
        return;
      }
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Something went wrong: $e';
        _loading = false;
      });
    }
  }

  Future<void> _signOutOfAttendance() async {
    _client.logout();
    _goLogin();
  }

  void _openStaff(Staff staff) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => StaffMonthScreen(staff: staff)),
    );
  }

  void _openRoster() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AttendanceRosterScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6FA),
      appBar: AppBar(
        title: const Text('Staff Attendance'),
        actions: [
          IconButton(
            icon: const Icon(Icons.manage_accounts_outlined),
            tooltip: 'Attendance roster (daily staff & emails)',
            onPressed: _openRoster,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Sign out of attendance',
            onPressed: _signOutOfAttendance,
          ),
        ],
      ),
      drawer: getSideDrawer(context),
      body: _body(),
    );
  }

  Widget _body() {
    final data = _data;
    if (data == null && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (data == null) {
      return _errorView(_error ?? 'Could not load attendance.');
    }
    final rows = _rosterRows(data);
    // Only real links count as a configured roster; hidden (ignored)
    // identities are invisible on this board.
    final trackedLinks = _links.where((l) => !l.ignored).toList();
    final hiddenIds = {
      for (final l in _links)
        if (l.ignored) l.attendanceNumericId,
    };
    final mapped = trackedLinks.isNotEmpty;
    final expectedCount = trackedLinks.where((l) => l.expected).length;
    final linkedAttendanceIds = {
      for (final l in trackedLinks) l.attendanceNumericId,
    };
    final unlinkedAttendance = mapped
        ? data.staff
            .where((s) =>
                !linkedAttendanceIds.contains(s.id) &&
                !hiddenIds.contains(s.id))
            .length
        : 0;

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          _FreshnessBar(result: data, error: _error),
          const SizedBox(height: 8),
          _CountsBar(counts: _countsFor(rows)),
          const SizedBox(height: 8),
          if (!mapped) _rosterBanner(),
          if (mapped && expectedCount == 0) _emptyRosterBanner(),
          _searchField(),
          const SizedBox(height: 8),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 60),
              child: Center(
                child: Text(
                  _query.isEmpty
                      ? (mapped
                          ? 'No staff on the daily roster yet.'
                          : 'No staff found.')
                      : 'No staff matches "$_query".',
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                ),
              ),
            )
          else
            for (final entry in rows)
              _StaffTodayRow(
                staff: entry.staff,
                day: entry.day,
                onTap: () => _openStaff(entry.staff),
              ),
          if (mapped) ...[
            const SizedBox(height: 6),
            _rosterFooter(unlinkedAttendance, expectedCount),
          ],
        ],
      ),
    );
  }

  /// Summary counts computed from the rows actually shown (matches `counts`
  /// when the whole attendance roster is displayed).
  AttendanceCounts _countsFor(List<_TodayRow> rows) {
    var present = 0;
    var absent = 0;
    var late = 0;
    for (final row in rows) {
      final d = row.day;
      if (d == null) continue;
      if (d.isPresent) present++;
      if (d.isAbsent) absent++;
      if (d.late == true) late++;
    }
    return AttendanceCounts(present: present, absent: absent, late: late);
  }

  /// No daily roster configured yet: the board shows every attendance staff
  /// member (as before) with a prompt to set the roster.
  Widget _rosterBanner() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.amber.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: Colors.amber.shade900),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'No daily roster set yet — showing every attendance staff member.',
              style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
            ),
          ),
          TextButton(onPressed: _openRoster, child: const Text('Set up')),
        ],
      ),
    );
  }

  Widget _emptyRosterBanner() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: Colors.blue.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.blue.shade100),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: Colors.blue.shade800),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'No staff is marked as coming every day yet.',
              style: TextStyle(fontSize: 12, color: Colors.blue.shade800),
            ),
          ),
          TextButton(onPressed: _openRoster, child: const Text('Manage')),
        ],
      ),
    );
  }

  Widget _rosterFooter(int unlinkedAttendance, int expectedCount) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _openRoster,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.manage_accounts_outlined,
                  size: 16, color: Colors.grey.shade600),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Daily roster: $expectedCount expected'
                  '${unlinkedAttendance > 0 ? ' · $unlinkedAttendance attendance staff not linked' : ''}',
                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                ),
              ),
              Text('Manage roster',
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.blue.shade800)),
              Icon(Icons.chevron_right, size: 16, color: Colors.blue.shade800),
            ],
          ),
        ),
      ),
    );
  }

  Widget _searchField() {
    return TextField(
      controller: _searchCtrl,
      onChanged: (v) => setState(() => _query = v),
      decoration: InputDecoration(
        hintText: 'Search by name',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.clear),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _query = '');
                },
              ),
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
      ),
    );
  }

  Widget _errorView(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined,
                size: 40, color: Colors.grey.shade500),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  /// One row per expected staff member (from the daily roster), joined to
  /// today's attendance row by attendance id, name-sorted and filtered by the
  /// search box. Until a roster is configured every attendance staff member
  /// is listed (and the board shows a "set up" prompt).
  List<_TodayRow> _rosterRows(AttendanceResult result) {
    final query = _query.trim().toLowerCase();
    final dayByStaff = {for (final d in result.days) d.staffId: d};

    bool matches(String name, String email) =>
        query.isEmpty ||
        name.toLowerCase().contains(query) ||
        email.toLowerCase().contains(query);

    final tracked = _links.where((l) => !l.ignored).toList();
    final hiddenIds = {
      for (final l in _links)
        if (l.ignored) l.attendanceNumericId,
    };

    if (tracked.isEmpty) {
      // No roster configured yet: list the attendance staff, minus the ones
      // hidden as inactive / not required.
      final roster = [
        ...result.staff.where((s) => !hiddenIds.contains(s.id)),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      return [
        for (final staff in roster)
          if (matches(staff.name, staff.email))
            _TodayRow(staff: staff, day: dayByStaff[staff.id]),
      ];
    }

    // Linked roster: only the staff marked "expected every day", shown under
    // their staff-record name with the attendance email attached.
    final mobileByAttendance = {
      for (final s in result.staff) s.id: s.mobile,
    };
    final expected = tracked.where((l) => l.expected).toList()
      ..sort((a, b) =>
          a.staffName.toLowerCase().compareTo(b.staffName.toLowerCase()));
    return [
      for (final link in expected)
        if (matches(link.staffName, link.attendanceEmail))
          _TodayRow(
            staff: Staff(
              id: link.attendanceNumericId,
              name: link.staffName.isEmpty
                  ? link.attendanceName
                  : link.staffName,
              email: link.attendanceEmail,
              mobile: mobileByAttendance[link.attendanceNumericId] ?? '',
            ),
            day: dayByStaff[link.attendanceNumericId],
          ),
    ];
  }
}

class _TodayRow {
  final Staff staff;
  final AttendanceDay? day;

  const _TodayRow({required this.staff, required this.day});
}

/// Freshness line: "Updated 8 min ago" plus a subtle `live` chip when the
/// bridge read the portal on demand (cache = snapshot).
class _FreshnessBar extends StatelessWidget {
  final AttendanceResult result;
  final String? error;

  const _FreshnessBar({required this.result, this.error});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(Icons.sync, size: 14, color: Colors.grey.shade500),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            'Updated ${relativeAgo(result.lastSyncedAt)}'
            '${result.rangeStart.isNotEmpty ? ' · ${result.rangeStart}' : ''}',
            style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
          ),
        ),
        if (result.isLive)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.green.shade50,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.green.shade200),
            ),
            child: Text(
              'live',
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: Colors.green.shade700),
            ),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Tooltip(
              message: error!,
              child: Icon(Icons.warning_amber_rounded,
                  size: 16, color: Colors.orange.shade700),
            ),
          ),
      ],
    );
  }
}

/// Summary header from `counts` (respects the requested range/staff).
class _CountsBar extends StatelessWidget {
  final AttendanceCounts counts;

  const _CountsBar({required this.counts});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        _CountChip(
            label: 'Present',
            value: counts.present,
            color: Colors.green.shade700,
            bg: Colors.green.shade50),
        _CountChip(
            label: 'Absent',
            value: counts.absent,
            color: Colors.red.shade700,
            bg: Colors.red.shade50),
        _CountChip(
            label: 'Late',
            value: counts.late,
            color: Colors.orange.shade800,
            bg: Colors.orange.shade50),
      ],
    );
  }
}

class _CountChip extends StatelessWidget {
  final String label;
  final int value;
  final Color color;
  final Color bg;

  const _CountChip(
      {required this.label,
      required this.value,
      required this.color,
      required this.bg});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Text(
        '$label $value',
        style: TextStyle(
            fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}

/// One staff row on the Today board.
class _StaffTodayRow extends StatelessWidget {
  final Staff staff;
  final AttendanceDay? day;
  final VoidCallback onTap;

  const _StaffTodayRow(
      {required this.staff, required this.day, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final d = day;
    final present = d?.isPresent ?? false;
    final absent = d?.isAbsent ?? false;
    final accent = present
        ? Colors.green.shade700
        : absent
            ? Colors.red.shade700
            : Colors.grey.shade500;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 44,
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        staff.name.isEmpty ? '(unnamed)' : staff.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (staff.email.isNotEmpty) staff.email,
                          if (staff.mobile.isNotEmpty) staff.mobile,
                        ].join(' · '),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11.5, color: Colors.grey.shade600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        d == null
                            ? 'No record for today'
                            : (d.isPresent
                                ? 'In ${d.clockInTime ?? '—'}'
                                    '${d.clockOut == null ? ' · still in' : ' · out ${d.clockOutTime ?? '—'}'}'
                                    ' · worked ${d.worked}'
                                : 'No clock-in'),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11, color: Colors.grey.shade500),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _StatusBadge(day: d),
                Icon(Icons.chevron_right,
                    size: 18, color: Colors.grey.shade400),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Present / Absent / (Present ·) Late / unknown badge.
class _StatusBadge extends StatelessWidget {
  final AttendanceDay? day;

  const _StatusBadge({required this.day});

  @override
  Widget build(BuildContext context) {
    final d = day;
    String label;
    Color color;
    Color bg;
    if (d == null) {
      label = '—';
      color = Colors.grey.shade600;
      bg = Colors.grey.shade100;
    } else if (d.isPresent && d.isLate) {
      label = 'Late';
      color = Colors.orange.shade800;
      bg = Colors.orange.shade50;
    } else if (d.isPresent) {
      label = 'Present';
      color = Colors.green.shade700;
      bg = Colors.green.shade50;
    } else if (d.isAbsent) {
      label = 'Absent';
      color = Colors.red.shade700;
      bg = Colors.red.shade50;
    } else {
      label = d.status.isEmpty ? '—' : d.status;
      color = Colors.grey.shade700;
      bg = Colors.grey.shade100;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Text(
        label,
        style:
            TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}
