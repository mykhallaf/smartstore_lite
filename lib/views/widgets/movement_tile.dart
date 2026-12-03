import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../data/models/stock_movement_model.dart';
import '../../viewmodels/stock_movement_viewmodel.dart';

/// One movement in a history list: type and signed quantity, where it
/// happened, when, and whether it has been uploaded.
class MovementTile extends StatelessWidget {
  final StockMovement movement;

  /// Turns a location id into its name.
  final String Function(String? id) locationName;

  /// Shown as the title when the list mixes products (e.g. Reports).
  final String? productName;

  const MovementTile({
    super.key,
    required this.movement,
    required this.locationName,
    this.productName,
  });

  @override
  Widget build(BuildContext context) {
    final m = movement;
    final when = DateFormat('d MMM y, HH:mm')
        .format(DateTime.fromMillisecondsSinceEpoch(m.timestamp));
    final where = switch (m.type) {
      MovementType.transfer =>
        '${locationName(m.fromLocationId)} → ${locationName(m.toLocationId)}',
      MovementType.stockOut => locationName(m.fromLocationId),
      _ => locationName(m.toLocationId),
    };
    final what = '${m.type.label}  ${signedQuantity(m)}';

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon(m.type)),
      title: Text(productName ?? what),
      subtitle: Text(
        productName == null ? '$where\n$when' : '$what · $where\n$when',
      ),
      isThreeLine: true,
      trailing: _syncIcon(context),
    );
  }

  Widget _syncIcon(BuildContext context) {
    if (movement.needsReview || movement.syncStatus == SyncStatus.conflict) {
      return Tooltip(
        message: 'Needs manager review',
        child: Icon(
          Icons.warning_amber,
          color: Theme.of(context).colorScheme.error,
        ),
      );
    }
    return movement.syncStatus == SyncStatus.synced
        ? const Tooltip(message: 'Synced', child: Icon(Icons.cloud_done))
        : const Tooltip(
            message: 'Waiting to sync',
            child: Icon(Icons.cloud_upload_outlined),
          );
  }

  /// "+5" for stock arriving, "-5" for stock leaving, "5" for a transfer.
  static String signedQuantity(StockMovement m) => switch (m.type) {
        MovementType.stockIn => '+${m.quantity}',
        MovementType.stockOut => '-${m.quantity}',
        MovementType.adjustment =>
          m.quantity > 0 ? '+${m.quantity}' : '${m.quantity}',
        MovementType.transfer => '${m.quantity}',
      };

  static IconData icon(MovementType type) => switch (type) {
        MovementType.stockIn => Icons.south_west,
        MovementType.stockOut => Icons.north_east,
        MovementType.adjustment => Icons.tune,
        MovementType.transfer => Icons.swap_horiz,
      };
}
