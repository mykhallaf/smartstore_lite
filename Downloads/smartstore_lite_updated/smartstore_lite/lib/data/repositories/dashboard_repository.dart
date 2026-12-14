import 'package:connectivity_plus/connectivity_plus.dart';
import '../datasources/local/database_helper.dart';
import '../models/dashboard_summary.dart';

/// The Dashboard's data: totals from SQLite and the network state.
class DashboardRepository {
  final DatabaseHelper _db;
  final Connectivity _connectivity;

  DashboardRepository(this._db, {Connectivity? connectivity})
      : _connectivity = connectivity ?? Connectivity();

  Future<DashboardSummary> getSummary(int since) =>
      _db.getDashboardSummary(since);

  Future<List<String>> getLowStockNames() => _db.getLowStockNames();

  Future<bool> isOnline() async =>
      _hasNetwork(await _connectivity.checkConnectivity());

  /// Emits again whenever the network changes.
  Stream<bool> watchOnline() =>
      _connectivity.onConnectivityChanged.map(_hasNetwork);

  static bool _hasNetwork(List<ConnectivityResult> results) =>
      results.any((r) => r != ConnectivityResult.none);
}
