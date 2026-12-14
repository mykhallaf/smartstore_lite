import 'package:flutter/foundation.dart';
import '../core/errors/app_exceptions.dart';
import '../core/utils/validators.dart';
import '../data/models/location_model.dart';
import '../data/models/product_model.dart';
import '../data/models/stock_movement_model.dart';
import '../data/repositories/movement_repository.dart';
import '../services/notification_service.dart';

extension MovementTypeLabel on MovementType {
  /// Short name for buttons and history entries.
  String get label => switch (this) {
    MovementType.stockIn => 'Stock in',
    MovementType.stockOut => 'Stock out',
    MovementType.adjustment => 'Adjustment',
    MovementType.transfer => 'Transfer',
  };
}

/// State of the Stock Movements screen: the movement being entered, the
/// selected product's stock at every location, and its history.
class StockMovementViewModel extends ChangeNotifier {
  final MovementRepository _repository;
  final String _userId;
  final String? _userDefaultLocationId;
  final NotificationService? _notifications;
  final bool Function()? _isManager;

  List<Product> _products = [];
  List<StoreLocation> _locations = [];
  String? _barcode;
  MovementType _type = MovementType.stockIn;
  String? _locationId;
  String? _destinationId;
  bool _increase = true;
  Map<String, int> _stock = {};
  List<StockMovement> _history = [];
  bool _isLoading = true;
  bool _isBusy = false;
  String? _message;
  bool _messageIsError = false;

  /// [initialBarcode] preselects a product, e.g. when opened from a
  /// notification.
  StockMovementViewModel(
      this._repository, {
        required String userId,
        String? initialBarcode,
        String? userDefaultLocationId,
        NotificationService? notifications,
        bool Function()? isManager,
      })  : _userId = userId,
        _userDefaultLocationId = userDefaultLocationId,
        _barcode = initialBarcode,
        _notifications = notifications,
        _isManager = isManager;

  /// Only managers can mark a flagged movement as reviewed.
  bool get canReview => _isManager?.call() ?? false;

  List<Product> get products => _products;
  List<StoreLocation> get locations => _locations;
  String? get barcode => _barcode;
  MovementType get type => _type;

  /// Where stock arrives (in, adjustment) or leaves (out, transfer source).
  String? get locationId => _locationId;

  /// Transfer destination only.
  String? get destinationId => _destinationId;

  /// For an adjustment: true adds stock, false removes it.
  bool get increase => _increase;

  /// Quantity of the selected product per location id.
  Map<String, int> get stock => _stock;
  List<StockMovement> get history => _history;
  bool get isLoading => _isLoading;
  bool get isBusy => _isBusy;
  String? get message => _message;
  bool get messageIsError => _messageIsError;

  Product? get product {
    for (final p in _products) {
      if (p.barcode == _barcode) return p;
    }
    return null;
  }

  /// True when the movement takes stock away from [locationId].
  bool get removesStock =>
      _type == MovementType.stockOut ||
          _type == MovementType.transfer ||
          (_type == MovementType.adjustment && !_increase);

  /// Quantity at [locationId] that can still be taken out.
  int get available => _stock[_locationId] ?? 0;

  String locationName(String? id) {
    for (final l in _locations) {
      if (l.id == id) return l.name;
    }
    return 'Unknown location';
  }

