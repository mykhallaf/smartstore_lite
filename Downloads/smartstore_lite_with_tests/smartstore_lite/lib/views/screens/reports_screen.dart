import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/report_models.dart';
import '../../data/repositories/report_repository.dart';
import '../../services/csv_export_service.dart';
import '../../services/voice_service.dart';
import '../../viewmodels/reports_viewmodel.dart';
import '../widgets/movement_tile.dart';

/// Manager-only reports: stock value by category, fastest-moving products,
/// and the movements of a date range, which can be exported to CSV.
class ReportsScreen extends StatelessWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (context) => ReportsViewModel(
        context.read<ReportRepository>(),
        context.read<CsvExportService>(),
      )..load(),
      child: const _ReportsView(),
    );
  }
}

class _ReportsView extends StatelessWidget {
  const _ReportsView();

  /// Screens at least this wide show the charts beside the movement list.
  static const _wideWidth = 600.0;

  /// The list shows this many movements; the CSV export has all of them.
  static const _maxListed = 100;

  static final _money = NumberFormat('#,##0.00');
  static final _day = DateFormat('d MMM y');

  /// Listens for a command such as "this week" or "export" and speaks the
  /// answer, which is also shown in a SnackBar.
  Future<void> _voiceCommand(BuildContext context) async {
    final voice = context.read<VoiceService>();
    if (voice.isListening) return voice.stopListening();
    final vm = context.read<ReportsViewModel>();
    final messenger = ScaffoldMessenger.of(context);
    await voice.startListening(
      onCommandParsed: (command) async {
        final reply = await vm.handleVoiceCommand(command.rawText);
        messenger.showSnackBar(SnackBar(content: Text(reply)));
        await voice.speak(reply);
      },
    );
    // Still not listening: the microphone is unavailable or was refused.
    if (!voice.isListening && voice.statusMessage != 'Ready') {
      messenger.showSnackBar(SnackBar(content: Text(voice.statusMessage)));
    }
  }

