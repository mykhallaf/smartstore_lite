import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/errors/app_exceptions.dart';
import '../datasources/local/database_helper.dart';
import '../datasources/remote/open_food_facts_service.dart';
import '../models/location_model.dart';
import '../models/product_model.dart';

/// The only place view-models get product data from. It decides whether a
/// value comes from SQLite or from Open Food Facts.
class ProductRepository {
  /// Where Settings saves the default low-stock threshold.
  static const thresholdKey = 'default_low_stock_threshold';

  Future<int> getDefaultThreshold() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(thresholdKey) ?? 5;
  }

  final DatabaseHelper _db;
  final OpenFoodFactsService _api;

  ProductRepository(this._db, this._api);

  Future<List<Product>> getProducts() => _db.getAllProducts();

  Future<Product?> getProduct(String barcode) => _db.getProduct(barcode);

  Future<List<StoreLocation>> getLocations() => _db.getAllLocations();

  Future<Set<String>> getBarcodesInStock(String locationId) =>
      _db.getBarcodesInStock(locationId);

  /// Saves locally and queues the change for upload.
  Future<void> save(Product product) => _db.upsertProductOffline(product);

  /// Quantity of one product at every location, calculated from the ledger.
  Future<Map<StoreLocation, int>> getStockByLocation(String barcode) async {
    final result = <StoreLocation, int>{};
    for (final location in await _db.getAllLocations()) {
      result[location] =
          await _db.getStockForProductAtLocation(barcode, location.id);
    }
    return result;
  }

  /// Asks the API first and caches the answer. If the API can't be reached,
  /// falls back to the cached answer, and rethrows when there is none.
  Future<Product> lookup(String barcode) async {
    try {
      final json = await _api.fetchProductJson(barcode);
      await _db.cacheApiResponse(barcode, jsonEncode(json));
      return Product.fromOpenFoodFactsJson(barcode, json);
    } on AppException catch (e) {
      if (e is! NetworkException && e is! ApiServerException) rethrow;
      final cached = await _db.getCachedApiResponse(barcode);
      if (cached == null) rethrow;
      return Product.fromOpenFoodFactsJson(
        barcode,
        jsonDecode(cached) as Map<String, dynamic>,
      );
    }
  }
}
