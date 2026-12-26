import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:gd_college/providers.dart';
import 'package:gd_college/staff_management/models/staff_model.dart';

import '../models/attendance_link.dart';
import '../models/attendance_models.dart';
import '../services/attendance_link_service.dart';
import '../services/bridge_client.dart';
import 'attendance_login_screen.dart';

/// Attendance roster: decides *who is expected on campus every day* and which
/// attendance email (bridge.lklms.com identity) belongs to each of this app's
/// staff records.
///
/// The attendance export carries its own emails and includes people that are
/// not in this app's staff list, while this app has staff who never come to
/// campus. Linking fixes both: the Today board then shows exactly the staff
/// marked "Expected every day", under their staff-record name.
class AttendanceRosterScreen extends ConsumerStatefulWidget {
  const AttendanceRosterScreen({super.key});

  @override
  ConsumerState<AttendanceRosterScreen> createState() =>
      _AttendanceRosterScreenState();
}

class _AttendanceRosterScreenState
    extends ConsumerState<AttendanceRosterScreen> {
  final BridgeClient _bridge = bridgeClient;
  final AttendanceLinkService _linkService = attendanceLinkService;

  StreamSubscription<List<StaffModel>>? _staffSub;
  StreamSubscription<List<AttendanceLink>>? _linksSub;

  List<StaffModel> _staff = const [];
  List<AttendanceLink> _links = const [];
  List<Staff> _roster = const [];
  bool _rosterLoading = true;
  String? _rosterError;
  bool _signedIn = false;

  @override
  void initState() {
    super.initState();
    _bridge.restoreToken();
    _signedIn = _bridge.isSignedIn;
    if (_signedIn) _loadRoster();
    _staffSub = ref
        .read(staffRepositoryProvider)
        .watchAll()
        .listen((staff) {
      if (mounted) setState(() => _staff = staff);
    });
    _linksSub = _linkService.watchAll().listen((links) {
      if (mounted) setState(() => _links = links);
    });
  }

  @override
  void dispose() {
    _staffSub?.cancel();
    _linksSub?.cancel();
    super.dispose();
  }

  Future<void> _loadRoster() async {
    setState(() {
      _rosterLoading = true;
      _rosterError = null;
    });
    try {
      final today = istTodayString();
      // Roster only: /staff returns who exists in the attendance system.
      final res = await _bridge.staff(start: today, end: today);
      if (!mounted) return;
      setState(() {
        _roster = [...res.staff]
          ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        _rosterLoading = false;
        _signedIn = true;
      });
    } on BridgeException catch (e) {
      if (!mounted) return;
      if (e.httpStatus == 401) {
        setState(() {
          _signedIn = false;
          _rosterLoading = false;
          _rosterError = e.message;
        });
        return;
      }
      setState(() {
        _rosterError = e.message;
        _rosterLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _rosterError = 'Could not load the attendance staff list: $e';
        _rosterLoading = false;
      });
    }
  }

  // ── Lookups ────────────────────────────────────────────────────────────

  StaffModel? _staffByDocId(String docId) {
    for (final s in _staff) {
      if (s.docId == docId) return s;
    }
    return null;
  }

  /// Attendance identities hidden as "inactive / not required".
  Set<int> get _hiddenAttendanceNumericIds =>
      {for (final l in _links) if (l.ignored) l.attendanceNumericId};

  // ── Mutations ──────────────────────────────────────────────────────────

  Future<void> _link(Staff attendance, StaffModel staff) async {
    try {
      await _linkService.link(
          attendance: attendance, staff: staff, expected: true);
      _toast('Linked ${staff.name} ↔ ${attendance.email} — expected every day.');
    } catch (e) {
      _toast('Could not save the link: $e');
    }
  }

  Future<void> _setExpected(AttendanceLink link, bool expected) async {
    try {
      await _linkService.setExpected(link.attendanceId, expected);
    } catch (e) {
      _toast('Could not update the daily flag: $e');
    }
  }

  Future<void> _unlink(AttendanceLink link) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Unlink ${link.attendanceEmail}?'),
        content: Text(
            'Staff "${link.staffName}" will no longer be tracked against this attendance email and leaves the daily board.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Unlink'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _linkService.unlink(link.attendanceId);
      _toast('Unlinked ${link.attendanceEmail}.');
    } catch (e) {
      _toast('Could not unlink: $e');
    }
  }

  Future<void> _hideAttendance(Staff attendance) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Hide ${attendance.email}?'),
        content: Text(
            'This attendance email will no longer appear on the Today board, '
            'in the counts or in any list. You can restore it any time from '
            'the Hidden section.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Hide'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _linkService.hide(attendance);
      _toast('Hidden ${attendance.email} — no longer shown.');
    } catch (e) {
      _toast('Could not hide: $e');
    }
  }

  Future<void> _restore(AttendanceLink link) async {
    try {
      await _linkService.restore(link.attendanceId);
      _toast('Restored ${link.attendanceEmail}.');
    } catch (e) {
      _toast('Could not restore: $e');
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  // ── Pickers ────────────────────────────────────────────────────────────

  Future<void> _linkAttendanceToStaff(StaffModel staff) async {
    final hiddenIds = _hiddenAttendanceNumericIds;
    final picked = await showModalBottomSheet<Staff>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _AttendancePickSheet(
        // Hidden identities are not offered: restore them first.
        roster: _roster.where((s) => !hiddenIds.contains(s.id)).toList(),
        links: _links.where((l) => !l.ignored).toList(),
        suggestedFor: staff.name,
      ),
    );
    if (picked == null || !mounted) return;
    await _link(picked, staff);
  }

  Future<void> _linkStaffToAttendance(Staff attendance) async {
    final picked = await showModalBottomSheet<StaffModel>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _FlutterStaffPickSheet(
        staff: _staff,
        links: _links.where((l) => !l.ignored).toList(),
        suggestedFor: attendance.name,
      ),
    );
    if (picked == null || !mounted) return;
    await _link(attendance, picked);
  }

  Future<void> _changeLink(AttendanceLink link) async {
    final staff = _staffByDocId(link.staffDocId);
    if (staff == null) {
      _toast('The staff record for this link no longer exists — unlink it.');
      return;
    }
    await _linkAttendanceToStaff(staff);
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6FA),
      appBar: AppBar(
        title: const Text('Attendance roster'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh attendance staff',
            onPressed: (_signedIn && !_rosterLoading) ? _loadRoster : null,
          ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (!_signedIn) {
      return _centered(
        icon: Icons.fact_check_outlined,
        message: 'Sign in to the attendance service to see its staff list.',
        actionLabel: 'Sign in',
        onAction: () => Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const AttendanceLoginScreen()),
        ),
      );
    }
    final links = [..._links.where((l) => !l.ignored)]..sort(
        (a, b) => a.staffName.toLowerCase().compareTo(b.staffName.toLowerCase()));
    final hidden = [..._links.where((l) => l.ignored)]..sort(
        (a, b) => a.attendanceName.toLowerCase().compareTo(b.attendanceName.toLowerCase()));
    final linkedDocs = {for (final l in links) if (l.staffDocId.isNotEmpty) l.staffDocId};
    final linkedAttendance = {for (final l in links) l.attendanceId};
    final hiddenAttendance = {for (final l in hidden) l.attendanceId};

    final unlinkedStaff = _staff
        .where((s) => !linkedDocs.contains(s.docId ?? ''))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final unlinkedAttendance = _roster
        .where((s) =>
            !linkedAttendance.contains('${s.id}') &&
            !hiddenAttendance.contains('${s.id}'))
        .toList();

    final expectedCount = links.where((l) => l.expected).length;

    return RefreshIndicator(
      onRefresh: _loadRoster,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 28),
        children: [
          _introCard(expectedCount, links.length, unlinkedAttendance.length,
              unlinkedStaff.length, hidden.length),
          const SizedBox(height: 8),
          if (_rosterError != null) _rosterErrorBanner(_rosterError!),
          if (_rosterLoading && _roster.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator()),
            ),
          _sectionTitle('Daily roster — linked staff (${links.length})'),
          if (links.isEmpty)
            _hint('No staff linked yet. Link a staff record below to start '
                'building the daily roster.')
          else
            for (final link in links) _linkRow(link),
          const SizedBox(height: 12),
          _sectionTitle('Staff not linked to attendance (${unlinkedStaff.length})'),
          if (unlinkedStaff.isEmpty && _staff.isNotEmpty)
            _hint('Every staff record is linked to an attendance email.')
          else if (_staff.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(
                  child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))),
            )
          else
            for (final staff in unlinkedStaff) _unlinkedStaffRow(staff),
          const SizedBox(height: 12),
          _sectionTitle(
              'Attendance staff without a staff record (${unlinkedAttendance.length})'),
          if (_rosterLoading && _roster.isEmpty)
            _hint('Loading the attendance staff list…')
          else if (unlinkedAttendance.isEmpty && _roster.isNotEmpty)
            _hint('Every attendance email is linked to a staff record.')
          else
            for (final s in unlinkedAttendance) _unlinkedAttendanceRow(s),
          const SizedBox(height: 12),
          _sectionTitle('Hidden — inactive / not required (${hidden.length})'),
          if (hidden.isEmpty)
            _hint('Nothing hidden. Use the hide icon next to an attendance '
                'email that is not required, and it disappears from the '
                'board and lists.')
          else
            for (final link in hidden) _hiddenRow(link),
        ],
      ),
    );
  }

  Widget _introCard(int expected, int linked, int unlinkedAttendance,
      int unlinkedStaff, int hidden) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1A3C6E).withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Who comes to campus every day?',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          const SizedBox(height: 4),
          Text(
            'Link each staff record to the email the attendance system uses, '
            'then switch on the staff who must attend daily. The Today board '
            'shows only the staff marked expected. Unlinked attendance emails '
            'and unlinked staff are listed below so nothing is missed.',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _chip('Expected daily $expected', Colors.green.shade700,
                  Colors.green.shade50),
              _chip('Linked $linked', const Color(0xFF1A3C6E),
                  const Color(0xFF1A3C6E).withValues(alpha: 0.08)),
              _chip('Attendance not linked $unlinkedAttendance',
                  Colors.orange.shade800, Colors.orange.shade50),
              _chip('Staff not linked $unlinkedStaff', Colors.red.shade700,
                  Colors.red.shade50),
              _chip('Hidden $hidden', Colors.grey.shade700,
                  Colors.grey.shade200),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(String text, Color color, Color bg) {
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

  Widget _rosterErrorBanner(String message) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.orange.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded,
              size: 18, color: Colors.orange.shade800),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message,
                style:
                    TextStyle(fontSize: 12, color: Colors.orange.shade900)),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
      child: Text(
        text,
        style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: Colors.grey.shade700),
      ),
    );
  }

  Widget _hint(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Text(text,
          style: TextStyle(fontSize: 12, color: Colors.grey.shade500)),
    );
  }

  Widget _card({required Widget child, VoidCallback? onTap}) {
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: child,
    );
    if (onTap == null) {
      return Padding(padding: const EdgeInsets.only(bottom: 8), child: content);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: content,
        ),
      ),
    );
  }

  Widget _initial(String name) {
    final n = name.trim();
    return CircleAvatar(
      radius: 16,
      backgroundColor: const Color(0xFF1A3C6E).withValues(alpha: 0.12),
      child: Text(
        n.isEmpty ? '?' : n.characters.first.toUpperCase(),
        style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: Color(0xFF1A3C6E)),
      ),
    );
  }

  Widget _linkRow(AttendanceLink link) {
    final staff = _staffByDocId(link.staffDocId);
    final missing = staff == null;
    return _card(
      onTap: () => _changeLink(link),
      child: Row(
        children: [
          _initial(link.staffName),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  link.staffName.isEmpty ? '(unnamed staff)' : link.staffName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                Text(
                  '${missing ? 'Staff record missing' : (link.staffCode.isEmpty ? '' : '${link.staffCode} · ')}'
                  '🔗 ${link.attendanceEmail}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 11.5,
                      color: missing
                          ? Colors.red.shade700
                          : Colors.grey.shade600),
                ),
                if (link.attendanceName.isNotEmpty)
                  Text(
                    'Attendance name: ${link.attendanceName}',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 10.5, color: Colors.grey.shade500),
                  ),
              ],
            ),
          ),
          Tooltip(
            message: 'Expected every day',
            child: Switch(
              value: link.expected,
              onChanged: (v) => _setExpected(link, v),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.link_off, size: 18),
            tooltip: 'Unlink',
            color: Colors.red.shade700,
            visualDensity: VisualDensity.compact,
            onPressed: () => _unlink(link),
          ),
        ],
      ),
    );
  }

  Widget _unlinkedStaffRow(StaffModel staff) {
    final group = staff.group?.toString() ?? '';
    final designation = staff.designation ?? '';
    final meta = [
      if (staff.staffId.isNotEmpty) staff.staffId,
      if (designation.isNotEmpty) designation,
      if (group.isNotEmpty) group,
    ].join(' · ');
    return _card(
      child: Row(
        children: [
          _initial(staff.name),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  staff.name.isEmpty ? '(unnamed staff)' : staff.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                if (meta.isNotEmpty)
                  Text(meta,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11, color: Colors.grey.shade600)),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _linkAttendanceToStaff(staff),
            child: const Text('Link…'),
          ),
        ],
      ),
    );
  }

  Widget _unlinkedAttendanceRow(Staff attendance) {
    return _card(
      child: Row(
        children: [
          _initial(attendance.name),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  attendance.name.isEmpty ? '(unnamed)' : attendance.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                Text(
                  [
                    if (attendance.email.isNotEmpty) attendance.email,
                    if (attendance.mobile.isNotEmpty) attendance.mobile,
                  ].join(' · '),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 11, color: Colors.grey.shade600),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _linkStaffToAttendance(attendance),
            child: const Text('Link…'),
          ),
          IconButton(
            icon: const Icon(Icons.visibility_off_outlined, size: 18),
            tooltip: 'Hide — not required',
            color: Colors.grey.shade600,
            visualDensity: VisualDensity.compact,
            onPressed: () => _hideAttendance(attendance),
          ),
        ],
      ),
    );
  }

  /// A hidden (inactive / not required) attendance email, with a Restore
  /// button so hiding is always reversible.
  Widget _hiddenRow(AttendanceLink link) {
    return _card(
      child: Row(
        children: [
          Icon(Icons.visibility_off_outlined,
              size: 18, color: Colors.grey.shade500),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  link.attendanceName.isEmpty
                      ? '(unnamed)'
                      : link.attendanceName,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: Colors.grey.shade700),
                ),
                if (link.attendanceEmail.isNotEmpty)
                  Text(
                    link.attendanceEmail,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 11, color: Colors.grey.shade500),
                  ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _restore(link),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
  }

  Widget _centered({
    required IconData icon,
    required String message,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: Colors.grey.shade500),
            const SizedBox(height: 12),
            Text(message,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Colors.grey.shade700)),
            if (actionLabel != null) ...[
              const SizedBox(height: 16),
              ElevatedButton(
                  onPressed: onAction, child: Text(actionLabel)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shared searchable picker scaffold for the two link pickers.
class _PickerScaffold extends StatelessWidget {
  final String title;
  final Widget Function() builder;
  final ValueChanged<String> onQuery;

  const _PickerScaffold({
    required this.title,
    required this.builder,
    required this.onQuery,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 14,
            bottom: MediaQuery.of(context).viewInsets.bottom + 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w700)),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 6),
            _QueryBox(onChanged: onQuery),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.55),
              child: builder(),
            ),
          ],
        ),
      ),
    );
  }
}

