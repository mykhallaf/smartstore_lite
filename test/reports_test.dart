import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:smartstore_lite/core/theme/app_theme.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/datasources/local/report_dao.dart';
import 'package:smartstore_lite/data/models/location_model.dart';
import 'package:smartstore_lite/data/models/report_models.dart';
import 'package:smartstore_lite/data/models/stock_movement_model.dart';
import 'package:smartstore_lite/data/repositories/report_repository.dart';
import 'package:smartstore_lite/services/csv_export_service.dart';
import 'package:smartstore_lite/services/voice_service.dart';
import 'package:smartstore_lite/viewmodels/reports_viewmodel.dart';
import 'package:smartstore_lite/views/screens/reports_screen.dart';

/// Canned query results; records the window each query was asked for.
class FakeReportDao implements ReportDao {
  var categories = <CategoryValue>[];
  var fastest = <MovingProduct>[];
  var rows = <ReportMovement>[];
  (int, int)? lastWindow;

  @override
  Future<List<CategoryValue>> stockValueByCategory() async => categories;

  @override
  Future<List<MovingProduct>> fastestMoving(int from, int to,
      {int limit = 5}) async {
    lastWindow = (from, to);
    return fastest;
  }

  @override
  Future<List<ReportMovement>> movements(int from, int to) async => rows;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeLocationsDb implements DatabaseHelper {
  @override
  Future<List<StoreLocation>> getAllLocations() async => const [
        StoreLocation(id: 'shop', name: 'Shop', type: 'store'),
        StoreLocation(id: 'wh', name: 'Warehouse, North', type: 'warehouse'),
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Pretends the user said [phrase]; records what was read aloud.
class FakeVoice extends VoiceService {
  String phrase = 'read the report';
  final spoken = <String>[];

  @override
  Future<void> startListening({
    required void Function(VoiceCommandResult result) onCommandParsed,
    void Function(String message)? onMessage,
  }) async =>
      onCommandParsed(parseCommand(phrase));

  @override
  Future<void> speak(String text) async => spoken.add(text);
}

/// Keeps the exported file instead of opening the share sheet.
class FakeExporter extends CsvExportService {
  String? fileName;
  String? csv;

  @override
  Future<void> shareCsv(String fileName, String csv) async {
    this.fileName = fileName;
    this.csv = csv;
  }
}

ReportMovement row(MovementType type, int quantity,
        {String? from, String? to, String name = 'Milk'}) =>
    ReportMovement(
      StockMovement(
        id: 'm',
        productBarcode: '1',
        type: type,
        fromLocationId: from,
        toLocationId: to,
        quantity: quantity,
        userId: 'u',
        timestamp: DateTime(2026, 12, 1, 9, 30).millisecondsSinceEpoch,
      ),
      name,
    );

void main() {
  late FakeReportDao dao;
  late FakeExporter exporter;
  late ReportsViewModel vm;
  late FakeVoice voice;

  setUp(() async {
    dao = FakeReportDao();
    exporter = FakeExporter();
    voice = FakeVoice();
    vm = ReportsViewModel(
      ReportRepository(dao, FakeLocationsDb()),
      exporter,
      today: DateTime(2026, 12, 4, 15),
    );
  });

  test('default range is the last 30 days, ending today', () {
    expect(vm.range.start, DateTime(2026, 11, 5));
    expect(vm.range.end, DateTime(2026, 12, 4));
  });

  test('the range covers whole days, including the last one', () async {
    await vm.setRange(DateTimeRange(
        start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 3)));
    expect(dao.lastWindow, (
      DateTime(2026, 12, 1).millisecondsSinceEpoch,
      DateTime(2026, 12, 4).millisecondsSinceEpoch,
    ));
  });

  test('chart keeps the largest categories and adds the rest as Other',
      () async {
    dao.categories = [
      for (var i = 0; i < 8; i++) CategoryValue('C$i', 100.0 - i),
      const CategoryValue('Empty', 0),
    ];
    await vm.load();
    final chart = vm.chartCategories;
    expect(chart, hasLength(ReportsViewModel.maxChartCategories));
    expect(chart.last.category, 'Other');
    // Five largest shown (100..96); C5..C7 are combined.
    expect(chart.last.value, 95 + 94 + 93);
    expect(vm.totalValue, closeTo(772, 0.001));
  });

  test('CSV has a header and quotes fields with commas or quotes', () async {
    dao.rows = [
      row(MovementType.transfer, 3,
          from: 'shop', to: 'wh', name: 'Milk "Full"'),
      row(MovementType.stockIn, 5, to: 'shop'),
    ];
    await vm.load();
    final lines = vm.buildCsv().split('\r\n');
    expect(lines[0], 'Date,Product,Barcode,Type,From,To,Quantity,Sync status');
    expect(lines[1],
        '2026-12-01 09:30,"Milk ""Full""",1,Transfer,Shop,"Warehouse, North",3,pending');
    expect(lines[2], '2026-12-01 09:30,Milk,1,Stock in,,Shop,5,pending');
  });

  test('export names the file after the range and shares the CSV', () async {
    dao.rows = [row(MovementType.stockIn, 5, to: 'shop')];
    await vm.load();
    await vm.exportCsv();
    expect(exporter.fileName, 'movements_20261105_20261204.csv');
    expect(exporter.csv, vm.buildCsv());
  });

  test('export with no movements explains instead of sharing', () async {
    await vm.load();
    await vm.exportCsv();
    expect(exporter.csv, isNull);
    expect(vm.message, contains('No movements'));
  });

  test('voice periods change the range and answer with the summary', () async {
    await vm.load();
    expect(await vm.handleVoiceCommand('show today'), startsWith('Total'));
    expect(
        vm.range,
        DateTimeRange(
            start: DateTime(2026, 12, 4), end: DateTime(2026, 12, 4)));

    await vm.handleVoiceCommand('Yesterday please');
    expect(vm.range.start, DateTime(2026, 12, 3));
    expect(vm.range.end, DateTime(2026, 12, 3));

    await vm.handleVoiceCommand('this week');
    expect(vm.range.start, DateTime(2026, 11, 28));

    await vm.handleVoiceCommand('last 30 days');
    expect(vm.range.start, DateTime(2026, 11, 5));
  });

  test('voice export shares the CSV; unknown phrases get help', () async {
    dao.rows = [row(MovementType.stockIn, 5, to: 'shop')];
    await vm.load();
    expect(await vm.handleVoiceCommand('export it'), 'Exporting 1 movement.');
    expect(exporter.csv, isNotNull);
    expect(await vm.handleVoiceCommand('hello'), ReportsViewModel.voiceHelp);
  });

  test('summary names the period, top category and fastest movers', () async {
    dao.categories = const [CategoryValue('Dairy', 300)];
    dao.fastest = const [
      MovingProduct(barcode: '1', name: 'Milk', unitsOut: 12),
      MovingProduct(barcode: '2', name: 'Rice', unitsOut: 4),
    ];
    dao.rows = [row(MovementType.stockOut, 12, from: 'shop')];
    await vm.setRange(DateTimeRange(
        start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 3)));
    expect(
      vm.summarySentence(),
      'Total stock value is 300.00. The largest category is Dairy. '
      'From 1 December to 3 December, the fastest moving products are '
      'Milk, 12 units; Rice, 4 units. There was 1 movement.',
    );
  });

  Future<void> pumpScreen(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    dao.categories = const [
      CategoryValue('Dairy', 300),
      CategoryValue('Snacks', 120),
    ];
    dao.fastest = const [
      MovingProduct(barcode: '1', name: 'Milk', unitsOut: 12),
    ];
    dao.rows = [row(MovementType.stockOut, 12, from: 'shop')];
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<ReportRepository>.value(
            value: ReportRepository(dao, FakeLocationsDb())),
        Provider<CsvExportService>.value(value: exporter),
        ChangeNotifierProvider<VoiceService>.value(value: voice),
      ],
      child: MaterialApp(theme: AppTheme.light, home: const ReportsScreen()),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('phone layout shows the chart, top products and movements',
      (tester) async {
    await pumpScreen(tester, const Size(400, 1400));
    expect(find.byType(BarChart), findsOneWidget);
    expect(find.text('Total: 420.00'), findsOneWidget);
    expect(find.text('12 units'), findsOneWidget);
    expect(find.text('Movements (1)'), findsOneWidget);
    expect(find.byType(VerticalDivider), findsNothing);
  });

  testWidgets('wide layout puts the movements beside the charts',
      (tester) async {
    await pumpScreen(tester, const Size(1100, 800));
    expect(find.byType(VerticalDivider), findsOneWidget);
    expect(find.byType(BarChart), findsOneWidget);
    expect(find.text('Movements (1)'), findsOneWidget);
  });

  testWidgets('export button shares the CSV', (tester) async {
    await pumpScreen(tester, const Size(400, 1400));
    await tester.tap(find.byTooltip('Export to CSV'));
    await tester.pumpAndSettle();
    expect(exporter.csv, isNotNull);
  });

  testWidgets('voice command answers aloud and in a SnackBar', (tester) async {
    await pumpScreen(tester, const Size(400, 1400));
    voice.phrase = 'this week';
    await tester.tap(find.byTooltip('Voice command'));
    await tester.pumpAndSettle();
    expect(voice.spoken.single, startsWith('Total stock value is 420.00.'));
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('read aloud button speaks the summary', (tester) async {
    await pumpScreen(tester, const Size(400, 1400));
    await tester.tap(find.byTooltip('Read report aloud'));
    await tester.pump();
    expect(voice.spoken.single, contains('Milk, 12 units'));
  });
}
