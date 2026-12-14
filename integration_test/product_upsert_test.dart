import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:smartstore_lite/core/config/app_config.dart';
import 'package:smartstore_lite/core/errors/app_exceptions.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/models/stock_movement_model.dart';
import 'package:smartstore_lite/data/models/user_model.dart';
import 'package:smartstore_lite/services/sync_service.dart';

class _InMemoryCloudGateway implements RemoteSyncGateway {
  final products = <String, JsonMap>{};
  final locations = <String, JsonMap>{};
  final movements = <String, JsonMap>{};
  final users = <String, JsonMap>{};

  @override
  Future<JsonMap> pushProduct(JsonMap data) async {
    final barcode = data['barcode'] as String;
    final current = products[barcode];
    final currentUpdatedAt = current?['updated_at'];
    final incomingUpdatedAt = data['updated_at'];
    if (current == null ||
        (incomingUpdatedAt is num &&
            (currentUpdatedAt is! num ||
                incomingUpdatedAt > currentUpdatedAt))) {
      products[barcode] = data;
    }
    return products[barcode]!;
  }

  @override
  Future<void> pushUser(JsonMap data) async {
    users[data['uid'] as String] = data;
  }

  @override
  Future<void> pushLocation(JsonMap data) async {
    locations[data['id'] as String] = data;
  }

  @override
  Future<void> deleteLocation(String id) async {
    locations.remove(id);
  }

  @override
  Future<void> pushMovement(JsonMap data) async {
    movements[data['id'] as String] = data;
  }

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

        const user = AppUser(
          uid: 'u1',
          email: 'staff@example.test',
          name: 'Test Staff',
          role: UserRole.staff,
        );
        await db.upsertUser(user);
        await db.setUserDefaultLocationOffline(user, 'loc_store_main');
        expect(
          (await db.getUserByUid('u1'))?.defaultLocationId,
          'loc_store_main',
        );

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

        // The database must reject malformed movement shapes even when a
        // caller bypasses the screen-level form validation.
        await expectLater(
          db.recordMovement(StockMovement(
            id: 'invalid-stock-out-$now',
            productBarcode: barcode,
            type: MovementType.stockOut,
            fromLocationId: 'loc_store_main',
            quantity: -2,
            userId: 'u1',
            timestamp: now,
          )),
          throwsA(isA<ValidationException>()),
        );
        await expectLater(
          db.recordMovement(StockMovement(
            id: 'invalid-transfer-$now',
            productBarcode: barcode,
            type: MovementType.transfer,
            fromLocationId: 'loc_store_main',
            toLocationId: 'loc_warehouse_1',
            quantity: 1,
            userId: 'u1',
            timestamp: now,
          )),
          throwsA(isA<ValidationException>()),
        );

        // A local movement UUID is idempotent too: replaying the same command
        // must not double the ledger quantity or enqueue a second upload.
        final replayedMovement = StockMovement(
          id: 'local-replay-$now',
          productBarcode: barcode,
          type: MovementType.stockIn,
          toLocationId: 'loc_store_main',
          quantity: 1,
          userId: 'u1',
          timestamp: now,
        );
        await db.recordMovement(replayedMovement);
        await db.recordMovement(replayedMovement);
        expect(
          await db.getStockForProductAtLocation(barcode, 'loc_store_main'),
          1,
        );
        final replayChanges = await db.getPendingChanges();
        expect(
          replayChanges.where((change) => change.entityId == replayedMovement.id),
          hasLength(1),
        );

        await db.recordMovement(StockMovement(
          id: 'in-$now',
          productBarcode: barcode,
          type: MovementType.stockIn,
          toLocationId: 'loc_store_main',
          quantity: 10,
          userId: 'u1',
          timestamp: now,
        ));
        // An invalid transfer must roll back without changing either side
        // or creating one half of a transfer in the ledger.
        await expectLater(
          db.recordTransfer(
            productBarcode: barcode,
            fromLocationId: 'loc_store_main',
            toLocationId: 'loc_warehouse_1',
            quantity: 99,
            userId: 'u1',
          ),
          throwsA(isA<InsufficientStockException>()),
        );
        expect(
          await db.getStockForProductAtLocation(barcode, 'loc_store_main'),
          11,
        );
        expect(
          await db.getStockForProductAtLocation(barcode, 'loc_warehouse_1'),
          0,
        );

