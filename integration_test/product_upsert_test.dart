import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:smartstore_lite/core/config/app_config.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/models/location_model.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/models/stock_movement_model.dart';
import 'package:smartstore_lite/services/sync_service.dart';

class _InMemoryCloudGateway implements RemoteSyncGateway {
  final products = <String, JsonMap>{};
  final locations = <String, JsonMap>{};
  final movements = <String, JsonMap>{};

  @override
  Future<void> pushProduct(JsonMap data) async =>
      products[data['barcode'] as String] = data;

  @override
  Future<void> pushLocation(JsonMap data) async =>
      locations[data['id'] as String] = data;

  @override
  Future<void> pushMovement(JsonMap data) async =>
      movements[data['id'] as String] = data;

  @override
  Stream<List<JsonMap>> watchProducts() => const Stream.empty();

  @override
  Stream<List<JsonMap>> watchLocations() => const Stream.empty();

  @override
  Stream<List<JsonMap>> watchMovements() => const Stream.empty();
}

/// Runs on an Android emulator/device because SQLCipher is native.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'add product offline -> transfer -> reconnect syncs and resolves conflicts',
          (tester) async {
        final db = DatabaseHelper(AppConfig.fromEnvironment().dbPassword);
        final gateway = _InMemoryCloudGateway();
        final sync = SyncService(db, gateway);

        final now = DateTime.now().millisecondsSinceEpoch;
        final barcode = 'test-$now';
        final product = Product(
          barcode: barcode,
          name: 'Juhayna Milk',
          brand: 'Juhayna',
          category: 'Dairy',
          imageUrl: '',
          price: 30,
          updatedAt: now,
        );

        await db.upsertProductOffline(product);
        await db.addLocationOffline(StoreLocation(
          id: 'loc_test_$now',
          name: 'Test Warehouse',
          type: 'warehouse',
        ));
        await db.recordMovement(StockMovement(
          id: 'in-$now',
          productBarcode: barcode,
          type: MovementType.stockIn,
          toLocationId: 'loc_store_main',
          quantity: 10,
          userId: 'u1',
          timestamp: now,
        ));
        await db.recordTransfer(
          productBarcode: barcode,
          fromLocationId: 'loc_store_main',
          toLocationId: 'loc_warehouse_1',
          quantity: 4,
          userId: 'u1',
        );

        expect(
          await db.getStockForProductAtLocation(barcode, 'loc_store_main'),
          6,
        );
        expect(
          await db.getStockForProductAtLocation(barcode, 'loc_warehouse_1'),
          4,
        );

        final synced = await sync.syncPendingChanges();
        expect(synced, greaterThanOrEqualTo(5));
        expect(gateway.products.containsKey(barcode), isTrue);
        expect(gateway.locations['loc_test_$now']?['name'], 'Test Warehouse');
        expect(await db.getPendingChanges(), isEmpty);

        final flagged = await db.applyRemoteMovement(StockMovement(
          id: 'remote-conflict-$now',
          productBarcode: barcode,
          type: MovementType.stockOut,
          fromLocationId: 'loc_store_main',
          quantity: 9,
          userId: 'u2',
          timestamp: now + 50,
        ));
        expect(flagged, isTrue);

        final duplicateFlagged = await db.applyRemoteMovement(StockMovement(
          id: 'remote-conflict-$now',
          productBarcode: barcode,
          type: MovementType.stockOut,
          fromLocationId: 'loc_store_main',
          quantity: 9,
          userId: 'u2',
          timestamp: now + 50,
        ));
        expect(duplicateFlagged, isFalse);

        await db.lockDatabase();
      });
}