  Future<void> load() async {
    _isLoading = true;
    notifyListeners();
    try {
      _products = await _repository.getProducts();
      _locations = await _repository.getLocations();
      if (!_locations.any((l) => l.id == _locationId)) {
        _locationId = _locations.isEmpty ? null : _locations.first.id;
      }
      if (!_locations.any((l) => l.id == _destinationId)) {
        _destinationId = _locations.length < 2 ? null : _locations[1].id;
      }
      if (product == null) _barcode = null;
      await _loadProductData();
    } catch (_) {
      _setMessage('Could not load products and locations.', isError: true);
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<void> selectProduct(String? barcode) async {
    _barcode = barcode;
    _message = null;
    await _loadProductData();
    notifyListeners();
  }

  void setType(MovementType type) {
    _type = type;
    _message = null;
    notifyListeners();
  }

  void setLocation(String? id) {
    _locationId = id;
    notifyListeners();
  }

  void setDestination(String? id) {
    _destinationId = id;
    notifyListeners();
  }

  void setIncrease(bool increase) {
    _increase = increase;
    notifyListeners();
  }

  /// The product whose name, brand or barcode contains every word of
  /// [query], for voice commands such as "find Juhayna milk".
  Product? findProduct(String query) {
    final words =
    query.toLowerCase().split(' ').where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return null;
    for (final p in _products) {
      final text = '${p.name} ${p.brand} ${p.barcode}'.toLowerCase();
      if (words.every(text.contains)) return p;
    }
    return null;
  }

  /// A sentence to read aloud, e.g. "Milk: 12 at Main Retail Store, 3 at
  /// Central Warehouse."
  String stockSentence() {
    final p = product;
    if (p == null) return 'No product selected.';
    final parts = [
      for (final l in _locations) '${_stock[l.id] ?? 0} at ${l.name}',
    ];
    return '${p.name}: ${parts.join(', ')}.';
  }

  /// Validates and records the movement. Returns true when it was saved, so
  /// the screen can clear the quantity field.
  Future<bool> submit(String quantityText) async {
    final error = _validate(quantityText);
    if (error != null) {
      _setMessage(error, isError: true);
      notifyListeners();
      return false;
    }
    final quantity = int.parse(quantityText.trim());
    final code = _barcode!;
    final location = _locationId!;

    _isBusy = true;
    _message = null;
    notifyListeners();
    var saved = false;
    try {
      await switch (_type) {
        MovementType.stockIn => _repository.stockIn(
          barcode: code,
          locationId: location,
          quantity: quantity,
          userId: _userId,
        ),
        MovementType.stockOut => _repository.stockOut(
          barcode: code,
          locationId: location,
          quantity: quantity,
          userId: _userId,
        ),
        MovementType.adjustment => _repository.adjust(
          barcode: code,
          locationId: location,
          delta: _increase ? quantity : -quantity,
          userId: _userId,
        ),
        MovementType.transfer => _repository.transfer(
          barcode: code,
          fromLocationId: location,
          toLocationId: _destinationId!,
          quantity: quantity,
          userId: _userId,
        ),
      };
      saved = true;
      _setMessage('${_type.label} of $quantity recorded.', isError: false);
      await _loadProductData();

      final currentProduct = product;
      if (currentProduct != null) {
        if (_type == MovementType.transfer &&
            _destinationId == _userDefaultLocationId) {
          await _notifications?.showIncomingTransferAlert(
            productName: currentProduct.name,
            quantity: quantity,
            destinationName: locationName(_destinationId),
          );
        }
        final totalStock = _stock.values.fold<int>(0, (sum, qty) => sum + qty);
        if (removesStock && totalStock < currentProduct.lowStockThreshold) {
          await _notifications?.showLowStockAlert(
            barcode: currentProduct.barcode,
            productName: currentProduct.name,
            currentStock: totalStock,
            threshold: currentProduct.lowStockThreshold,
          );
        }
      }
    } on AppException catch (e) {
      _setMessage(e.message, isError: true);
    } catch (_) {
      _setMessage('Could not record the movement. Please try again.',
          isError: true);
    }
    _isBusy = false;
    notifyListeners();
    return saved;
  }

  /// A manager confirms a movement that synchronisation flagged as making
  /// stock negative. The rule is enforced here, not only by hiding the
  /// button, so Staff cannot call it either.
  Future<bool> resolveReview(String movementId) async {
    var resolved = false;
    try {
      if (!canReview) throw const PermissionDeniedException();
      await _repository.resolveReview(movementId);
      await _loadProductData();
      _setMessage('Movement marked as reviewed.', isError: false);
      resolved = true;
    } on AppException catch (e) {
      _setMessage(e.message, isError: true);
    } catch (_) {
      _setMessage('Could not update the movement. Please try again.',
          isError: true);
    }
    notifyListeners();
    return resolved;
  }

  /// The first rule [quantityText] and the current choices break, or null.
  String? _validate(String quantityText) {
    if (product == null) return 'Select a product';
    if (_locationId == null) return 'Select a location';
    final quantityError = Validators.validatePositiveQuantity(quantityText);
    if (quantityError != null) return quantityError;
    if (_type == MovementType.transfer) {
      final locationError =
      Validators.validateTransferLocations(_locationId, _destinationId);
      if (locationError != null) return locationError;
    }
    if (removesStock) {
      return Validators.validateStockOut(
        int.parse(quantityText.trim()),
        available,
      );
    }
    return null;
  }

  Future<void> _loadProductData() async {
    final code = _barcode;
    if (code == null) {
      _stock = {};
      _history = [];
      return;
    }
    _stock = {
      for (final l in _locations) l.id: await _repository.getStock(code, l.id),
    };
    _history = await _repository.getHistory(code);
  }

  void _setMessage(String message, {required bool isError}) {
    _message = message;
    _messageIsError = isError;
  }
}