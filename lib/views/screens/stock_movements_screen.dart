import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/stock_movement_model.dart';
import '../../data/repositories/movement_repository.dart';
import '../../services/voice_service.dart';
import '../../viewmodels/stock_movement_viewmodel.dart';

/// Records stock in, stock out, adjustments and transfers, and shows the
/// selected product's stock per location and its movement history.
class StockMovementsScreen extends StatelessWidget {
  /// Who records the movements.
  final String userId;

  /// Product to preselect, e.g. from `/movements?barcode=...`.
  final String? barcode;

  const StockMovementsScreen({super.key, required this.userId, this.barcode});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (context) => StockMovementViewModel(
        context.read<MovementRepository>(),
        userId: userId,
        initialBarcode: barcode,
      )..load(),
      child: const _MovementsView(),
    );
  }
}

class _MovementsView extends StatefulWidget {
  const _MovementsView();

  @override
  State<_MovementsView> createState() => _MovementsViewState();
}

class _MovementsViewState extends State<_MovementsView> {
  /// Screens at least this wide show the form beside the history.
  static const _wideWidth = 600.0;

  // Kept here, outside the layouts, so rotation keeps what was typed.
  final _product = TextEditingController();
  final _quantity = TextEditingController();

  @override
  void dispose() {
    _product.dispose();
    _quantity.dispose();
    super.dispose();
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final saved =
        await context.read<StockMovementViewModel>().submit(_quantity.text);
    if (saved) _quantity.clear();
  }

