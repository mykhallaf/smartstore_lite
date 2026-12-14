import '../../models/report_models.dart';
import '../../models/stock_movement_model.dart';
import 'database_helper.dart';

/// The SQL behind the Reports screen. Every figure is calculated from the
/// stock_movements ledger. Times are milliseconds; [from] is inclusive and
/// [to] exclusive.
class ReportDao {
  final DatabaseHelper _helper;

  ReportDao(this._helper);

  /// Value of the stock on hand per category, largest first. Products with
  /// no stock count as 0.
  Future<List<CategoryValue>> stockValueByCategory() async {
    final db = await _helper.database;
    final rows = await db.rawQuery('''
      SELECT p.category AS category,
        COALESCE(SUM(p.price * s.quantity), 0) AS value
      FROM products p
      LEFT JOIN (
        SELECT product_barcode, SUM(
          CASE WHEN to_location_id IS NOT NULL
            AND type IN ('stockIn', 'adjustment', 'transfer')
            THEN quantity ELSE 0 END
          - CASE WHEN from_location_id IS NOT NULL
            AND type IN ('stockOut', 'transfer')
            THEN quantity ELSE 0 END
        ) AS quantity
        FROM stock_movements
        GROUP BY product_barcode
      ) s ON s.product_barcode = p.barcode
      GROUP BY p.category
      ORDER BY value DESC
    ''');
    return [
      for (final r in rows)
        CategoryValue(
          r['category'] as String,
          (r['value'] as num).toDouble(),
        ),
    ];
  }

  /// Products with the most units taken out by stock-out movements.
  Future<List<MovingProduct>> fastestMoving(
    int from,
    int to, {
    int limit = 5,
  }) async {
    final db = await _helper.database;
    final rows = await db.rawQuery('''
      SELECT p.barcode AS barcode, p.name AS name,
        SUM(m.quantity) AS units_out
      FROM stock_movements m
      JOIN products p ON p.barcode = m.product_barcode
      WHERE m.type = 'stockOut' AND m.timestamp >= ? AND m.timestamp < ?
      GROUP BY p.barcode
      ORDER BY units_out DESC, p.name COLLATE NOCASE
      LIMIT ?
    ''', [from, to, limit]);
    return [
      for (final r in rows)
        MovingProduct(
          barcode: r['barcode'] as String,
          name: r['name'] as String,
          unitsOut: (r['units_out'] as num).toInt(),
        ),
    ];
  }

  /// All movements in the period, newest first. The two rows of a transfer
  /// are merged into one entry with both locations.
  Future<List<ReportMovement>> movements(int from, int to) async {
    final db = await _helper.database;
    final rows = await db.rawQuery('''
      SELECT COALESCE(m.transfer_group_id, m.id) AS id, m.product_barcode,
        p.name AS product_name, m.type,
        MAX(m.from_location_id) AS from_location_id,
        MAX(m.to_location_id) AS to_location_id,
        MAX(m.quantity) AS quantity, m.user_id,
        MAX(m.timestamp) AS timestamp, MIN(m.sync_status) AS sync_status,
        m.transfer_group_id, MAX(m.needs_review) AS needs_review
      FROM stock_movements m
      JOIN products p ON p.barcode = m.product_barcode
      WHERE m.timestamp >= ? AND m.timestamp < ?
      GROUP BY COALESCE(m.transfer_group_id, m.id)
      ORDER BY timestamp DESC
    ''', [from, to]);
    return [
      for (final r in rows)
        ReportMovement(StockMovement.fromMap(r), r['product_name'] as String),
    ];
  }
}
