import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:smartstore_lite/core/config/app_config.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/models/stock_movement_model.dart';

/// Runs on a device because SQLCipher is not available on the desktop.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('editing a product keeps its stock history', (tester) async {
    final db = DatabaseHelper(AppConfig.fromEnvironment().dbPassword);
    final now = DateTime.now().millisecondsSinceEpoch;
    final barcode = 'test-$now';
    final product = Product(
      barcode: barcode,
      name: 'Before',
      brand: '',
      category: 'Test',
      imageUrl: '',
      price: 1,
      updatedAt: now,
    );

    await db.upsertProductOffline(product);
    await db.recordMovement(StockMovement(
      id: 'move-$now',
      productBarcode: barcode,
      type: MovementType.stockIn,
      toLocationId: 'loc_store_main',
      quantity: 10,
      userId: 'test',
      timestamp: now,
    ));
    await db.upsertProductOffline(product.copyWith(name: 'After'));

    expect((await db.getProduct(barcode))!.name, 'After');
    expect(
      await db.getStockForProductAtLocation(barcode, 'loc_store_main'),
      10,
    );
    await db.lockDatabase();
  });
}
