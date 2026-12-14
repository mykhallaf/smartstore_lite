import 'stock_movement_model.dart';

/// Total value (price × quantity) of all products in one category.
class CategoryValue {
  final String category;
  final double value;

  const CategoryValue(this.category, this.value);
}

/// A product and how many units were taken out of stock in a period.
class MovingProduct {
  final String barcode;
  final String name;
  final int unitsOut;

  const MovingProduct({
    required this.barcode,
    required this.name,
    required this.unitsOut,
  });
}

/// A movement with the name of its product, for report lists and CSV rows.
class ReportMovement {
  final StockMovement movement;
  final String productName;

  const ReportMovement(this.movement, this.productName);
}
