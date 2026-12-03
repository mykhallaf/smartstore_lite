import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories/dashboard_repository.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/dashboard_viewmodel.dart';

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

  /// Screens at least this wide show the summary cards in two columns.
  static const _wideWidth = 600.0;

  /// Opens another screen, then reloads: it may have changed the totals.
  Future<void> _open(BuildContext context, String route) async {
    final vm = context.read<DashboardViewModel>();
    await context.push(route);
    await vm.load();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    final vm = context.watch<DashboardViewModel>();
    final spacing = Theme.of(context).extension<AppSpacing>()!;
    final user = auth.currentUser;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard'),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: () => context.read<AuthViewModel>().signOut(),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.all(spacing.md),
          children: [
            if (user != null)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.account_circle_outlined),
                  title: Text(user.name.isEmpty ? user.email : user.name),
                  subtitle: Text(
                    auth.isOfflineSession
                        ? '${user.role.label} • Offline session'
                        : user.role.label,
                  ),
                ),
              ),
            SizedBox(height: spacing.sm),
            if (vm.isLoading) const LinearProgressIndicator(),
            if (vm.errorMessage != null) Text(vm.errorMessage!),
            _summaryCards(vm, spacing),
            SizedBox(height: spacing.sm),
            _link(context, Icons.inventory_2_outlined, 'Products', '/products'),
            _link(context, Icons.swap_horiz, 'Stock Movements', '/movements'),
            if (auth.isManager)
              _link(context, Icons.bar_chart, 'Reports', '/reports'),
            _link(context, Icons.settings_outlined, 'Settings', '/settings'),
          ],
        ),
      ),
    );
  }

  Widget _summaryCards(DashboardViewModel vm, AppSpacing spacing) {
    final summary = vm.summary;
    final cards = [
      _card(
        Icons.payments_outlined,
        'Total stock value',
        summary?.stockValue.toStringAsFixed(2),
      ),
      _card(
        Icons.warning_amber_outlined,
        'Low-stock products',
        summary?.lowStockCount.toString(),
      ),
      _card(
        Icons.today_outlined,
        "Today's movements",
        summary?.todayMovements.toString(),
      ),
      _card(
        vm.isOnline ? Icons.cloud_queue : Icons.cloud_off,
        'Sync status',
        vm.syncStatus,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth >= _wideWidth
            ? (constraints.maxWidth - spacing.sm) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: spacing.sm,
          children: [
            for (final card in cards) SizedBox(width: width, child: card),
          ],
        );
      },
    );
  }

  /// [value] is null until the totals have loaded.
  Widget _card(IconData icon, String title, String? value) {
    return Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(value ?? '–'),
      ),
    );
  }

  Widget _link(
    BuildContext context,
    IconData icon,
    String title,
    String route,
  ) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _open(context, route),
    );
  }
}
