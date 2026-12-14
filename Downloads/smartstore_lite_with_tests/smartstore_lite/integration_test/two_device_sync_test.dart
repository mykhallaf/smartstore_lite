import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:smartstore_lite/core/config/app_config.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/models/location_model.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/repositories/movement_repository.dart';
import 'package:smartstore_lite/services/sync_service.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' show deleteDatabase, getDatabasesPath;

/// The cloud both "devices" talk to. It keeps the documents the way Firestore
/// would, and applies Last-Write-Wins to products.
class _SharedCloud {
  final products = <String, JsonMap>{};
  final locations = <String, JsonMap>{};
  final movements = <String, JsonMap>{};

  List<JsonMap> get productDocs => products.values.toList();
  List<JsonMap> get locationDocs => locations.values.toList();
  List<JsonMap> get movementDocs => movements.values.toList();
}

/// One device's connection to the shared cloud.
class _DeviceGateway implements RemoteSyncGateway {
  _DeviceGateway(this.cloud);

  final _SharedCloud cloud;

  @override
  Future<JsonMap> pushProduct(JsonMap data) async {
    final barcode = data['barcode'] as String;
    final current = cloud.products[barcode];
    final currentUpdatedAt = current?['updated_at'];
    final incomingUpdatedAt = data['updated_at'];
    if (current == null ||
        (incomingUpdatedAt is num &&
            (currentUpdatedAt is! num ||
                incomingUpdatedAt > currentUpdatedAt))) {
      cloud.products[barcode] = data;
    }
    return cloud.products[barcode]!;
  }

  @override
  Future<void> pushUser(JsonMap data) async {}

  @override
  Future<void> pushLocation(JsonMap data) async {
    cloud.locations[data['id'] as String] = data;
  }

  @override
  Future<void> deleteLocation(String id) async {
    cloud.locations.remove(id);
  }

  @override
  Future<void> pushMovement(JsonMap data) async {
    cloud.movements[data['id'] as String] = data;
  }

  @override
  Stream<List<JsonMap>> watchProducts() => const Stream.empty();

  @override
  Stream<List<JsonMap>> watchLocations() => const Stream.empty();

  @override
  Stream<List<JsonMap>> watchMovements() => const Stream.empty();
}

class _Device {
  _Device(String label, String password, _SharedCloud cloud)
      : name = 'it_${label}_${DateTime.now().microsecondsSinceEpoch}.db' {
    db = DatabaseHelper(password, dbName: name);
    movements = MovementRepository(db);
    sync = SyncService(db, _DeviceGateway(cloud));
  }

  final String name;
  late final DatabaseHelper db;
  late final MovementRepository movements;
  late final SyncService sync;

  /// Downloads everything in the cloud, products and locations first.
  Future<void> download(_SharedCloud cloud) async {
    await sync.applyRemoteProducts(cloud.productDocs);
    await sync.applyRemoteLocations(cloud.locationDocs);
    await sync.applyRemoteMovements(cloud.movementDocs);
  }

  Future<void> dispose() async {
    sync.dispose();
    await db.lockDatabase();
    await deleteDatabase(p.join(await getDatabasesPath(), name));
  }
}

const _store = 'loc_store_main';
const _warehouse = 'loc_warehouse_1';

