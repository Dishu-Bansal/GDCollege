import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:gd_college/utils/timestamps.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../firebase_options.dart';
import '../providers.dart';
import 'app_session.dart';

/// Resolves the signed-in user's access flags live from Firestore.
///
/// The admin address is hardcoded here and always has full access. Every
/// other account gets a `users/{uid}` document (auto-created with defaults
/// on first login); the admin edits its flags from the Access Management
/// screen and changes stream to signed-in devices live.
class AccessService {
  /// Hardcoded admin emails (compared case-insensitively).
  static const List<String> adminEmails = [
    'dishubansal@lklms.com',
  ];

  static bool isAdminEmail(String? email) =>
      adminEmails.contains((email ?? '').trim().toLowerCase());

  /// App-wide shared access state. Every drawer, gate and card must use
  /// [watchAccessShared] (never a fresh `watchAccess()`) so all screens
  /// resolve the same session — and so the app holds one `users/{uid}`
  /// listener instead of one per widget.
  ///
  /// A plain broadcast stream is NOT enough here: it does not replay, so a
  /// caller subscribing after the single emission (e.g. opening the drawer for
  /// the second time) would wait forever. Each subscriber therefore gets its
  /// own stream that first replays the latest value, then follows live.
  ///
  /// Built with [Stream.multi] rather than `asBroadcastStream`: a broadcast
  /// stream is dead once its last listener cancels, so a widget that keeps a
  /// `Stream` in its (unchanged) widget tree — the side drawer is built once
  /// per screen and re-inflated each time it opens — would subscribe to a
  /// spent stream on the second open and sit on "Loading access…" forever.
  /// [Stream.multi] runs its factory on every listen, so re-listening after a
  /// cancel replays the cached session again.
  ///
  /// The replay is bound to the account signed in at subscribe time: a
  /// session cached from a previous login on this device is only replayed
  /// when its uid still matches the current user. Otherwise the caller goes
  /// straight to the live stream, so a newly signed-in account can never
  /// briefly (or permanently, if its own read stalls) see the previous
  /// account's screens.
  static final StreamController<AppSession?> _sharedController =
      StreamController<AppSession?>.broadcast();
  static AppSession? _latestAccess;
  static bool _hasLatestAccess = false;
  static bool _sharedStarted = false;

  /// The most recently resolved session, if any.
  ///
  /// Widgets can use it as `StreamBuilder.initialData` to paint their first
  /// frame with the known flags instead of a spinner. It is NOT a substitute
  /// for the uid guard: [currentAppSession] still discards a session that
  /// belongs to another account.
  static AppSession? get cachedSession =>
      _hasLatestAccess ? _latestAccess : null;

  static void _ensureSharedStarted() {
    if (_sharedStarted) return;
    _sharedStarted = true;
    AccessService().watchAccess().listen(
      (s) {
        _latestAccess = s;
        _hasLatestAccess = true;
        if (!_sharedController.isClosed) _sharedController.add(s);
      },
      onError: (Object e) {
        if (!_sharedController.isClosed) _sharedController.addError(e);
      },
    );
  }

  static Stream<AppSession?> watchAccessShared() {
    _ensureSharedStarted();
    return Stream.multi((controller) {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (_hasLatestAccess && uid != null && _latestAccess?.uid == uid) {
        controller.add(_latestAccess);
      }
      final live = _sharedController.stream.listen(
        controller.add,
        onError: controller.addError,
      );
      // A cancelled subscriber must not leave a listener on the shared
      // controller behind (drawer open/close cycles, route transitions).
      controller.onCancel = () => live.cancel();
    });
  }

  final FirebaseFirestore _db = db;
  static const _collection = 'users';

  /// Defaults for brand-new accounts: every module allowed.
  static const bool _defaultStudents = true;
  static const bool _defaultStudentDocs = true;
  static const bool _defaultStaff = true;
  static const bool _defaultStock = true;
  static const bool _defaultBills = true;
  static const bool _defaultVisitors = true;

  /// Leads are admin-only by default: only dishubansal@lklms.com sees them
  /// unless the admin explicitly grants access.
  static const bool _defaultLeads = false;

  /// Fees is a new module: locked down until the admin grants it, so an
  /// unprovisioned login can never see every screen.
  static const bool _defaultFees = false;

  /// Fees amounts stay visible unless the admin hides them (existing staff
  /// keep their numbers; only the fees page itself is opt-in).
  static const bool _defaultFeesDetails = true;

