import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import '../data/datasources/local/database_helper.dart';
import '../data/models/location_model.dart';
import '../data/models/product_model.dart';
import '../data/models/stock_movement_model.dart';
import '../data/models/user_model.dart';
import 'notification_service.dart';

typedef JsonMap = Map<String, dynamic>;

abstract class RemoteSyncGateway {
  Future<JsonMap> pushProduct(JsonMap data);
  Future<void> pushUser(JsonMap data);
  Future<void> pushLocation(JsonMap data);
  Future<void> deleteLocation(String id);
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
  Future<JsonMap> pushProduct(JsonMap data) async {
    final barcode = data['barcode'] as String;
    final incomingUpdatedAt = data['updated_at'];
    if (incomingUpdatedAt is! num) {
      throw const FormatException(
        'A product sync payload must include a numeric updated_at value.',
      );
    }

    final productRef = _firestore.collection('products').doc(barcode);
    return _firestore.runTransaction<JsonMap>((transaction) async {
      final snapshot = await transaction.get(productRef);
      final remoteData = snapshot.data();
      final currentUpdatedAt = remoteData?['updated_at'];
      if (!shouldApplyProductUpdate(
        currentUpdatedAt: currentUpdatedAt is num ? currentUpdatedAt : null,
        incomingUpdatedAt: incomingUpdatedAt,
      )) {
        // Return the cloud winner so the originating device can reconcile its
        // local copy when an older offline edit loses the LWW comparison.
        return Map<String, dynamic>.from(remoteData ?? data);
      }

      transaction.set(productRef, data, SetOptions(merge: true));
      return Map<String, dynamic>.from(data);
    });
  }

  /// Equal timestamps keep the already stored version, making ties stable.
  @visibleForTesting
  static bool shouldApplyProductUpdate({
    required num? currentUpdatedAt,
    required num incomingUpdatedAt,
  }) =>
      currentUpdatedAt == null || incomingUpdatedAt > currentUpdatedAt;

  @override
  Future<void> pushUser(JsonMap data) => _firestore
      .collection('users')
      .doc(data['uid'] as String)
      // Only update the preference. Never overwrite role/profile fields here:
      // the role is authoritative in the existing user document.
      .set({'defaultLocationId': data['defaultLocationId']}, SetOptions(merge: true));

  @override
  Future<void> pushLocation(JsonMap data) => _firestore
      .collection('locations')
      .doc(data['id'] as String)
      .set(data, SetOptions(merge: true));

  @override
  Future<void> deleteLocation(String id) =>
      _firestore.collection('locations').doc(id).delete();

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
  final AppUser? Function()? _currentUserProvider;