  /// "find Juhayna milk" selects the product; "how many Juhayna milk"
  /// selects it and reads its stock aloud.
  Future<void> _voice() async {
    final voice = context.read<VoiceService>();
    if (voice.isListening) return voice.stopListening();
    final vm = context.read<StockMovementViewModel>();
    await voice.startListening(
      onCommandParsed: (command) async {
        if (!mounted) return;
        final found = vm.findProduct(command.query);
        if (found == null) {
          _snack('No product matches "${command.query}".');
          return;
        }
        _product.text = found.name;
        await vm.selectProduct(found.barcode);
        if (command.action == 'count') await voice.speak(vm.stockSentence());
      },
    );
    // Still not listening: the microphone is unavailable or was refused.
    if (mounted && !voice.isListening && voice.statusMessage != 'Ready') {
      _snack(voice.statusMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<StockMovementViewModel>();
    final spacing = Theme.of(context).extension<AppSpacing>()!;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Stock Movements'),
        actions: [
          IconButton(
            tooltip: 'Read stock aloud',
            icon: const Icon(Icons.volume_up_outlined),
            onPressed: vm.product == null
                ? null
                : () => context.read<VoiceService>().speak(vm.stockSentence()),
          ),
        ],
      ),
      body: SafeArea(
        child: vm.isLoading
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (context, constraints) {
                  final padding = EdgeInsets.all(spacing.md);
                  if (constraints.maxWidth >= _wideWidth) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 2,
                          child: ListView(
                            padding: padding,
                            children: [_form(vm, spacing)],
                          ),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          flex: 3,
                          child: ListView(
                            padding: padding,
                            children: _details(vm, spacing),
                          ),
                        ),
                      ],
                    );
                  }
                  return ListView(
                    padding: padding,
                    children: [
                      _form(vm, spacing),
                      SizedBox(height: spacing.lg),
                      ..._details(vm, spacing),
                    ],
                  );
                },
              ),
      ),
    );
  }

  Widget _form(StockMovementViewModel vm, AppSpacing spacing) {
    final theme = Theme.of(context);
    final gap = SizedBox(height: spacing.md);
    final isTransfer = vm.type == MovementType.transfer;

    if (vm.products.isEmpty) {
      return const Text('No products yet. Add one on the Products screen.');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _productPicker(vm)),
            IconButton(
              tooltip: 'Voice: find a product',
              icon: Icon(
                context.watch<VoiceService>().isListening
                    ? Icons.mic
                    : Icons.mic_none,
              ),
              onPressed: _voice,
            ),
          ],
        ),
        gap,
        SegmentedButton<MovementType>(
          showSelectedIcon: false,
          segments: [
            for (final type in MovementType.values)
              ButtonSegment(value: type, label: Text(_shortLabel(type))),
          ],
          selected: {vm.type},
          onSelectionChanged: (s) => vm.setType(s.first),
        ),
        gap,
        _locationDropdown(
          label: isTransfer ? 'From' : 'Location',
          value: vm.locationId,
          vm: vm,
          onChanged: vm.setLocation,
        ),
        if (isTransfer) ...[
          gap,
          _locationDropdown(
            label: 'To',
            value: vm.destinationId,
            vm: vm,
            onChanged: vm.setDestination,
          ),
        ],
        if (vm.type == MovementType.adjustment) ...[
          gap,
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(
                value: true,
                icon: Icon(Icons.add),
                label: Text('Add'),
              ),
              ButtonSegment(
                value: false,
                icon: Icon(Icons.remove),
                label: Text('Remove'),
              ),
            ],
            selected: {vm.increase},
            onSelectionChanged: (s) => vm.setIncrease(s.first),
          ),
        ],
        gap,
        TextField(
          controller: _quantity,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'Quantity',
            helperText: vm.product != null && vm.removesStock
                ? 'Available: ${vm.available}'
                : null,
          ),
          onSubmitted: (_) => _submit(),
        ),
        if (vm.message != null) ...[
          gap,
          Text(
            vm.message!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: vm.messageIsError
                  ? theme.colorScheme.error
                  : theme.colorScheme.primary,
            ),
          ),
        ],
        gap,
        FilledButton.icon(
          onPressed: vm.isBusy ? null : _submit,
          icon: const Icon(Icons.check),
          label: Text('Record ${vm.type.label.toLowerCase()}'),
        ),
      ],
    );
  }

  /// A searchable list of products; typing filters it.
  Widget _productPicker(StockMovementViewModel vm) {
    return DropdownMenu<String>(
      controller: _product,
      initialSelection: vm.barcode,
      label: const Text('Product'),
      leadingIcon: const Icon(Icons.inventory_2_outlined),
      expandedInsets: EdgeInsets.zero,
      enableFilter: true,
      requestFocusOnTap: true,
      menuHeight: 300,
      onSelected: vm.selectProduct,
      dropdownMenuEntries: [
        for (final p in vm.products)
          DropdownMenuEntry(value: p.barcode, label: p.name),
      ],
    );
  }

  Widget _locationDropdown({
    required String label,
    required String? value,
    required StockMovementViewModel vm,
    required ValueChanged<String?> onChanged,
  }) {
    return InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isDense: true,
          isExpanded: true,
          onChanged: onChanged,
          items: [
            for (final l in vm.locations)
              DropdownMenuItem(
                value: l.id,
                child: Text(l.name, overflow: TextOverflow.ellipsis),
              ),
          ],
        ),
      ),
    );
  }

  /// Stock per location and the history of the selected product.
  List<Widget> _details(StockMovementViewModel vm, AppSpacing spacing) {
    final theme = Theme.of(context);
    final product = vm.product;
    if (product == null) {
      return [
        const Center(child: Text('Select a product to see its history.')),
      ];
    }
    return [
      Text('Stock of ${product.name}', style: theme.textTheme.titleMedium),
      SizedBox(height: spacing.sm),
      Wrap(
        spacing: spacing.sm,
        runSpacing: spacing.sm,
        children: [
          for (final l in vm.locations)
            Chip(
              avatar: Icon(
                l.type == 'warehouse' ? Icons.warehouse_outlined : Icons.store,
              ),
              label: Text('${l.name}: ${vm.stock[l.id] ?? 0}'),
            ),
        ],
      ),
      SizedBox(height: spacing.lg),
      Text('History', style: theme.textTheme.titleMedium),
      if (vm.history.isEmpty)
        Padding(
          padding: EdgeInsets.symmetric(vertical: spacing.md),
          child: const Text('No movements yet.'),
        )
      else
        for (final m in vm.history) _historyTile(m, vm),
    ];
  }

  Widget _historyTile(StockMovement m, StockMovementViewModel vm) {
    final when = DateFormat('d MMM y, HH:mm')
        .format(DateTime.fromMillisecondsSinceEpoch(m.timestamp));
    final where = switch (m.type) {
      MovementType.transfer =>
        '${vm.locationName(m.fromLocationId)} → ${vm.locationName(m.toLocationId)}',
      MovementType.stockOut => vm.locationName(m.fromLocationId),
      _ => vm.locationName(m.toLocationId),
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(_icon(m.type)),
      title: Text('${m.type.label}  ${_signedQuantity(m)}'),
      subtitle: Text('$where\n$when'),
      isThreeLine: true,
      trailing: _syncIcon(m),
    );
  }

  Widget _syncIcon(StockMovement m) {
    if (m.needsReview || m.syncStatus == SyncStatus.conflict) {
      return Tooltip(
        message: 'Needs manager review',
        child: Icon(
          Icons.warning_amber,
          color: Theme.of(context).colorScheme.error,
        ),
      );
    }
    return m.syncStatus == SyncStatus.synced
        ? const Tooltip(message: 'Synced', child: Icon(Icons.cloud_done))
        : const Tooltip(
            message: 'Waiting to sync',
            child: Icon(Icons.cloud_upload_outlined),
          );
  }

  static String _signedQuantity(StockMovement m) => switch (m.type) {
        MovementType.stockIn => '+${m.quantity}',
        MovementType.stockOut => '-${m.quantity}',
        MovementType.adjustment =>
          m.quantity > 0 ? '+${m.quantity}' : '${m.quantity}',
        MovementType.transfer => '${m.quantity}',
      };

  static String _shortLabel(MovementType type) => switch (type) {
        MovementType.stockIn => 'In',
        MovementType.stockOut => 'Out',
        MovementType.adjustment => 'Adjust',
        MovementType.transfer => 'Transfer',
      };

  static IconData _icon(MovementType type) => switch (type) {
        MovementType.stockIn => Icons.south_west,
        MovementType.stockOut => Icons.north_east,
        MovementType.adjustment => Icons.tune,
        MovementType.transfer => Icons.swap_horiz,
      };
}
