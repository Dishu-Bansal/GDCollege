/// Non-web fallback: keeps the bridge token in memory only.
String? _token;

String? readBridgeToken() => _token;

void writeBridgeToken(String? token) {
  _token = (token == null || token.isEmpty) ? null : token;
}
