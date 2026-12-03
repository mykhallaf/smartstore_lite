import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/core/errors/app_exceptions.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/datasources/remote/open_food_facts_service.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/repositories/product_repository.dart';
import 'package:smartstore_lite/viewmodels/product_form_viewmodel.dart';
import 'package:smartstore_lite/viewmodels/product_list_viewmodel.dart';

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

  test('search matches every word', () async {
    await save(ProductFormViewModel(repository));
    final vm = ProductListViewModel(repository);
    await vm.load();
    vm.search('juhayna milk');
    expect(vm.products, hasLength(1));
    vm.search('rice');
    expect(vm.products, isEmpty);
  });
}
