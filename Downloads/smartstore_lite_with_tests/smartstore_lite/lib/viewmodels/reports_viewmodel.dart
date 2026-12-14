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

  /// The current date; replaced in tests.
  final DateTime Function() _today;

  /// [today] is for tests; the default range is the last 30 days.
  ReportsViewModel(this._repository, this._exporter, {DateTime? today})
      : _today = (() => DateUtils.dateOnly(today ?? DateTime.now())) {
    _range = lastDays(30);
  }

  /// The [days] days ending today, today included.
  DateTimeRange lastDays(int days) {
    final end = _today();
    return DateTimeRange(
      start: end.subtract(Duration(days: days - 1)),
      end: end,
    );
  }

  /// What the voice command understands, for the help message.
  static const voiceHelp = 'Say "today", "yesterday", "this week", '
      '"this month", "export" or "read the report".';

  /// Acts on a spoken command and returns what to say back.
  ///
  /// A period ("today", "this week", ...) changes the range and returns the
  /// new summary; "export" shares the CSV; "read", "summary" or "report"
  /// returns the summary; anything else returns [voiceHelp].
  Future<String> handleVoiceCommand(String transcript) async {
    final text = transcript.toLowerCase();
    bool says(List<String> words) => words.any(text.contains);

    if (says(['export', 'csv'])) {
      await exportCsv();
      final n = _movements.length;
      return message ?? 'Exporting $n movement${n == 1 ? '' : 's'}.';
    }

    final yesterday = _today().subtract(const Duration(days: 1));
    final DateTimeRange? period = says(['yesterday'])
        ? DateTimeRange(start: yesterday, end: yesterday)
        : says(['today'])
            ? lastDays(1)
            : says(['week', '7 days', 'seven days'])
                ? lastDays(7)
                : says(['month', '30 days', 'thirty days'])
                    ? lastDays(30)
                    : null;
    if (period != null) {
      await setRange(period);
      return summarySentence();
    }

    if (says(['read', 'summary', 'report'])) return summarySentence();
    return voiceHelp;
  }

  /// The report in a few spoken sentences.
  String summarySentence() {
    final day = DateFormat('d MMMM');
    final money = NumberFormat('0.00');
    final period = _range.start == _range.end
        ? 'On ${day.format(_range.start)}'
        : 'From ${day.format(_range.start)} to ${day.format(_range.end)}';
    final parts = <String>[
      'Total stock value is ${money.format(totalValue)}.',
    ];
    final top = chartCategories;
    if (top.isNotEmpty) {
      parts.add('The largest category is ${top.first.category}.');
    }
    parts.add(_fastest.isEmpty
        ? '$period, no stock was taken out.'
        : '$period, the fastest moving products are '
            '${_fastest.map((p) => '${p.name}, ${p.unitsOut} units').join('; ')}.');
    parts.add(
        'There ${_movements.length == 1 ? 'was 1 movement' : 'were ${_movements.length} movements'}.');
    return parts.join(' ');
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
