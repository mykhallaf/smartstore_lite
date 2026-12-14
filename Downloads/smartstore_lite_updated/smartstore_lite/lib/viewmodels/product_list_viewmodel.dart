import 'package:flutter/foundation.dart';
import '../data/models/location_model.dart';
import '../data/models/product_model.dart';
import '../data/repositories/product_repository.dart';

enum ProductSort {
  name('Name'),
  priceLowToHigh('Price: low to high'),
  priceHighToLow('Price: high to low');

  final String label;
  const ProductSort(this.label);
}

class ProductListViewModel extends ChangeNotifier {
  final ProductRepository _repository;

  List<Product> _all = [];
  List<StoreLocation> _locations = [];
  Set<String> _atLocation = {};
  String _query = '';
  String? _category;
  String? _locationId;
  ProductSort _sort = ProductSort.name;
  bool _isGrid = false;
  bool _isLoading = true;
  String? _errorMessage;

  ProductListViewModel(this._repository);

  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  List<StoreLocation> get locations => _locations;
  String? get category => _category;
  String? get locationId => _locationId;
  ProductSort get sort => _sort;
  bool get isGrid => _isGrid;

  List<String> get categories =>
      _all.map((p) => p.category).toSet().toList()..sort();

  /// The products to show: searched, filtered, then sorted.
  List<Product> get products {
    final words = _query.toLowerCase().split(' ').where((w) => w.isNotEmpty);
    final result = _all.where((p) {
      if (_category != null && p.category != _category) return false;
      if (_locationId != null && !_atLocation.contains(p.barcode)) return false;
      final text = '${p.name} ${p.brand} ${p.barcode}'.toLowerCase();
      return words.every(text.contains);
    }).toList();

    result.sort((a, b) => switch (_sort) {
          ProductSort.name =>
            a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          ProductSort.priceLowToHigh => a.price.compareTo(b.price),
          ProductSort.priceHighToLow => b.price.compareTo(a.price),
        });
    return result;
  }

  Future<void> load() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _all = await _repository.getProducts();
      _locations = await _repository.getLocations();
      // A filter value that no longer exists would break its dropdown.
      if (!categories.contains(_category)) _category = null;
      if (!_locations.any((l) => l.id == _locationId)) _locationId = null;
      await _loadLocationStock();
    } catch (_) {
      _errorMessage = 'Could not load products.';
    }
    _isLoading = false;
    notifyListeners();
  }

  void search(String query) {
    _query = query;
    notifyListeners();
  }

  void setCategory(String? category) {
    _category = category;
    notifyListeners();
  }

  Future<void> setLocation(String? locationId) async {
    _locationId = locationId;
    await _loadLocationStock();
    notifyListeners();
  }

  void setSort(ProductSort sort) {
    _sort = sort;
    notifyListeners();
  }

  void toggleView() {
    _isGrid = !_isGrid;
    notifyListeners();
  }

  Future<void> _loadLocationStock() async {
    final id = _locationId;
    _atLocation = id == null ? {} : await _repository.getBarcodesInStock(id);
  }
}
