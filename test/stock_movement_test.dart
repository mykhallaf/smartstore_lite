import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:smartstore_lite/core/errors/app_exceptions.dart';
import 'package:smartstore_lite/core/theme/app_theme.dart';
import 'package:smartstore_lite/core/utils/validators.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/models/location_model.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/models/stock_movement_model.dart';
import 'package:smartstore_lite/data/repositories/movement_repository.dart';
import 'package:smartstore_lite/services/voice_service.dart';
import 'package:smartstore_lite/viewmodels/stock_movement_viewmodel.dart';
import 'package:smartstore_lite/views/screens/stock_movements_screen.dart';

/// An in-memory ledger that follows the same rules as [DatabaseHelper].
class FakeLedgerDb implements DatabaseHelper {
  final products = <Product>[];
  final movements = <StockMovement>[];
  var _next = 0;

  @override
  Future<List<Product>> getAllProducts() async => products;

  @override
  Future<List<StoreLocation>> getAllLocations() async => const [
        StoreLocation(id: 'shop', name: 'Shop', type: 'store'),
        StoreLocation(id: 'wh', name: 'Warehouse', type: 'warehouse'),
      ];

  @override
  Future<int> getStockForProductAtLocation(
    String barcode,
    String locationId, {
    dynamic executor,
  }) async {
    var total = 0;
    for (final m in movements.where((m) => m.productBarcode == barcode)) {
      if (m.toLocationId == locationId) total += m.quantity;
      if (m.fromLocationId == locationId) total -= m.quantity;
    }
    return total;
  }

  @override
  Future<List<StockMovement>> getMovementHistory(
    String barcode, {
    int limit = 100,
  }) async =>
      movements.reversed.where((m) => m.productBarcode == barcode).toList();

  @override
  Future<void> recordMovement(StockMovement movement) async {
    final source = movement.type == MovementType.stockOut
        ? movement.fromLocationId
        : movement.quantity < 0
            ? movement.toLocationId
            : null;
    if (source != null) {
      final available =
          await getStockForProductAtLocation(movement.productBarcode, source);
      final error =
          Validators.validateStockOut(movement.quantity.abs(), available);
      if (error != null) throw InsufficientStockException(error);
    }
    movements.add(movement);
  }

