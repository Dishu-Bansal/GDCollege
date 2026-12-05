import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:gd_college/access/access_service.dart';
import 'package:gd_college/access/widgets/access_gate.dart';
import 'package:gd_college/constants.dart';
import 'package:gd_college/models/user_session.dart';
import 'package:gd_college/providers.dart';
import 'package:gd_college/student_management/models/student_model.dart';
import 'package:gd_college/widgets/drawer.dart';
import '../models/receipt_model.dart';
import '../models/student_fee_structure.dart';
import '../repositories/fees_repository.dart';
import '../widgets/cancel_receipt_dialog.dart';
import 'receipt_form_screen.dart';
import 'student_fees_detail_screen.dart';

/// Fees Management: one self-contained college section per tab (GD College /
/// MLSN). Each college shows only its own students, receipts and logs —
/// nothing is shared between the colleges. Adapted from the reference fees
/// module: fee heads come from each student's fee-details fields.
class FeesManagementScreen extends ConsumerStatefulWidget {
  const FeesManagementScreen({super.key});

  @override
  ConsumerState<FeesManagementScreen> createState() =>
      _FeesManagementScreenState();
}

class _FeesManagementScreenState extends ConsumerState<FeesManagementScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _tabs.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _openReceiptForm() {
    final college = _tabs.index == 1
        ? StudentGroup.mlsn.label
        : StudentGroup.gdCollege.label;
    Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => ReceiptFormScreen(initialCollege: college)),
    );
  }

  void _openStudentFees(StudentModel student) {
    final showAmounts =
        AccessService.cachedSession?.canAccessFeesDetails ?? false;
    Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => StudentFeesDetailScreen(
              student: student, showAmounts: showAmounts)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AccessGate(
      module: 'Fees',
      canAccess: (s) => s.canAccessFees,
      drawer: getSideDrawer(context),
      child: _content(),
    );
  }

  Widget _content() {
    final feesService = ref.read(feesRepositoryProvider);
    // Same breakpoint as the table/card switch: on mobile the FAB would
    // cover the pagination arrows, so Add moves into the top bar.
    final isNarrow = MediaQuery.of(context).size.width < 600;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6FA),
      drawer: getSideDrawer(context),
      appBar: AppBar(
        title: const Text('Fees Management',
            style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Reload students',
            onPressed: () {
              // Batch + facets + receipts streams carry the live data; a
              // manual refresh just re-subscribes them.
              ref.invalidate(feeBatchProvider);
              ref.invalidate(studentFacetsProvider);
              ref.invalidate(collegeReceiptsProvider);
            },
          ),
          if (isNarrow)
            IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'Add Receipt',
              onPressed: _openReceiptForm,
            ),        ],
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: Colors.amber,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white60,
          tabs: const [
            Tab(icon: Icon(Icons.school_outlined, size: 18), text: 'GD College'),
            Tab(icon: Icon(Icons.school_outlined, size: 18), text: 'MLSN'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          _CollegeTab(
            group: StudentGroup.gdCollege,
            feesService: feesService,
            onOpen: _openStudentFees,
            showAmounts:
                AccessService.cachedSession?.canAccessFeesDetails ?? false,
          ),
          _CollegeTab(
            group: StudentGroup.mlsn,
            feesService: feesService,
            onOpen: _openStudentFees,
            showAmounts:
                AccessService.cachedSession?.canAccessFeesDetails ?? false,
          ),
        ],
      ),
      floatingActionButton: !isNarrow
          ? FloatingActionButton.extended(
              onPressed: _openReceiptForm,
              backgroundColor: const Color(0xFF1A3C6E),
              icon: const Icon(Icons.receipt_long, color: Colors.white),
              label: const Text('Add Receipt',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w600)),
            )
          : null,
    );
  }
}

// ── College section: Students + Receipts + Logs for one college only ────────

/// One top-level tab: the college's own students, receipts and logs.
/// The [group] filters all three inner tabs, so GD College and MLSN never
/// share pending fees, receipts or log entries.
class _CollegeTab extends StatefulWidget {
  final StudentGroup group;
  final FeesRepository feesService;
  final void Function(StudentModel) onOpen;
  final bool showAmounts;

  const _CollegeTab({
    required this.group,
    required this.feesService,
    required this.onOpen,
    required this.showAmounts,
  });

