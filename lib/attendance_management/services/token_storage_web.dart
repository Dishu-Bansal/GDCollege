import 'package:web/web.dart' as web;

/// Web storage key. The token is opaque and wraps the user's portal
/// credentials: it is stored so a reload stays signed in, never logged.
const String _key = 'lklms_bridge_token';

String? readBridgeToken() {
  final value = web.window.localStorage.getItem(_key);
  return (value == null || value.isEmpty) ? null : value;
}

void writeBridgeToken(String? token) {
  if (token == null || token.isEmpty) {
    web.window.localStorage.removeItem(_key);
  } else {
    web.window.localStorage.setItem(_key, token);
  }
}