  Future<void> _pickRange(BuildContext context) async {
    final vm = context.read<ReportsViewModel>();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateUtils.dateOnly(DateTime.now()),
      initialDateRange: vm.range,
    );
    if (picked != null) await vm.setRange(picked);
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<ReportsViewModel>();
    final spacing = Theme.of(context).extension<AppSpacing>()!;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Reports'),
        actions: [
          IconButton(
            tooltip: 'Voice command',
            icon: Icon(
              context.watch<VoiceService>().isListening
                  ? Icons.mic
                  : Icons.mic_none,
            ),
            onPressed: () => _voiceCommand(context),
          ),
          IconButton(
            tooltip: 'Read report aloud',
            icon: const Icon(Icons.volume_up_outlined),
            onPressed: vm.isLoading
                ? null
                : () => context.read<VoiceService>().speak(
                      vm.summarySentence(),
                    ),
          ),
          IconButton(
            tooltip: 'Export to CSV',
            icon: const Icon(Icons.file_download_outlined),
            onPressed: vm.isExporting ? null : vm.exportCsv,
          ),
        ],
      ),
      body: SafeArea(
        child: vm.isLoading
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (context, constraints) {
                  final padding = EdgeInsets.all(spacing.md);
                  final header = _header(context, vm, spacing);
                  final summary = [
                    _valueCard(context, vm, spacing),
                    SizedBox(height: spacing.md),
                    _fastestCard(context, vm, spacing),
                  ];

                  if (constraints.maxWidth >= _wideWidth) {
                    return Column(
                      children: [
                        Padding(padding: padding, child: header),
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: ListView(
                                  padding: padding,
                                  children: summary,
                                ),
                              ),
                              const VerticalDivider(width: 1),
                              Expanded(
                                child: ListView(
                                  padding: padding,
                                  children: _movementList(context, vm, spacing),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }
                  return ListView(
                    padding: padding,
                    children: [
                      header,
                      SizedBox(height: spacing.md),
                      ...summary,
                      SizedBox(height: spacing.lg),
                      ..._movementList(context, vm, spacing),
                    ],
                  );
                },
              ),
      ),
    );
  }

  /// The date range button and any message (e.g. an export problem).
  Widget _header(
      BuildContext context, ReportsViewModel vm, AppSpacing spacing) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: () => _pickRange(context),
          icon: const Icon(Icons.date_range),
          label: Text(
            '${_day.format(vm.range.start)} – ${_day.format(vm.range.end)}',
          ),
        ),
        if (vm.message != null) ...[
          SizedBox(height: spacing.sm),
          Text(
            vm.message!,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.error),
          ),
        ],
      ],
    );
  }

  Widget _valueCard(
    BuildContext context,
    ReportsViewModel vm,
    AppSpacing spacing,
  ) {
    final theme = Theme.of(context);
    final data = vm.chartCategories;
    return Card(
      child: Padding(
        padding: EdgeInsets.all(spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Stock value by category', style: theme.textTheme.titleMedium),
            Text(
              'Total: ${_money.format(vm.totalValue)}',
              style: theme.textTheme.bodyMedium,
            ),
            SizedBox(height: spacing.md),
            if (data.isEmpty)
              const Text('No stock yet. Record a stock in first.')
            else
              SizedBox(height: 220, child: _CategoryChart(data)),
          ],
        ),
      ),
    );
  }

  Widget _fastestCard(
    BuildContext context,
    ReportsViewModel vm,
    AppSpacing spacing,
  ) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: EdgeInsets.all(spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Fastest-moving products', style: theme.textTheme.titleMedium),
            Text('Units taken out in this period',
                style: theme.textTheme.bodySmall),
            if (vm.fastest.isEmpty)
              Padding(
                padding: EdgeInsets.only(top: spacing.md),
                child: const Text('No stock out in this period.'),
              )
            else
              for (final (i, p) in vm.fastest.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(child: Text('${i + 1}')),
                  title: Text(p.name),
                  trailing: Text('${p.unitsOut} units'),
                ),
          ],
        ),
      ),
    );
  }

  List<Widget> _movementList(
    BuildContext context,
    ReportsViewModel vm,
    AppSpacing spacing,
  ) {
    final theme = Theme.of(context);
    final shown = vm.movements.take(_maxListed);
    return [
      Text(
        'Movements (${vm.movements.length})',
        style: theme.textTheme.titleMedium,
      ),
      if (vm.movements.isEmpty)
        Padding(
          padding: EdgeInsets.symmetric(vertical: spacing.md),
          child: const Text('No movements in this period.'),
        )
      else ...[
        for (final r in shown)
          MovementTile(
            movement: r.movement,
            productName: r.productName,
            locationName: vm.locationName,
          ),
        if (vm.movements.length > _maxListed)
          Text(
            'Showing the latest $_maxListed. Export to CSV to see all.',
            style: theme.textTheme.bodySmall,
          ),
      ],
    ];
  }
}

/// Bar chart of [data]; tapping a bar shows its category and value.
class _CategoryChart extends StatelessWidget {
  final List<CategoryValue> data;

  const _CategoryChart(this.data);

  /// Longer category names are shortened under the bars.
  static const _maxLabel = 8;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final labelStyle = theme.textTheme.labelSmall;
    final money = NumberFormat('#,##0.00');

    return BarChart(
      BarChartData(
        alignment: BarChartAlignment.spaceAround,
        borderData: FlBorderData(show: false),
        gridData: FlGridData(
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: colors.outlineVariant, strokeWidth: 1),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 48,
              getTitlesWidget: (value, meta) => SideTitleWidget(
                meta: meta,
                child: Text(meta.formattedValue, style: labelStyle),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              getTitlesWidget: (value, meta) {
                final name = data[value.toInt()].category;
                return SideTitleWidget(
                  meta: meta,
                  child: Text(
                    name.length > _maxLabel
                        ? '${name.substring(0, _maxLabel - 1)}…'
                        : name,
                    style: labelStyle,
                  ),
                );
              },
            ),
          ),
        ),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => colors.inverseSurface,
            getTooltipItem: (group, groupIndex, rod, rodIndex) =>
                BarTooltipItem(
              '${data[groupIndex].category}\n${money.format(rod.toY)}',
              theme.textTheme.bodySmall!
                  .copyWith(color: colors.onInverseSurface),
            ),
          ),
        ),
        barGroups: [
          for (final (i, c) in data.indexed)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: c.value,
                  color: colors.primary,
                  width: 18,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(4),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