  @override
  State<_CollegeTab> createState() => _CollegeTabState();
}

class _CollegeTabState extends State<_CollegeTab>
    with SingleTickerProviderStateMixin {
  late final TabController _inner;

  @override
  void initState() {
    super.initState();
    _inner = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _inner.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          color: Colors.white,
          child: TabBar(
            controller: _inner,
            indicatorColor: const Color(0xFF1A3C6E),
            labelColor: const Color(0xFF1A3C6E),
            unselectedLabelColor: Colors.grey,
            tabs: const [
              Tab(icon: Icon(Icons.people_alt_outlined, size: 18),
                  text: 'Students'),
              Tab(icon: Icon(Icons.receipt_long_outlined, size: 18),
                  text: 'Receipts'),
              Tab(icon: Icon(Icons.history, size: 18), text: 'Logs'),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _inner,
            children: [
              _StudentsTab(
                group: widget.group,
                onOpen: widget.onOpen,
                showAmounts: widget.showAmounts,
              ),
              _ReceiptsTab(
                service: widget.feesService,
                group: widget.group,
              ),
              _LogsTab(
                service: widget.feesService,
                group: widget.group,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Students tab (one per college) ───────────────────────────────────────────

class _StudentsTab extends ConsumerStatefulWidget {
  final StudentGroup group;
  final void Function(StudentModel) onOpen;
  final bool showAmounts;

  const _StudentsTab({
    required this.group,
    required this.onOpen,
    required this.showAmounts,
  });

  @override
  ConsumerState<_StudentsTab> createState() => _StudentsTabState();
}

/// One list row with everything the filter, the sort and the cells need.
///
/// Derived once per data change. The previous code re-parsed the fee strings
/// (allocating a `RegExp` per fee field) and re-lower-cased every name and ID
/// on each rebuild — i.e. on every keystroke and every Firestore snapshot, for
/// the whole batch.
class _FeeRow {
  final StudentModel student;
  final double total;
  final double paid;
  final double pending;

  /// Lower-cased `name studentId`, for a single `contains` per search.
  final String searchKey;
  final String lowerId;
  final int? numericId;

  _FeeRow(this.student, {required this.total, required this.paid})
      : pending = total > paid ? total - paid : 0,
        searchKey =
            '${student.name.toLowerCase()} ${student.studentId.toLowerCase()}',
        lowerId = student.studentId.trim().toLowerCase(),
        numericId = int.tryParse(student.studentId.trim());
}

class _StudentsTabState extends ConsumerState<_StudentsTab> {
  static const _pageSize = 10;
  static const _searchDelay = Duration(milliseconds: 300);

  final _searchCtrl = TextEditingController();
  Timer? _searchTimer;

  /// Debounced, lower-cased search term. Typing only touches the text field,
  /// so the list is not rebuilt per keystroke.
  String _searchTerm = '';

  /// College course preselected for this tab; both filters run on the server.
  late String _courseFilter;
  int? _yearFilter;
  String? _statusFilter; // 'Pending' | 'Paid'

  int _page = 1;

  // Memoized rows: the batch and the receipts arrive as new list instances
  // from stream providers, so an identity check is enough to know the derived
  // values (fee totals, paid, sort keys) can be reused.
  List<_FeeRow> _rows = const [];
  Object? _rowsBatchKey;
  Object? _rowsReceiptsKey;

  String get _defaultCourse => defaultCourseFor(widget.group);

  List<String> get _courseOptions {
    final set = widget.group == StudentGroup.gdCollege
        ? gdCollegeCourses
        : mlsnCourses;
    return set.toList()..sort();
  }

  bool get _hasFilters =>
      _searchTerm.isNotEmpty ||
      _courseFilter != _defaultCourse ||
      _yearFilter != DateTime.now().year ||
      _statusFilter != null;

  String _money(double v) => '₹${v.toStringAsFixed(0)}';

  @override
  void initState() {
    super.initState();
    _yearFilter = DateTime.now().year;
    _courseFilter = _defaultCourse;
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _searchTimer?.cancel();
    _searchTimer = Timer(_searchDelay, () {
      if (!mounted) return;
      final term = value.trim().toLowerCase();
      if (term == _searchTerm) return;
      setState(() {
        _searchTerm = term;
        _page = 1;
      });
    });
  }

  void _clearFilters() {
    _searchTimer?.cancel();
    setState(() {
      _searchCtrl.clear();
      _searchTerm = '';
      _courseFilter = _defaultCourse;
      _yearFilter = DateTime.now().year;
      _statusFilter = null;
      _page = 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final batch = ref.watch(feeBatchProvider(FeeBatchRequest(
      group: widget.group,
      course: _courseFilter,
      year: _yearFilter,
    )));
    // Paid amounts and the fee-head ticks follow receipt changes; the stream
    // is scoped to this college, so the other college's collections cannot
    // rebuild this tab.
    final receipts = ref.watch(collegeReceiptsProvider(widget.group.label));
    final facets = ref.watch(studentFacetsProvider);

    // Batch-year options come from the small `_meta/students` document, so the
    // dropdown no longer needs the whole college in memory to list them.
    final years = <int>{
      ...(facets.valueOrNull?.yearsOf(widget.group.name) ?? const <int>[]),
      DateTime.now().year,
    }.toList()
      ..sort((a, b) => b.compareTo(a));

    if (batch.hasError && !batch.hasValue) {
      return Center(child: Text('Failed to load: ${batch.error}'));
    }
    if (!batch.hasValue) {
      return const Center(child: CircularProgressIndicator());
    }
    return _content(
      batch.value ?? const <StudentModel>[],
      receipts.valueOrNull ?? const <ReceiptModel>[],
      years,
    );
  }

  /// Recomputes the memoized rows only when the batch or the receipts change.
  List<_FeeRow> _rowsFor(
      List<StudentModel> students, List<ReceiptModel> receipts) {
    if (identical(students, _rowsBatchKey) &&
        identical(receipts, _rowsReceiptsKey)) {
      return _rows;
    }
    final paid = <String, double>{};
    for (final r in receipts) {
      // Cancelled receipts are void: they add nothing to paid.
      if (r.status == 'cancelled') continue;
      paid[r.studentId] = (paid[r.studentId] ?? 0) + r.amount;
    }
    final rows = <_FeeRow>[
      for (final s in students)
        _FeeRow(s, total: totalFeesOf(s), paid: paid[s.docId] ?? 0),
    ]..sort(_byStudentId);
    _rowsBatchKey = students;
    _rowsReceiptsKey = receipts;
    _rows = rows;
    return rows;
  }

  /// Student-ID order like DMC & Degrees: numeric when both parse, string
  /// otherwise, empty IDs last. Reads precomputed keys, so a comparison never
  /// allocates.
  static int _byStudentId(_FeeRow a, _FeeRow b) {
    final aEmpty = a.lowerId.isEmpty;
    final bEmpty = b.lowerId.isEmpty;
    if (aEmpty || bEmpty) {
      if (aEmpty && bEmpty) return 0;
      return aEmpty ? 1 : -1;
    }
    final an = a.numericId;
    final bn = b.numericId;
    if (an != null && bn != null) {
      final c = an.compareTo(bn);
      if (c != 0) return c;
    }
    return a.lowerId.compareTo(b.lowerId);
  }

  Widget _content(
    List<StudentModel> students,
    List<ReceiptModel> receipts,
    List<int> years,
  ) {
    final rows = _rowsFor(students, receipts);

    // Cheap filtering over precomputed keys: one `contains` per row at most,
    // no per-row parsing or case conversion.
    var filtered = rows;
    if (_searchTerm.isNotEmpty) {
      final term = _searchTerm;
      filtered = rows.where((r) => r.searchKey.contains(term)).toList();
    }
    if (_statusFilter != null) {
      final wantPending = _statusFilter == 'Pending';
      filtered = filtered
          .where((r) => wantPending ? r.pending > 0 : r.pending <= 0)
          .toList();
    }

    var totalPending = 0.0;
    for (final r in filtered) {
      totalPending += r.pending;
    }

    // Practical / Exam coverage of the whole batch (the denormalized flags on
    // the student documents), independent of the search and status filters.
    var practicalStudents = 0;
    var examStudents = 0;
    for (final r in rows) {
      if (r.student.hasPracticalReceipt) practicalStudents++;
      if (r.student.hasExamReceipt) examStudents++;
    }

    // Pagination over the filtered set.
    final totalPages =
        filtered.isEmpty ? 1 : (filtered.length / _pageSize).ceil();
    final page = _page < 1 ? 1 : (_page > totalPages ? totalPages : _page);
    final start = (page - 1) * _pageSize;
    final slice = filtered.isEmpty
        ? const <_FeeRow>[]
        : filtered.sublist(
            start, (start + _pageSize).clamp(0, filtered.length));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Search bar — the list only reacts after the debounce, and only the
        // suffix icon rebuilds while typing.
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: TextField(
            controller: _searchCtrl,
            onChanged: _onSearchChanged,
            decoration: InputDecoration(
              hintText: 'Search by name or student ID',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: ValueListenableBuilder<TextEditingValue>(
                valueListenable: _searchCtrl,
                builder: (context, value, _) => value.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: _clearFilters,
                      ),
              ),
              isDense: true,
            ),
          ),
        ),
        // Batch bar — DMC & Degrees style: admission year (from the meta doc)
        // plus course, both applied server-side.
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int?>(
                  initialValue: _yearFilter,
                  decoration: const InputDecoration(
                    labelText: 'Batch Year',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text('All')),
                    for (final y in years)
                      DropdownMenuItem(
                          value: y, child: Text('$y')),
                  ],
                  onChanged: (v) => setState(() {
                    _yearFilter = v;
                    _page = 1;
                  }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<String>(
                  initialValue: _courseFilter,
                  decoration: const InputDecoration(
                    labelText: 'Course',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  // No "All" entry: a batch is always a single course
                  // (B.ED for GD College, GNM for MLSN by default).
                  items: [
                    for (final c in _courseOptions)
                      DropdownMenuItem(
                          value: c, child: Text(c)),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _courseFilter = v;
                      _page = 1;
                    });
                  },
                ),
              ),
            ],
          ),
        ),
        // Status chips leak paid state, so they need the amounts flag.
        if (widget.showAmounts)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: _chipRow('Status', [
              _chip('All', _statusFilter == null,
                  () => setState(() {
                        _statusFilter = null;
                        _page = 1;
                      })),
              _chip('Pending', _statusFilter == 'Pending',
                  () => setState(() {
                        _statusFilter = 'Pending';
                        _page = 1;
                      })),
              _chip('Paid', _statusFilter == 'Paid',
                  () => setState(() {
                        _statusFilter = 'Paid';
                        _page = 1;
                      })),
            ]),
          ),
        if (_hasFilters)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 12, top: 2),
              child: TextButton.icon(
                onPressed: _clearFilters,
                icon: const Icon(Icons.filter_alt_off, size: 16),
                label: const Text('Clear filters'),
              ),
            ),
          ),
        // Total pending summary — reflects the active filters.
        // Hidden without the amounts flag.
        if (widget.showAmounts)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Container(
              width: double.infinity,
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF1A3C6E).withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: const Color(0xFF1A3C6E).withValues(alpha: 0.2)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    const Icon(Icons.payments_outlined,
                        size: 18, color: Color(0xFF1A3C6E)),
                    const SizedBox(width: 8),
                    Text(
                      'Total Pending Fees'
                      '${filtered.isNotEmpty ? '  •  ${filtered.length} ${filtered.length == 1 ? 'student' : 'students'}' : ''}',
                      style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: Color(0xFF1A3C6E)),
                    ),
                    const Spacer(),
                    Text(
                      _money(totalPending),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: totalPending > 0
                            ? Colors.red.shade700
                            : const Color(0xFF2E7D32),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 6),
                  // How many students in this batch have a valid receipt for
                  // each head (the same flags as the tick columns).
                  Row(children: [
                    _HeadCountChip(
                        head: 'Practical',
                        count: practicalStudents,
                        total: rows.length),
                    const SizedBox(width: 16),
                    _HeadCountChip(
                        head: 'Exam',
                        count: examStudents,
                        total: rows.length),
                  ]),
                ],
              ),
            ),
          ),
        Expanded(
          child: students.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'No students in this batch.\nAdd students before recording receipts.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey),
                    ),
                  ),
                )
              : filtered.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(32),
                        child: Text(
                          'No students match your filters.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.grey),
                        ),
                      ),
                    )
                  : MediaQuery.of(context).size.width < 600
                      ? ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: slice.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (_, i) => _StudentCard(
                            row: slice[i],
                            onTap: () => widget.onOpen(slice[i].student),
                            money: _money,
                            showAmounts: widget.showAmounts,
                          ),
                        )
                      : Container(
                          margin: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.grey.shade200),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(children: [
                            _header(widget.showAmounts),
                            const Divider(height: 1),
                            Expanded(
                              child: ListView.separated(
                                itemCount: slice.length,
                                separatorBuilder: (_, _) => Divider(
                                    height: 1,
                                    color: Colors.grey.shade100),
                                itemBuilder: (_, i) {
                                  final row = slice[i];
                                  final s = row.student;
                                  return InkWell(
                                    onTap: () => widget.onOpen(s),
                                    child: Container(
                                      color: i.isEven
                                          ? Colors.white
                                          : Colors.grey.shade50,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 16, vertical: 10),
                                      child: Row(children: [
                                        Expanded(
                                          flex: 1,
                                          child: Text(
                                            s.studentId.isEmpty
                                                ? '—'
                                                : s.studentId,
                                            style: TextStyle(
                                                fontSize: 13,
                                                color: Colors.grey.shade800),
                                            overflow:
                                                TextOverflow.ellipsis,
                                          ),
                                        ),
                                        Expanded(
                                          flex: 3,
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(s.name,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  maxLines: 1,
                                                  style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      fontSize: 14)),
                                              if (s.fatherName.isNotEmpty)
                                                Text(
                                                  'Father: ${s.fatherName}',
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  maxLines: 1,
                                                  style: TextStyle(
                                                      fontSize: 11,
                                                      color: Colors
                                                          .grey.shade600),
                                                ),
                                            ],
                                          ),
                                        ),
                                        Expanded(
                                          flex: 1,
                                          child: Text(
                                              '${s.yearOfAdmission ?? '—'}',
                                              style: TextStyle(
                                                  fontSize: 13,
                                                  color:
                                                      Colors.grey.shade800)),
                                        ),
                                        Expanded(
                                          flex: 1,
                                          child: Text(_money(row.total),
                                              style: TextStyle(
                                                  fontSize: 13,
                                                  color:
                                                      Colors.grey.shade800)),
                                        ),
                                        if (widget.showAmounts)
                                          Expanded(
                                            flex: 1,
                                            child: Text(_money(row.paid),
                                                style: const TextStyle(
                                                    fontSize: 13,
                                                    color:
                                                        Color(0xFF2E7D32),
                                                    fontWeight:
                                                        FontWeight.w600)),
                                          ),
                                        if (widget.showAmounts)
                                          Expanded(
                                            flex: 1,
                                            child: Text(
                                              _money(row.pending),
                                              style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight:
                                                      FontWeight.w800,
                                                  color: row.pending > 0
                                                      ? Colors.red.shade700
                                                      : const Color(
                                                          0xFF2E7D32)),
                                            ),
                                          ),
                                        if (widget.showAmounts)
                                          Expanded(
                                            flex: 1,
                                            child: Center(
                                              child: _HeadFlag(
                                                head: 'Practical',
                                                has:
                                                    s.hasPracticalReceipt,
                                              ),
                                            ),
                                          ),
                                        if (widget.showAmounts)
                                          Expanded(
                                            flex: 1,
                                            child: Center(
                                              child: _HeadFlag(
                                                head: 'Exam',
                                                has: s.hasExamReceipt,
                                              ),
                                            ),
                                          ),
                                      ]),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ]),
                        ),
        ),
        if (filtered.isNotEmpty)
          _pager(page, totalPages, filtered.length),
      ],
    );
  }

  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 14, right: 6),
      child: Text(text,
          style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Colors.grey.shade600)),
    );
  }

  Widget _chipRow(String label, List<Widget> chips) {
    return SizedBox(
      height: 40,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          _sectionLabel(label),
          ...chips,
        ]),
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: selected,
        onSelected: (_) => onTap(),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        selectedColor: const Color(0xFF1A3C6E).withValues(alpha: 0.15),
        labelStyle: TextStyle(
          color: selected ? const Color(0xFF1A3C6E) : Colors.grey.shade700,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    );
  }

  Widget _header(bool showAmounts) {
    const style = TextStyle(
        fontWeight: FontWeight.w700,
        color: Color(0xFF1A3C6E),
        fontSize: 13);
    return Container(
      color: const Color(0xFF1A3C6E).withValues(alpha: 0.07),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(children: [
        const Expanded(flex: 1, child: Text('Student ID', style: style)),
        const Expanded(flex: 3, child: Text('Name', style: style)),
        const Expanded(flex: 1, child: Text('Year', style: style)),
        const Expanded(flex: 1, child: Text('Total', style: style)),
        if (showAmounts)
          const Expanded(flex: 1, child: Text('Paid', style: style)),
        if (showAmounts)
          const Expanded(flex: 1, child: Text('Pending', style: style)),
        // Denormalized fee-head flags (see createReceipt/cancelReceipt).
        if (showAmounts)
          const Expanded(
              flex: 1,
              child: Text('Practical',
                  textAlign: TextAlign.center, style: style)),
        if (showAmounts)
          const Expanded(
              flex: 1,
              child:
                  Text('Exam', textAlign: TextAlign.center, style: style)),
      ]),
    );
  }

  Widget _pager(int page, int totalPages, int totalCount) {
    // The arrow group sits in the exact centre of the row: the count on the
    // left and an empty slot on the right share the spare width equally, so
    // the page switcher stays clear of the bottom-right FAB on large screens.
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Row(children: [
        Expanded(
          child: Text('$totalCount student${totalCount == 1 ? '' : 's'}',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
        ),
        IconButton(
          icon: const Icon(Icons.chevron_left),
          tooltip: 'Previous page',
          onPressed: page > 1 ? () => setState(() => _page = page - 1) : null,
        ),
        Text('$page / $totalPages',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        IconButton(
          icon: const Icon(Icons.chevron_right),
          tooltip: 'Next page',
          onPressed: page < totalPages
              ? () => setState(() => _page = page + 1)
              : null,
        ),
        // Balances the count so the arrows are screen-centred.
        const Expanded(child: SizedBox()),
      ]),
    );
  }
}


