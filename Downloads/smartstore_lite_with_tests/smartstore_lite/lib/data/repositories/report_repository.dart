import 'package:flutter/material.dart';
import '../datasources/local/database_helper.dart';
import '../datasources/local/report_dao.dart';
import '../models/location_model.dart';
import '../models/report_models.dart';

/// The only place the Reports screen gets its data from. Takes a date range
/// of whole days and turns it into the time window the queries use.
class ReportRepository {
  final ReportDao _dao;
  final DatabaseHelper _db;

  ReportRepository(this._dao, this._db);

  Future<List<StoreLocation>> getLocations() => _db.getAllLocations();

  Future<List<CategoryValue>> getStockValueByCategory() =>
      _dao.stockValueByCategory();

  Future<List<MovingProduct>> getFastestMoving(DateTimeRange range) {
    final (from, to) = window(range);
    return _dao.fastestMoving(from, to);
  }

  Future<List<ReportMovement>> getMovements(DateTimeRange range) {
    final (from, to) = window(range);
    return _dao.movements(from, to);
  }

  /// From the start of the first day to the end of the last day of [range],
  /// in milliseconds.
  static (int, int) window(DateTimeRange range) {
    final start = DateUtils.dateOnly(range.start);
    final end = DateUtils.dateOnly(range.end).add(const Duration(days: 1));
    return (start.millisecondsSinceEpoch, end.millisecondsSinceEpoch);
  }
}
