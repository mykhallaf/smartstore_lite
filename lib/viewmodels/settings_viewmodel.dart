import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../data/datasources/local/database_helper.dart';
import '../data/models/location_model.dart';
import '../data/repositories/product_repository.dart';
import 'auth_viewmodel.dart';

class SettingsViewModel extends ChangeNotifier {
  static const _thresholdKey = ProductRepository.thresholdKey;
  static const _languageKey = 'app_language_code';
  static const _notificationsEnabledKey = 'notifications_enabled';

  final DatabaseHelper _dbHelper;
  final AuthViewModel _auth;
  final Uuid _uuid = const Uuid();

  List<StoreLocation> _locations = [];
  int _defaultLowStockThreshold = 5;
  String? _defaultLocationId;
  String _languageCode = 'en';
  bool _notificationsEnabled = true;
  bool _isLoading = false;

  SettingsViewModel(this._dbHelper, this._auth);

  /// Managers can edit locations and stock thresholds; Staff are read-only.
  bool get canManageInventory => _auth.isManager;

  List<StoreLocation> get locations => _locations;
  int get defaultLowStockThreshold => _defaultLowStockThreshold;
  String? get defaultLocationId => _defaultLocationId;
  String get languageCode => _languageCode;
  bool get notificationsEnabled => _notificationsEnabled;
  bool get isLoading => _isLoading;

  /// Reads only the saved language, so the app can start in it before the
  /// Settings screen has ever been opened.
  Future<void> loadLanguage() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_languageKey) ?? 'en';
    if (saved == _languageCode) return;
    _languageCode = saved;
    notifyListeners();
  }

  Future<void> loadSettings() async {
    _isLoading = true;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    _defaultLowStockThreshold = prefs.getInt(_thresholdKey) ?? 5;
    _languageCode = prefs.getString(_languageKey) ?? 'en';
    _notificationsEnabled = prefs.getBool(_notificationsEnabledKey) ?? true;

    _locations = await _dbHelper.getAllLocations();

    final currentUser = _auth.currentUser;
    if (currentUser != null) {
      final savedLocationId = currentUser.defaultLocationId;
      final savedLocationExists =
          _locations.any((location) => location.id == savedLocationId);
      StoreLocation? fallbackLocation;
      for (final location in _locations) {
        if (location.type == 'store') {
          fallbackLocation = location;
          break;
        }
      }
      fallbackLocation ??= _locations.isEmpty ? null : _locations.first;
      _defaultLocationId = savedLocationExists
          ? savedLocationId
          : fallbackLocation?.id;
      if (_defaultLocationId != savedLocationId) {
        await _auth.setDefaultLocationId(_defaultLocationId);
      }
    }

    _isLoading = false;
    notifyListeners();
  }

  Future<void> setDefaultLowStockThreshold(int value) async {
    _auth.requireManager();
    if (value < 1) return;
    _defaultLowStockThreshold = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_thresholdKey, value);
  }

  Future<void> setDefaultLocationId(String locationId) async {
    if (!_locations.any((location) => location.id == locationId)) {
      throw ArgumentError('Select an existing store or warehouse location.');
    }
    await _auth.setDefaultLocationId(locationId);
    _defaultLocationId = locationId;
    notifyListeners();
  }

  Future<void> setLanguageCode(String code) async {
    _languageCode = code;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_languageKey, code);
  }

  Future<void> setNotificationsEnabled(bool enabled) async {
    _notificationsEnabled = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_notificationsEnabledKey, enabled);
  }

  Future<void> addLocation({
    required String name,
    required String type,
    String address = '',
  }) async {
    _auth.requireManager();
    final location = StoreLocation(
      id: 'loc_${_uuid.v4().substring(0, 8)}',
      name: name.trim(),
      type: type,
      address: address.trim(),
    );
    await _dbHelper.upsertLocationOffline(location);
    _locations = await _dbHelper.getAllLocations();
    notifyListeners();
  }

  Future<void> removeLocation(String id) async {
    _auth.requireManager();
    await _dbHelper.deleteLocationOffline(id);
    _locations = await _dbHelper.getAllLocations();
    notifyListeners();
  }
}
