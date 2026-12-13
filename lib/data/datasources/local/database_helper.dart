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

class DatabaseHelper {
  static const _dbName = 'smartstore_lite.db';
  static const _dbVersion = 2;
  final String _password;
  final Uuid _uuid = const Uuid();
  Database? _db;

  DatabaseHelper(this._password);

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
        INSERT INTO users (uid, name, email, role, last_login_at)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(uid) DO UPDATE SET
          name = excluded.name,
          email = excluded.email,
          role = excluded.role,
          last_login_at = COALESCE(excluded.last_login_at, users.last_login_at)
      ''', [user.uid, user.name, user.email, user.role.name, user.lastLoginAt]);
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

  /// The location the user works at, used for incoming transfer alerts.
  Future<String?> getUserLocationId(String uid) async {
    final db = await database;
    final rows = await db.query(
      'users',
      columns: ['default_location_id'],
      where: 'uid = ?',
      whereArgs: [uid],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['default_location_id'] as String?;
  }

  Future<void> setUserLocationId(String uid, String? locationId) async {
    final db = await database;
    await db.update(
      'users',
      {'default_location_id': locationId},
      where: 'uid = ?',
      whereArgs: [uid],
    );
  }

  Future<List<StoreLocation>> getAllLocations() async {
    final db = await database;
    final rows = await db.query('locations', orderBy: 'name ASC');
    return rows.map((r) => StoreLocation.fromMap(r)).toList();
  }

  /// Saves a location without queueing it for upload. Used for locations
  /// that came from Firestore, so they are not pushed straight back.
  Future<void> insertLocation(StoreLocation location) async {
    final db = await database;
    await db.insert(
      'locations',
      location.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Saves a location created on this device and queues it for upload,
  /// in one transaction so it is never saved without being queued.
  Future<void> addLocationOffline(StoreLocation location) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert(
        'locations',
        location.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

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

  Future<void> deleteLocation(String locationId) async {
    final db = await database;
    await db.delete(
      'locations',
      where: 'id = ?',
      whereArgs: [locationId],
    );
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
  /// stock. Anything that removes stock is refused when it would go negative.
  Future<void> recordMovement(StockMovement movement) async {
    final db = await database;
    await db.transaction((txn) async {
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
      orderBy: 'created_at ASC',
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
    final local = await getProduct(remote.barcode);
    if (local != null && local.updatedAt >= remote.updatedAt) {
      return false;
    }

    final db = await database;
    await db.rawInsert('''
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
  }

  /// Conflict Strategies #1 & #3:
  /// - Deduplicates movements by device-generated UUID.
  /// - If applying an incoming movement would drive location stock below 0,
  ///   inserts it with `needs_review = 1` and returns true so a manager is alerted.
  Future<bool> applyRemoteMovement(StockMovement remote) async =>
      await applyRemoteMovementResult(remote) == RemoteMovementResult.flagged;

  /// Like [applyRemoteMovement], but also tells a new movement apart from a
  /// duplicate, so callers only react to movements they had not seen.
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
          ? RemoteMovementResult.flagged
          : RemoteMovementResult.applied;
    });
  }
}

/// What happened to a movement received from another device.
enum RemoteMovementResult {
  /// Already stored; nothing changed.
  duplicate,

  /// Stored normally.
  applied,

  /// Stored, but it made stock negative and needs a manager's review.
  flagged,
}