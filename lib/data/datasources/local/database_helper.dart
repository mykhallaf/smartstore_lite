import 'dart:convert';
import 'package:path/path.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../../core/utils/validators.dart';
import '../../models/dashboard_summary.dart';
import '../../models/location_model.dart';
import '../../models/pending_change_model.dart';
import '../../models/product_model.dart';
import '../../models/stock_movement_model.dart';
import '../../models/user_model.dart';

/// What happened when a movement downloaded from the cloud was applied here.
enum RemoteMovementResult {
  /// Saved as a new movement.
  applied,

  /// Already on this device (same UUID), so nothing was done.
  duplicate,

  /// Saved, but it makes stock negative, so a manager must review it.
  conflict,

  /// Not saved yet: its product or a location has not been downloaded.
  /// It must be tried again once those arrive.
  deferred,
}

class DatabaseHelper {
  static const defaultDbName = 'smartstore_lite.db';
  static const _dbVersion = 3;
  final String _password;
  final String _dbName;
  final Uuid _uuid = const Uuid();
  Database? _db;

  /// [dbName] lets tests open a separate database file, for example to
  /// simulate a second device on one emulator.
  DatabaseHelper(this._password, {String dbName = defaultDbName})
      : _dbName = dbName;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) {
      return _db!;
    }
    _db = await _initDatabase();
    return _db!;
  }

  Future<Database> _initDatabase() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, _dbName);

    return openDatabase(
      path,
      password: _password,
      version: _dbVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  /// Additive migrations only: existing rows are never dropped.
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE users ADD COLUMN last_login_at INTEGER');
    }
    if (oldVersion < 3) {
      await _createAdditionalIndexes(db);
    }
  }

  Future<void> _createAdditionalIndexes(DatabaseExecutor db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pending_created_at '
      'ON pending_changes (created_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pending_entity '
      'ON pending_changes (entity_type, entity_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_movements_product_timestamp '
      'ON stock_movements (product_barcode, timestamp DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_movements_from_location '
      'ON stock_movements (from_location_id, timestamp DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_movements_to_location '
      'ON stock_movements (to_location_id, timestamp DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_products_category '
      'ON products (category)',
    );
  }

  /// A manager's decision that a movement flagged by synchronisation is
  /// correct: clears the review flag. A transfer is two rows that share a
  /// group id, so both are cleared. Stock quantities are not changed.
  Future<void> resolveMovementReview(String movementId) async {
    final db = await database;
    await db.rawUpdate('''
      UPDATE stock_movements
      SET needs_review = 0,
          sync_status = CASE WHEN sync_status = 'conflict'
                             THEN 'synced' ELSE sync_status END
      WHERE id = ?
         OR (transfer_group_id IS NOT NULL AND transfer_group_id =
             (SELECT transfer_group_id FROM stock_movements WHERE id = ?))
    ''', [movementId, movementId]);
  }

  Future<void> lockDatabase() async {
    if (_db != null && _db!.isOpen) {
      await _db!.close();
      _db = null;
    }
  }

  Future<void> unlockDatabase() async {
    await database;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE users (
        uid TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        email TEXT NOT NULL UNIQUE,
        role TEXT NOT NULL,
        default_location_id TEXT,
        last_login_at INTEGER
      )
    ''');

    await db.execute('''
      CREATE TABLE locations (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        address TEXT NOT NULL DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE products (
        barcode TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        brand TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT 'Uncategorized',
        image_url TEXT NOT NULL DEFAULT '',
        price REAL NOT NULL,
        low_stock_threshold INTEGER NOT NULL DEFAULT 5,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE stock_movements (
        id TEXT PRIMARY KEY,
        product_barcode TEXT NOT NULL,
        type TEXT NOT NULL,
        from_location_id TEXT,
        to_location_id TEXT,
        quantity INTEGER NOT NULL,
        user_id TEXT NOT NULL,
        timestamp INTEGER NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        transfer_group_id TEXT,
        needs_review INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (product_barcode) REFERENCES products (barcode) ON DELETE CASCADE,
        FOREIGN KEY (from_location_id) REFERENCES locations (id),
        FOREIGN KEY (to_location_id) REFERENCES locations (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE pending_changes (
        id TEXT PRIMARY KEY,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        retry_count INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE api_cache (
        barcode TEXT PRIMARY KEY,
        response_json TEXT NOT NULL,
        cached_at INTEGER NOT NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX idx_movements_product ON stock_movements (product_barcode)',
    );
    await db.execute(
      'CREATE INDEX idx_movements_sync ON stock_movements (sync_status)',
    );
    await db.execute(
      'CREATE INDEX idx_movements_timestamp ON stock_movements (timestamp DESC)',
    );
    await _createAdditionalIndexes(db);

    await db.insert('locations', const StoreLocation(
      id: 'loc_store_main',
      name: 'Main Retail Store',
      type: 'store',
    ).toMap());

    await db.insert('locations', const StoreLocation(
      id: 'loc_warehouse_1',
      name: 'Central Warehouse',
      type: 'warehouse',
    ).toMap());
  }

  /// Inserts or updates a cached profile without touching columns the auth
  /// layer doesn't own (e.g. default_location_id).
  Future<void> upsertUser(AppUser user) async {
    final db = await database;
    await db.transaction((txn) async {
      // email is UNIQUE: drop a stale row left by a deleted/recreated account.
      await txn.delete(
        'users',
        where: 'email = ? AND uid != ?',
        whereArgs: [user.email, user.uid],
      );
      await txn.rawInsert('''
        INSERT INTO users (
          uid, name, email, role, last_login_at, default_location_id
        )
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(uid) DO UPDATE SET
          name = excluded.name,
          email = excluded.email,
          role = excluded.role,
          last_login_at = COALESCE(excluded.last_login_at, users.last_login_at),
          default_location_id = COALESCE(
            excluded.default_location_id, users.default_location_id
          )
      ''', [
        user.uid,
        user.name,
        user.email,
        user.role.name,
        user.lastLoginAt,
        user.defaultLocationId,
      ]);
    });
  }

  /// Stores the user's preferred location locally and queues it for Firestore.
  /// This preference determines which incoming transfers should notify them.
  Future<void> setUserDefaultLocationOffline(
    AppUser user,
    String? locationId,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      final location = locationId == null
          ? <Map<String, Object?>>[]
          : await txn.query(
              'locations',
              columns: ['id'],
              where: 'id = ?',
              whereArgs: [locationId],
              limit: 1,
            );
      if (locationId != null && location.isEmpty) {
        throw ValidationException('The selected location no longer exists.');
      }

      final updatedRows = await txn.update(
        'users',
        {'default_location_id': locationId},
        where: 'uid = ?',
        whereArgs: [user.uid],
      );
      if (updatedRows == 0) {
        throw ValidationException('The signed-in user profile is not cached.');
      }
      final payload = {
        'uid': user.uid,
        'defaultLocationId': locationId,
      };
      await txn.insert('pending_changes', {
        'id': _uuid.v4(),
        'entity_type': 'user',
        'entity_id': user.uid,
        'operation': 'upsert',
        'payload_json': jsonEncode(payload),
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'retry_count': 0,
      });
    });
  }

  Future<AppUser?> getUserByUid(String uid) async {
    final db = await database;
    final rows = await db.query(
      'users',
      where: 'uid = ?',
      whereArgs: [uid],
      limit: 1,
    );
    return rows.isEmpty ? null : AppUser.fromMap(rows.first);
  }

  Future<List<StoreLocation>> getAllLocations() async {
    final db = await database;
    final rows = await db.query('locations', orderBy: 'name ASC');
    return rows.map((r) => StoreLocation.fromMap(r)).toList();
  }

  Future<void> insertLocation(StoreLocation location) async {
    final db = await database;
    await db.insert(
      'locations',
      location.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteLocation(String locationId) async {
    final db = await database;
    await db.delete(
      'locations',
      where: 'id = ?',
      whereArgs: [locationId],
    );
  }

  /// Saves a location the user added or edited on this device and queues it
  /// for upload, so other devices receive it when the connection returns.
  Future<void> upsertLocationOffline(StoreLocation location) async {
    final db = await database;
    await db.transaction((txn) async {
      // Update in place: REPLACE would delete the row first, which the
      // movements that point to this location would not allow.
      await txn.rawInsert('''
        INSERT INTO locations (id, name, type, address)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          name = excluded.name,
          type = excluded.type,
          address = excluded.address
      ''', [location.id, location.name, location.type, location.address]);

      await txn.insert('pending_changes', {
        'id': _uuid.v4(),
        'entity_type': 'location',
        'entity_id': location.id,
        'operation': 'upsert',
        'payload_json': jsonEncode(location.toMap()),
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'retry_count': 0,
      });
    });
  }

  /// Deletes a location on this device and queues the deletion for upload.
  /// The database refuses if movements still use the location.
  Future<void> deleteLocationOffline(String locationId) async {
    final db = await database;
    await db.transaction((txn) async {
      final assignedUsers = await txn.query(
        'users',
        columns: ['uid'],
        where: 'default_location_id = ?',
        whereArgs: [locationId],
        limit: 1,
      );
      if (assignedUsers.isNotEmpty) {
        throw ValidationException(
          'This location is assigned to a user. Change their default location first.',
        );
      }

      await txn.delete(
        'locations',
        where: 'id = ?',
        whereArgs: [locationId],
      );

      await txn.insert('pending_changes', {
        'id': _uuid.v4(),
        'entity_type': 'location',
        'entity_id': locationId,
        'operation': 'delete',
        'payload_json': jsonEncode({'id': locationId}),
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'retry_count': 0,
      });
    });
  }

  /// Saves a location downloaded from the cloud. Returns false and keeps the
  /// local copy when this device still has a change to that location waiting
  /// to upload, so a download never undoes an edit that was made offline.
  Future<bool> applyRemoteLocation(StoreLocation remote) async {
    final db = await database;
    return db.transaction((txn) async {
      final waiting = await txn.query(
        'pending_changes',
        columns: ['id'],
        where: 'entity_type = ? AND entity_id = ?',
        whereArgs: ['location', remote.id],
        limit: 1,
      );
      if (waiting.isNotEmpty) return false;

      await txn.rawInsert('''
        INSERT INTO locations (id, name, type, address)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          name = excluded.name,
          type = excluded.type,
          address = excluded.address
      ''', [remote.id, remote.name, remote.type, remote.address]);
      return true;
    });
  }

  Future<int> getStockForProductAtLocation(
      String barcode,
      String locationId, {
        DatabaseExecutor? executor,
      }) async {
    final db = executor ?? await database;
    final rows = await db.rawQuery('''
      SELECT COALESCE(SUM(
        CASE
          WHEN type = 'stockIn' AND to_location_id = ? THEN quantity
          WHEN type = 'stockOut' AND from_location_id = ? THEN -quantity
          WHEN type = 'adjustment' AND to_location_id = ? THEN quantity
          WHEN type = 'transfer' AND to_location_id = ? THEN quantity
          WHEN type = 'transfer' AND from_location_id = ? THEN -quantity
          ELSE 0
        END
      ), 0) AS current_stock
      FROM stock_movements
      WHERE product_barcode = ?
    ''', [
      locationId,
      locationId,
      locationId,
      locationId,
      locationId,
      barcode,
    ]);

    return (rows.first['current_stock'] as num?)?.toInt() ?? 0;
  }

  Future<void> upsertProductOffline(Product product) async {
    final db = await database;
    await db.transaction((txn) async {
      // Update in place on a repeated barcode. REPLACE would delete the old
      // row first, and ON DELETE CASCADE would erase its stock movements.
      await txn.rawInsert('''
        INSERT INTO products (barcode, name, brand, category, image_url,
          price, low_stock_threshold, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(barcode) DO UPDATE SET
          name = excluded.name,
          brand = excluded.brand,
          category = excluded.category,
          image_url = excluded.image_url,
          price = excluded.price,
          low_stock_threshold = excluded.low_stock_threshold,
          updated_at = excluded.updated_at
      ''', [
        product.barcode,
        product.name,
        product.brand,
        product.category,
        product.imageUrl,
        product.price,
        product.lowStockThreshold,
        product.updatedAt,
      ]);

      await txn.insert('pending_changes', {
        'id': _uuid.v4(),
        'entity_type': 'product',
        'entity_id': product.barcode,
        'operation': 'upsert',
        'payload_json': jsonEncode(product.toMap()),
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'retry_count': 0,
      });
    });
  }

  Future<List<Product>> getAllProducts() async {
    final db = await database;
    final rows = await db.query('products', orderBy: 'name COLLATE NOCASE');
    return rows.map(Product.fromMap).toList();
  }

  Future<Product?> getProduct(String barcode) async {
    final db = await database;
    final rows = await db.query(
      'products',
      where: 'barcode = ?',
      whereArgs: [barcode],
      limit: 1,
    );
    return rows.isEmpty ? null : Product.fromMap(rows.first);
  }

  /// Barcodes of products with at least one unit at [locationId]. One grouped
  /// query, instead of calculating the stock of every product separately.
  Future<Set<String>> getBarcodesInStock(String locationId) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT product_barcode FROM stock_movements
      WHERE to_location_id = ? OR from_location_id = ?
      GROUP BY product_barcode
      HAVING SUM(CASE
        WHEN to_location_id = ? THEN quantity
        ELSE -quantity
      END) > 0
    ''', [locationId, locationId, locationId]);
    return rows.map((r) => r['product_barcode'] as String).toSet();
  }

  /// Every product with its quantity over all locations. A product with no
  /// movements has quantity 0.
  static const _stockPerProduct = '''
    SELECT p.name, p.price, p.low_stock_threshold,
      COALESCE(SUM(
        CASE WHEN m.to_location_id IS NOT NULL
          AND m.type IN ('stockIn', 'adjustment', 'transfer')
          THEN m.quantity ELSE 0 END
        - CASE WHEN m.from_location_id IS NOT NULL
          AND m.type IN ('stockOut', 'transfer')
          THEN m.quantity ELSE 0 END
      ), 0) AS quantity
    FROM products p
    LEFT JOIN stock_movements m ON m.product_barcode = p.barcode
    GROUP BY p.barcode
  ''';

  Future<List<String>> getLowStockNames() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT name FROM ($_stockPerProduct)
      WHERE quantity < low_stock_threshold
      ORDER BY name COLLATE NOCASE
    ''');
    return rows.map((r) => r['name'] as String).toList();
  }

  /// Totals for the Dashboard. Movements count from [since], in milliseconds.
  Future<DashboardSummary> getDashboardSummary(int since) async {
    final db = await database;

    // First the quantity of every product, then the totals.
    final stock = await db.rawQuery('''
      SELECT
        COALESCE(SUM(price * quantity), 0) AS stock_value,
        COUNT(CASE WHEN quantity < low_stock_threshold THEN 1 END) AS low_stock
      FROM (
        $_stockPerProduct
      )
    ''');

    // A transfer is stored as two rows with one group id: count it once.
    final movements = await db.rawQuery('''
      SELECT COUNT(DISTINCT COALESCE(transfer_group_id, id)) AS total
      FROM stock_movements
      WHERE timestamp >= ?
    ''', [since]);

    final pending = await db.rawQuery(
      'SELECT COUNT(*) AS total FROM pending_changes',
    );

    return DashboardSummary(
      stockValue: (stock.first['stock_value'] as num).toDouble(),
      lowStockCount: stock.first['low_stock'] as int,
      todayMovements: movements.first['total'] as int,
      pendingChanges: pending.first['total'] as int,
    );
  }

  /// Movements of one product, newest first. The two rows of a transfer are
  /// merged into one entry that has both locations; its id is the group id.
  Future<List<StockMovement>> getMovementHistory(
      String barcode, {
        int limit = 100,
      }) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT COALESCE(transfer_group_id, id) AS id, product_barcode, type,
        MAX(from_location_id) AS from_location_id,
        MAX(to_location_id) AS to_location_id,
        MAX(quantity) AS quantity, user_id, MAX(timestamp) AS timestamp,
        MIN(sync_status) AS sync_status, transfer_group_id,
        MAX(needs_review) AS needs_review
      FROM stock_movements
      WHERE product_barcode = ?
      GROUP BY COALESCE(transfer_group_id, id)
      ORDER BY timestamp DESC
      LIMIT ?
    ''', [barcode, limit]);
    return rows.map(StockMovement.fromMap).toList();
  }

  /// Saves one stock in, stock out or adjustment and queues it for upload.
  /// An adjustment's [StockMovement.quantity] is signed: negative removes
  /// stock. Transfers must use [recordTransfer], which writes both ledger
  /// legs and their queue entries atomically.
  Future<void> recordMovement(StockMovement movement) async {
    final shapeError = _validateLocalMovementShape(movement);
    if (shapeError != null) throw ValidationException(shapeError);

    final db = await database;
    await db.transaction((txn) async {
      // Replayed local commands must not create a second pending upload when
      // the movement UUID is already present on this device.
      final existing = await txn.query(
        'stock_movements',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [movement.id],
        limit: 1,
      );
      if (existing.isNotEmpty) return;

      final sourceId = switch (movement.type) {
        MovementType.stockOut => movement.fromLocationId,
        MovementType.adjustment when movement.quantity < 0 =>
        movement.toLocationId,
        _ => null,
      };
      if (sourceId != null) {
        final available = await getStockForProductAtLocation(
          movement.productBarcode,
          sourceId,
          executor: txn,
        );
        final error =
        Validators.validateStockOut(movement.quantity.abs(), available);
        if (error != null) {
          throw InsufficientStockException(error);
        }
      }

      await txn.insert(
        'stock_movements',
        movement.toMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );

      await txn.insert('pending_changes', {
        'id': _uuid.v4(),
        'entity_type': 'stock_movement',
        'entity_id': movement.id,
        'operation': 'create',
        'payload_json': jsonEncode(movement.toMap()),
        'created_at': movement.timestamp,
        'retry_count': 0,
      });
    });
  }


  String? _validateLocalMovementShape(StockMovement movement) {
    switch (movement.type) {
      case MovementType.stockIn:
        if (movement.quantity <= 0 || movement.toLocationId == null ||
            movement.fromLocationId != null) {
          return 'Stock In requires a positive quantity and one destination location.';
        }
        break;
      case MovementType.stockOut:
        if (movement.quantity <= 0 || movement.fromLocationId == null ||
            movement.toLocationId != null) {
          return 'Stock Out requires a positive quantity and one source location.';
        }
        break;
      case MovementType.adjustment:
        if (movement.quantity == 0 || movement.toLocationId == null ||
            movement.fromLocationId != null) {
          return 'Adjustment requires a non-zero quantity and one location.';
        }
        break;
      case MovementType.transfer:
        return 'Use recordTransfer so both transfer legs are saved atomically.';
    }
    return null;
  }

  Future<void> recordTransfer({
    required String productBarcode,
    required String fromLocationId,
    required String toLocationId,
    required int quantity,
    required String userId,
  }) async {
    final locationError = Validators.validateTransferLocations(
      fromLocationId,
      toLocationId,
    );
    if (locationError != null) {
      throw ValidationException(locationError);
    }

    final db = await database;
    await db.transaction((txn) async {
      final available = await getStockForProductAtLocation(
        productBarcode,
        fromLocationId,
        executor: txn,
      );
      final stockError = Validators.validateStockOut(quantity, available);
      if (stockError != null) {
        throw InsufficientStockException(stockError);
      }

      final now = DateTime.now().millisecondsSinceEpoch;
      final groupId = _uuid.v4();

      final outLeg = StockMovement(
        id: _uuid.v4(),
        productBarcode: productBarcode,
        type: MovementType.transfer,
        fromLocationId: fromLocationId,
        toLocationId: null,
        quantity: quantity,
        userId: userId,
        timestamp: now,
        transferGroupId: groupId,
      );

      final inLeg = StockMovement(
        id: _uuid.v4(),
        productBarcode: productBarcode,
        type: MovementType.transfer,
        fromLocationId: null,
        toLocationId: toLocationId,
        quantity: quantity,
        userId: userId,
        timestamp: now,
        transferGroupId: groupId,
      );

      await txn.insert('stock_movements', outLeg.toMap());
      await txn.insert('stock_movements', inLeg.toMap());

      await txn.insert('pending_changes', {
        'id': _uuid.v4(),
        'entity_type': 'stock_movement',
        'entity_id': outLeg.id,
        'operation': 'create',
        'payload_json': jsonEncode(outLeg.toMap()),
        'created_at': now,
        'retry_count': 0,
      });

      await txn.insert('pending_changes', {
        'id': _uuid.v4(),
        'entity_type': 'stock_movement',
        'entity_id': inLeg.id,
        'operation': 'create',
        'payload_json': jsonEncode(inLeg.toMap()),
        'created_at': now,
        'retry_count': 0,
      });
    });
  }

  Future<void> cacheApiResponse(String barcode, String responseJson) async {
    final db = await database;
    await db.insert(
      'api_cache',
      {
        'barcode': barcode,
        'response_json': responseJson,
        'cached_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getCachedApiResponse(String barcode) async {
    final db = await database;
    final rows = await db.query(
      'api_cache',
      where: 'barcode = ?',
      whereArgs: [barcode],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['response_json'] as String;
  }

  Future<List<PendingChange>> getPendingChanges() async {
    final db = await database;
    final rows = await db.query(
      'pending_changes',
      // rowid preserves insertion order for changes created in the same ms.
      orderBy: 'created_at ASC, rowid ASC',
    );
    return rows.map(PendingChange.fromMap).toList();
  }

  Future<void> markPendingChangeSynced(PendingChange change) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete(
        'pending_changes',
        where: 'id = ?',
        whereArgs: [change.id],
      );
      if (change.entityType == 'stock_movement') {
        await txn.update(
          'stock_movements',
          {'sync_status': 'synced'},
          where: 'id = ?',
          whereArgs: [change.entityId],
        );
      }
    });
  }

  Future<void> incrementPendingRetry(String changeId) async {
    final db = await database;
    await db.rawUpdate(
      'UPDATE pending_changes SET retry_count = retry_count + 1 WHERE id = ?',
      [changeId],
    );
  }

  /// Conflict Strategy #2: Concurrent product edits resolve via Last-Write-Wins
  /// using [Product.updatedAt]. Returns true if the remote edit was applied.
  Future<bool> applyRemoteProduct(Product remote) async {
    final db = await database;
    return db.transaction((txn) async {
      // Read and write inside one transaction so overlapping snapshots
      // cannot apply an older version after a newer one. Equal timestamps
      // accept the cloud snapshot: Firestore's transaction winner is the
      // deterministic tie-break when two devices edited within one ms.
      final rows = await txn.query(
        'products',
        columns: ['updated_at'],
        where: 'barcode = ?',
        whereArgs: [remote.barcode],
        limit: 1,
      );
      final localUpdatedAt = rows.isEmpty
          ? null
          : (rows.first['updated_at'] as num).toInt();
      if (localUpdatedAt != null && localUpdatedAt > remote.updatedAt) {
        return false;
      }

      await txn.rawInsert('''
        INSERT INTO products (barcode, name, brand, category, image_url,
          price, low_stock_threshold, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(barcode) DO UPDATE SET
          name = excluded.name,
          brand = excluded.brand,
          category = excluded.category,
          image_url = excluded.image_url,
          price = excluded.price,
          low_stock_threshold = excluded.low_stock_threshold,
          updated_at = excluded.updated_at
      ''', [
        remote.barcode,
        remote.name,
        remote.brand,
        remote.category,
        remote.imageUrl,
        remote.price,
        remote.lowStockThreshold,
        remote.updatedAt,
      ]);
      return true;
    });
  }

  /// Applies both halves of a remotely received transfer in one local
  /// transaction. Firestore may publish the two movement documents in
  /// separate snapshots, so callers must wait until they have both legs.
  Future<RemoteMovementResult> applyRemoteTransferResult({
    required StockMovement outbound,
    required StockMovement inbound,
  }) async {
    if (outbound.type != MovementType.transfer ||
        inbound.type != MovementType.transfer ||
        outbound.fromLocationId == null ||
        outbound.toLocationId != null ||
        inbound.fromLocationId != null ||
        inbound.toLocationId == null ||
        outbound.transferGroupId == null ||
        outbound.transferGroupId != inbound.transferGroupId ||
        outbound.id == inbound.id ||
        outbound.productBarcode != inbound.productBarcode ||
        outbound.userId != inbound.userId ||
        outbound.timestamp != inbound.timestamp ||
        outbound.quantity <= 0 ||
        outbound.quantity != inbound.quantity ||
        outbound.fromLocationId == inbound.toLocationId) {
      throw const FormatException('Transfer group is incomplete or invalid.');
    }

    final db = await database;
    return db.transaction((txn) async {
      final product = await txn.query(
        'products',
        columns: ['barcode'],
        where: 'barcode = ?',
        whereArgs: [outbound.productBarcode],
        limit: 1,
      );
      if (product.isEmpty) return RemoteMovementResult.deferred;

      for (final locationId in [
        outbound.fromLocationId!,
        inbound.toLocationId!,
      ]) {
        final location = await txn.query(
          'locations',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [locationId],
          limit: 1,
        );
        if (location.isEmpty) return RemoteMovementResult.deferred;
      }

      final existingOutbound = await txn.query(
        'stock_movements',
        columns: ['id', 'sync_status', 'needs_review'],
        where: 'id = ?',
        whereArgs: [outbound.id],
        limit: 1,
      );
      final existingInbound = await txn.query(
        'stock_movements',
        columns: ['id', 'sync_status', 'needs_review'],
        where: 'id = ?',
        whereArgs: [inbound.id],
        limit: 1,
      );

      final hasOutbound = existingOutbound.isNotEmpty;
      final hasInbound = existingInbound.isNotEmpty;
      if (hasOutbound && hasInbound) return RemoteMovementResult.duplicate;

      var causesNegativeStock = [
        ...existingOutbound,
        ...existingInbound,
      ].any((row) =>
          row['sync_status'] == 'conflict' ||
          (row['needs_review'] as int? ?? 0) == 1);
      // If the outbound leg is already present, its stock effect has already
      // been included in the ledger and must not be validated a second time.
      if (!hasOutbound) {
        final available = await getStockForProductAtLocation(
          outbound.productBarcode,
          outbound.fromLocationId!,
          executor: txn,
        );
        causesNegativeStock =
            causesNegativeStock || available < outbound.quantity;
      }

      final status = causesNegativeStock ? 'conflict' : 'synced';
      final needsReview = causesNegativeStock ? 1 : 0;
      if (!hasOutbound) {
        await txn.insert(
          'stock_movements',
          outbound.toMap()
            ..['sync_status'] = status
            ..['needs_review'] = needsReview,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      if (!hasInbound) {
        await txn.insert(
          'stock_movements',
          inbound.toMap()
            ..['sync_status'] = status
            ..['needs_review'] = needsReview,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      if (causesNegativeStock) {
        // Mark the already-present leg as part of the same conflicted
        // transfer, so the history presents one reviewable group.
        await txn.update(
          'stock_movements',
          {'sync_status': 'conflict', 'needs_review': 1},
          where: 'transfer_group_id = ?',
          whereArgs: [outbound.transferGroupId],
        );
        return RemoteMovementResult.conflict;
      }

      return RemoteMovementResult.applied;
    });
  }

  /// True when the movement was saved but makes stock negative. Use
  /// [applyRemoteMovementResult] to also learn that a movement must wait.
  Future<bool> applyRemoteMovement(StockMovement remote) async =>
      await applyRemoteMovementResult(remote) == RemoteMovementResult.conflict;

  /// Conflict Strategies #1 & #3:
  /// - Deduplicates movements by device-generated UUID.
  /// - Does not save a movement whose product or location is not on this
  ///   device yet (the database would refuse it); it returns
  ///   [RemoteMovementResult.deferred] so the caller can try again later.
  /// - If applying an incoming movement would drive location stock below 0,
  ///   inserts it with `needs_review = 1` and returns
  ///   [RemoteMovementResult.conflict] so a manager is alerted.
  Future<RemoteMovementResult> applyRemoteMovementResult(
    StockMovement remote,
  ) async {
    final db = await database;
    return db.transaction((txn) async {
      final existing = await txn.query(
        'stock_movements',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [remote.id],
        limit: 1,
      );
      if (existing.isNotEmpty) return RemoteMovementResult.duplicate;

      // The movement's product and locations must exist first.
      final product = await txn.query(
        'products',
        columns: ['barcode'],
        where: 'barcode = ?',
        whereArgs: [remote.productBarcode],
        limit: 1,
      );
      if (product.isEmpty) return RemoteMovementResult.deferred;
      for (final locationId in [remote.fromLocationId, remote.toLocationId]) {
        if (locationId == null) continue;
        final location = await txn.query(
          'locations',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [locationId],
          limit: 1,
        );
        if (location.isEmpty) return RemoteMovementResult.deferred;
      }

      final String? sourceLocation = switch (remote.type) {
        MovementType.stockOut => remote.fromLocationId,
        MovementType.transfer when remote.fromLocationId != null =>
        remote.fromLocationId,
        MovementType.adjustment when remote.quantity < 0 => remote.toLocationId,
        _ => null,
      };

      var causesNegativeStock = false;
      if (sourceLocation != null) {
        final available = await getStockForProductAtLocation(
          remote.productBarcode,
          sourceLocation,
          executor: txn,
        );
        if (available - remote.quantity.abs() < 0) {
          causesNegativeStock = true;
        }
      }

      final row = remote.toMap()
        ..['sync_status'] = causesNegativeStock ? 'conflict' : 'synced'
        ..['needs_review'] = (causesNegativeStock || remote.needsReview) ? 1 : 0;

      await txn.insert(
        'stock_movements',
        row,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      return causesNegativeStock
          ? RemoteMovementResult.conflict
          : RemoteMovementResult.applied;
    });
  }
}