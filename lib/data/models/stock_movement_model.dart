enum MovementType { stockIn, stockOut, adjustment, transfer }

enum SyncStatus { pending, synced, conflict }

class StockMovement {
  final String id;
  final String productBarcode;
  final MovementType type;
  final String? fromLocationId;
  final String? toLocationId;
  final int quantity;
  final String userId;
  final int timestamp;
  final SyncStatus syncStatus;
  final String? transferGroupId;
  final bool needsReview;

  const StockMovement({
    required this.id,
    required this.productBarcode,
    required this.type,
    this.fromLocationId,
    this.toLocationId,
    required this.quantity,
    required this.userId,
    required this.timestamp,
    this.syncStatus = SyncStatus.pending,
    this.transferGroupId,
    this.needsReview = false,
  });

  factory StockMovement.fromMap(Map<String, dynamic> map) {
    return StockMovement(
      id: map['id'] as String,
      productBarcode: map['product_barcode'] as String,
      type: MovementType.values.byName(map['type'] as String),
      fromLocationId: map['from_location_id'] as String?,
      toLocationId: map['to_location_id'] as String?,
      quantity: map['quantity'] as int,
      userId: map['user_id'] as String,
      timestamp: map['timestamp'] as int,
      syncStatus: SyncStatus.values.byName(
        map['sync_status'] as String? ?? 'pending',
      ),
      transferGroupId: map['transfer_group_id'] as String?,
      needsReview: (map['needs_review'] as int? ?? 0) == 1,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'product_barcode': productBarcode,
      'type': type.name,
      'from_location_id': fromLocationId,
      'to_location_id': toLocationId,
      'quantity': quantity,
      'user_id': userId,
      'timestamp': timestamp,
      'sync_status': syncStatus.name,
      'transfer_group_id': transferGroupId,
      'needs_review': needsReview ? 1 : 0,
    };
  }
}