class _StudentCard extends StatelessWidget {
  final _FeeRow row;
  final VoidCallback onTap;
  final String Function(double) money;
  final bool showAmounts;

  const _StudentCard({
    required this.row,
    required this.onTap,
    required this.money,
    required this.showAmounts,
  });

  @override
  Widget build(BuildContext context) {
    final student = row.student;
    final paid = row.paid;
    final pending = row.pending;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(student.name,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 14)),
                    if (student.fatherName.isNotEmpty)
                      Text(
                        'Father: ${student.fatherName}',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: TextStyle(
                            fontSize: 11, color: Colors.grey.shade600),
                      ),
                    const SizedBox(height: 2),
                    Text(
                      '${student.nameOfCourse}'
                      '${student.yearOfAdmission != null ? ' • ${student.yearOfAdmission}' : ''}'
                      '${student.studentId.isNotEmpty ? ' • ID ${student.studentId}' : ''}',
                      style: TextStyle(
                          fontSize: 11, color: Colors.grey.shade600),
                    ),
                    if (showAmounts) ...[
                      const SizedBox(height: 4),
                      Row(children: [
                        _HeadFlag(
                            head: 'Practical',
                            has: student.hasPracticalReceipt),
                        const SizedBox(width: 3),
                        Text('Practical',
                            style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade600)),
                        const SizedBox(width: 12),
                        _HeadFlag(head: 'Exam', has: student.hasExamReceipt),
                        const SizedBox(width: 3),
                        Text('Exam',
                            style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade600)),
                      ]),
                    ],
                  ]),
            ),
            if (showAmounts)
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(money(paid),
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF2E7D32))),
                Text(
                  pending > 0
                      ? 'Pending ${money(pending)}'
                      : 'No pending',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: pending > 0
                          ? Colors.red.shade700
                          : const Color(0xFF2E7D32)),
                ),
              ]),
          ]),
        ),
      ),
    );
  }
}

