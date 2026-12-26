// Persistence for the attendance bridge token.
//
// Web: localStorage (the token is opaque, wraps the user's portal
// credentials — treat as a password, never log it, never put it in a URL).
// Other platforms: in-memory only (kept for analyzer/tests; the app ships
// for web).
export 'token_storage_stub.dart'
    if (dart.library.js_interop) 'token_storage_web.dart';
