import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/core/config/app_config.dart';
import 'package:smartstore_lite/core/errors/app_exceptions.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/datasources/remote/dio_client.dart';
import 'package:smartstore_lite/data/datasources/remote/open_food_facts_service.dart';
import 'package:smartstore_lite/data/models/location_model.dart';
import 'package:smartstore_lite/data/models/pending_change_model.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/models/stock_movement_model.dart';
import 'package:smartstore_lite/services/notification_service.dart';
import 'package:smartstore_lite/services/sync_service.dart';

class MockHttpAdapter implements HttpClientAdapter {
  int callCount = 0;
  RequestOptions? lastOptions;
  Future<ResponseBody> Function(RequestOptions options, int attempt)? handler;

  @override
  Future<ResponseBody> fetch(
      RequestOptions options,
      Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture,
      ) async {
    callCount++;
    lastOptions = options;
    return handler!(options, callCount);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody jsonResponse(JsonMap body, {int status = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

class FakeSyncGateway implements RemoteSyncGateway {
  final pushedProducts = <JsonMap>[];
  final pushedLocations = <JsonMap>[];
  final pushedMovements = <JsonMap>[];
  bool failPush = false;

  @override
  Future<void> pushProduct(JsonMap data) async {
    if (failPush) throw Exception('Offline');
    pushedProducts.add(data);
  }

  @override
  Future<void> pushLocation(JsonMap data) async {
    if (failPush) throw Exception('Offline');
    pushedLocations.add(data);
  }

  @override
  Future<void> pushMovement(JsonMap data) async {
    if (failPush) throw Exception('Offline');
    pushedMovements.add(data);
  }

  @override
  Stream<List<JsonMap>> watchProducts() => const Stream.empty();

  @override
  Stream<List<JsonMap>> watchLocations() => const Stream.empty();

  @override
  Stream<List<JsonMap>> watchMovements() => const Stream.empty();
}

class FakeSyncDb implements DatabaseHelper {
  final pending = <PendingChange>[];
  final syncedIds = <String>[];
  int retryCount = 0;

  @override
  Future<List<PendingChange>> getPendingChanges() async => List.of(pending);

  @override
  Future<void> markPendingChangeSynced(PendingChange change) async {
    syncedIds.add(change.id);
    pending.removeWhere((c) => c.id == change.id);
  }

  @override
  Future<void> incrementPendingRetry(String changeId) async => retryCount++;

  // Remote movements, for the incoming transfer alert.
  final storedMovementIds = <String>{};
  final userLocations = <String, String>{};

  @override
  Future<RemoteMovementResult> applyRemoteMovementResult(
    StockMovement remote,
  ) async =>
      storedMovementIds.add(remote.id)
          ? RemoteMovementResult.applied
          : RemoteMovementResult.duplicate;

  @override
  Future<String?> getUserLocationId(String uid) async => userLocations[uid];

  @override
  Future<Product?> getProduct(String barcode) async => Product(
        barcode: barcode,
        name: 'Juhayna Milk',
        brand: 'Juhayna',
        category: 'Dairy',
        imageUrl: '',
        price: 35,
        updatedAt: 0,
      );

  @override
  Future<List<StoreLocation>> getAllLocations() async => const [
        StoreLocation(id: 'loc_store_main', name: 'Main Store', type: 'store'),
        StoreLocation(
          id: 'loc_warehouse_1',
          name: 'Central Warehouse',
          type: 'warehouse',
        ),
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeNotifications implements NotificationService {
  final transferAlerts = <String>[];

  @override
  Future<void> showIncomingTransferAlert({
    required String productName,
    required int quantity,
    required String destinationName,
  }) async =>
      transferAlerts.add('$quantity $productName -> $destinationName');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  AppConfig makeConfig({String env = 'dev'}) => AppConfig(
    environment: env,
    openFoodFactsBaseUrl: 'https://example.test',
    connectTimeout: const Duration(seconds: 2),
    receiveTimeout: const Duration(seconds: 2),
    userAgent: 'SmartStoreLite-Test/1.0',
    dbPassword: 'test',
  );

  group('DioClient interceptors', () {
    test('HeaderInterceptor attaches custom User-Agent', () async {
      final client = DioClient(makeConfig());
      final adapter = MockHttpAdapter()
        ..handler = (_, __) async => jsonResponse({
          'status': 1,
          'product': {'product_name': 'Milk'},
        });
      client.dio.httpClientAdapter = adapter;

      await OpenFoodFactsService(client.dio).fetchProductByBarcode('123');
      expect(
        adapter.lastOptions?.headers['User-Agent'],
        'SmartStoreLite-Test/1.0',
      );
    });

    test('LogInterceptor is enabled only in dev builds', () {
      final devClient = DioClient(makeConfig(env: 'dev'));
      final prodClient = DioClient(makeConfig(env: 'prod'));

      expect(
        devClient.dio.interceptors.whereType<LogInterceptor>(),
        hasLength(1),
      );
      expect(prodClient.dio.interceptors.whereType<LogInterceptor>(), isEmpty);
    });

    test('ErrorMappingInterceptor maps status 0 to ProductNotFoundException',
            () async {
          final client = DioClient(makeConfig());
          final adapter = MockHttpAdapter()
            ..handler = (_, __) async => jsonResponse({'status': 0, 'code': '999'});
          client.dio.httpClientAdapter = adapter;

          expect(
                () => OpenFoodFactsService(client.dio).fetchProductByBarcode('999'),
            throwsA(isA<ProductNotFoundException>()),
          );
        });

    test('RetryInterceptor retries 5xx errors and succeeds when server recovers',
            () async {
          final client = DioClient(makeConfig());
          final adapter = MockHttpAdapter()
            ..handler = (_, attempt) async {
              if (attempt < 3) {
                return jsonResponse({'error': 'unavailable'}, status: 503);
              }
              return jsonResponse({
                'status': 1,
                'product': {'product_name': 'Recovered'},
              });
            };
          client.dio.httpClientAdapter = adapter;

          final product =
          await OpenFoodFactsService(client.dio).fetchProductByBarcode('123');
          expect(adapter.callCount, 3);
          expect(product.name, 'Recovered');
        });
  });

  group('SyncService offline queue & retries', () {
    test('uploads queued product and movement changes and clears queue',
            () async {
          final db = FakeSyncDb();
          final gateway = FakeSyncGateway();
          const product = Product(
            barcode: '6223001361022',
            name: 'Juhayna Milk',
            brand: 'Juhayna',
            category: 'Dairy',
            imageUrl: '',
            price: 35,
            updatedAt: 1000,
          );
          const move = StockMovement(
            id: 'mov-uuid-1',
            productBarcode: '6223001361022',
            type: MovementType.stockIn,
            toLocationId: 'loc_store_main',
            quantity: 10,
            userId: 'u1',
            timestamp: 1001,
          );

          db.pending.addAll([
            PendingChange(
              id: 'c1',
              entityType: 'product',
              entityId: product.barcode,
              operation: 'upsert',
              payloadJson: jsonEncode(product.toMap()),
              createdAt: 1000,
            ),
            PendingChange(
              id: 'c2',
              entityType: 'stock_movement',
              entityId: move.id,
              operation: 'create',
              payloadJson: jsonEncode(move.toMap()),
              createdAt: 1001,
            ),
          ]);

          final sync = SyncService(db, gateway);
          final count = await sync.syncPendingChanges();

          expect(count, 2);
          expect(db.pending, isEmpty);
          expect(gateway.pushedProducts.single['barcode'], '6223001361022');
          expect(gateway.pushedMovements.single['id'], 'mov-uuid-1');
        });

    test('uploads a queued location change', () async {
      final db = FakeSyncDb();
      final gateway = FakeSyncGateway();
      const location = StoreLocation(
        id: 'loc_new',
        name: 'Second Warehouse',
        type: 'warehouse',
      );
      db.pending.add(PendingChange(
        id: 'c1',
        entityType: 'location',
        entityId: location.id,
        operation: 'upsert',
        payloadJson: jsonEncode(location.toMap()),
        createdAt: 1000,
      ));

      final count = await SyncService(db, gateway).syncPendingChanges();

      expect(count, 1);
      expect(db.pending, isEmpty);
      expect(gateway.pushedLocations.single['id'], 'loc_new');
      expect(gateway.pushedLocations.single['name'], 'Second Warehouse');
    });

    test('retains pending changes and increments retry_count when offline',
            () async {
          final db = FakeSyncDb();
          final gateway = FakeSyncGateway()..failPush = true;
          db.pending.add(const PendingChange(
            id: 'c1',
            entityType: 'product',
            entityId: '123',
            operation: 'upsert',
            payloadJson: '{"barcode":"123"}',
            createdAt: 1000,
          ));

          final sync = SyncService(db, gateway);
          final count = await sync.syncPendingChanges();

          expect(count, 0);
          expect(db.pending, hasLength(1));
          expect(db.retryCount, 1);
        });
  });

  group('Incoming transfer alert', () {
    final now = DateTime(2026, 12, 13, 12);
    late FakeSyncDb db;
    late FakeNotifications notifications;
    late SyncService sync;

    // The "in" leg of a transfer, as another device uploads it.
    JsonMap inLeg({
      String id = 'in-1',
      String userId = 'other-user',
      String to = 'loc_warehouse_1',
      Duration age = const Duration(minutes: 5),
    }) =>
        StockMovement(
          id: id,
          productBarcode: '6223001361022',
          type: MovementType.transfer,
          toLocationId: to,
          quantity: 4,
          userId: userId,
          timestamp: now.subtract(age).millisecondsSinceEpoch,
          transferGroupId: 'group-1',
        ).toMap();

    setUp(() {
      db = FakeSyncDb()..userLocations['me'] = 'loc_warehouse_1';
      notifications = FakeNotifications();
      sync = SyncService(
        db,
        FakeSyncGateway(),
        notifications: notifications,
        currentUserId: () => 'me',
        now: () => now,
      );
    });

    test("alerts when another user's transfer arrives at my location",
        () async {
      await sync.applyRemoteMovements([inLeg()]);
      expect(notifications.transferAlerts,
          ['4 Juhayna Milk -> Central Warehouse']);
    });

    test('alerts once, even when Firestore sends the movement again',
        () async {
      await sync.applyRemoteMovements([inLeg()]);
      await sync.applyRemoteMovements([inLeg()]);
      expect(notifications.transferAlerts, hasLength(1));
    });

    test('no alert for the out leg, another location, or my own transfer',
        () async {
      final outLeg = Map.of(inLeg(id: 'out-1'))
        ..['to_location_id'] = null
        ..['from_location_id'] = 'loc_store_main';
      await sync.applyRemoteMovements([
        outLeg,
        inLeg(id: 'in-2', to: 'loc_store_main'),
        inLeg(id: 'in-3', userId: 'me'),
      ]);
      expect(notifications.transferAlerts, isEmpty);
    });

    test('no alert for transfers older than a day or without my location set',
        () async {
      await sync.applyRemoteMovements([inLeg(age: const Duration(days: 2))]);
      db.userLocations.clear();
      await sync.applyRemoteMovements([inLeg(id: 'in-2')]);
      expect(notifications.transferAlerts, isEmpty);
    });
  });
}