  /// Emits true when a Firebase user is signed in and false when not.
  /// Firestore rules require a signed-in user, and a listener that fails with
  /// PERMISSION_DENIED never recovers on its own. When this is given, the
  /// listeners (and uploads) only run while it says true, and are started
  /// again on every sign-in. When it is null the service behaves as before
  /// and treats the user as always signed in.
  final Stream<bool>? _signedInChanges;
  StreamSubscription<bool>? _authSub;
  bool _signedIn;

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
        AppUser? Function()? currentUserProvider,
        Stream<bool>? signedInChanges,
      })  : _notifications = notifications,
        _connectivity = connectivity ?? Connectivity(),
        _currentUserProvider = currentUserProvider,
        _signedInChanges = signedInChanges,
        _signedIn = signedInChanges == null;

  /// Downloads are applied one batch at a time, in the order they arrive.
  /// The three streams are independent and each batch awaits the database,
  /// so without this they could overlap and apply movements out of order.
  Future<void> _applyQueue = Future.value();

  /// Movements whose product or location has not been downloaded yet. They
  /// are tried again after every products or locations download. Nothing is
  /// lost on restart: the cloud sends every movement again at startup and
  /// duplicates are ignored by their UUID.
  final Map<String, StockMovement> _deferredMovements = {};
  final Set<String> _deferredIncomingTransferIds = {};
  bool _hasReceivedInitialMovementSnapshot = false;

  /// How many downloaded movements are still waiting for their product or
  /// location.
  int get deferredMovementCount => _deferredMovements.length;

  Future<void> _enqueue(Future<void> Function() task) {
    _applyQueue = _applyQueue.then((_) => task()).catchError((Object e) {
      debugPrint('Sync download step failed: $e');
    });
    return _applyQueue;
  }

  /// Nothing else starts an upload after a change made while the phone is
  /// already online, so this checks the waiting changes every few seconds.
  Timer? _uploadTimer;

  void start() {
    _uploadTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_isSyncing || !_signedIn) return;
      unawaited(syncPendingChanges().then<void>(
        (_) {},
        onError: (Object e) => debugPrint('Periodic upload failed: $e'),
      ));
    });

    _connSub = _connectivity.onConnectivityChanged.listen((results) {
      if (_signedIn && results.any((r) => r != ConnectivityResult.none)) {
        syncPendingChanges();
      }
    });

    final changes = _signedInChanges;
    if (changes == null) {
      _startListeners();
      syncPendingChanges();
      return;
    }

    _authSub = changes.listen((signedIn) {
      if (signedIn == _signedIn && _productsSub != null) return;
      _signedIn = signedIn;
      if (signedIn) {
        _startListeners();
        unawaited(syncPendingChanges());
      } else {
        _stopListeners();
      }
    });
  }

  /// Starts the three Firestore listeners. Safe to call again: any old
  /// listener is cancelled first, so a dead one is replaced.
  void _startListeners() {
    _stopListeners();

    _productsSub = _gateway.watchProducts().listen(
      (docs) => unawaited(_enqueue(() => applyRemoteProducts(docs))),
      onError: (e) => debugPrint('Product sync stream error: $e'),
    );

    _locationsSub = _gateway.watchLocations().listen(
      (docs) => unawaited(_enqueue(() => applyRemoteLocations(docs))),
      onError: (e) => debugPrint('Location sync stream error: $e'),
    );

    _movementsSub = _gateway.watchMovements().listen(
      (docs) {
        // Firestore's first snapshot contains historical movements. Do not
        // present old transfers as newly received notifications.
        final notifyIncomingTransfers = _hasReceivedInitialMovementSnapshot;
        _hasReceivedInitialMovementSnapshot = true;
        unawaited(_enqueue(() => applyRemoteMovements(
              docs,
              notifyIncomingTransfers: notifyIncomingTransfers,
            )));
      },
      onError: (e) => debugPrint('Movement sync stream error: $e'),
    );
  }

  void _stopListeners() {
    _productsSub?.cancel();
    _locationsSub?.cancel();
    _movementsSub?.cancel();
    _productsSub = null;
    _locationsSub = null;
    _movementsSub = null;
    // The next sign-in starts with a historical snapshot again.
    _hasReceivedInitialMovementSnapshot = false;
  }

  /// Applies downloaded products (Last-Write-Wins), then retries movements
  /// that were waiting for a product.
  @visibleForTesting
  Future<void> applyRemoteProducts(List<JsonMap> docs) async {
    for (final raw in docs) {
      try {
        await _dbHelper.applyRemoteProduct(Product.fromMap(raw));
      } catch (e) {
        debugPrint('Skipped malformed remote product: $e');
      }
    }
    await _retryDeferredMovements();
  }

  /// Applies downloaded locations, then retries movements that were waiting
  /// for a location.
  @visibleForTesting
  Future<void> applyRemoteLocations(List<JsonMap> docs) async {
    for (final raw in docs) {
      try {
        await _dbHelper.applyRemoteLocation(StoreLocation.fromMap(raw));
      } catch (e) {
        debugPrint('Skipped malformed remote location: $e');
      }
    }
    await _retryDeferredMovements();
  }

  /// Applies downloaded movements oldest first, so a stock in is always
  /// counted before the stock out that depends on it.
  @visibleForTesting
  Future<void> applyRemoteMovements(
    List<JsonMap> docs, {
    bool notifyIncomingTransfers = false,
  }) async {
    final movements = <StockMovement>[];
    for (final raw in docs) {
      try {
        movements.add(StockMovement.fromMap(raw));
      } catch (e) {
        debugPrint('Skipped malformed remote movement: $e');
      }
    }
    await _applyMovements(
      movements,
      notifyIncomingTransfers: notifyIncomingTransfers,
    );
  }

  Future<void> _retryDeferredMovements() async {
    if (_deferredMovements.isEmpty) return;
    final deferred = _deferredMovements.values.toList();
    final notifyIds = Set<String>.of(_deferredIncomingTransferIds);
    await _applyMovements(
      deferred,
      notifyIncomingTransferIds: notifyIds,
    );
  }

  Future<void> _applyMovements(
    List<StockMovement> movements, {
    bool notifyIncomingTransfers = false,
    Set<String> notifyIncomingTransferIds = const {},
  }) async {
    final transferGroups = <String, List<StockMovement>>{};
    final batches = <(int, int, StockMovement?, List<StockMovement>?)>[];

    for (final movement in movements) {
      final groupId = movement.transferGroupId;
      if (movement.type == MovementType.transfer && groupId != null) {
        transferGroups.putIfAbsent(groupId, () => []).add(movement);
      } else {
        final priority = switch (movement.type) {
          MovementType.stockIn => 0,
          MovementType.adjustment when movement.quantity > 0 => 1,
          MovementType.transfer => 2,
          MovementType.stockOut => 3,
          MovementType.adjustment => 3,
        };
        batches.add((movement.timestamp, priority, movement, null));
      }
    }

    // A transfer is stored as two Firestore documents. Never apply one side
    // while its partner is absent from the current snapshot.
    for (final entry in transferGroups.entries) {
      final legs = entry.value;
      if (legs.length != 2) {
        for (final movement in legs) {
          _deferredMovements[movement.id] = movement;
          if (notifyIncomingTransfers && movement.toLocationId != null) {
            _deferredIncomingTransferIds.add(movement.id);
          }
        }
        continue;
      }
      batches.add((
        legs.map((m) => m.timestamp).reduce((a, b) => a < b ? a : b),
        2,
        null,
        legs,
      ));
    }

    // Preserve chronological ordering across individual movements and
    // atomic transfer batches. For identical millisecond timestamps, apply
    // stock additions before removals to avoid false negative-stock conflicts.
    batches.sort((a, b) {
      final byTimestamp = a.$1.compareTo(b.$1);
      return byTimestamp != 0 ? byTimestamp : a.$2.compareTo(b.$2);
    });

    for (final batch in batches) {
      final single = batch.$3;
      if (single != null) {
        await _applySingleMovement(
          single,
          notifyIncomingTransfers: notifyIncomingTransfers,
        );
        continue;
      }

      final legs = batch.$4!;
      final outboundLegs = legs
          .where((m) => m.fromLocationId != null && m.toLocationId == null)
          .toList();
      final inboundLegs = legs
          .where((m) => m.fromLocationId == null && m.toLocationId != null)
          .toList();
      if (outboundLegs.length != 1 || inboundLegs.length != 1) {
        debugPrint('Skipped malformed transfer group ${legs.first.transferGroupId}.');
        continue;
      }

      final outbound = outboundLegs.single;
      final inbound = inboundLegs.single;
      final shouldNotifyIncoming = notifyIncomingTransfers ||
          notifyIncomingTransferIds.contains(inbound.id) ||
          _deferredIncomingTransferIds.contains(inbound.id);

      try {
        final result = await _dbHelper.applyRemoteTransferResult(
          outbound: outbound,
          inbound: inbound,
        );
        switch (result) {
          case RemoteMovementResult.deferred:
            _deferredMovements[outbound.id] = outbound;
            _deferredMovements[inbound.id] = inbound;
            if (shouldNotifyIncoming) {
              _deferredIncomingTransferIds.add(inbound.id);
            }
            break;
          case RemoteMovementResult.conflict:
            _deferredMovements.remove(outbound.id);
            _deferredMovements.remove(inbound.id);
            _deferredIncomingTransferIds.remove(inbound.id);
            await _notifications?.showSyncConflictAlert(
              productBarcode: outbound.productBarcode,
              detailsMessage:
                  'Synced transfer for ${outbound.productBarcode} would make source stock negative. Manager review required.',
            );
            break;
          case RemoteMovementResult.applied:
            _deferredMovements.remove(outbound.id);
            _deferredMovements.remove(inbound.id);
            _deferredIncomingTransferIds.remove(inbound.id);
            if (shouldNotifyIncoming) {
              await _notifyIncomingTransferForCurrentUser(inbound);
            }
            break;
          case RemoteMovementResult.duplicate:
            _deferredMovements.remove(outbound.id);
            _deferredMovements.remove(inbound.id);
            _deferredIncomingTransferIds.remove(inbound.id);
            break;
        }
      } catch (e) {
        debugPrint('Skipped malformed remote transfer ${outbound.transferGroupId}: $e');
      }
    }
  }

  Future<void> _applySingleMovement(
    StockMovement movement, {
    required bool notifyIncomingTransfers,
  }) async {
    try {
      final result = await _dbHelper.applyRemoteMovementResult(movement);
      switch (result) {
        case RemoteMovementResult.deferred:
          _deferredMovements[movement.id] = movement;
          break;
        case RemoteMovementResult.conflict:
          _deferredMovements.remove(movement.id);
          await _notifications?.showSyncConflictAlert(
            productBarcode: movement.productBarcode,
            detailsMessage:
                'Synced movement for ${movement.productBarcode} resulted in negative stock. Manager review required.',
          );
          break;
        case RemoteMovementResult.applied:
          _deferredMovements.remove(movement.id);
          if (notifyIncomingTransfers) {
            await _notifyIncomingTransferForCurrentUser(movement);
          }
          break;
        case RemoteMovementResult.duplicate:
          _deferredMovements.remove(movement.id);
          break;
      }
    } catch (e) {
      debugPrint('Skipped malformed remote movement: $e');
    }
  }

  Future<void> _notifyIncomingTransferForCurrentUser(
    StockMovement movement,
  ) async {
    if (movement.type != MovementType.transfer ||
        movement.toLocationId == null) {
      return;
    }

    final user = _currentUserProvider?.call();
    if (user == null || user.defaultLocationId != movement.toLocationId) {
      return;
    }

    final product = await _dbHelper.getProduct(movement.productBarcode);
    final locations = await _dbHelper.getAllLocations();
    StoreLocation? destination;
    for (final location in locations) {
      if (location.id == movement.toLocationId) {
        destination = location;
        break;
      }
    }

    if (product != null && destination != null) {
      await _notifications?.showIncomingTransferAlert(
        productName: product.name,
        quantity: movement.quantity,
        destinationName: destination.name,
      );
    }
  }

  Future<int> syncPendingChanges() async {
    // Uploads need a signed-in user too; failing here would also burn retries.
    if (_isSyncing || !_signedIn) return 0;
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
              final cloudWinner = await _gateway.pushProduct(payload);
              await _dbHelper.applyRemoteProduct(Product.fromMap(cloudWinner));
              break;
            case 'user':
              await _gateway.pushUser(payload);
              break;
            case 'location':
              if (change.operation == 'delete') {
                await _gateway.deleteLocation(payload['id'] as String);
              } else {
                await _gateway.pushLocation(payload);
              }
              break;
            case 'stock_movement':
              await _gateway.pushMovement(payload);
              break;
          }
          await _dbHelper.markPendingChangeSynced(change);
          debugPrint('Uploaded ${change.entityType} ${change.entityId} '
              '(${change.operation})');
          syncedCount++;
        } catch (e) {
          debugPrint('Upload failed for ${change.entityType} '
              '${change.entityId}: $e');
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
    _uploadTimer?.cancel();
    _connSub?.cancel();
    _authSub?.cancel();
    _stopListeners();
    super.dispose();
  }
}