  /// Live access state for the signed-in user (null when signed out).
  ///
  /// Implemented as a *switching* stream: every auth-state change cancels the
  /// previous account's `users/{uid}` listener before starting the next one.
  ///
  /// NOTE: this must not be built with `Stream.asyncExpand` — that operator
  /// pauses the auth stream until the converted stream completes, and a
  /// Firestore `snapshots()` listener never completes. Doing so kept the app
  /// pinned to the first account signed in on a device, so after logout +
  /// login the new account never resolved its own flags (the UI then failed
  /// open because no session was available).
  Stream<AppSession?> watchAccess() {
    final controller = StreamController<AppSession?>();
    StreamSubscription<User?>? authSub;
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? accessSub;
    var cancelled = false;

    void emit(AppSession? session) {
      if (!cancelled) controller.add(session);
    }

    Future<AppSession> resolve(
      String uid,
      String email,
      DocumentSnapshot<Map<String, dynamic>> doc,
    ) async {
      if (doc.exists) {
        final d = doc.data()!;
        return AppSession(
          uid: uid,
          email: email,
          isAdmin: false,
          canAccessStudents: d['canAccessStudents'] ?? _defaultStudents,
          canAccessStudentDocs:
              d['canAccessStudentDocs'] ?? _defaultStudentDocs,
          canAccessStaff: d['canAccessStaff'] ?? _defaultStaff,
          canAccessStock: d['canAccessStock'] ?? _defaultStock,
          canAccessBills: d['canAccessBills'] ?? _defaultBills,
          canAccessVisitors: d['canAccessVisitors'] ?? _defaultVisitors,
          canAccessLeads: d['canAccessLeads'] ?? _defaultLeads,
          canAccessFees: d['canAccessFees'] ?? _defaultFees,
          canAccessFeesDetails:
              d['canAccessFeesDetails'] ?? _defaultFeesDetails,
        );
      }

      // First login: inherit flags from a pre-provisioned doc for this
      // email (created by the admin's one-time helper) when one exists,
      // otherwise fall back to the defaults, then write the uid doc.
      var students = _defaultStudents;
      var studentDocs = _defaultStudentDocs;
      var staff = _defaultStaff;
      var stock = _defaultStock;
      var bills = _defaultBills;
      var visitors = _defaultVisitors;
      var leads = _defaultLeads;
      var fees = _defaultFees;
      var feesDetails = _defaultFeesDetails;
      String? seedDocId;
      final seed = await _db
          .collection(_collection)
          .where('email', isEqualTo: email)
          .limit(1)
          .get();
      if (seed.docs.isNotEmpty) {
        final s = seed.docs.first.data();
        students = s['canAccessStudents'] as bool? ?? students;
        studentDocs = s['canAccessStudentDocs'] as bool? ?? studentDocs;
        staff = s['canAccessStaff'] as bool? ?? staff;
        stock = s['canAccessStock'] as bool? ?? stock;
        bills = s['canAccessBills'] as bool? ?? bills;
        visitors = s['canAccessVisitors'] as bool? ?? visitors;
        leads = s['canAccessLeads'] as bool? ?? leads;
        fees = s['canAccessFees'] as bool? ?? fees;
        feesDetails = s['canAccessFeesDetails'] as bool? ?? feesDetails;
        seedDocId = seed.docs.first.id;
      }
      await _db.collection(_collection).doc(uid).set({
        'email': email,
        'canAccessStudents': students,
        'canAccessStudentDocs': studentDocs,
        'canAccessStaff': staff,
        'canAccessStock': stock,
        'canAccessBills': bills,
        'canAccessVisitors': visitors,
        'canAccessLeads': leads,
        'canAccessFees': fees,
        'canAccessFeesDetails': feesDetails,
        // Server-authored audit stamps (rule: never trust the device clock).
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': email,
      });
      // The uid doc is now the source of truth; drop the consumed
      // pre-provisioned doc so each account appears once.
      if (seedDocId != null && seedDocId != uid) {
        await _db.collection(_collection).doc(seedDocId).delete();
      }
      return AppSession(
        uid: uid,
        email: email,
        isAdmin: false,
        canAccessStudents: students,
        canAccessStudentDocs: studentDocs,
        canAccessStaff: staff,
        canAccessStock: stock,
        canAccessBills: bills,
        canAccessVisitors: visitors,
        canAccessLeads: leads,
        canAccessFees: fees,
        canAccessFeesDetails: feesDetails,
      );
    }

    void switchTo(User? user) {
      // Cancel the previous account's live listener before subscribing to
      // the new one — a stale listener must never deliver another user's
      // flags.
      accessSub?.cancel();
      accessSub = null;
      if (user == null) {
        emit(null);
        return;
      }
      final uid = user.uid;
      final email = (user.email ?? '').trim().toLowerCase();
      if (isAdminEmail(email)) {
        emit(_adminSession(uid, email));
        return;
      }
      accessSub = _db
          .collection(_collection)
          .doc(uid)
          .snapshots()
          .listen((doc) async {
        // Drop events from an account that has since been replaced.
        if (FirebaseAuth.instance.currentUser?.uid != uid) return;
        try {
          final session = await resolve(uid, email, doc);
          if (FirebaseAuth.instance.currentUser?.uid != uid) return;
          emit(session);
        } catch (e) {
          debugPrint('Access resolution failed for $email: $e');
          // Fail closed: a provisioning failure must never grant access.
          if (FirebaseAuth.instance.currentUser?.uid == uid) {
            emit(_lockedSession(uid, email));
          }
        }
      }, onError: (Object e, StackTrace st) {
        // Fail closed on a failed access read too.
        debugPrint('Access read failed for $email: $e');
        if (FirebaseAuth.instance.currentUser?.uid == uid) {
          emit(_lockedSession(uid, email));
        }
      });
    }

    authSub = FirebaseAuth.instance.authStateChanges().listen(
      switchTo,
      onError: (Object e, StackTrace st) {
        if (!cancelled) controller.addError(e, st);
      },
    );

    controller.onCancel = () async {
      cancelled = true;
      final a = authSub;
      final s = accessSub;
      authSub = null;
      accessSub = null;
      await a?.cancel();
      await s?.cancel();
    };

    return controller.stream;
  }

