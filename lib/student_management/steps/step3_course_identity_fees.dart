import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gd_college/constants.dart';
import '../models/student_model.dart';
import '../../widgets/form_widgets.dart';

/// Step 3: course details, identity numbers and fees.
///
/// The admission year is captured here (and is required) so the following
/// step can enforce which identity documents apply to the student.
class Step3CourseIdentityFees extends StatefulWidget {
  final StudentModel student;
  final GlobalKey<FormState> formKey;

  const Step3CourseIdentityFees({
    super.key,
    required this.student,
    required this.formKey,
  });

  @override
  State<Step3CourseIdentityFees> createState() =>
      _Step3CourseIdentityFeesState();
}

class _FeeRow {
  final TextEditingController typeCtrl;
  final TextEditingController amountCtrl;
  final TextEditingController commentCtrl;

  _FeeRow({String type = '', String amount = '', String comment = ''})
    : typeCtrl = TextEditingController(text: type),
      amountCtrl = TextEditingController(text: amount),
      commentCtrl = TextEditingController(text: comment);
}

class _Step3CourseIdentityFeesState extends State<Step3CourseIdentityFees> {
  late final TextEditingController _studentIdCtrl;
  late final TextEditingController _placementCtrl;
  late final TextEditingController _aadharCtrl;
  late final TextEditingController _panCtrl;
  late final TextEditingController _familyIdCtrl;
  late final TextEditingController _abcIdCtrl;
  late final TextEditingController _fee1Ctrl;
  late final TextEditingController _fee2Ctrl;
  late final TextEditingController _fee3Ctrl;
  late final List<_FeeRow> _feeRows;

  @override
  void initState() {
    super.initState();
    _studentIdCtrl = TextEditingController(text: widget.student.studentId);
    _placementCtrl = TextEditingController(
      text: widget.student.placementDetails,
    );
    _aadharCtrl = TextEditingController(text: widget.student.aadharNumber);
    _panCtrl = TextEditingController(text: widget.student.panCard);
    _familyIdCtrl = TextEditingController(text: widget.student.familyId);
    _abcIdCtrl = TextEditingController(text: widget.student.abcIdNumber);
    _fee1Ctrl = TextEditingController(text: widget.student.feeDetails1stYear);
    _fee2Ctrl = TextEditingController(text: widget.student.feeDetails2ndYear);
    _fee3Ctrl = TextEditingController(text: widget.student.feeDetails3rdYear);
    _feeRows = [
      for (final f in widget.student.otherFees)
        _FeeRow(
          type: f['type'] ?? '',
          amount: f['amount'] ?? '',
          comment: f['comment'] ?? '',
        ),
    ];
  }

  @override
  void dispose() {
    _studentIdCtrl.dispose();
    _placementCtrl.dispose();
    _aadharCtrl.dispose();
    _panCtrl.dispose();
    _familyIdCtrl.dispose();
    _abcIdCtrl.dispose();
    _fee1Ctrl.dispose();
    _fee2Ctrl.dispose();
    _fee3Ctrl.dispose();
    for (final r in _feeRows) {
      r.typeCtrl.dispose();
      r.amountCtrl.dispose();
      r.commentCtrl.dispose();
    }
    super.dispose();
  }

  // ── Fee rows ─────────────────────────────────────────────────────────────

  /// Admission-year choices: this year and the 30 before it (newest first).
  /// A stored year outside that window stays selectable so legacy records
  /// remain editable instead of asserting on an unknown dropdown value.
  List<String> get _admissionYears {
    final nowYear = DateTime.now().year;
    final years = [for (var y = nowYear; y >= nowYear - 30; y--) '$y'];
    final existing = widget.student.yearOfAdmission;
    if (existing != null && !years.contains('$existing')) {
      years.add('$existing');
    }
    return years;
  }

  /// Writes the "other fees" rows back onto the student model. Completely
  /// empty rows are dropped so Firestore stays clean.
  void _syncFeeRows() {
    widget.student.otherFees = [
      for (final r in _feeRows)
        if (r.typeCtrl.text.trim().isNotEmpty ||
            r.amountCtrl.text.trim().isNotEmpty ||
            r.commentCtrl.text.trim().isNotEmpty)
          {
            'type': r.typeCtrl.text.trim(),
            'amount': r.amountCtrl.text.trim(),
            'comment': r.commentCtrl.text.trim(),
          },
    ];
  }

