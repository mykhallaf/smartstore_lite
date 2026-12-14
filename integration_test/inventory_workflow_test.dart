import 'dart:convert';

import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:smartstore_lite/core/config/app_config.dart';
import 'package:smartstore_lite/core/errors/app_exceptions.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/datasources/local/report_dao.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/models/stock_movement_model.dart';
import 'package:smartstore_lite/data/repositories/movement_repository.dart';
import 'package:smartstore_lite/data/repositories/report_repository.dart';
import 'package:smartstore_lite/services/sync_service.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' show deleteDatabase, getDatabasesPath;

/// The cloud as one in-memory object. [offline] makes every upload fail, like
/// a phone with no connection.
class _Cloud implements RemoteSyncGateway {
  bool offline = false;
  final products = <String, JsonMap>{};
  final locations = <String, JsonMap>{};
  final movements = <String, JsonMap>{};
  final users = <String, JsonMap>{};

  void _check() {
    if (offline) throw Exception('Offline');
  }

  @override
  Future<JsonMap> pushProduct(JsonMap data) async {
    _check();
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
    _check();
    users[data['uid'] as String] = data;
  }

  @override
  Future<void> pushLocation(JsonMap data) async {
    _check();
    locations[data['id'] as String] = data;
  }

  @override
  Future<void> deleteLocation(String id) async {
    _check();
    locations.remove(id);
  }

  @override
  Future<void> pushMovement(JsonMap data) async {
    _check();
    movements[data['id'] as String] = data;
  }

  @override
  Stream<List<JsonMap>> watchProducts() => const Stream.empty();

  @override
  Stream<List<JsonMap>> watchLocations() => const Stream.empty();

  @override
  Stream<List<JsonMap>> watchMovements() => const Stream.empty();
}

const _store = 'loc_store_main';
const _warehouse = 'loc_warehouse_1';

