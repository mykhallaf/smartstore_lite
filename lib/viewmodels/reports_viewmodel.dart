import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../data/models/location_model.dart';
import '../data/models/report_models.dart';
import '../data/repositories/report_repository.dart';
import '../services/csv_export_service.dart';
import 'stock_movement_viewmodel.dart';

/// State of the Reports screen for the chosen date range.
class ReportsViewModel extends ChangeNotifier {
  /// The chart shows this many categories; the rest are added up as "Other".
  static const maxChartCategories = 6;

  final ReportRepository _repository;
  final CsvExportService _exporter;

  late DateTimeRange _range;
  List<CategoryValue> _categories = [];
  List<MovingProduct> _fastest = [];
  List<ReportMovement> _movements = [];
  List<StoreLocation> _locations = [];
  bool _isLoading = true;
  bool _isExporting = false;
  String? _message;

  /// [today] is for tests; the default range is the last 30 days.
  ReportsViewModel(this._repository, this._exporter, {DateTime? today}) {
    final end = DateUtils.dateOnly(today ?? DateTime.now());
    _range = DateTimeRange(
      start: end.subtract(const Duration(days: 29)),
      end: end,
    );
  }

  DateTimeRange get range => _range;
  List<CategoryValue> get categories => _categories;
  List<MovingProduct> get fastest => _fastest;
  List<ReportMovement> get movements => _movements;
  bool get isLoading => _isLoading;
  bool get isExporting => _isExporting;
  String? get message => _message;

  double get totalValue => _categories.fold(0, (sum, c) => sum + c.value);

  /// The largest categories, with the rest combined into "Other", leaving out
  /// categories that have no stock.
  List<CategoryValue> get chartCategories {
    final withStock = _categories.where((c) => c.value > 0).toList();
    if (withStock.length <= maxChartCategories) return withStock;
    final shown = withStock.take(maxChartCategories - 1).toList();
    final other = withStock
        .skip(maxChartCategories - 1)
        .fold<double>(0, (sum, c) => sum + c.value);
    return [...shown, CategoryValue('Other', other)];
  }

  String locationName(String? id) {
    if (id == null) return '';
    for (final l in _locations) {
      if (l.id == id) return l.name;
    }
    return 'Unknown location';
  }

  Future<void> load() async {
    _isLoading = true;
    _message = null;
    notifyListeners();
    try {
      _locations = await _repository.getLocations();
      _categories = await _repository.getStockValueByCategory();
      _fastest = await _repository.getFastestMoving(_range);
      _movements = await _repository.getMovements(_range);
    } catch (_) {
      _message = 'Could not load the reports.';
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<void> setRange(DateTimeRange range) async {
    _range = range;
    await load();
  }

  /// The movements in the range as CSV, one row per movement.
  String buildCsv() {
    final dateFormat = DateFormat('yyyy-MM-dd HH:mm');
    final lines = [
      'Date,Product,Barcode,Type,From,To,Quantity,Sync status',
      for (final r in _movements)
        [
          dateFormat.format(
              DateTime.fromMillisecondsSinceEpoch(r.movement.timestamp)),
          r.productName,
          r.movement.productBarcode,
          r.movement.type.label,
          locationName(r.movement.fromLocationId),
          locationName(r.movement.toLocationId),
          '${r.movement.quantity}',
          r.movement.needsReview ? 'needs review' : r.movement.syncStatus.name,
        ].map(_csvField).join(','),
    ];
    return '${lines.join('\r\n')}\r\n';
  }

  Future<void> exportCsv() async {
    if (_movements.isEmpty) {
      _message = 'No movements in this period to export.';
      notifyListeners();
      return;
    }
    _isExporting = true;
    _message = null;
    notifyListeners();
    final format = DateFormat('yyyyMMdd');
    final name = 'movements_${format.format(_range.start)}_'
        '${format.format(_range.end)}.csv';
    try {
      await _exporter.shareCsv(name, buildCsv());
    } catch (_) {
      _message = 'Could not export the CSV file.';
    }
    _isExporting = false;
    notifyListeners();
  }

  /// Quotes a field that contains a comma, quote or line break.
  static String _csvField(String value) {
    if (!value.contains(RegExp('[",\r\n]'))) return value;
    return '"${value.replaceAll('"', '""')}"';
  }
}