/// Two devices on one emulator: two separate encrypted databases that only
/// share a fake cloud. Runs on an Android emulator/device because SQLCipher
/// is native. To try two real devices, run the app on both.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final password = AppConfig.fromEnvironment().dbPassword;
  late _SharedCloud cloud;
  late _Device a;
  late _Device b;
  late String barcode;

  Product product({required double price, required int updatedAt}) => Product(
        barcode: barcode,
        name: 'Juhayna Milk',
        brand: 'Juhayna',
        category: 'Dairy',
        imageUrl: '',
        price: price,
        updatedAt: updatedAt,
      );

  setUp(() async {
    cloud = _SharedCloud();
    a = _Device('a', password, cloud);
    b = _Device('b', password, cloud);
    barcode = '6224${DateTime.now().microsecondsSinceEpoch}';

    // Device A creates the product and receives 10 units, then goes online.
    await a.db.upsertProductOffline(product(price: 30, updatedAt: 1000));
    await a.movements.stockIn(
        barcode: barcode, locationId: _store, quantity: 10, userId: 'a');
    await a.sync.syncPendingChanges();
  });

  tearDown(() async {
    await a.dispose();
    await b.dispose();
  });

  Future<int> stock(_Device d, String location) =>
      d.movements.getStock(barcode, location);

  testWidgets('a second device receives the product and the same stock',
      (tester) async {
    expect(await b.db.getProduct(barcode), isNull);

    await b.download(cloud);

    expect((await b.db.getProduct(barcode))?.name, 'Juhayna Milk');
    expect(await stock(b, _store), 10);
  });

  testWidgets('movements that arrive before their product are applied once '
      'it arrives', (tester) async {
    // Movements first, as can happen when the three downloads overlap.
    await b.sync.applyRemoteMovements(cloud.movementDocs);
    expect(await stock(b, _store), 0);
    expect(b.sync.deferredMovementCount, greaterThan(0));

    await b.sync.applyRemoteProducts(cloud.productDocs);

    expect(b.sync.deferredMovementCount, 0);
    expect(await stock(b, _store), 10);
  });

  testWidgets('downloading the same movements twice never counts them twice',
      (tester) async {
    await b.download(cloud);
    await b.download(cloud);
    await b.download(cloud);

    expect(await stock(b, _store), 10);
    expect((await b.movements.getHistory(barcode)), hasLength(1));
  });

  testWidgets('a transfer on one device appears on the other',
      (tester) async {
    await a.movements.transfer(
      barcode: barcode,
      fromLocationId: _store,
      toLocationId: _warehouse,
      quantity: 3,
      userId: 'a',
    );
    await a.sync.syncPendingChanges();

    await b.download(cloud);

    expect(await stock(b, _store), 7);
    expect(await stock(b, _warehouse), 3);
  });

  testWidgets('a location added on one device reaches the other',
      (tester) async {
    await a.db.upsertLocationOffline(
      const StoreLocation(
        id: 'loc_cold',
        name: 'Cold room',
        type: 'warehouse',
      ),
    );
    await a.sync.syncPendingChanges();

    await b.download(cloud);

    final names = (await b.db.getAllLocations()).map((l) => l.name);
    expect(names, contains('Cold room'));
  });

  testWidgets('two offline stock-outs that together go below zero are flagged '
      'for a manager, who can then clear the flag', (tester) async {
    await b.download(cloud); // Both devices now see 10 units.

    // Both sell 8 units while offline. Each looks fine on its own device.
    await a.movements.stockOut(
        barcode: barcode, locationId: _store, quantity: 8, userId: 'a');
    await b.movements.stockOut(
        barcode: barcode, locationId: _store, quantity: 8, userId: 'b');

    await a.sync.syncPendingChanges();
    await b.sync.syncPendingChanges();
    await b.download(cloud);

    // On device B, A's stock-out arrives after its own and goes below zero.
    final history = await b.movements.getHistory(barcode);
    final flagged = history.where((m) => m.needsReview).toList();
    expect(flagged, hasLength(1));
    expect(flagged.single.userId, 'a');

    // Stock is never silently changed: both stock-outs are in the ledger.
    expect(await stock(b, _store), 10 - 8 - 8);

    // A manager confirms it.
    await b.db.resolveMovementReview(flagged.single.id);
    final after = await b.movements.getHistory(barcode);
    expect(after.where((m) => m.needsReview), isEmpty);
    expect(await stock(b, _store), 10 - 8 - 8);
  });

  testWidgets('two edits to one product: the newer edit wins on both devices',
      (tester) async {
    await b.download(cloud);

    // A edits at t=2000 and B edits at t=3000, both before any sync.
    await a.db.upsertProductOffline(product(price: 40, updatedAt: 2000));
    await b.db.upsertProductOffline(product(price: 55, updatedAt: 3000));

    await a.sync.syncPendingChanges();
    await b.sync.syncPendingChanges();
    await a.download(cloud);
    await b.download(cloud);

    expect((await a.db.getProduct(barcode))?.price, 55);
    expect((await b.db.getProduct(barcode))?.price, 55);
    expect(cloud.products[barcode]?['price'], 55);
  });

  testWidgets('an older edit that uploads late does not overwrite a newer one',
      (tester) async {
    await b.download(cloud);

    await b.db.upsertProductOffline(product(price: 55, updatedAt: 3000));
    await b.sync.syncPendingChanges();

    // A made its edit earlier but only reconnects now.
    await a.db.upsertProductOffline(product(price: 40, updatedAt: 2000));
    await a.sync.syncPendingChanges();
    await a.download(cloud);

    expect(cloud.products[barcode]?['price'], 55);
    expect((await a.db.getProduct(barcode))?.price, 55);
  });
}
