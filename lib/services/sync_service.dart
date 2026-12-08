import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import '../data/datasources/local/database_helper.dart';
import '../data/models/location_model.dart';
import '../data/models/product_model.dart';
import '../data/models/stock_movement_model.dart';
import 'notification_service.dart';

typedef JsonMap = Map<String, dynamic>;

abstract class RemoteSyncGateway {
  Future<void> pushProduct(JsonMap data);
  Future<void> pushLocation(JsonMap data);
  Future<void> pushMovement(JsonMap data);
  Stream<List<JsonMap>> watchProducts();
  Stream<List<JsonMap>> watchLocations();
  Stream<List<JsonMap>> watchMovements();
}

class FirestoreSyncGateway implements RemoteSyncGateway {
  final FirebaseFirestore _firestore;

  FirestoreSyncGateway([FirebaseFirestore? firestore])
      : _firestore = firestore ?? FirebaseFirestore.instance;

  @override
  Future<void> pushProduct(JsonMap data) => _firestore
      .collection('products')
      .doc(data['barcode'] as String)
      .set(data, SetOptions(merge: true));

  @override
  Future<void> pushLocation(JsonMap data) => _firestore
      .collection('locations')
      .doc(data['id'] as String)
      .set(data, SetOptions(merge: true));

  @override
  Future<void> pushMovement(JsonMap data) => _firestore
      .collection('stock_movements')
      .doc(data['id'] as String)
      .set(data, SetOptions(merge: true));

  @override
  Stream<List<JsonMap>> watchProducts() => _firestore
      .collection('products')
      .snapshots()
      .map((s) => s.docs.map((d) => d.data()).toList());

  @override
  Stream<List<JsonMap>> watchLocations() => _firestore
      .collection('locations')
      .snapshots()
      .map((s) => s.docs.map((d) => d.data()).toList());

  @override
  Stream<List<JsonMap>> watchMovements() => _firestore
      .collection('stock_movements')
      .snapshots()
      .map((s) => s.docs.map((d) => d.data()).toList());
}

class SyncService extends ChangeNotifier {
  final DatabaseHelper _dbHelper;
  final RemoteSyncGateway _gateway;
  final NotificationService? _notifications;
  final Connectivity _connectivity;

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  StreamSubscription<List<JsonMap>>? _productsSub;
  StreamSubscription<List<JsonMap>>? _locationsSub;
  StreamSubscription<List<JsonMap>>? _movementsSub;

  bool _isSyncing = false;
  bool get isSyncing => _isSyncing;

  SyncService(
      this._dbHelper,
      this._gateway, {
        NotificationService? notifications,
        Connectivity? connectivity,
      })  : _notifications = notifications,
        _connectivity = connectivity ?? Connectivity();

  void start() {
    _connSub = _connectivity.onConnectivityChanged.listen((results) {
      if (results.any((r) => r != ConnectivityResult.none)) {
        syncPendingChanges();
      }
    });

    _productsSub = _gateway.watchProducts().listen((docs) async {
      for (final raw in docs) {
        try {
          await _dbHelper.applyRemoteProduct(Product.fromMap(raw));
        } catch (e) {
          debugPrint('Skipped malformed remote product: $e');
        }
      }
    }, onError: (e) => debugPrint('Product sync stream error: $e'));

    _locationsSub = _gateway.watchLocations().listen((docs) async {
      for (final raw in docs) {
        try {
          await _dbHelper.insertLocation(StoreLocation.fromMap(raw));
        } catch (e) {
          debugPrint('Skipped malformed remote location: $e');
        }
      }
    }, onError: (e) => debugPrint('Location sync stream error: $e'));

    _movementsSub = _gateway.watchMovements().listen((docs) async {
      for (final raw in docs) {
        try {
          final movement = StockMovement.fromMap(raw);
          final hasConflict = await _dbHelper.applyRemoteMovement(movement);
          if (hasConflict) {
            await _notifications?.showSyncConflictAlert(
              productBarcode: movement.productBarcode,
              detailsMessage:
              'Synced movement for ${movement.productBarcode} resulted in negative stock. Manager review required.',
            );
          }
        } catch (e) {
          debugPrint('Skipped malformed remote movement: $e');
        }
      }
    }, onError: (e) => debugPrint('Movement sync stream error: $e'));

    syncPendingChanges();
  }

  Future<int> syncPendingChanges() async {
    if (_isSyncing) return 0;
    _isSyncing = true;
    notifyListeners();

    var syncedCount = 0;
    try {
      final pending = await _dbHelper.getPendingChanges();
      for (final change in pending) {
        try {
          final payload = jsonDecode(change.payloadJson) as JsonMap;
          switch (change.entityType) {
            case 'product':
              await _gateway.pushProduct(payload);
              break;
            case 'location':
              await _gateway.pushLocation(payload);
              break;
            case 'stock_movement':
              await _gateway.pushMovement(payload);
              break;
          }
          await _dbHelper.markPendingChangeSynced(change);
          syncedCount++;
        } catch (_) {
          await _dbHelper.incrementPendingRetry(change.id);
        }
      }

      if (syncedCount > 0) {
        await _notifications?.showSyncCompletedAlert(syncedCount: syncedCount);
      }
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
    return syncedCount;
  }

  @override
  void dispose() {
    _connSub?.cancel();
    _productsSub?.cancel();
    _locationsSub?.cancel();
    _movementsSub?.cancel();
    super.dispose();
  }
}