class _QueryBox extends StatefulWidget {
  final ValueChanged<String> onChanged;

  const _QueryBox({required this.onChanged});

  @override
  State<_QueryBox> createState() => _QueryBoxState();
}

class _QueryBoxState extends State<_QueryBox> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _ctrl,
      autofocus: true,
      onChanged: widget.onChanged,
      decoration: const InputDecoration(
        hintText: 'Search by name or email',
        prefixIcon: Icon(Icons.search),
        isDense: true,
        border: OutlineInputBorder(),
      ),
    );
  }
}

/// Picks an attendance-system identity for a staff record.
class _AttendancePickSheet extends StatefulWidget {
  final List<Staff> roster;
  final List<AttendanceLink> links;
  final String suggestedFor;

  const _AttendancePickSheet({
    required this.roster,
    required this.links,
    required this.suggestedFor,
  });

  @override
  State<_AttendancePickSheet> createState() => _AttendancePickSheetState();
}

class _AttendancePickSheetState extends State<_AttendancePickSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final linkedByAttendance = {
      for (final l in widget.links) l.attendanceId: l.staffName,
    };
    final q = _query.trim().toLowerCase();
    final items = widget.roster
        .where((s) =>
            q.isEmpty ||
            s.name.toLowerCase().contains(q) ||
            s.email.toLowerCase().contains(q) ||
            s.mobile.toLowerCase().contains(q))
        .toList()
      ..sort((a, b) {
        final sa = attendanceNameScore(a.name, widget.suggestedFor);
        final sb = attendanceNameScore(b.name, widget.suggestedFor);
        if (sa != sb) return sb.compareTo(sa);
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return _PickerScaffold(
      title: 'Attendance email for "${widget.suggestedFor}"',
      onQuery: (v) => setState(() => _query = v),
      builder: () {
        if (widget.roster.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Text('No attendance staff found.',
                style: TextStyle(color: Colors.grey)),
          );
        }
        if (items.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Text('No attendance staff matches your search.',
                style: TextStyle(color: Colors.grey)),
          );
        }
        return ListView.separated(
          shrinkWrap: true,
          itemCount: items.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final s = items[i];
            final score = attendanceNameScore(s.name, widget.suggestedFor);
            final linkedTo = linkedByAttendance['${s.id}'];
            return ListTile(
              dense: true,
              title: Text(s.name.isEmpty ? '(unnamed)' : s.name,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 13.5)),
              subtitle: Text(
                [
                  if (s.email.isNotEmpty) s.email,
                  if (s.mobile.isNotEmpty) s.mobile,
                  if (linkedTo != null && linkedTo.isNotEmpty)
                    'linked to $linkedTo',
                ].join(' · '),
                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
              ),
              trailing: score >= 2
                  ? _suggestedTag()
                  : null,
              onTap: () => Navigator.pop(context, s),
            );
          },
        );
      },
    );
  }

  Widget _suggestedTag() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.green.shade200),
      ),
      child: Text('Suggested',
          style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: Colors.green.shade700)),
    );
  }
}