  static AppSession _adminSession(String uid, String email) => AppSession(
        uid: uid,
        email: email,
        isAdmin: true,
        canAccessStudents: true,
        canAccessStudentDocs: true,
        canAccessStaff: true,
        canAccessStock: true,
        canAccessBills: true,
        canAccessVisitors: true,
        canAccessLeads: true,
        canAccessFees: true,
        canAccessFeesDetails: true,
      );

  static AppSession _lockedSession(String uid, String email) => AppSession(
        uid: uid,
        email: email,
        isAdmin: false,
        canAccessStudents: false,
        canAccessStudentDocs: false,
        canAccessStaff: false,
        canAccessStock: false,
        canAccessBills: false,
        canAccessVisitors: false,
        canAccessLeads: false,
        canAccessFees: false,
        canAccessFeesDetails: false,
      );

  /// All accounts for the admin dropdown, ordered by email.
  Stream<List<AppUser>> watchUsers() {
    return _db
        .collection(_collection)
        .orderBy('email')
        .snapshots()
        .map((snap) =>
            snap.docs.map((d) => AppUser.fromDoc(d.id, d.data())).toList());
  }

  /// Persists the access flags for one account (admin only by policy).
  Future<void> updatePermissions({
    required String uid,
    required bool students,
    required bool studentDocs,
    required bool staff,
    required bool stock,
    required bool bills,
    required bool visitors,
    required bool leads,
    required bool fees,
    required bool feesDetails,
  }) {
    final by = FirebaseAuth.instance.currentUser?.email ?? '';
    return _db.collection(_collection).doc(uid).update({
      'canAccessStudents': students,
      'canAccessStudentDocs': studentDocs,
      'canAccessStaff': staff,
      'canAccessStock': stock,
      'canAccessBills': bills,
      'canAccessVisitors': visitors,
      'canAccessLeads': leads,
      'canAccessFees': fees,
      'canAccessFeesDetails': feesDetails,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': by,
    });
  }

