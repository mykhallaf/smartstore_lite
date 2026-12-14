import 'package:uuid/uuid.dart';
import '../datasources/local/database_helper.dart';
import '../models/location_model.dart';
import '../models/product_model.dart';
import '../models/stock_movement_model.dart';

/// The only place the Stock Movements screen gets its data from. Every
/// movement is written to SQLite and queued for upload in one transaction.
class MovementRepository {
  final DatabaseHelper _db;
  final Uuid _uuid;

  MovementRepository(this._db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  Future<List<Product>> getProducts() => _db.getAllProducts();

  Future<List<StoreLocation>> getLocations() => _db.getAllLocations();

  /// Quantity of [barcode] at [locationId], calculated from the ledger.
  Future<int> getStock(String barcode, String locationId) =>
      _db.getStockForProductAtLocation(barcode, locationId);

  /// Newest first; a transfer appears once, with both locations.
  Future<List<StockMovement>> getHistory(String barcode) =>
      _db.getMovementHistory(barcode);

  /// Marks a movement flagged by synchronisation as reviewed.
  Future<void> resolveReview(String movementId) =>
      _db.resolveMovementReview(movementId);

  Future<void> stockIn({
    required String barcode,
    required String locationId,
    required int quantity,
    required String userId,
  }) =>
      _db.recordMovement(_movement(
        barcode: barcode,
        type: MovementType.stockIn,
        to: locationId,
        quantity: quantity,
        userId: userId,
      ));

  Future<void> stockOut({
    required String barcode,
    required String locationId,
    required int quantity,
    required String userId,
  }) =>
      _db.recordMovement(_movement(
        barcode: barcode,
        type: MovementType.stockOut,
        from: locationId,
        quantity: quantity,
        userId: userId,
      ));

  /// [delta] is positive to add stock and negative to remove it.
  Future<void> adjust({
    required String barcode,
    required String locationId,
    required int delta,
    required String userId,
  }) =>
      _db.recordMovement(_movement(
        barcode: barcode,
        type: MovementType.adjustment,
        to: locationId,
        quantity: delta,
        userId: userId,
      ));

  /// Out of one location and in to the other, as one database transaction.
  Future<void> transfer({
    required String barcode,
    required String fromLocationId,
    required String toLocationId,
    required int quantity,
    required String userId,
  }) =>
      _db.recordTransfer(
        productBarcode: barcode,
        fromLocationId: fromLocationId,
        toLocationId: toLocationId,
        quantity: quantity,
        userId: userId,
      );

  /// A new movement with a device-generated id, so uploading it twice can be
  /// detected by the sync service.
  StockMovement _movement({
    required String barcode,
    required MovementType type,
    String? from,
    String? to,
    required int quantity,
    required String userId,
  }) {
    return StockMovement(
      id: _uuid.v4(),
      productBarcode: barcode,
      type: type,
      fromLocationId: from,
      toLocationId: to,
      quantity: quantity,
      userId: userId,
      timestamp: DateTime.now().millisecondsSinceEpoch,
    );
  }
}
