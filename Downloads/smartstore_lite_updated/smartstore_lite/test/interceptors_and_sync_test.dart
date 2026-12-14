import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/core/config/app_config.dart';
import 'package:smartstore_lite/core/errors/app_exceptions.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/datasources/remote/dio_client.dart';
import 'package:smartstore_lite/data/datasources/remote/open_food_facts_service.dart';
import 'package:smartstore_lite/data/models/pending_change_model.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/models/stock_movement_model.dart';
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
  final pushedUsers = <JsonMap>[];
  final pushedLocations = <JsonMap>[];
  final deletedLocations = <String>[];
  final pushedMovements = <JsonMap>[];
  bool failPush = false;

  @override
  Future<JsonMap> pushProduct(JsonMap data) async {
    if (failPush) throw Exception('Offline');
    pushedProducts.add(data);
    return data;
  }

  @override
  Future<void> pushUser(JsonMap data) async {
    if (failPush) throw Exception('Offline');
    pushedUsers.add(data);
  }

  @override
  Future<void> pushLocation(JsonMap data) async {
    if (failPush) throw Exception('Offline');
    pushedLocations.add(data);
  }

  @override
  Future<void> deleteLocation(String id) async {
    if (failPush) throw Exception('Offline');
    deletedLocations.add(id);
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
  Future<bool> applyRemoteProduct(Product remote) async => true;

  @override
  Future<List<PendingChange>> getPendingChanges() async => List.of(pending);

  @override
  Future<void> markPendingChangeSynced(PendingChange change) async {
    syncedIds.add(change.id);
    pending.removeWhere((c) => c.id == change.id);
  }

  @override
  Future<void> incrementPendingRetry(String changeId) async => retryCount++;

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
    defaultHeaders: const {
      'Accept': 'application/json',
      'Accept-Language': 'en',
      'X-Test-Environment': 'configured',
    },
    dbPassword: 'test',
  );

  group('DioClient interceptors', () {
    test('configured default headers are passed to the Dio client', () {
      final client = DioClient(makeConfig());
      expect(client.dio.options.headers['Accept'], 'application/json');
      expect(client.dio.options.headers['Accept-Language'], 'en');
      expect(
        client.dio.options.headers['X-Test-Environment'],
        'configured',
      );
    });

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

  group('Firestore Last-Write-Wins rules', () {
    test('only a strictly newer product timestamp may replace cloud data', () {
      expect(
        FirestoreSyncGateway.shouldApplyProductUpdate(
          currentUpdatedAt: 1000,
          incomingUpdatedAt: 1001,
        ),
        isTrue,
      );
      expect(
        FirestoreSyncGateway.shouldApplyProductUpdate(
          currentUpdatedAt: 1001,
          incomingUpdatedAt: 1000,
        ),
        isFalse,
      );
      expect(
        FirestoreSyncGateway.shouldApplyProductUpdate(
          currentUpdatedAt: 1000,
          incomingUpdatedAt: 1000,
        ),
        isFalse,
      );
      expect(
        FirestoreSyncGateway.shouldApplyProductUpdate(
          currentUpdatedAt: null,
          incomingUpdatedAt: 1,
        ),
        isTrue,
      );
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
            const PendingChange(
              id: 'c3',
              entityType: 'user',
              entityId: 'u1',
              operation: 'upsert',
              payloadJson: '{"uid":"u1","defaultLocationId":"loc_store_main"}',
              createdAt: 1002,
            ),
          ]);

          final sync = SyncService(db, gateway);
          final count = await sync.syncPendingChanges();

          expect(count, 3);
          expect(db.pending, isEmpty);
          expect(gateway.pushedProducts.single['barcode'], '6223001361022');
          expect(gateway.pushedMovements.single['id'], 'mov-uuid-1');
          expect(gateway.pushedUsers.single['defaultLocationId'], 'loc_store_main');
        });

    test('uploads a queued location add and a queued location delete',
            () async {
          final db = FakeSyncDb();
          final gateway = FakeSyncGateway();
          db.pending.addAll([
            PendingChange(
              id: 'c1',
              entityType: 'location',
              entityId: 'loc_wh',
              operation: 'upsert',
              payloadJson: jsonEncode({
                'id': 'loc_wh',
                'name': 'Warehouse',
                'type': 'warehouse',
                'address': '',
              }),
              createdAt: 1000,
            ),
            PendingChange(
              id: 'c2',
              entityType: 'location',
              entityId: 'loc_old',
              operation: 'delete',
              payloadJson: jsonEncode({'id': 'loc_old'}),
              createdAt: 1001,
            ),
          ]);

          final sync = SyncService(db, gateway);
          final count = await sync.syncPendingChanges();

          expect(count, 2);
          expect(db.pending, isEmpty);
          expect(gateway.pushedLocations.single['id'], 'loc_wh');
          expect(gateway.deletedLocations, ['loc_old']);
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
}