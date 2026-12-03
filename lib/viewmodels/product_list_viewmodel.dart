import 'package:flutter/foundation.dart';
import '../data/models/product_model.dart';
import '../data/repositories/product_repository.dart';

class ProductListViewModel extends ChangeNotifier {
  final ProductRepository _repository;

  List<Product> _all = [];
  String _query = '';
  bool _isLoading = true;
  String? _errorMessage;

  ProductListViewModel(this._repository);

  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  /// Products whose name, brand or barcode contain every word of the search.
  List<Product> get products {
    final words = _query.toLowerCase().split(' ').where((w) => w.isNotEmpty);
    return _all.where((p) {
      final text = '${p.name} ${p.brand} ${p.barcode}'.toLowerCase();
      return words.every(text.contains);
    }).toList();
  }

  Future<void> load() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _all = await _repository.getProducts();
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
}