/// Runs on an Android emulator/device because SQLCipher is native. Every test
/// uses its own database file, so the tests never see each other's data.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final password = AppConfig.fromEnvironment().dbPassword;
  late String dbName;
  late DatabaseHelper db;
  late MovementRepository movements;
  late _Cloud cloud;
  late SyncService sync;
  late String barcode;

  setUp(() async {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    dbName = 'it_workflow_$stamp.db';
    barcode = '6223$stamp';
    db = DatabaseHelper(password, dbName: dbName);
    movements = MovementRepository(db);
    cloud = _Cloud();
    sync = SyncService(db, cloud);

    await db.upsertProductOffline(Product(
      barcode: barcode,
      name: 'Juhayna Milk',
      brand: 'Juhayna',
      category: 'Dairy',
      imageUrl: '',
      price: 30,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ));
  });

  tearDown(() async {
    sync.dispose();
    await db.lockDatabase();
    await deleteDatabase(p.join(await getDatabasesPath(), dbName));
  });

  Future<int> stockAt(String locationId) =>
      movements.getStock(barcode, locationId);

  testWidgets('a product added offline waits in the queue and the ledger '
      'drives its stock', (tester) async {
    final queued = await db.getPendingChanges();
    expect(queued.where((c) => c.entityType == 'product'), hasLength(1));
    expect(cloud.products, isEmpty);

    await movements.stockIn(
        barcode: barcode, locationId: _store, quantity: 20, userId: 'u1');
    await movements.stockOut(
        barcode: barcode, locationId: _store, quantity: 5, userId: 'u1');

    expect(await stockAt(_store), 15);
    expect(await stockAt(_warehouse), 0);
  });

  testWidgets('stock out cannot exceed the available quantity',
      (tester) async {
    await movements.stockIn(
        barcode: barcode, locationId: _store, quantity: 10, userId: 'u1');

    await expectLater(
      movements.stockOut(
          barcode: barcode, locationId: _store, quantity: 11, userId: 'u1'),
      throwsA(isA<AppException>()),
    );

    expect(await stockAt(_store), 10);
  });

  testWidgets('a transfer moves stock in one step and a refused transfer '
      'changes nothing', (tester) async {
    await movements.stockIn(
        barcode: barcode, locationId: _store, quantity: 10, userId: 'u1');

    await movements.transfer(
      barcode: barcode,
      fromLocationId: _store,
      toLocationId: _warehouse,
      quantity: 4,
      userId: 'u1',
    );
    expect(await stockAt(_store), 6);
    expect(await stockAt(_warehouse), 4);

    await expectLater(
      movements.transfer(
        barcode: barcode,
        fromLocationId: _store,
        toLocationId: _warehouse,
        quantity: 50,
        userId: 'u1',
      ),
      throwsA(isA<AppException>()),
    );
    expect(await stockAt(_store), 6);
    expect(await stockAt(_warehouse), 4);
  });

  testWidgets('history, dashboard and reports agree with the movements',
      (tester) async {
    await movements.stockIn(
        barcode: barcode, locationId: _store, quantity: 20, userId: 'u1');
    await movements.stockOut(
        barcode: barcode, locationId: _store, quantity: 5, userId: 'u1');
    await movements.transfer(
      barcode: barcode,
      fromLocationId: _store,
      toLocationId: _warehouse,
      quantity: 6,
      userId: 'u1',
    );

    // A transfer is two rows but one entry in the history.
    final history = await movements.getHistory(barcode);
    expect(history, hasLength(3));
    expect(
      history.map((m) => m.type).toSet(),
      {MovementType.stockIn, MovementType.stockOut, MovementType.transfer},
    );

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final summary = await db.getDashboardSummary(today.millisecondsSinceEpoch);
    expect(summary.stockValue, closeTo(15 * 30, 0.001));
    expect(summary.lowStockCount, 0);
    expect(summary.todayMovements, 3);

    final reports = ReportRepository(ReportDao(db), db);
    final categories = await reports.getStockValueByCategory();
    expect(
      categories.firstWhere((c) => c.category == 'Dairy').value,
      closeTo(15 * 30, 0.001),
    );

    final range = DateTimeRange(
      start: today.subtract(const Duration(days: 1)),
      end: today,
    );
    final fastest = await reports.getFastestMoving(range);
    expect(fastest.single.barcode, barcode);
    expect(fastest.single.unitsOut, 5);

    final rows = await reports.getMovements(range);
    expect(rows, hasLength(3));
  });

  testWidgets('offline changes stay queued, then upload once and only once '
      'after reconnecting', (tester) async {
    await movements.stockIn(
        barcode: barcode, locationId: _store, quantity: 20, userId: 'u1');
    await movements.transfer(
      barcode: barcode,
      fromLocationId: _store,
      toLocationId: _warehouse,
      quantity: 6,
      userId: 'u1',
    );
    final waiting = await db.getPendingChanges();
    expect(waiting, isNotEmpty);

    // No connection: nothing uploads, nothing is lost, retries are counted.
    cloud.offline = true;
    expect(await sync.syncPendingChanges(), 0);
    final afterFailure = await db.getPendingChanges();
    expect(afterFailure, hasLength(waiting.length));
    expect(afterFailure.every((c) => c.retryCount >= 1), isTrue);
    expect(cloud.products, isEmpty);
    expect(cloud.movements, isEmpty);

    // The connection returns.
    cloud.offline = false;
    expect(await sync.syncPendingChanges(), waiting.length);
    expect(await db.getPendingChanges(), isEmpty);
    expect(cloud.products.containsKey(barcode), isTrue);
    expect(cloud.movements.length, greaterThanOrEqualTo(3));

    // Every uploaded movement keeps the id it was created with.
    for (final entry in cloud.movements.entries) {
      expect(entry.value['id'], entry.key);
    }

    // Nothing is left to upload, so running again changes nothing.
    final uploaded = cloud.movements.length;
    expect(await sync.syncPendingChanges(), 0);
    expect(cloud.movements.length, uploaded);
  });

  testWidgets('the queued payload is the movement that was recorded',
      (tester) async {
    await movements.stockIn(
        barcode: barcode, locationId: _store, quantity: 7, userId: 'u1');

    final change = (await db.getPendingChanges())
        .firstWhere((c) => c.entityType == 'stock_movement');
    final payload = jsonDecode(change.payloadJson) as JsonMap;

    expect(payload['product_barcode'], barcode);
    expect(payload['quantity'], 7);
    expect(payload['to_location_id'], _store);
    expect(payload['id'], change.entityId);
  });
}
