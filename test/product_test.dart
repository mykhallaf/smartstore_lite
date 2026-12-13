import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smartstore_lite/core/errors/app_exceptions.dart';
import 'package:smartstore_lite/core/theme/app_theme.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/datasources/remote/open_food_facts_service.dart';
import 'package:smartstore_lite/data/models/location_model.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/repositories/product_repository.dart';
import 'package:smartstore_lite/services/voice_service.dart';
import 'package:smartstore_lite/viewmodels/product_form_viewmodel.dart';
import 'package:smartstore_lite/viewmodels/product_list_viewmodel.dart';
import 'package:smartstore_lite/views/screens/products_screen.dart';

/// In-memory stand-ins, so these tests need no device and no internet.
class FakeDb implements DatabaseHelper {
  final products = <String, Product>{};
  final cache = <String, String>{};

  @override
  Future<List<Product>> getAllProducts() async => products.values.toList();

  @override
  Future<Product?> getProduct(String barcode) async => products[barcode];

  @override
  Future<void> upsertProductOffline(Product product) async =>
      products[product.barcode] = product;

  final inStock = <String, Set<String>>{};

  @override
  Future<List<StoreLocation>> getAllLocations() async =>
      const [StoreLocation(id: 'shop', name: 'Shop', type: 'store')];

  @override
  Future<Set<String>> getBarcodesInStock(String locationId) async =>
      inStock[locationId] ?? {};

  @override
  Future<void> cacheApiResponse(String barcode, String responseJson) async =>
      cache[barcode] = responseJson;

  @override
  Future<String?> getCachedApiResponse(String barcode) async => cache[barcode];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeApi implements OpenFoodFactsService {
  AppException? error;

  @override
  Future<Map<String, dynamic>> fetchProductJson(String barcode) async {
    if (error != null) throw error!;
    return {
      'product': {'product_name': 'Milk', 'brands': 'Juhayna'},
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Pretends the user said "find rice".
class FakeVoice extends VoiceService {
  @override
  Future<void> startListening({
    required void Function(VoiceCommandResult result) onCommandParsed,
    void Function(String message)? onMessage,
  }) async =>
      onCommandParsed(parseCommand('find rice'));
}

void main() {
  const code = '6223001361022';
  late FakeDb db;
  late FakeApi api;
  late ProductRepository repository;

  setUp(() {
    db = FakeDb();
    api = FakeApi();
    repository = ProductRepository(db, api);
  });

  Future<bool> save(ProductFormViewModel vm, {String price = '30'}) => vm.save(
        code: code,
        name: 'Milk',
        brand: 'Juhayna',
        category: '',
        price: price,
        threshold: '5',
      );

  test('lookup falls back to the cache when offline', () async {
    await repository.lookup(code);
    api.error = const NetworkException();
    expect((await repository.lookup(code)).name, 'Milk');
  });

  test('lookup offline with no cache reports the network error', () async {
    api.error = const NetworkException();
    expect(repository.lookup(code), throwsA(isA<NetworkException>()));
  });

  test('unknown product gives a message so it can be typed in', () async {
    api.error = const ProductNotFoundException(code);
    final vm = ProductFormViewModel(repository);
    expect(await vm.lookup(code), isNull);
    expect(vm.message, contains('manually'));
  });

  test('save rejects a zero price', () async {
    expect(await save(ProductFormViewModel(repository), price: '0'), isFalse);
    expect(db.products, isEmpty);
  });

  test('adding an existing barcode is refused', () async {
    expect(await save(ProductFormViewModel(repository)), isTrue);
    final second = ProductFormViewModel(repository);
    expect(await save(second), isFalse);
    expect(second.message, contains('already exists'));
  });

  test('a new product starts with the threshold from Settings', () async {
    SharedPreferences.setMockInitialValues(
        {ProductRepository.thresholdKey: 12});
    final vm = ProductFormViewModel(repository);
    await vm.load();
    expect(vm.defaultThreshold, 12);
  });

  test('search matches every word', () async {
    await save(ProductFormViewModel(repository));
    final vm = ProductListViewModel(repository);
    await vm.load();
    vm.search('juhayna milk');
    expect(vm.products, hasLength(1));
    vm.search('rice');
    expect(vm.products, isEmpty);
  });

  Product item(String id, String name, String category, double price) =>
      Product(
        barcode: id,
        name: name,
        brand: '',
        category: category,
        imageUrl: '',
        price: price,
        updatedAt: 0,
      );

  test('filters by category and location, and sorts by price', () async {
    db.products['1'] = item('1', 'Milk', 'Dairy', 30);
    db.products['2'] = item('2', 'Cheese', 'Dairy', 90);
    db.products['3'] = item('3', 'Rice', 'Grains', 40);
    db.inStock['shop'] = {'2', '3'};
    final vm = ProductListViewModel(repository);
    await vm.load();

    vm.setSort(ProductSort.priceHighToLow);
    expect(vm.products.map((p) => p.name), ['Cheese', 'Rice', 'Milk']);
    vm.setCategory('Dairy');
    expect(vm.products.map((p) => p.name), ['Cheese', 'Milk']);
    await vm.setLocation('shop');
    expect(vm.products.map((p) => p.name), ['Cheese']);
  });

  Future<void> pumpScreen(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    db.products['1'] = item('1', 'Milk', 'Dairy', 30);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<ProductRepository>.value(value: repository),
        ChangeNotifierProvider<VoiceService>(create: (_) => FakeVoice()),
      ],
      child: MaterialApp(theme: AppTheme.light, home: const ProductsScreen()),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('switches between list and grid', (tester) async {
    await pumpScreen(tester, const Size(400, 800));
    expect(find.byType(SliverGrid), findsNothing);
    await tester.tap(find.byTooltip('Grid view'));
    await tester.pumpAndSettle();
    expect(find.byType(SliverGrid), findsOneWidget);
  });

  testWidgets('voice search fills the search box and filters', (tester) async {
    await pumpScreen(tester, const Size(400, 800));
    await tester.tap(find.byTooltip('Voice search'));
    await tester.pumpAndSettle();
    expect(find.text('rice'), findsOneWidget);
    expect(find.text('Milk'), findsNothing);
  });

  testWidgets('a product opened in portrait moves beside the list in landscape',
      (tester) async {
    await pumpScreen(tester, const Size(400, 800));
    await tester.tap(find.text('Milk'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Typed');
    tester.view.physicalSize = const Size(1000, 700);
    await tester.pumpAndSettle();
    expect(find.text('Typed'), findsOneWidget);
    expect(find.text('Products'), findsOneWidget);
  });

  testWidgets(
      'wide layout shows details beside the list, and rotating keeps '
      'what was typed', (tester) async {
    await pumpScreen(tester, const Size(1000, 700));
    await tester.tap(find.text('Milk'));
    await tester.pumpAndSettle();
    expect(find.text('Product details'), findsOneWidget);
    expect(find.text('Products'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Typed');
    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(find.text('Typed'), findsOneWidget);
    expect(find.text('Products'), findsNothing);
  });
}