/// "Practical 13/200" — how many students of the batch have a valid receipt
/// for [head], with the batch size as the denominator.
class _HeadCountChip extends StatelessWidget {
  final String head;
  final int count;
  final int total;

  const _HeadCountChip({
    required this.head,
    required this.count,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    final has = count > 0;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(has ? Icons.check_circle : Icons.cancel,
          size: 14,
          color: has ? const Color(0xFF2E7D32) : Colors.red.shade600),
      const SizedBox(width: 4),
      Text(
        '$head: $count/$total',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: Colors.grey.shade700,
        ),
      ),
    ]);
  }
}

/// Green tick when the student has at least one valid (non-cancelled) receipt
/// for [head], red cross otherwise.
///
/// The value is read from the denormalized flag on the student document
/// (`hasPracticalReceipt` / `hasExamReceipt`), which the Fees service maintains
/// when a receipt is collected or cancelled — the list never scans receipts.
class _HeadFlag extends StatelessWidget {
  final String head;
  final bool has;

  const _HeadFlag({required this.head, required this.has});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: has
          ? '$head fees collected'
          : 'No valid $head receipt yet',
      child: Icon(
        has ? Icons.check_circle : Icons.cancel,
        size: 18,
        color: has ? const Color(0xFF2E7D32) : Colors.red.shade600,
      ),
    );
  }
}

