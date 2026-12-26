import 'package:flutter/material.dart';

import '../models/attendance_models.dart';
import '../services/bridge_client.dart';
import 'attendance_login_screen.dart';

/// One staff member's month calendar.
///
/// `GET /attendance?start=<1st of month>&end=<min(last day, today IST)>&staff_id=<id>`:
/// present (green) / absent (red) per day for the displayed month, with a
/// month switcher and a day-detail sheet on tap. The range never crosses
/// today in IST and never exceeds the bridge's 92-day cap.
class StaffMonthScreen extends StatefulWidget {
  final Staff staff;

  const StaffMonthScreen({super.key, required this.staff});

  @override
  State<StaffMonthScreen> createState() => _StaffMonthScreenState();
}

class _StaffMonthScreenState extends State<StaffMonthScreen> {
  final BridgeClient _client = bridgeClient;

  late DateTime _month; // first day of the displayed month
  AttendanceResult? _data;
  String? _error;
  bool _loading = true;

  static const List<String> _monthNames = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  @override
  void initState() {
    super.initState();
    _month = _currentMonthFirst();
    _client.restoreToken();
    _load();
  }

  /// First day of the current month in IST (never the device's timezone).
  static DateTime _currentMonthFirst() {
    final today = istTodayString(); // YYYY-MM-DD in IST
    return DateTime(
      int.parse(today.substring(0, 4)),
      int.parse(today.substring(5, 7)),
    );
  }

  bool get _isCurrentMonth => !_month.isBefore(_currentMonthFirst());

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final first = _month;
    final lastDay = DateTime(first.year, first.month + 1, 0);
    final start = isoDate(first);
    final end = clampToTodayIst(isoDate(lastDay));
    // Future month: nothing has happened yet, and the bridge must never be
    // asked for dates after today.
    if (start.compareTo(end) > 0) {
      setState(() {
        _data = null;
        _loading = false;
      });
      return;
    }
    try {
      final res = await _client.attendance(
        start: start,
        end: end,
        staffId: widget.staff.id,
      );
      if (!mounted) return;
      setState(() {
        _data = res;
        _loading = false;
      });
    } on BridgeException catch (e) {
      if (!mounted) return;
      if (e.httpStatus == 401) {
        // Token expired/rejected (the client already cleared it): every
        // attendance screen goes back to the login screen.
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
              builder: (_) => const AttendanceLoginScreen(
                  notice: 'Your attendance session expired — sign in again.')),
          (_) => false,
        );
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

  void _shiftMonth(int delta) {
    final next = DateTime(_month.year, _month.month + delta);
    setState(() => _month = next);
    _load();
  }

  String _monthLabel(DateTime m) => '${_monthNames[m.month - 1]} ${m.year}';

