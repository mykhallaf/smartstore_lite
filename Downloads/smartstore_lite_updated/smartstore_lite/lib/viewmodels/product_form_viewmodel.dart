import 'package:flutter/foundation.dart';
import '../core/errors/app_exceptions.dart';
import '../core/utils/validators.dart';
import '../data/models/location_model.dart';
import '../data/models/product_model.dart';
import '../data/repositories/product_repository.dart';

/// State for adding a product ([barcode] is null) or editing an existing one.
class ProductFormViewModel extends ChangeNotifier {
  final ProductRepository _repository;
  final String? barcode;

  Product? _product;
  Map<StoreLocation, int> _stock = {};
  int _defaultThreshold = 5;
  bool _isBusy = false;
  String? _message;

  ProductFormViewModel(this._repository, {this.barcode});

  bool get isEditing => barcode != null;
  bool get isBusy => _isBusy;
  String? get message => _message;

  /// The stored product, or the last barcode lookup result when adding.
  Product? get product => _product;
  Map<StoreLocation, int> get stock => _stock;

  /// The threshold a new product starts with, as chosen in Settings.
  int get defaultThreshold => _defaultThreshold;

  Future<void> load() async {
    final code = barcode;
    if (code == null) {
      await _run(() async {
        _defaultThreshold = await _repository.getDefaultThreshold();
      });
      return;
    }
    await _run(() async {
      _product = await _repository.getProduct(code);
      if (_product == null) {
        _message = 'This product is not saved on this device.';
        return;
      }
      _stock = await _repository.getStockByLocation(code);
    });
  }

  /// Returns the details found for [code], or null with [message] explaining
  /// why, so the user can type them in by hand.
  Future<Product?> lookup(String code) async {
    final error = Validators.validateBarcode(code);
    if (error != null) {
      _message = error;
      notifyListeners();
      return null;
    }
    Product? found;
    await _run(() async {
      found = await _repository.lookup(code.trim());
      _product = found;
    });
    return found;
  }

  /// Returns true when the product was stored.
  Future<bool> save({
    required String code,
    required String name,
    required String brand,
    required String category,
    required String price,
    required String threshold,
  }) async {
    final target = barcode ?? code.trim();
    final error = (isEditing ? null : Validators.validateBarcode(target)) ??
        Validators.validateRequiredText(name, 'Name') ??
        Validators.validatePrice(price) ??
        Validators.validatePositiveQuantity(threshold);
    if (error != null) {
      _message = error;
      notifyListeners();
      return false;
    }

    var saved = false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final previousUpdatedAt = _product?.updatedAt ?? 0;
    final updatedAt = now > previousUpdatedAt ? now : previousUpdatedAt + 1;
    await _run(() async {
      if (!isEditing && await _repository.getProduct(target) != null) {
        _message = 'A product with this barcode already exists.';
        return;
      }
      final trimmedCategory = category.trim();
      await _repository.save(Product(
        barcode: target,
        name: name.trim(),
        brand: brand.trim(),
        category: trimmedCategory.isEmpty ? 'Uncategorized' : trimmedCategory,
        imageUrl: _product?.barcode == target ? _product!.imageUrl : '',
        price: double.parse(price.trim()),
        lowStockThreshold: int.parse(threshold.trim()),
        updatedAt: updatedAt,
      ));
      saved = true;
    });
    return saved;
  }

  Future<void> _run(Future<void> Function() action) async {
    _isBusy = true;
    _message = null;
    notifyListeners();
    try {
      await action();
    } on AppException catch (e) {
      _message = e.message;
    } catch (_) {
      _message = 'Something went wrong. Please try again.';
    }
    _isBusy = false;
    notifyListeners();
  }
}