// ── Receipts tab ─────────────────────────────────────────────────────────────

class _ReceiptsTab extends ConsumerStatefulWidget {
  final FeesRepository service;
  final StudentGroup group;

  const _ReceiptsTab({required this.service, required this.group});

  @override
  ConsumerState<_ReceiptsTab> createState() => _ReceiptsTabState();
}

class _ReceiptsTabState extends ConsumerState<_ReceiptsTab> {
  // Receipts of this college only — an unfiltered stream would rebuild both
  // college tabs on every collection anywhere.
  late final Stream<List<ReceiptModel>> _receiptsStream =
      widget.service.watchCollegeReceipts(widget.group.label);

  String _money(double v) => '₹${v.toStringAsFixed(0)}';

  String _fmtDateTime(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}  '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  Future<void> _printReceipt(BuildContext context, ReceiptModel r) async {
    try {
      await widget.service.printReceipt(r);
      if (context.mounted && widget.service.printsInPage) {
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

  Future<void> _confirmCancel(BuildContext context, ReceiptModel r) async {
    final remarks = await showCancelReceiptDialog(context, r);
    // null = the admin kept the receipt.
    if (remarks == null || !context.mounted) return;
    try {
      await widget.service.cancelReceipt(r, remarks: remarks);
      // The student list follows the student document through its live batch
      // stream, and the receipt rows through the college receipt stream, so
      // nothing needs to be invalidated here.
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

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<ReceiptModel>>(
      stream: _receiptsStream,
      builder: (context, snap) {
        // This college only, newest first. Sorted in memory: stored stamps
        // mix ISO strings (older rows) with native Timestamps, which
        // Firestore groups separately instead of interleaving.
        final receipts = (snap.data ?? [])
            .where((r) => r.college == widget.group.label)
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        if (snap.connectionState == ConnectionState.waiting &&
            receipts.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }
        if (receipts.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'No receipts yet.\nUse Add Receipt to record one.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey),
              ),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: receipts.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) {
            final r = receipts[i];
            return Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: Row(children: [
                if (r.photoUrl.isNotEmpty)
                  InkWell(
                    onTap: () => _openPhoto(context, r.photoUrl),
                    borderRadius: BorderRadius.circular(6),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Image.network(
                        r.photoUrl,
                        width: 52,
                        height: 52,
                        // Decode at the display size (x3 for HiDPI) instead of
                        // the full phone photo: a 52px thumbnail from a 1 MB,
                        // 3000px JPEG is ~50 MB of RGBA per image and blows
                        // the image cache, which made this tab janky.
                        cacheWidth: 156,
                        cacheHeight: 156,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          width: 52,
                          height: 52,
                          color: Colors.grey.shade200,
                          alignment: Alignment.center,
                          child: Icon(Icons.image_not_supported_outlined,
                              size: 20, color: Colors.grey.shade500),
                        ),
                      ),
                    ),
                  )
                else
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1A3C6E)
                          .withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.receipt_long_outlined,
                        size: 20, color: Color(0xFF1A3C6E)),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.receiptNumber.isNotEmpty
                              ? 'Receipt ${r.receiptNumber} — ${r.studentName}'
                              : r.studentName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${r.course}${r.college.isNotEmpty ? ' • ${r.college}' : ''}${r.admissionYear > 0 ? ' • ${r.admissionYear}' : ''}'
                          '${r.rollNo.isNotEmpty ? ' • ID ${r.rollNo}' : ''}'
                          '${r.code.isNotEmpty ? ' • Code ${r.code}' : ''}',
                          style: TextStyle(
                              fontSize: 11, color: Colors.grey.shade600),
                        ),
                        Text(
                          '${_fmtDateTime(r.createdAt)}  •  ${r.mode}'
                          '${r.feeHead.isNotEmpty ? '  •  Fee: ${r.feeHead}' : ''}'
                          '${r.createdBy.isNotEmpty ? '  •  By ${r.createdBy}' : ''}',
                          style: TextStyle(
                              fontSize: 10, color: Colors.grey.shade500),
                        ),
                        if (r.remarks.isNotEmpty)
                          Text(
                            'Remarks: ${r.remarks}',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 10, color: Colors.grey.shade600),
                          ),
                        if (r.status == 'cancelled' && r.cancelRemarks.isNotEmpty)
                          Text(
                            'Cancelled: ${r.cancelRemarks}',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: Colors.red.shade700),
                          ),
                      ]),
                ),
                Text(_money(r.amount),
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF2E7D32))),
                if (r.status == 'cancelled')
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.red.shade200),
                    ),
                    child: Text('Cancelled',
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: Colors.red.shade700)),
                  ),
                IconButton(
                  icon: const Icon(Icons.print_outlined, size: 18),
                  tooltip: 'Print receipt',
                  color: const Color(0xFF1A3C6E),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _printReceipt(context, r),
                ),
                if (r.status != 'cancelled' &&
                    AccessService.isAdminEmail(
                        UserSession().currentUser?.email))
                  IconButton(
                    icon: const Icon(Icons.cancel_outlined, size: 18),
                    tooltip: 'Cancel receipt',
                    color: Colors.red.shade700,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _confirmCancel(context, r),
                  ),
              ]),
            );
          },
        );
      },
    );
  }
}

