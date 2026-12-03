import 'dart:async';
import 'package:flutter/foundation.dart';
import '../data/models/dashboard_summary.dart';
import '../data/repositories/dashboard_repository.dart';

class DashboardViewModel extends ChangeNotifier {
  final DashboardRepository _repository;

  /// The clock, replaceable so tests can choose the day.
  final DateTime Function() _now;

  StreamSubscription<bool>? _onlineSub;
  DashboardSummary? _summary;
  bool _isOnline = false;
  bool _isLoading = true;
  String? _errorMessage;
  bool _isDisposed = false;

  DashboardViewModel(this._repository, {DateTime Function()? now})
      : _now = now ?? DateTime.now {
    _onlineSub = _repository.watchOnline().listen((online) {
      _isOnline = online;
      _notify();
    });
  }

  DashboardSummary? get summary => _summary;
  bool get isOnline => _isOnline;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  /// Online or offline, plus how many changes still wait to be uploaded.
  String get syncStatus {
    final network = _isOnline ? 'Online' : 'Offline';
    final waiting = _summary?.pendingChanges ?? 0;
    if (waiting == 0) return '$network, no changes waiting';
    return '$network, $waiting ${waiting == 1 ? 'change' : 'changes'} waiting';
  }

  /// The sentence spoken for the low-stock list.
  Future<String> lowStockAnnouncement() async {
    try {
      final names = await _repository.getLowStockNames();
      if (names.isEmpty) return 'No products are low on stock.';
      final products = names.length == 1 ? 'product is' : 'products are';
      return '${names.length} $products low on stock: ${names.join(', ')}.';
    } catch (_) {
      return 'Could not read the low-stock list.';
    }
  }

  Future<void> load() async {
    _isLoading = true;
    _errorMessage = null;
    _notify();
    try {
      _isOnline = await _repository.isOnline();
      final now = _now();
      // "Today" starts at midnight, local time.
      final midnight = DateTime(now.year, now.month, now.day);
      _summary = await _repository.getSummary(midnight.millisecondsSinceEpoch);
    } catch (_) {
      _errorMessage = 'Could not load the dashboard.';
    }
    _isLoading = false;
    _notify();
  }

  /// A load can finish after the user has already left the screen.
  void _notify() {
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _onlineSub?.cancel();
    super.dispose();
  }
}
