import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/session_service.dart';
import 'home_screen.dart';
import 'login_screen.dart';

/// Restores the persisted Firebase Auth session on startup.
///
/// Firebase Auth already keeps the user signed in across page reloads (web
/// IndexedDB persistence), but nothing used to look at it: the app always
/// rendered the login page, so every refresh *felt* like a logout. This gate
/// waits for auth to settle, opens a resumed tracking session and goes
/// straight to [HomeScreen] when a user is signed in; [LoginPage] otherwise.
///
/// No access state is cached here: access still resolves live from the
/// `users/{uid}` stream (`AccessService.watchAccessShared`), so a different
/// account signing in on the same device never inherits the previous
/// account's flags.
class SessionGate extends StatefulWidget {
  const SessionGate({super.key});

  @override
  State<SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<SessionGate> {
  /// Resolves once to the screen to show.
  late final Future<Widget> _start = _resolve();

  Future<Widget> _resolve() async {
    final user = await _restoredUser();
    if (user == null) return const LoginPage();
    // Same path the app already uses when a backgrounded tab comes back:
    // close any stale segment and arm the inactivity timeout again.
    await SessionService.instance.startSession(resumed: true);
    return const HomeScreen();
  }

  /// The persisted user, if any.
  ///
  /// On web the auth library restores the session from IndexedDB a beat after
  /// the first `authStateChanges` event (that first event is `null` while it
  /// loads), so wait briefly for a signed-in event instead of trusting the
  /// first frame. A signed-out user costs at most the grace period.
  static Future<User?> _restoredUser() async {
    final auth = FirebaseAuth.instance;
    if (auth.currentUser != null) return auth.currentUser;
    try {
      return await auth
          .authStateChanges()
          .firstWhere((u) => u != null)
          .timeout(const Duration(seconds: 3));
    } on TimeoutException {
      return auth.currentUser;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Widget>(
      future: _start,
      builder: (context, snap) {
        final screen = snap.data;
        if (screen != null) return screen;
        // A failed restore must never crash the app or trap the user on a
        // spinner: fall back to the login form.
        if (snap.hasError) return const LoginPage();
        return const Scaffold(
          backgroundColor: Color(0xFFF4F6FA),
          body: Center(child: CircularProgressIndicator()),
        );
      },
    );
  }
}