// ── Logs tab ─────────────────────────────────────────────────────────────────

class _LogsTab extends StatefulWidget {
  final FeesRepository service;
  final StudentGroup group;

  const _LogsTab({required this.service, required this.group});

  @override
  State<_LogsTab> createState() => _LogsTabState();
}

class _LogsTabState extends State<_LogsTab> {
  late final Stream<List<ReceiptLog>> _logsStream =
      widget.service.watchAllLogs();
  // Receipts of this college only — an unfiltered stream would rebuild both
  // college tabs on every collection anywhere.
  late final Stream<List<ReceiptModel>> _receiptsStream =
      widget.service.watchCollegeReceipts(widget.group.label);

  String _fmtDateTime(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}  '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    // Newest first. Sorted in memory: stored stamps mix ISO strings
    // (older rows) with native Timestamps, which Firestore groups
    // separately instead of interleaving.
    // Logs carry their college directly; only pre-tag rows fall back to
    // resolving it through the receipt (matched on receipt number +
    // student). This keeps old logs working with no migration.
    return StreamBuilder<List<ReceiptModel>>(
      stream: _receiptsStream,
      builder: (context, receiptsSnap) {
        final collegeOf = <String, String>{};
        for (final r in receiptsSnap.data ?? []) {
          collegeOf['${r.receiptNumber}|${r.studentName}'] = r.college;
        }
        return StreamBuilder<List<ReceiptLog>>(
          stream: _logsStream,
          builder: (context, snap) {
            final logs = (snap.data ?? [])
                .where((log) =>
                    (log.college.isNotEmpty
                        ? log.college
                        : collegeOf[
                            '${log.receiptNumber}|${log.studentName}']) ==
                    widget.group.label)
                .toList()
              ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
            final Widget body;
            if (snap.connectionState == ConnectionState.waiting &&
                logs.isEmpty) {
              body = const Center(child: CircularProgressIndicator());
            } else if (logs.isEmpty) {
              body = const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'No receipt activity yet.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey),
                  ),
                ),
              );
            } else {
              body = ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: logs.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) {
            final log = logs[i];
            return Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.receipt_long_outlined,
                      size: 18, color: Color(0xFF1A3C6E)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'RECEIPT — ${log.studentName}',
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                          if (log.detail.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(log.detail,
                                style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.grey.shade600)),
                          ],
                          const SizedBox(height: 4),
                          Text(
                            '${_fmtDateTime(log.timestamp)}  •  by ${log.changedBy}',
                            style: TextStyle(
                                fontSize: 10,
                                color: Colors.grey.shade400),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ]),
                  ),
                ],
              ),
            );
          },
        );
            }
            // Daily reconciliation lives on the home page's Daily
            // Activity (admin only) — the log feed stays a plain list.
            return body;
          },
        );
      },
    );
  }
}