import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/models/location_model.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/models/stock_movement_model.dart';
import 'package:smartstore_lite/services/sync_service.dart';

/// A gateway that is never used: the tests call the download steps directly.
class _NoGateway implements RemoteSyncGateway {
  @override
  Future<JsonMap> pushProduct(JsonMap data) async => data;

  @override
  Future<void> pushUser(JsonMap data) async {}

  @override
  Future<void> pushLocation(JsonMap data) async {}

  @override
  Future<void> deleteLocation(String id) async {}

  @override
  Future<void> pushMovement(JsonMap data) async {}

  @override
  Stream<List<JsonMap>> watchProducts() => const Stream.empty();

  @override
  Stream<List<JsonMap>> watchLocations() => const Stream.empty();

  @override
  Stream<List<JsonMap>> watchMovements() => const Stream.empty();
}

/// Follows the same rule as [DatabaseHelper]: a movement is only saved when
/// its product and locations are already on the device.
class _PullDb implements DatabaseHelper {
  final products = <String>{};
  final locations = <String>{};
  final savedMovementIds = <String>[];
  final conflictIds = <String>{};

  @override
  Future<bool> applyRemoteProduct(Product remote) async {
    products.add(remote.barcode);
    return true;
  }

  @override
  Future<bool> applyRemoteLocation(StoreLocation remote) async {
    locations.add(remote.id);
    return true;
  }

  @override
  Future<RemoteMovementResult> applyRemoteMovementResult(
    StockMovement remote,
  ) async {
    if (savedMovementIds.contains(remote.id)) {
      return RemoteMovementResult.duplicate;
    }
    final ids = [remote.fromLocationId, remote.toLocationId].whereType<String>();
    if (!products.contains(remote.productBarcode) ||
        ids.any((id) => !locations.contains(id))) {
      return RemoteMovementResult.deferred;
    }
    savedMovementIds.add(remote.id);
    return conflictIds.contains(remote.id)
        ? RemoteMovementResult.conflict
        : RemoteMovementResult.applied;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const product = Product(
    barcode: '6223001361022',
    name: 'Juhayna Milk',
    brand: 'Juhayna',
    category: 'Dairy',
    imageUrl: '',
    price: 35,
    updatedAt: 1000,
  );
  const shop = StoreLocation(id: 'shop', name: 'Shop', type: 'store');
  const warehouse =
      StoreLocation(id: 'wh', name: 'Warehouse', type: 'warehouse');

  StockMovement stockIn(String id, int timestamp, {String to = 'shop'}) =>
      StockMovement(
        id: id,
        productBarcode: product.barcode,
        type: MovementType.stockIn,
        toLocationId: to,
        quantity: 10,
        userId: 'u1',
        timestamp: timestamp,
      );

  group('SyncService downloads', () {
    test('a movement that arrives before its product is kept, then applied',
        () async {
      final db = _PullDb();
      final sync = SyncService(db, _NoGateway());

      await sync.applyRemoteLocations([shop.toMap()]);
      await sync.applyRemoteMovements([stockIn('m1', 1001).toMap()]);

      expect(db.savedMovementIds, isEmpty);
      expect(sync.deferredMovementCount, 1);

      await sync.applyRemoteProducts([product.toMap()]);

      expect(db.savedMovementIds, ['m1']);
      expect(sync.deferredMovementCount, 0);
    });

    test('a movement that arrives before its location is kept, then applied',
        () async {
      final db = _PullDb();
      final sync = SyncService(db, _NoGateway());

      await sync.applyRemoteProducts([product.toMap()]);
      await sync.applyRemoteMovements([stockIn('m1', 1001, to: 'wh').toMap()]);

      expect(db.savedMovementIds, isEmpty);
      expect(sync.deferredMovementCount, 1);

      // A location the movement does not use must not release it.
      await sync.applyRemoteLocations([shop.toMap()]);
      expect(db.savedMovementIds, isEmpty);

      await sync.applyRemoteLocations([warehouse.toMap()]);

      expect(db.savedMovementIds, ['m1']);
      expect(sync.deferredMovementCount, 0);
    });

    test('movements are applied oldest first, whatever order they arrive',
        () async {
      final db = _PullDb();
      final sync = SyncService(db, _NoGateway());
      await sync.applyRemoteProducts([product.toMap()]);
      await sync.applyRemoteLocations([shop.toMap()]);

      await sync.applyRemoteMovements([
        stockIn('newest', 3000).toMap(),
        stockIn('oldest', 1000).toMap(),
        stockIn('middle', 2000).toMap(),
      ]);

      expect(db.savedMovementIds, ['oldest', 'middle', 'newest']);
    });

    test('a movement already on the device is not kept waiting', () async {
      final db = _PullDb();
      final sync = SyncService(db, _NoGateway());
      await sync.applyRemoteProducts([product.toMap()]);
      await sync.applyRemoteLocations([shop.toMap()]);

      final movement = stockIn('m1', 1001).toMap();
      await sync.applyRemoteMovements([movement]);
      await sync.applyRemoteMovements([movement]);

      expect(db.savedMovementIds, ['m1']);
      expect(sync.deferredMovementCount, 0);
    });

    test('a conflicting movement is saved once and not retried', () async {
      final db = _PullDb()..conflictIds.add('m1');
      final sync = SyncService(db, _NoGateway());
      await sync.applyRemoteProducts([product.toMap()]);
      await sync.applyRemoteLocations([shop.toMap()]);

      await sync.applyRemoteMovements([stockIn('m1', 1001).toMap()]);
      await sync.applyRemoteProducts([product.toMap()]);

      expect(db.savedMovementIds, ['m1']);
      expect(sync.deferredMovementCount, 0);
    });
  });
}