  String _dateLabel(String isoDateStr) {
    final d = DateTime.tryParse(isoDateStr);
    if (d == null) return isoDateStr;
    const weekdays = [
      'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday',
      'Sunday',
    ];
    return '${weekdays[d.weekday - 1]}, ${d.day} ${_monthNames[d.month - 1]} ${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6FA),
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.staff.name.isEmpty ? '(unnamed)' : widget.staff.name),
            if (widget.staff.email.isNotEmpty)
              Text(
                widget.staff.email,
                style: const TextStyle(fontSize: 11, color: Colors.white70),
              ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          _monthSwitcher(),
          const SizedBox(height: 8),
          if (_loading)
            const Padding(
              padding: EdgeInsets.only(top: 48),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            _errorView(_error!)
          else
            ..._calendarContent(),
        ],
      ),
    );
  }

  Widget _monthSwitcher() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left),
            tooltip: 'Previous month',
            onPressed: _loading ? null : () => _shiftMonth(-1),
          ),
          Expanded(
            child: Text(
              _monthLabel(_month),
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right),
            tooltip: 'Next month',
            // Never navigate into a future month: its days have not happened.
            onPressed: (_loading || _isCurrentMonth)
                ? null
                : () => _shiftMonth(1),
          ),
        ],
      ),
    );
  }

  Widget _errorView(String message) {
    return Padding(
      padding: const EdgeInsets.only(top: 40),
      child: Column(
        children: [
          Icon(Icons.cloud_off_outlined, size: 36, color: Colors.grey.shade500),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
          ),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  List<Widget> _calendarContent() {
    final data = _data;
    if (data == null) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 40),
          child: Center(
            child: Text(
              'No data for ${_monthLabel(_month)} yet.',
              style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
            ),
          ),
        ),
      ];
    }

    final byDate = <String, AttendanceDay>{
      for (final d in data.days) d.date: d,
    };
    final firstWeekday = _month.weekday; // 1 = Monday … 7 = Sunday
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final todayIst = istTodayString();

    final cells = <Widget>[];
    for (var i = 0; i < firstWeekday - 1; i++) {
      cells.add(const SizedBox());
    }
    for (var day = 1; day <= daysInMonth; day++) {
      final dateKey = isoDate(DateTime(_month.year, _month.month, day));
      final row = byDate[dateKey];
      final isFuture = dateKey.compareTo(todayIst) > 0;
      cells.add(_DayCell(
        day: day,
        isToday: dateKey == todayIst,
        isFuture: isFuture,
        row: row,
        onTap: row == null ? null : () => _showDayDetail(row),
      ));
    }

    final isPastMonth = _month.isBefore(_currentMonthFirst());
    return [
      _freshnessLine(data),
      const SizedBox(height: 8),
      _summaryLine(data),
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Column(
          children: [
            Row(
              children: [
                for (final label in const [
                  'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'
                ])
                  Expanded(
                    child: Center(
                      child: Text(
                        label,
                        style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.grey.shade500),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
              childAspectRatio: 0.82,
              children: cells,
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      _legend(),
      if (isPastMonth) ...[
        const SizedBox(height: 8),
        Text(
          'Past months reflect the current staff list — people who joined '
          'later may show as absent.',
          style: TextStyle(
              fontSize: 10.5,
              fontStyle: FontStyle.italic,
              color: Colors.grey.shade500),
        ),
      ],
    ];
  }

  Widget _freshnessLine(AttendanceResult data) {
    return Row(
      children: [
        Icon(Icons.sync, size: 14, color: Colors.grey.shade500),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            'Updated ${relativeAgo(data.lastSyncedAt)}'
            ' · ${data.rangeStart} → ${data.rangeEnd}',
            style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
          ),
        ),
        if (data.isLive)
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
      ],
    );
  }

  Widget _summaryLine(AttendanceResult data) {
    final c = data.counts;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        _pill('Present ${c.present}', Colors.green.shade700,
            Colors.green.shade50),
        _pill('Absent ${c.absent}', Colors.red.shade700, Colors.red.shade50),
        _pill('Late ${c.late}', Colors.orange.shade800, Colors.orange.shade50),
      ],
    );
  }

  Widget _pill(String text, Color color, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Text(text,
          style: TextStyle(
              fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
    );
  }

  Widget _legend() {
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      children: [
        _legendItem(Colors.green.shade600, 'Present'),
        _legendItem(Colors.red.shade600, 'Absent'),
        _legendItem(Colors.orange.shade700, 'Late (dot on the day)'),
        _legendItem(Colors.grey.shade400, 'No record / future'),
      ],
    );
  }

  Widget _legendItem(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(label,
            style: TextStyle(fontSize: 10.5, color: Colors.grey.shade600)),
      ],
    );
  }

  void _showDayDetail(AttendanceDay day) {
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => _DayDetailSheet(day: day, dateLabel: _dateLabel),
    );
  }
}

/// One day cell: green = present, red = absent, orange dot = late,
/// grey = no record / future (not tappable).
class _DayCell extends StatelessWidget {
  final int day;
  final bool isToday;
  final bool isFuture;
  final AttendanceDay? row;
  final VoidCallback? onTap;

  const _DayCell({
    required this.day,
    required this.isToday,
    required this.isFuture,
    required this.row,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final d = row;
    Color bg;
    Color fg;
    Color border;
    if (d == null || isFuture) {
      bg = Colors.grey.shade50;
      fg = Colors.grey.shade400;
      border = Colors.grey.shade200;
    } else if (d.isPresent) {
      bg = Colors.green.shade50;
      fg = Colors.green.shade900;
      border = Colors.green.shade400;
    } else if (d.isAbsent) {
      bg = Colors.red.shade50;
      fg = Colors.red.shade900;
      border = Colors.red.shade300;
    } else {
      bg = Colors.grey.shade100;
      fg = Colors.grey.shade700;
      border = Colors.grey.shade300;
    }

    final cell = Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isToday ? const Color(0xFF1A3C6E) : border,
          width: isToday ? 1.6 : 1,
        ),
      ),
      child: Stack(
        children: [
          Center(
            child: Text(
              '$day',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isToday ? FontWeight.w800 : FontWeight.w600,
                color: fg,
              ),
            ),
          ),
          if (d != null && d.isLate)
            Positioned(
              top: 3,
              right: 3,
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: Colors.orange.shade700,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
    if (onTap == null) return cell;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: cell,
    );
  }
}

/// Day detail: clock-in, clock-out, worked, late flag, status.
class _DayDetailSheet extends StatelessWidget {
  final AttendanceDay day;
  final String Function(String) dateLabel;

  const _DayDetailSheet({required this.day, required this.dateLabel});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    dateLabel(day.date),
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 4),
            _kv('Status', day.isPresent ? 'Present' : (day.isAbsent ? 'Absent' : (day.status.isEmpty ? '—' : day.status))),
            _kv('Clock in', day.clockInTime ?? '—'),
            _kv(
              'Clock out',
              day.stillClockedIn ? 'Still clocked in' : (day.clockOutTime ?? '—'),
            ),
            _kv('Worked', day.worked.isEmpty ? '—' : day.worked),
            // null = unknown — must never read as "on time".
            _kv('Late', day.lateText),
          ],
        ),
      ),
    );
  }

  Widget _kv(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 90,
            child: Text(label,
                style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600)),
          ),
          Expanded(
            child: Text(value,
                style: const TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}
