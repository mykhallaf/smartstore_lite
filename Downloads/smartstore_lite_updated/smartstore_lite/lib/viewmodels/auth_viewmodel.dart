import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import '../core/errors/app_exceptions.dart';
import '../data/datasources/local/database_helper.dart';
import '../data/models/user_model.dart';
import '../services/offline_credential_store.dart';

class AuthViewModel extends ChangeNotifier {
  static const _networkTimeout = Duration(seconds: 15);

  final DatabaseHelper _dbHelper;
  final OfflineCredentialStore _credentialStore;
  final Connectivity _connectivity;

  /// False when Firebase.initializeApp() failed (e.g. missing
  /// google-services.json). Auth then runs in offline-only mode.
  final bool _firebaseReady;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  AppUser? _currentUser;
  bool _isLoading = false;
  bool _isRestoring = true;
  bool _isOfflineSession = false;
  String? _errorMessage;

  AuthViewModel(
    this._dbHelper, {
    required bool firebaseReady,
    OfflineCredentialStore? credentialStore,
    Connectivity? connectivity,
  })  : _firebaseReady = firebaseReady,
        _credentialStore = credentialStore ?? OfflineCredentialStore(),
        _connectivity = connectivity ?? Connectivity() {
    _connectivitySub = _connectivity.onConnectivityChanged.listen((results) {
      if (_hasNetwork(results)) refreshProfile();
    });
  }

  AppUser? get currentUser => _currentUser;
  bool get isLoading => _isLoading;
  bool get isRestoring => _isRestoring;
  String? get errorMessage => _errorMessage;
  bool get isAuthenticated => _currentUser != null;
  bool get isManager => _currentUser?.isManager ?? false;

  /// True when signed in from the local cache without a Firebase session.
  /// The role can't be refreshed from Firestore until the next online sign-in.
  bool get isOfflineSession => _isOfflineSession;

  FirebaseAuth? get _auth => _firebaseReady ? FirebaseAuth.instance : null;

  CollectionReference<Map<String, dynamic>> get _usersCollection =>
      FirebaseFirestore.instance.collection('users');

  /// Throws [PermissionDeniedException] unless the current user is a manager.
  /// Call from ViewModel/service methods so the rule isn't UI-only.
  void requireManager() {
    if (!isManager) throw const PermissionDeniedException();
  }

