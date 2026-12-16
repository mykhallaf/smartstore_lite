import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/core/errors/app_exceptions.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/datasources/remote/open_food_facts_service.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/repositories/product_repository.dart';

/// A scripted Open Food Facts service: no network.
class _Api implements OpenFoodFactsService {
  Object? failWith;
  int calls = 0;
  Map<String, dynamic> body = {
    'status': 1,
    'product': {
      'product_name': 'Juhayna Milk',
      'brands': 'Juhayna',
      'categories': 'Dairy, Milk',
    },
  };

  @override
  Future<Map<String, dynamic>> fetchProductJson(String barcode) async {
    calls++;
    final error = failWith;
    if (error != null) throw error;
    return body;
  }

  @override
  Future<Product> fetchProductByBarcode(String barcode) async =>
      Product.fromOpenFoodFactsJson(barcode, await fetchProductJson(barcode));
}

/// Only the api_cache table, held in memory.
class _CacheDb implements DatabaseHelper {
  final cache = <String, String>{};

  @override
  Future<void> cacheApiResponse(String barcode, String responseJson) async =>
      cache[barcode] = responseJson;

  @override
  Future<String?> getCachedApiResponse(String barcode) async => cache[barcode];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Api api;
  late _CacheDb db;
  late ProductRepository repository;

  setUp(() {
    api = _Api();
    db = _CacheDb();
    repository = ProductRepository(db, api);
  });

  test('a successful lookup parses the product and caches the raw JSON',
      () async {
    final product = await repository.lookup('6223001361022');
    expect(product.name, 'Juhayna Milk');
    expect(product.category, 'Dairy');
    expect(jsonDecode(db.cache['6223001361022']!), api.body);
  });

  test('offline, the cached answer is used', () async {
    await repository.lookup('6223001361022');
    api.failWith = const NetworkException();
    final product = await repository.lookup('6223001361022');
    expect(product.name, 'Juhayna Milk');
    expect(api.calls, 2, reason: 'the API is always asked first');
  });

  test('a server error also falls back to the cache', () async {
    await repository.lookup('6223001361022');
    api.failWith = const ApiServerException();
    expect((await repository.lookup('6223001361022')).name, 'Juhayna Milk');
  });

  test('offline with nothing cached rethrows the network error', () async {
    api.failWith = const NetworkException();
    await expectLater(
      repository.lookup('6223001361022'),
      throwsA(isA<NetworkException>()),
    );
  });

  test('product not found is shown, never answered from the cache', () async {
    await repository.lookup('6223001361022');
    api.failWith = const ProductNotFoundException('6223001361022');
    await expectLater(
      repository.lookup('6223001361022'),
      throwsA(isA<ProductNotFoundException>()),
    );
  });

  test('a not-found answer is not cached', () async {
    api.failWith = const ProductNotFoundException('1');
    await expectLater(
        repository.lookup('1'), throwsA(isA<ProductNotFoundException>()));
    expect(db.cache, isEmpty);
  });
}
