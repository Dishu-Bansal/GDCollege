import 'package:flutter/material.dart';

import '../../widgets/drawer.dart';
import '../models/attendance_models.dart';
import '../services/bridge_client.dart';
import 'attendance_login_screen.dart';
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

  AttendanceResult? _data;
  String? _error;
  bool _loading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _client.restoreToken();
    if (!_client.isSignedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _goLogin());
      return;
    }
    _load();
  }

  @override
  void dispose() {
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6FA),
      appBar: AppBar(
        title: const Text('Staff Attendance'),
        actions: [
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
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          _FreshnessBar(result: data, error: _error),
          const SizedBox(height: 8),
          _CountsBar(counts: data.counts, total: rows.length),
          const SizedBox(height: 8),
          _searchField(),
          const SizedBox(height: 8),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 60),
              child: Center(
                child: Text(
                  _query.isEmpty
                      ? 'No staff found.'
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
        ],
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

  /// One row per roster staff member (joined to today's attendance row),
  /// name-sorted, filtered by the search box.
  List<_TodayRow> _rosterRows(AttendanceResult result) {
    final roster = [...result.staff]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final dayByStaff = {for (final d in result.days) d.staffId: d};
    final query = _query.trim().toLowerCase();
    return [
      for (final staff in roster)
        if (query.isEmpty ||
            staff.name.toLowerCase().contains(query) ||
            staff.email.toLowerCase().contains(query))
          _TodayRow(staff: staff, day: dayByStaff[staff.id]),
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
  final int total;

  const _CountsBar({required this.counts, required this.total});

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