  @override
  Future<void> recordTransfer({
    required String productBarcode,
    required String fromLocationId,
    required String toLocationId,
    required int quantity,
    required String userId,
  }) async {
    final available =
        await getStockForProductAtLocation(productBarcode, fromLocationId);
    final error = Validators.validateStockOut(quantity, available);
    if (error != null) throw InsufficientStockException(error);
    movements.add(StockMovement(
      id: 't${_next++}',
      productBarcode: productBarcode,
      type: MovementType.transfer,
      fromLocationId: fromLocationId,
      toLocationId: toLocationId,
      quantity: quantity,
      userId: userId,
      timestamp: 0,
    ));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Pretends the user said [phrase].
class FakeVoice extends VoiceService {
  final String phrase;
  final spoken = <String>[];

  FakeVoice(this.phrase);

  @override
  Future<void> startListening({
    required void Function(VoiceCommandResult result) onCommandParsed,
    void Function(String message)? onMessage,
  }) async =>
      onCommandParsed(parseCommand(phrase));

  @override
  Future<void> speak(String text) async => spoken.add(text);
}

Product item(String barcode, String name) => Product(
      barcode: barcode,
      name: name,
      brand: 'Juhayna',
      category: 'Dairy',
      imageUrl: '',
      price: 30,
      updatedAt: 0,
    );

void main() {
  late FakeLedgerDb db;
  late StockMovementViewModel vm;

  setUp(() async {
    db = FakeLedgerDb()..products.addAll([item('1', 'Milk'), item('2', 'Rice')]);
    vm = StockMovementViewModel(MovementRepository(db), userId: 'u1');
    await vm.load();
    await vm.selectProduct('1');
  });

  Future<bool> record(MovementType type, String quantity) {
    vm.setType(type);
    return vm.submit(quantity);
  }

  test('defaults to the first location and the second as destination', () {
    expect(vm.locationId, 'shop');
    expect(vm.destinationId, 'wh');
  });

  test('stock in adds to the selected location and to the history', () async {
    expect(await record(MovementType.stockIn, '10'), isTrue);
    expect(vm.stock, {'shop': 10, 'wh': 0});
    expect(vm.history, hasLength(1));
    expect(vm.messageIsError, isFalse);
  });

  test('quantity must be a positive whole number', () async {
    for (final bad in ['', '0', '-3', '2.5', 'abc']) {
      expect(await record(MovementType.stockIn, bad), isFalse, reason: bad);
    }
    expect(db.movements, isEmpty);
  });

  test('nothing is recorded without a product', () async {
    await vm.selectProduct(null);
    expect(await record(MovementType.stockIn, '5'), isFalse);
    expect(vm.message, 'Select a product');
  });

  test('stock out cannot exceed the available quantity', () async {
    await record(MovementType.stockIn, '5');
    expect(await record(MovementType.stockOut, '6'), isFalse);
    expect(vm.message, contains('available: 5'));
    expect(await record(MovementType.stockOut, '5'), isTrue);
    expect(vm.stock['shop'], 0);
  });

  test('transfer moves stock between two different locations', () async {
    await record(MovementType.stockIn, '8');
    vm.setDestination('shop');
    expect(await record(MovementType.transfer, '3'), isFalse);
    expect(vm.message, contains('must differ'));

    vm.setDestination('wh');
    expect(await record(MovementType.transfer, '3'), isTrue);
    expect(vm.stock, {'shop': 5, 'wh': 3});
  });

  test('an adjustment can remove stock but not below zero', () async {
    await record(MovementType.stockIn, '4');
    vm.setIncrease(false);
    expect(await record(MovementType.adjustment, '5'), isFalse);
    expect(await record(MovementType.adjustment, '1'), isTrue);
    expect(db.movements.last.quantity, -1);
    expect(vm.stock['shop'], 3);
  });

  test('the database refusal is shown when the view-model check passed',
      () async {
    await record(MovementType.stockIn, '5');
    // Another movement lands between loading the stock and saving.
    db.movements.add(const StockMovement(
      id: 'x',
      productBarcode: '1',
      type: MovementType.stockOut,
      fromLocationId: 'shop',
      quantity: 5,
      userId: 'u2',
      timestamp: 0,
    ));
    expect(await record(MovementType.stockOut, '5'), isFalse);
    expect(vm.message, contains('Insufficient stock'));
  });

  test('finds a product by every word for voice commands', () {
    expect(vm.findProduct('juhayna rice')?.barcode, '2');
    expect(vm.findProduct('bread'), isNull);
  });

  test('stock sentence lists every location', () async {
    await record(MovementType.stockIn, '2');
    expect(vm.stockSentence(), 'Milk: 2 at Shop, 0 at Warehouse.');
  });

  Future<FakeVoice> pumpScreen(
    WidgetTester tester,
    Size size, {
    String phrase = 'find rice',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final voice = FakeVoice(phrase);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<MovementRepository>.value(value: MovementRepository(db)),
        ChangeNotifierProvider<VoiceService>.value(value: voice),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: const StockMovementsScreen(userId: 'u1', barcode: '1'),
      ),
    ));
    await tester.pumpAndSettle();
    return voice;
  }

  testWidgets('records a stock in from the form', (tester) async {
    await pumpScreen(tester, const Size(400, 900));
    await tester.enterText(find.widgetWithText(TextField, 'Quantity'), '7');
    await tester.tap(find.text('Record stock in'));
    await tester.pumpAndSettle();
    expect(find.text('Shop: 7'), findsOneWidget);
    expect(find.text('Stock in  +7'), findsOneWidget);
  });

  testWidgets('transfer shows a destination picker', (tester) async {
    await pumpScreen(tester, const Size(400, 900));
    expect(find.text('To'), findsNothing);
    await tester.tap(find.text('Transfer'));
    await tester.pumpAndSettle();
    expect(find.text('From'), findsOneWidget);
    expect(find.text('To'), findsOneWidget);
  });

  testWidgets('wide layout puts the history beside the form, and rotating '
      'keeps the typed quantity', (tester) async {
    await pumpScreen(tester, const Size(1000, 700));
    expect(find.byType(VerticalDivider), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Quantity'), '42');

    tester.view.physicalSize = const Size(400, 900);
    await tester.pumpAndSettle();
    expect(find.byType(VerticalDivider), findsNothing);
    expect(find.text('42'), findsOneWidget);
  });

  testWidgets('voice "how many" selects the product and reads its stock',
      (tester) async {
    final voice =
        await pumpScreen(tester, const Size(400, 900), phrase: 'how many rice');
    await tester.tap(find.byTooltip('Voice: find a product'));
    await tester.pumpAndSettle();
    expect(find.text('Stock of Rice'), findsOneWidget);
    expect(voice.spoken, ['Rice: 0 at Shop, 0 at Warehouse.']);
  });
}
