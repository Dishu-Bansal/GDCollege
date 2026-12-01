import 'package:cloud_firestore/cloud_firestore.dart';

// ── Firestore date/time conventions ──────────────────────────────────────────
//
// The app stores two different things, and they are written differently:
//
//   * An *instant* (createdAt, updatedAt, log times, visit times, …) is stored
//     as a native Firestore [Timestamp]. Writes use `FieldValue.serverTimestamp()`
//     when the value means "now" (the server clock is authoritative), and
//     [toNativeTimestamp] when the value is chosen by a user (a backdated
//     check-in, a picked payment day, …).
//   * A *calendar date* (date of birth, joining date, bill date, …) is stored
//     as a `yyyy-MM-dd` string via [dateToWire]. A date has no timezone, so
//     giving it an instant (and thus a zone) is wrong.
//
// Reads go through [parseTimestamp] / [parseDate], which accept every shape
// the collections have accumulated:
//
//   * native [Timestamp] values (current),
//   * legacy UTC ISO-8601 strings ending in `Z` (written by the interim build),
//   * legacy naive local wall-clock strings (old builds, no zone at all).
//
// [parseStoredInstant] is the deterministic variant used by the maintenance
// tooling and the analytics windows: it reads legacy *zone-less* strings as
// IST wall-clock time (the zone every historic write happened in) instead of
// the zone of whatever device happens to run the code, so a conversion or a
// day-window calculation does not depend on the operator's machine.

/// Converts a stored instant into local time for display.
///
/// Accepts Firestore [Timestamp]s, [DateTime]s and ISO-8601 [String]s. A
/// legacy string without a zone is interpreted as local wall-clock time, which
/// is what those records meant when they were written.
DateTime? parseTimestamp(Object? value) {
  if (value == null) return null;
  if (value is Timestamp) return value.toDate().toLocal();
  if (value is DateTime) return value.toLocal();
  final text = value.toString().trim();
  if (text.isEmpty || text == 'null') return null;
  return DateTime.tryParse(text)?.toLocal();
}

/// Serialises an instant as a native Firestore [Timestamp].
///
/// `null` stays `null` (the field is simply absent). Use this for user-chosen
/// instants; for "now" prefer `FieldValue.serverTimestamp()`.
Timestamp? toNativeTimestamp(DateTime? value) =>
    value == null ? null : Timestamp.fromDate(value);

/// Serialises a calendar date as `yyyy-MM-dd`.
String? dateToWire(DateTime? value) {
  if (value == null) return null;
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  return '${value.year.toString().padLeft(4, '0')}-$month-$day';
}

/// Converts a stored calendar date into local time at midnight.
///
/// Accepts `yyyy-MM-dd` (current format), legacy full ISO strings with a time
/// component, [Timestamp]s and [DateTime]s. The time of day is dropped: a
/// calendar date carries no timezone, so only the date is meaningful.
DateTime? parseDate(Object? value) {
  final parsed = parseTimestamp(value);
  if (parsed == null) return null;
  return DateTime(parsed.year, parsed.month, parsed.day);
}

/// IST offset used to interpret legacy zone-less wall-clock strings.
const Duration kLegacyIstOffset = Duration(hours: 5, minutes: 30);

/// Reads a stored value as an absolute instant, independently of the device.
///
/// - [Timestamp] / [DateTime] are already absolute.
/// - A string carrying `Z` or an explicit `±hh:mm` offset is absolute.
/// - A zone-less legacy string is read as **IST wall-clock time**, because
///   every historic write happened on a machine set to IST (the few known
///   exceptions — a device that wrote with a UTC+4 zone — are not
///   recoverable from the string and are left as IST).
///
/// Returns `null` when [value] is missing or not a parsable timestamp.
DateTime? parseStoredInstant(Object? value) {
  if (value == null) return null;
  if (value is Timestamp) return value.toDate().toUtc();
  if (value is DateTime) return value.toUtc();
  final text = value.toString().trim();
  if (text.isEmpty || text == 'null') return null;
  final hasZone =
      text.endsWith('Z') || RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(text);
  final parsed = DateTime.tryParse(text);
  if (parsed == null) return null;
  if (hasZone) return parsed.toUtc();
  // Zone-less: wall clock in IST.
  return DateTime.utc(parsed.year, parsed.month, parsed.day, parsed.hour,
          parsed.minute, parsed.second, parsed.millisecond, parsed.microsecond)
      .subtract(kLegacyIstOffset);
}

/// True when [value] is a string that encodes an instant (i.e. a value the
/// native-timestamp conversion would rewrite). Date-only (`yyyy-MM-dd`) and
/// already-native values return false.
bool isLegacyInstantString(Object? value) {
  if (value is! String) return false;
  final text = value.trim();
  if (text.isEmpty) return false;
  // A pure calendar date has no time component and is left as a date.
  if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) return false;
  return parseStoredInstant(text) != null;
}

/// Formats a date for display as `dd/MM/yyyy` (the app's date convention).
String formatDay(DateTime? value) {
  if (value == null) return '';
  final day = value.day.toString().padLeft(2, '0');
  final month = value.month.toString().padLeft(2, '0');
  return '$day/$month/${value.year}';
}