  void clearError() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    notifyListeners();
  }

  Future<void> restoreSession() async {
    _isRestoring = true;
    notifyListeners();

    try {
      final firebaseUser = _auth?.currentUser;
      final uid = firebaseUser?.uid ?? await _credentialStore.readActiveUid();

      if (uid != null) {
        final cached = await _dbHelper.getUserByUid(uid);
        if (cached != null) {
          final offlineOnly = firebaseUser == null;
          if (!offlineOnly || await _credentialStore.isUsable(cached.email)) {
            _currentUser = cached;
            _isOfflineSession = offlineOnly;
          } else {
            await _credentialStore.clearActiveUid();
          }
        } else if (firebaseUser != null && await _isOnline()) {
          final profile = await _fetchOrCreateProfile(firebaseUser);
          await _persistSession(profile);
        }
      }
    } catch (e) {
      debugPrint('Session restore failed: ${e.runtimeType}');
    } finally {
      _isRestoring = false;
      notifyListeners();
    }

    if (isAuthenticated) unawaited(refreshProfile());
  }

  Future<bool> signIn(String email, String password) async {
    final normalizedEmail = email.trim().toLowerCase();
    _begin();

    try {
      if (_firebaseReady && await _isOnline()) {
        try {
          final credential = await _auth!
              .signInWithEmailAndPassword(
                email: normalizedEmail,
                password: password,
              )
              .timeout(_networkTimeout);
          final profile = await _fetchOrCreateProfile(credential.user!);
          await _persistSession(profile, email: normalizedEmail, password: password);
          return true;
        } on FirebaseAuthException catch (e) {
          if (e.code != 'network-request-failed') {
            if (e.code == 'user-disabled' || e.code == 'user-not-found') {
              await _credentialStore.remove(normalizedEmail);
            }
            _errorMessage = mapAuthError(e.code);
            return false;
          }
          // No real connectivity despite a network interface: fall back.
        } on TimeoutException {
          // Treat a hung request like being offline.
        }
      }

      return await _signInOffline(normalizedEmail, password);
    } on FirebaseException catch (e) {
      _errorMessage = _mapFirestoreError(e.code);
      return false;
    } catch (_) {
      _errorMessage = 'Something went wrong while signing in. Please try again.';
      return false;
    } finally {
      _end();
    }
  }

  Future<bool> register({
    required String name,
    required String email,
    required String password,
    required UserRole role,
  }) async {
    final normalizedEmail = email.trim().toLowerCase();
    _begin();

    try {
      if (!_firebaseReady) {
        _errorMessage = _firebaseMissingMessage;
        return false;
      }
      if (!await _isOnline()) {
        _errorMessage = 'Creating an account requires an internet connection.';
        return false;
      }

      final credential = await _auth!
          .createUserWithEmailAndPassword(
            email: normalizedEmail,
            password: password,
          )
          .timeout(_networkTimeout);
      final user = credential.user!;

      final profile = AppUser(
        uid: user.uid,
        email: normalizedEmail,
        name: name.trim(),
        role: role,
      );

      try {
        await _usersCollection.doc(user.uid).set({
          'name': profile.name,
          'email': profile.email,
          'role': profile.role.name,
          'defaultLocationId': profile.defaultLocationId,
          'createdAt': FieldValue.serverTimestamp(),
        }).timeout(_networkTimeout);
      } catch (_) {
        // Without a profile doc the role would be lost; roll back the account
        // so the user can retry cleanly.
        await user.delete().catchError((_) {});
        rethrow;
      }

      await user.updateDisplayName(profile.name).catchError((_) {});
      await _persistSession(profile, email: normalizedEmail, password: password);
      return true;
    } on FirebaseAuthException catch (e) {
      _errorMessage = mapAuthError(e.code);
      return false;
    } on FirebaseException catch (e) {
      _errorMessage = _mapFirestoreError(e.code);
      return false;
    } on TimeoutException {
      _errorMessage = mapAuthError('network-request-failed');
      return false;
    } catch (_) {
      _errorMessage = 'Could not create the account. Please try again.';
      return false;
    } finally {
      _end();
    }
  }

  Future<bool> sendPasswordReset(String email) async {
    _begin();
    try {
      if (!_firebaseReady) {
        _errorMessage = _firebaseMissingMessage;
        return false;
      }
      if (!await _isOnline()) {
        _errorMessage = 'Sending a reset link requires an internet connection.';
        return false;
      }
      await _auth!
          .sendPasswordResetEmail(email: email.trim().toLowerCase())
          .timeout(_networkTimeout);
      return true;
    } on FirebaseAuthException catch (e) {
      _errorMessage = mapAuthError(e.code);
      return false;
    } on TimeoutException {
      _errorMessage = mapAuthError('network-request-failed');
      return false;
    } finally {
      _end();
    }
  }

  /// Changes the current user's preferred location for incoming-transfer
  /// notifications. The update is stored locally and queued for Firestore.
  Future<void> setDefaultLocationId(String? locationId) async {
    final user = _currentUser;
    if (user == null) throw const PermissionDeniedException();

    final updated = user.copyWith(
      defaultLocationId: locationId,
      clearDefaultLocationId: locationId == null,
    );
    await _dbHelper.setUserDefaultLocationOffline(user, locationId);
    _currentUser = updated;
    notifyListeners();
  }

  /// Ends the Firebase session and the local active session.
  ///
  /// Kept on purpose: the cached `users` row and the salted offline hash.
  /// SmartStore devices are shared between shift staff and often have no
  /// network, so wiping the hash would mean the next person who signs out
  /// could not sign back in offline. The risk is limited because the hash is
  /// salted PBKDF2 in Keystore-backed secure storage, expires
  /// [OfflineCredentialStore.maxOfflineAge] after the last online check, and
  /// is removed when Firebase reports the account disabled or deleted.
  /// The active-session marker IS cleared, so a restart after sign-out never
  /// auto-signs anyone in.
  Future<void> signOut() async {
    try {
      await _auth?.signOut();
    } catch (_) {
      // Signing out locally still succeeds without Firebase.
    }
    await _credentialStore.clearActiveUid();
    _currentUser = null;
    _isOfflineSession = false;
    _errorMessage = null;
    notifyListeners();
  }

  /// Pulls the latest profile from Firestore. The server role always wins.
  Future<void> refreshProfile() async {
    final user = _currentUser;
    final firebaseUser = _auth?.currentUser;
    if (user == null || firebaseUser == null || firebaseUser.uid != user.uid) {
      return;
    }
    if (!await _isOnline()) return;

    try {
      final snapshot = await _usersCollection
          .doc(user.uid)
          .get(const GetOptions(source: Source.server))
          .timeout(_networkTimeout);
      final data = snapshot.data();
      if (data == null) return;

      final remote = AppUser.fromFirestore(user.uid, data);
      final updated = user.copyWith(
        name: remote.name.isEmpty ? null : remote.name,
        email: remote.email.isEmpty ? null : remote.email,
        role: remote.role,
        defaultLocationId: remote.defaultLocationId ?? user.defaultLocationId,
      );
      await _dbHelper.upsertUser(updated);

      if (_currentUser?.uid == updated.uid) {
        _currentUser = updated;
        _isOfflineSession = false;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Profile refresh skipped: ${e.runtimeType}');
    }
  }

  Future<bool> _signInOffline(String email, String password) async {
    final check = await _credentialStore.verify(email, password);
    switch (check.result) {
      case OfflineVerifyResult.noCredential:
        _errorMessage = _firebaseReady
            ? 'You appear to be offline. Offline sign-in only works for '
                'accounts that have signed in on this device while online.'
            : _firebaseMissingMessage;
        return false;
      case OfflineVerifyResult.expired:
        _errorMessage = 'Offline sign-in has expired for this account. '
            'Connect to the internet and sign in again.';
        return false;
      case OfflineVerifyResult.wrongPassword:
        _errorMessage = mapAuthError('invalid-credential');
        return false;
      case OfflineVerifyResult.success:
        final cached = await _dbHelper.getUserByUid(check.uid!);
        if (cached == null) {
          _errorMessage = 'No saved profile for this account on this device. '
              'Connect to the internet and sign in again.';
          return false;
        }
        final profile = cached.copyWith(
          lastLoginAt: DateTime.now().millisecondsSinceEpoch,
        );
        await _dbHelper.upsertUser(profile);
        await _credentialStore.setActiveUid(profile.uid);
        _currentUser = profile;
        _isOfflineSession = _auth?.currentUser?.uid != profile.uid;
        return true;
    }
  }

  Future<AppUser> _fetchOrCreateProfile(User firebaseUser) async {
    final doc = _usersCollection.doc(firebaseUser.uid);
    final snapshot = await doc.get().timeout(_networkTimeout);
    final data = snapshot.data();
    if (data != null) {
      final profile = AppUser.fromFirestore(firebaseUser.uid, data);
      return profile.email.isEmpty
          ? profile.copyWith(email: firebaseUser.email ?? '')
          : profile;
    }

    // Accounts created outside the app (e.g. in the console) get the least
    // privileged role until a manager changes it in Firestore.
    final email = firebaseUser.email ?? '';
    final profile = AppUser(
      uid: firebaseUser.uid,
      email: email,
      name: firebaseUser.displayName ?? email.split('@').first,
      role: UserRole.staff,
    );
    await doc.set({
      'name': profile.name,
      'email': profile.email,
      'role': profile.role.name,
      'defaultLocationId': profile.defaultLocationId,
      'createdAt': FieldValue.serverTimestamp(),
    }).timeout(_networkTimeout);
    return profile;
  }

  Future<void> _persistSession(
    AppUser profile, {
    String? email,
    String? password,
  }) async {
    final cachedProfile = await _dbHelper.getUserByUid(profile.uid);
    final stamped = profile.copyWith(
      lastLoginAt: DateTime.now().millisecondsSinceEpoch,
      defaultLocationId:
          profile.defaultLocationId ?? cachedProfile?.defaultLocationId,
    );
    await _dbHelper.upsertUser(stamped);
    if (email != null && password != null) {
      await _credentialStore.save(
        email: email,
        uid: stamped.uid,
        password: password,
      );
    }
    await _credentialStore.setActiveUid(stamped.uid);
    _currentUser = stamped;
    _isOfflineSession = false;
  }

  Future<bool> _isOnline() async {
    try {
      return _hasNetwork(await _connectivity.checkConnectivity());
    } catch (_) {
      return true; // Let Firebase decide; it reports network-request-failed.
    }
  }

  static bool _hasNetwork(List<ConnectivityResult> results) =>
      results.any((r) => r != ConnectivityResult.none);

  void _begin() {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
  }

  void _end() {
    _isLoading = false;
    notifyListeners();
  }

  static const _firebaseMissingMessage =
      'Online sign-in is unavailable: Firebase is not configured for this build.';

  static String mapAuthError(String code) {
    switch (code) {
      case 'wrong-password':
      case 'invalid-credential':
      case 'user-not-found':
        return 'Incorrect email or password.';
      case 'email-already-in-use':
        return 'An account already exists for this email. Try signing in.';
      case 'weak-password':
        return 'Password is too weak. Use at least 6 characters.';
      case 'invalid-email':
        return 'Please enter a valid email address.';
      case 'network-request-failed':
        return 'Network error. Check your connection and try again.';
      case 'too-many-requests':
        return 'Too many attempts. Please wait a moment and try again.';
      case 'user-disabled':
        return 'This account has been disabled. Contact your manager.';
      default:
        return 'Authentication failed. Please try again.';
    }
  }

  static String _mapFirestoreError(String code) {
    switch (code) {
      case 'permission-denied':
        return 'Your profile could not be accessed. Check Firestore rules.';
      case 'unavailable':
        return 'Profile service is unavailable. Check your connection.';
      default:
        return 'Could not load your profile. Please try again.';
    }
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    super.dispose();
  }
}
