import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

enum OfflineVerifyResult { success, wrongPassword, noCredential, expired }

/// Stores a salted PBKDF2-HMAC-SHA256 hash of the password for users who have
/// signed in online on this device, so they can sign in again without network.
/// The plaintext password is never persisted or logged.
class OfflineCredentialStore {
  static const _credPrefix = 'offline_cred_';
  static const _activeUidKey = 'auth_active_uid';
  static const _iterations = 20000;

  /// Offline sign-in stops working this long after the last online
  /// verification, so a disabled account or changed password can't be used
  /// offline indefinitely.
  static const maxOfflineAge = Duration(days: 14);

  final FlutterSecureStorage _storage;

  OfflineCredentialStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  String _keyFor(String email) {
    final digest = sha256.convert(utf8.encode(email.trim().toLowerCase()));
    return '$_credPrefix$digest';
  }

  Future<void> save({
    required String email,
    required String uid,
    required String password,
  }) async {
    final salt = _randomBytes(16);
    final hash = await compute(_pbkdf2, (password, salt, _iterations));
    await _storage.write(
      key: _keyFor(email),
      value: jsonEncode({
        'uid': uid,
        'salt': base64Encode(salt),
        'hash': base64Encode(hash),
        'iterations': _iterations,
        'verifiedAt': DateTime.now().millisecondsSinceEpoch,
      }),
    );
  }

  Future<({OfflineVerifyResult result, String? uid})> verify(
    String email,
    String password,
  ) async {
    final entry = await _read(email);
    if (entry == null) return (result: OfflineVerifyResult.noCredential, uid: null);
    if (_isExpired(entry)) return (result: OfflineVerifyResult.expired, uid: null);

    final salt = base64Decode(entry['salt'] as String);
    final expected = base64Decode(entry['hash'] as String);
    final iterations = entry['iterations'] as int? ?? _iterations;
    final actual = await compute(_pbkdf2, (password, salt, iterations));

    return _constantTimeEquals(actual, expected)
        ? (result: OfflineVerifyResult.success, uid: entry['uid'] as String)
        : (result: OfflineVerifyResult.wrongPassword, uid: null);
  }

  Future<bool> isUsable(String email) async {
    final entry = await _read(email);
    return entry != null && !_isExpired(entry);
  }

  Future<void> remove(String email) => _storage.delete(key: _keyFor(email));

  Future<String?> readActiveUid() => _storage.read(key: _activeUidKey);

  Future<void> setActiveUid(String uid) =>
      _storage.write(key: _activeUidKey, value: uid);

  Future<void> clearActiveUid() => _storage.delete(key: _activeUidKey);

  Future<Map<String, dynamic>?> _read(String email) async {
    final raw = await _storage.read(key: _keyFor(email));
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } on FormatException {
      return null;
    }
  }

  bool _isExpired(Map<String, dynamic> entry) {
    final verifiedAt = entry['verifiedAt'] as int? ?? 0;
    final age = DateTime.now().millisecondsSinceEpoch - verifiedAt;
    return age > maxOfflineAge.inMilliseconds;
  }

  static Uint8List _randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(List.generate(length, (_) => rng.nextInt(256)));
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

/// PBKDF2-HMAC-SHA256 producing one 32-byte block. Top-level so it can run in
/// a background isolate via [compute].
@visibleForTesting
Uint8List pbkdf2Sha256((String, List<int>, int) args) => _pbkdf2(args);

Uint8List _pbkdf2((String, List<int>, int) args) {
  final (password, salt, iterations) = args;
  final hmac = Hmac(sha256, utf8.encode(password));

  var u = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
  final result = Uint8List.fromList(u);
  for (var i = 1; i < iterations; i++) {
    u = hmac.convert(u).bytes;
    for (var j = 0; j < result.length; j++) {
      result[j] ^= u[j];
    }
  }
  return result;
}
