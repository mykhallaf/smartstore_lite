/// The numbers shown on the Dashboard, calculated from the local database.
class DashboardSummary {
  final double stockValue;
  final int lowStockCount;
  final int todayMovements;
  final int pendingChanges;

  const DashboardSummary({
    required this.stockValue,
    required this.lowStockCount,
    required this.todayMovements,
    required this.pendingChanges,
  });
}