  /// Creates a new email/password login for a staff member (admin only by
  /// policy) and returns its access row. The account is created through a
  /// secondary Firebase app so the admin stays signed in. Flags pre-set
  /// for this email via the seed helper are inherited, otherwise the
  /// defaults apply.
  Future<AppUser> createAccount({
    required String email,
    required String password,
  }) async {
    final normalized = email.trim().toLowerCase();
    FirebaseApp secondary;
    try {
      secondary = Firebase.app('account-creator');
    } on FirebaseException {
      secondary = await Firebase.initializeApp(
        name: 'account-creator',
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
    final secondaryAuth = FirebaseAuth.instanceFor(app: secondary);
    try {
      final cred = await secondaryAuth.createUserWithEmailAndPassword(
        email: normalized,
        password: password,
      );
      final uid = cred.user!.uid;
      var students = _defaultStudents;
      var studentDocs = _defaultStudentDocs;
      var staff = _defaultStaff;
      var stock = _defaultStock;
      var bills = _defaultBills;
      var visitors = _defaultVisitors;
      var leads = _defaultLeads;
      var fees = _defaultFees;
      var feesDetails = _defaultFeesDetails;
      String? seedDocId;
      final seed = await _db
          .collection(_collection)
          .where('email', isEqualTo: normalized)
          .limit(1)
          .get();
      if (seed.docs.isNotEmpty && seed.docs.first.id != uid) {
        final s = seed.docs.first.data();
        students = s['canAccessStudents'] as bool? ?? students;
        studentDocs = s['canAccessStudentDocs'] as bool? ?? studentDocs;
        staff = s['canAccessStaff'] as bool? ?? staff;
        stock = s['canAccessStock'] as bool? ?? stock;
        bills = s['canAccessBills'] as bool? ?? bills;
        visitors = s['canAccessVisitors'] as bool? ?? visitors;
        leads = s['canAccessLeads'] as bool? ?? leads;
        fees = s['canAccessFees'] as bool? ?? fees;
        feesDetails = s['canAccessFeesDetails'] as bool? ?? feesDetails;
        seedDocId = seed.docs.first.id;
      }
      await _db.collection(_collection).doc(uid).set({
        'email': normalized,
        'canAccessStudents': students,
        'canAccessStudentDocs': studentDocs,
        'canAccessStaff': staff,
        'canAccessStock': stock,
        'canAccessBills': bills,
        'canAccessVisitors': visitors,
        'canAccessLeads': leads,
        'canAccessFees': fees,
        'canAccessFeesDetails': feesDetails,
        // Server-authored audit stamps (rule: never trust the device clock).
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': FirebaseAuth.instance.currentUser?.email ?? '',
      });
      if (seedDocId != null) {
        await _db.collection(_collection).doc(seedDocId).delete();
      }
      return AppUser(
        uid: uid,
        email: normalized,
        canAccessStudents: students,
        canAccessStudentDocs: studentDocs,
        canAccessStaff: staff,
        canAccessStock: stock,
        canAccessBills: bills,
        canAccessVisitors: visitors,
        canAccessLeads: leads,
        canAccessFees: fees,
        canAccessFeesDetails: feesDetails,
      );
    } finally {
      await secondaryAuth.signOut();
    }
  }

  /// One-time backfill: converts legacy ISO-8601 STRING `createdAt` /
  /// `updatedAt` values in the `users` collection into native Firestore
  /// [Timestamp]s, preserving the exact instant.
  ///
  /// Reads in 500-doc batches (ordered by document id) and returns a count
  /// map, e.g. `{usersScanned: 120, usersUpdated: 40, fieldsConverted: 80}`.
  /// Documents whose fields are already native Timestamps (or absent) are
  /// left untouched. The `userSessions` collection is already
  /// native-Timestamp-only, so it is intentionally not covered here.
  ///
  /// Not wired to any UI; run once from a console/script.
  Future<Map<String, int>> backfillTimestampsToNative() async {
    const fields = <String>['createdAt', 'updatedAt'];
    var scanned = 0;
    var updatedDocs = 0;
    var fieldsConverted = 0;
    DocumentSnapshot<Map<String, dynamic>>? cursor;
    while (true) {
      var query = _db
          .collection(_collection)
          .orderBy(FieldPath.documentId)
          .limit(500);
      if (cursor != null) query = query.startAfterDocument(cursor);
      final page = await query.get();
      if (page.docs.isEmpty) break;
      final batch = _db.batch();
      var pageDirty = 0;
      for (final doc in page.docs) {
        scanned++;
        final data = doc.data();
        final updates = <String, Object?>{};
        for (final f in fields) {
          final v = data[f];
          if (v is String) {
            final parsed = parseTimestamp(v);
            if (parsed != null) {
              updates[f] = Timestamp.fromDate(parsed);
              fieldsConverted++;
            }
          }
        }
        if (updates.isNotEmpty) {
          batch.update(doc.reference, updates);
          updatedDocs++;
          pageDirty++;
        }
      }
      if (pageDirty > 0) await batch.commit();
      if (page.docs.length < 500) break;
      cursor = page.docs.last;
    }
    return {
      'usersScanned': scanned,
      'usersUpdated': updatedDocs,
      'fieldsConverted': fieldsConverted,
    };
  }
}