/// Picks a staff record for an attendance identity.
class _FlutterStaffPickSheet extends StatefulWidget {
  final List<StaffModel> staff;
  final List<AttendanceLink> links;
  final String suggestedFor;

  const _FlutterStaffPickSheet({
    required this.staff,
    required this.links,
    required this.suggestedFor,
  });

  @override
  State<_FlutterStaffPickSheet> createState() => _FlutterStaffPickSheetState();
}

class _FlutterStaffPickSheetState extends State<_FlutterStaffPickSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final linkedByStaffDoc = {
      for (final l in widget.links) l.staffDocId: l.attendanceEmail,
    };
    final q = _query.trim().toLowerCase();
    final items = widget.staff
        .where((s) =>
            q.isEmpty ||
            s.name.toLowerCase().contains(q) ||
            (s.staffId).toLowerCase().contains(q))
        .toList()
      ..sort((a, b) {
        final sa = attendanceNameScore(a.name, widget.suggestedFor);
        final sb = attendanceNameScore(b.name, widget.suggestedFor);
        if (sa != sb) return sb.compareTo(sa);
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return _PickerScaffold(
      title: 'Staff record for "${widget.suggestedFor}"',
      onQuery: (v) => setState(() => _query = v),
      builder: () {
        if (items.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Text('No staff matches your search.',
                style: TextStyle(color: Colors.grey)),
          );
        }
        return ListView.separated(
          shrinkWrap: true,
          itemCount: items.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final s = items[i];
            final score = attendanceNameScore(s.name, widget.suggestedFor);
            final linkedTo = linkedByStaffDoc[s.docId ?? ''];
            return ListTile(
              dense: true,
              title: Text(s.name.isEmpty ? '(unnamed)' : s.name,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 13.5)),
              subtitle: Text(
                [
                  if (s.staffId.isNotEmpty) s.staffId,
                  if ((s.designation ?? '').toString().isNotEmpty)
                    s.designation.toString(),
                  if (linkedTo != null && linkedTo.isNotEmpty)
                    'linked to $linkedTo',
                ].join(' · '),
                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
              ),
              trailing: score >= 2 ? _suggestedTag() : null,
              onTap: () => Navigator.pop(context, s),
            );
          },
        );
      },
    );
  }

  Widget _suggestedTag() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.green.shade200),
      ),
      child: Text('Suggested',
          style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: Colors.green.shade700)),
    );
  }
}