        await db.recordTransfer(
          productBarcode: barcode,
          fromLocationId: 'loc_store_main',
          toLocationId: 'loc_warehouse_1',
          quantity: 4,
          userId: 'u1',
        );

        expect(
          await db.getStockForProductAtLocation(barcode, 'loc_store_main'),
          7,
        );
        expect(
          await db.getStockForProductAtLocation(barcode, 'loc_warehouse_1'),
          4,
        );

        // Firestore can publish the two transfer documents in separate
        // snapshots. The receiver must defer the first leg and apply both
        // legs together only after its partner arrives.
        final remoteTransferGroup = 'remote-transfer-group-$now';
        final remoteOut = StockMovement(
          id: 'remote-out-$now',
          productBarcode: barcode,
          type: MovementType.transfer,
          fromLocationId: 'loc_store_main',
          quantity: 2,
          userId: 'u2',
          timestamp: now + 10,
          transferGroupId: remoteTransferGroup,
        );
        final remoteIn = StockMovement(
          id: 'remote-in-$now',
          productBarcode: barcode,
          type: MovementType.transfer,
          toLocationId: 'loc_warehouse_1',
          quantity: 2,
          userId: 'u2',
          timestamp: now + 10,
          transferGroupId: remoteTransferGroup,
        );
        await sync.applyRemoteMovements(
          [remoteOut.toMap()],
          notifyIncomingTransfers: true,
        );
        expect(sync.deferredMovementCount, 1);
        expect(
          await db.getStockForProductAtLocation(barcode, 'loc_store_main'),
          7,
        );
        expect(
          await db.getStockForProductAtLocation(barcode, 'loc_warehouse_1'),
          4,
        );

        await sync.applyRemoteMovements(
          [remoteOut.toMap(), remoteIn.toMap()],
          notifyIncomingTransfers: true,
        );
        expect(sync.deferredMovementCount, 0);
        expect(
          await db.getStockForProductAtLocation(barcode, 'loc_store_main'),
          5,
        );
        expect(
          await db.getStockForProductAtLocation(barcode, 'loc_warehouse_1'),
          6,
        );

        // If a grouped transfer would make its source negative, both legs
        // must be persisted in one transaction and marked for manager review.
        final conflictingGroup = 'remote-conflicting-transfer-$now';
        await sync.applyRemoteMovements([
          StockMovement(
            id: 'conflict-out-$now',
            productBarcode: barcode,
            type: MovementType.transfer,
            fromLocationId: 'loc_store_main',
            quantity: 99,
            userId: 'u2',
            timestamp: now + 20,
            transferGroupId: conflictingGroup,
          ).toMap(),
          StockMovement(
            id: 'conflict-in-$now',
            productBarcode: barcode,
            type: MovementType.transfer,
            toLocationId: 'loc_warehouse_1',
            quantity: 99,
            userId: 'u2',
            timestamp: now + 20,
            transferGroupId: conflictingGroup,
          ).toMap(),
        ]);
        final conflictedHistory = await db.getMovementHistory(barcode);
        final conflictedTransfer = conflictedHistory.firstWhere(
          (movement) => movement.transferGroupId == conflictingGroup,
        );
        expect(conflictedTransfer.needsReview, isTrue);

        // A newer edit from another device wins the cloud LWW comparison.
        // The device uploading its older offline edit must then reconcile its
        // local row to the cloud winner instead of silently keeping stale data.
        gateway.products[barcode] = product
            .copyWith(name: 'Remote Winner', updatedAt: now + 100)
            .toMap();

        final synced = await sync.syncPendingChanges();
        expect(synced, greaterThanOrEqualTo(4));
        expect(gateway.products[barcode]?['name'], 'Remote Winner');
        expect((await db.getProduct(barcode))?.name, 'Remote Winner');
        expect(gateway.users['u1']?['defaultLocationId'], 'loc_store_main');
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