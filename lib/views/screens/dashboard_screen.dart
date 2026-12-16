import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories/dashboard_repository.dart';
import '../../services/voice_service.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/dashboard_viewmodel.dart';
import '../widgets/motion.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (context) =>
          DashboardViewModel(context.read<DashboardRepository>())..load(),
      child: const _DashboardView(),
    );
  }
}

class _DashboardView extends StatelessWidget {
  const _DashboardView();

  /// Screens at least this wide put more cards in each row.
  static const _wideWidth = 600.0;

  /// Opens another screen, then reloads: it may have changed the totals.
  Future<void> _open(BuildContext context, String route) async {
    final vm = context.read<DashboardViewModel>();
    await context.push(route);
    await vm.load();
  }

  Future<void> _readLowStock(BuildContext context) async {
    final voice = context.read<VoiceService>();
    final vm = context.read<DashboardViewModel>();
    await voice.speak(await vm.lowStockAnnouncement());
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    final vm = context.watch<DashboardViewModel>();
    final theme = Theme.of(context);
    final spacing = theme.extension<AppSpacing>()!;
    final user = auth.currentUser;
    final gap = SizedBox(height: spacing.md);
    final strings = AppStrings.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(strings.dashboard),
        actions: [
          IconButton(
            tooltip: strings.signOut,
            icon: const Icon(Icons.logout),
            onPressed: () => context.read<AuthViewModel>().signOut(),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.all(spacing.md),
          children: [
            if (user != null) ...[
              FadeSlideIn(
                child: Text(
                  strings.hello(user.name.isEmpty ? user.email : user.name),
                  style: theme.textTheme.headlineSmall,
                ),
              ),
              FadeSlideIn(
                index: 1,
                child: Text(
                  auth.isOfflineSession
                      ? '${user.role.label} • Offline session'
                      : user.role.label,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              gap,
            ],
            if (vm.isLoading) const LinearProgressIndicator(),
            if (vm.errorMessage != null) Text(vm.errorMessage!),
            FadeSlideIn(
              index: 2,
              child: _syncBanner(context, vm, theme.colorScheme),
            ),
            gap,
            FadeSlideIn(
              index: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(strings.overview, style: theme.textTheme.titleMedium),
                  _overview(context, vm),
                  OutlinedButton.icon(
                    onPressed: () => _readLowStock(context),
                    icon: const Icon(Icons.volume_up_outlined),
                    label: Text(strings.readLowStock),
                  ),
                ],
              ),
            ),
            gap,
            FadeSlideIn(
              index: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(strings.menu, style: theme.textTheme.titleMedium),
                  _menu(context, auth.isManager),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _syncBanner(
    BuildContext context,
    DashboardViewModel vm,
    ColorScheme colors,
  ) {
    return Card(
      color: vm.isOnline
          ? colors.secondaryContainer
          : colors.surfaceContainerHighest,
      child: ListTile(
        // The cloud icon turns over when the connection comes or goes.
        leading: AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          transitionBuilder: (child, animation) => RotationTransition(
            turns: Tween(begin: 0.75, end: 1.0).animate(animation),
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: Icon(
            vm.isOnline ? Icons.cloud_queue : Icons.cloud_off,
            key: ValueKey(vm.isOnline),
          ),
        ),
        title: Text(AppStrings.of(context).syncStatus),
        subtitle: Text(vm.syncStatus),
      ),
    );
  }

  /// The three totals: the stock value on top on a phone, all in one row on a
  /// wide screen.
  Widget _overview(BuildContext context, DashboardViewModel vm) {
    final colors = Theme.of(context).colorScheme;
    final strings = AppStrings.of(context);
    final summary = vm.summary;
    final hasLowStock = (summary?.lowStockCount ?? 0) > 0;
    final value = _stat(
      context,
      label: strings.totalStockValue,
      value: summary?.stockValue,
      fractionDigits: 2,
    );
    final counts = [
      // Only stands out when there is something to restock.
      _stat(
        context,
        label: strings.lowStockProducts,
        value: summary?.lowStockCount,
        color: hasLowStock ? colors.errorContainer : null,
        onColor: hasLowStock ? colors.onErrorContainer : null,
      ),
      _stat(
        context,
        label: strings.todaysMovements,
        value: summary?.todayMovements,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= _wideWidth
          ? _rows([value, ...counts], 3)
          : Column(children: [
              _rows([value], 1),
              _rows(counts, 2)
            ]),
    );
  }

  /// One identical button for every screen the user may open.
  Widget _menu(BuildContext context, bool isManager) {
    final strings = AppStrings.of(context);
    final items = [
      _menuButton(
          context, Icons.inventory_2_outlined, strings.products, '/products'),
      _menuButton(
          context, Icons.swap_horiz, strings.stockMovements, '/movements'),
      if (isManager)
        _menuButton(context, Icons.bar_chart, strings.reports, '/reports'),
      _menuButton(
          context, Icons.settings_outlined, strings.settings, '/settings'),
    ];
    return LayoutBuilder(
      builder: (context, constraints) =>
          _rows(items, constraints.maxWidth >= _wideWidth ? 4 : 2),
    );
  }

  /// Lays [cards] out in rows of [columns] equally sized cells.
  Widget _rows(List<Widget> cards, int columns) {
    return Column(
      children: [
        for (var i = 0; i < cards.length; i += columns)
          // Makes the cards of a row equally tall.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = i; j < i + columns; j++)
                  // An empty cell keeps a short last row aligned.
                  Expanded(
                    child: j < cards.length ? cards[j] : const SizedBox(),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  /// A large number under its label, counting up when it loads. [value] is
  /// null until the totals load.
  Widget _stat(
    BuildContext context, {
    required String label,
    required num? value,
    int fractionDigits = 0,
    Color? color,
    Color? onColor,
  }) {
    final theme = Theme.of(context);
    final spacing = theme.extension<AppSpacing>()!;
    return Card(
      color: color,
      child: Padding(
        padding: EdgeInsets.all(spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(color: onColor),
            ),
            SizedBox(height: spacing.xs),
            // Shrinks a long amount instead of wrapping it.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: AnimatedCount(
                value: value,
                fractionDigits: fractionDigits,
                style: theme.textTheme.headlineMedium?.copyWith(color: onColor),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _menuButton(
    BuildContext context,
    IconData icon,
    String title,
    String route,
  ) {
    final theme = Theme.of(context);
    final spacing = theme.extension<AppSpacing>()!;
    return PressableScale(
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _open(context, route),
          child: Padding(
            padding: EdgeInsets.all(spacing.md),
            child: Column(
              children: [
                CircleAvatar(
                  backgroundColor: theme.colorScheme.primaryContainer,
                  foregroundColor: theme.colorScheme.onPrimaryContainer,
                  child: Icon(icon),
                ),
                SizedBox(height: spacing.sm),
                Text(title, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
