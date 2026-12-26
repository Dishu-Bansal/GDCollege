import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/attendance_models.dart';
import 'token_storage.dart';

/// Client for the LKLMS attendance bridge (`bridge.lklms.com`).
///
/// The bridge fronts the existing PHP admin portal and republishes its
/// attendance export as read-only JSON — there are no write endpoints, so
/// nothing here creates or edits attendance.
///
/// **Only `bridge.lklms.com` is ever called.** The portal's own API origin
/// belongs to the mobile app; calling its login endpoint would overwrite the
/// phone's auth token and log the mobile user out. This client never talks
/// to it — every request goes to the bridge.
///
/// The bearer token is opaque and wraps the user's portal credentials: it is
/// never parsed, logged or placed in a URL, and lives in localStorage so a
/// page reload stays signed in.
class BridgeClient {
  static const String baseUrl = 'https://bridge.lklms.com';

  /// Maximum range the bridge accepts per request.
  static const int maxRangeDays = 92;

  final http.Client _http;
  String? _token;

  BridgeClient({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  String? get token => _token;

  bool get isSignedIn => (_token ?? '').isNotEmpty;

  /// Loads the persisted token (web) so reloads and re-opens stay signed in.
  void restoreToken() {
    final stored = readBridgeToken();
    _token = (stored != null && stored.isNotEmpty) ? stored : null;
  }

  /// Forgets the token locally (the bridge has no logout endpoint).
  void logout() => _setToken(null);

  void _setToken(String? token) {
    _token = (token != null && token.isNotEmpty) ? token : null;
    writeBridgeToken(_token);
  }

  /// Signs in with portal **admin** credentials (the bridge rejects staff
  /// accounts with `403 not_authorised`).
  Future<void> login(String email, String password) async {
    final json = await _send(
      'POST',
      '/login',
      auth: false,
      body: {'email': email.trim(), 'password': password},
    );
    final token = (json['token'] ?? '').toString();
    if (token.isEmpty) {
      throw const BridgeException(
          500, 'bridge_error', 'The attendance service returned no token.');
    }
    _setToken(token);
  }

  /// Roster only (no attendance rows).
  Future<AttendanceResult> staff({String? start, String? end}) async {
    final safeEnd = clampToTodayIst(end ?? istTodayString());
    final safeStart = clampStart(safeEnd, safeEnd);
    final json = await _send(
      'GET',
      '/staff',
      auth: true,
      query: {
        'start': start == null ? safeStart : clampStart(start, safeEnd),
        'end': safeEnd,
      },
    );
    return AttendanceResult.fromJson(json);
  }

  /// Attendance rows for an inclusive `start`..`end` range
  /// (`YYYY-MM-DD`), optionally for one staff member.
  ///
  /// Enforces the bridge's two rules before anything leaves the device:
  /// `end` is clamped to today in **IST** (the portal would otherwise
  /// synthesise `absent` rows for dates that have not happened yet) and the
  /// range is kept within [maxRangeDays].
  Future<AttendanceResult> attendance({
    required String start,
    required String end,
    int? staffId,
  }) async {
    final safeEnd = clampToTodayIst(end);
    final safeStart = clampStart(start, safeEnd);
    final json = await _send(
      'GET',
      '/attendance',
      auth: true,
      query: {
        'start': safeStart,
        'end': safeEnd,
        if (staffId != null) 'staff_id': '$staffId',
      },
    );
    return AttendanceResult.fromJson(json);
  }

  /// Unauthenticated system status (optional health line).
  Future<Map<String, dynamic>> health() =>
      _send('GET', '/health', auth: false);

  // ── Requests ────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    required bool auth,
    Map<String, String>? query,
    Map<String, dynamic>? body,
  }) async {
    final uri = Uri.parse('$baseUrl$path')
        .replace(queryParameters: (query == null || query.isEmpty) ? null : query);
    final headers = <String, String>{'Accept': 'application/json'};
    if (body != null) headers['Content-Type'] = 'application/json';
    if (auth) {
      final token = _token;
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    }

    http.Response response;
    try {
      response = method == 'POST'
          ? await _http.post(uri, headers: headers, body: jsonEncode(body ?? const {}))
          : await _http.get(uri, headers: headers);
    } catch (_) {
      throw const BridgeException(0, 'network_error',
          'Could not reach the attendance service. Check the connection and try again.');
    }

    var json = const <String, dynamic>{};
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {
      // Non-JSON body (proxy error page etc.) — reported as a bridge error.
    }

    if (response.statusCode == 200 && json['ok'] == true) return json;

    final rawCode = (json['error'] ?? '').toString().trim();
    final code = rawCode.isEmpty ? 'bridge_error' : rawCode;
    // 401 means the (8 h) token is expired or rejected: drop it so the UI
    // can return to the login screen.
    if (response.statusCode == 401) _setToken(null);
    throw BridgeException(
        response.statusCode, code, bridgeErrorMessage(response.statusCode, code));
  }
}

/// Shared app-wide client (one token per app instance).
final BridgeClient bridgeClient = BridgeClient();

// ── IST dates ───────────────────────────────────────────────────────────────
// IST is UTC+5:30 with no DST, so a fixed shift is exact. The device's local
// timezone is never used: the bridge and the portal both work in IST.

/// Formats a calendar date as `YYYY-MM-DD` (no timezone conversion — the
/// date components are used as given).
String isoDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// Today's date in IST as `YYYY-MM-DD`.
String istTodayString() =>
    isoDate(DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)));

/// Never request a date after today (IST): the portal would fabricate
/// `absent` rows for future days.
String clampToTodayIst(String end) {
  final today = istTodayString();
  return end.compareTo(today) > 0 ? today : end;
}

/// Keeps `start..end` a valid, at-most-92-day range anchored at [end].
String clampStart(String start, String end) {
  var safeStart = start.compareTo(end) > 0 ? end : start;
  final startDate = DateTime.tryParse(safeStart);
  final endDate = DateTime.tryParse(end);
  if (startDate != null && endDate != null) {
    // Inclusive day count = difference + 1.
    if (endDate.difference(startDate).inDays + 1 > BridgeClient.maxRangeDays) {
      safeStart = isoDate(endDate.subtract(const Duration(days: 91)));
    }
  }
  return safeStart;
}

/// Human-readable message for a bridge error code.
String bridgeErrorMessage(int status, String code) {
  switch (code) {
    case 'network_error':
      return 'Could not reach the attendance service. Check the connection and try again.';
    case 'email_and_password_required':
      return 'Enter both email and password.';
    case 'invalid_credentials':
      return 'Wrong email or password.';
    case 'not_authorised':
      return "This account isn't an admin — access denied.";
    case 'unauthorised':
    case 'portal_session_rejected':
      return 'Your attendance session expired — sign in again.';
    case 'portal_refused':
      return 'Attendance data is temporarily unavailable — try again.';
    case 'origin_not_allowed':
      return 'This app origin is not allowed to use the attendance service.';
    case 'bad_date':
      return 'Invalid date requested.';
    case 'start_after_end':
      return 'Start date is after the end date.';
    case 'range_too_wide':
      return 'Date range too wide.';
    case 'bad_staff_id':
      return 'Invalid staff member.';
    case 'bridge_error':
      return 'The attendance service reported an error — try again.';
    default:
      return status >= 500
          ? 'The attendance service is unavailable — try again.'
          : 'Request failed (${code.isEmpty ? 'HTTP $status' : code}).';
  }
}