  void _addFeeRow() {
    setState(() => _feeRows.add(_FeeRow()));
    _syncFeeRows();
  }

  void _removeFeeRow(int index) {
    final removed = _feeRows.removeAt(index);
    removed.typeCtrl.dispose();
    removed.amountCtrl.dispose();
    removed.commentCtrl.dispose();
    setState(() {});
    _syncFeeRows();
  }

  String? _validateAmount(String? v) {
    if (v == null || v.trim().isEmpty) return null;
    return int.tryParse(v.trim()) == null
        ? 'Enter a whole number (rupees)'
        : null;
  }

  /// An amount field that only accepts whole (integer) rupee amounts.
  Widget _amountField(
    TextEditingController ctrl,
    String label, {
    ValueChanged<String>? onChanged,
  }) {
    return TextFormField(
      controller: ctrl,
      decoration: InputDecoration(
        label: Text(label),
        hintText: 'Whole rupees only',
        prefixIcon: const Icon(
          Icons.currency_rupee,
          size: 18,
          color: Color(0xFF1A3C6E),
        ),
      ),
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(9),
      ],
      validator: _validateAmount,
      onChanged: onChanged,
    );
  }

  /// Builds one "other fee" row (type / amount / comment) with a remove
  /// button.
  Widget _buildFeeRow(int index) {
    final row = _feeRows[index];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Fee ${index + 1}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Colors.grey.shade600,
                  ),
                ),
              ),
              IconButton(
                onPressed: () => _removeFeeRow(index),
                tooltip: 'Remove this fee',
                icon: const Icon(
                  Icons.delete_outline,
                  size: 20,
                  color: Colors.red,
                ),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
            ],
          ),
          TextFormField(
            controller: row.typeCtrl,
            decoration: InputDecoration(
              label: const Text('Fee Type'),
              hintText: 'e.g. Hostel, Transport, Caution Money',
            ),
            onChanged: (_) => _syncFeeRows(),
          ),
          const SizedBox(height: 12),
          _amountField(
            row.amountCtrl,
            'Amount',
            onChanged: (_) => _syncFeeRows(),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: row.commentCtrl,
            decoration: InputDecoration(
              label: const Text('Comment'),
              hintText: 'Optional note (e.g. paid, pending…)',
            ),
            maxLines: 2,
            onChanged: (_) => _syncFeeRows(),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: widget.formKey,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const SectionHeader(title: 'Course Details', icon: Icons.menu_book),

          TextFormField(
            decoration: InputDecoration(label: Text('Student ID')),
            controller: _studentIdCtrl,
            validator: (v) =>
                v == null || v.isEmpty ? 'Student ID is required' : null,
            onChanged: (v) => widget.student.studentId = v,
          ),

          FormDropdown(
            label: 'Name of Course',
            // Legacy rows may carry the old 'All' filter value; it is not a
            // course, so the field starts empty and asks for a real one.
            value: widget.student.nameOfCourse == 'All'
                ? ''
                : widget.student.nameOfCourse,
            isRequired: true,
            // 'All' is a list-filter value, never a real course.
            items: listOfCourses.where((c) => c != 'All').toList(),
            validator: (v) =>
                v == null || v.isEmpty ? 'Course is required' : null,
            onChanged: (v) =>
                setState(() => widget.student.nameOfCourse = v ?? ''),
          ),

          FormDropdown(
            label: 'Year of Admission',
            value: widget.student.yearOfAdmission?.toString() ?? '',
            isRequired: true,
            hintText: 'Select an option',
            items: _admissionYears,
            validator: (v) => v == null || v.isEmpty
                ? 'Year of admission is required'
                : null,
            onChanged: (v) => setState(
                () => widget.student.yearOfAdmission = int.tryParse(v ?? '')),
          ),

          TextFormField(
            decoration: InputDecoration(
              label: Text('Placement Details (Ex-students only)'),
              hint: Text('Company, role, year, etc.'),
            ),
            controller: _placementCtrl,
            maxLines: 2,
            onChanged: (v) => widget.student.placementDetails = v,
          ),

          const SectionHeader(
              title: 'Identity Numbers', icon: Icons.badge_outlined),

          Text(
            'Identity numbers are optional: any that are missing (Aadhar for '
            '2016+ admissions, PAN for every student, ABC ID for 2024+ '
            'admissions) are listed as missing-document warnings to fix later.',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade500),
          ),
          const SizedBox(height: 8),

          TextFormField(
            decoration: InputDecoration(
              label: Text('Aadhar Number'),
              hint: Text('XXXX XXXX XXXX'),
            ),
            controller: _aadharCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(12),
              _AadharFormatter(),
            ],
            // Optional field: blank is fine, but a typed value must be a
            // complete 12-digit Aadhar.
            validator: (v) {
              final clean = v?.replaceAll(' ', '') ?? '';
              if (clean.isEmpty) return null;
              if (clean.length != 12) return 'Enter valid 12-digit Aadhar';
              return null;
            },
            onChanged: (v) =>
                widget.student.aadharNumber = v.replaceAll(' ', ''),
          ),

          TextFormField(
            decoration: InputDecoration(
              label: Text('PAN Card Number'),
              hint: Text('ABCDE1234F'),
            ),
            controller: _panCtrl,
            inputFormatters: [
              UpperCaseTextFormatter(),
              LengthLimitingTextInputFormatter(10),
            ],
            // Optional field: blank is fine, but a typed value must be a
            // valid PAN.
            validator: (v) {
              final clean = v?.trim() ?? '';
              if (clean.isEmpty) return null;
              final regex = RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]{1}$');
              if (!regex.hasMatch(clean)) {
                return 'Enter valid PAN (ABCDE1234F)';
              }
              return null;
            },
            onChanged: (v) => widget.student.panCard = v,
          ),

          TextFormField(
            decoration: InputDecoration(
              label: Text('Family ID'),
              hint: Text('Required for Haryana students'),
            ),
            controller: _familyIdCtrl,
            onChanged: (v) => widget.student.familyId = v,
          ),

          TextFormField(
            decoration: InputDecoration(
              label: Text('ABC ID Number'),
              hint: Text('12-digit APAAR ID'),
            ),
            controller: _abcIdCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(12),
            ],
            // Optional field: blank is fine, but a typed value must be a
            // complete 12-digit ABC ID.
            validator: (v) {
              final clean = v?.replaceAll(' ', '') ?? '';
              if (clean.isEmpty) return null;
              if (clean.length != 12) return 'Enter valid 12-digit ABC ID';
              return null;
            },
            onChanged: (v) =>
                widget.student.abcIdNumber = v.replaceAll(' ', ''),
          ),

          const SectionHeader(title: 'Fee Details', icon: Icons.currency_rupee),

          _amountField(
            _fee1Ctrl,
            'Fee – 1st Year',
            onChanged: (v) => widget.student.feeDetails1stYear = v,
          ),
          const SizedBox(height: 16),
          _amountField(
            _fee2Ctrl,
            'Fee – 2nd Year',
            onChanged: (v) => widget.student.feeDetails2ndYear = v,
          ),
          const SizedBox(height: 16),
          _amountField(
            _fee3Ctrl,
            'Fee – 3rd Year',
            onChanged: (v) => widget.student.feeDetails3rdYear = v,
          ),

          const SizedBox(height: 20),
          const Text(
            'Other Fees',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1A3C6E),
            ),
          ),
          const SizedBox(height: 4),
          if (_feeRows.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'No other fees added. Tap "Add Fee" to record extra fee types '
                'such as hostel, transport, etc.',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade500),
              ),
            ),
          for (var i = 0; i < _feeRows.length; i++) ...[
            _buildFeeRow(i),
            const SizedBox(height: 10),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _addFeeRow,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add Fee'),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF1A3C6E),
                side: const BorderSide(color: Color(0xFF1A3C6E)),
              ),
            ),
          ),

          const SizedBox(height: 20),
        ],
      ),
    );
  }
}

class _AadharFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(' ', '');
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i == 4 || i == 8) buffer.write(' ');
      buffer.write(digits[i]);
    }
    return newValue.copyWith(
      text: buffer.toString(),
      selection: TextSelection.collapsed(offset: buffer.length),
    );
  }
}

class UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    return newValue.copyWith(text: newValue.text.toUpperCase());
  }
}
