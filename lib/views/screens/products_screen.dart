import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories/product_repository.dart';
import '../../viewmodels/product_list_viewmodel.dart';

class ProductsScreen extends StatelessWidget {
  const ProductsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (context) =>
          ProductListViewModel(context.read<ProductRepository>())..load(),
      child: const _ProductsView(),
    );
  }
}

class _ProductsView extends StatelessWidget {
  const _ProductsView();

  /// Opens a form route and reloads the list when the user comes back.
  Future<void> _open(BuildContext context, String route) async {
    final vm = context.read<ProductListViewModel>();
    await context.push(route);
    await vm.load();
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<ProductListViewModel>();
    final spacing = Theme.of(context).extension<AppSpacing>()!;
    final products = vm.products;

    return Scaffold(
      appBar: AppBar(title: const Text('Products')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(context, '/products/new'),
        icon: const Icon(Icons.add),
        label: const Text('Add product'),
      ),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.all(spacing.md),
            child: TextField(
              onChanged: vm.search,
              decoration: const InputDecoration(
                labelText: 'Search by name, brand or barcode',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          Expanded(
            child: vm.isLoading
                ? const Center(child: CircularProgressIndicator())
                : products.isEmpty
                    ? Center(
                        child: Text(vm.errorMessage ?? 'No products found.'),
                      )
                    : ListView.builder(
                        itemCount: products.length,
                        itemBuilder: (context, index) {
                          final product = products[index];
                          return ListTile(
                            leading: const Icon(Icons.inventory_2_outlined),
                            title: Text(product.name),
                            subtitle: Text(
                              '${product.brand} • ${product.category}',
                            ),
                            trailing: Text(product.price.toStringAsFixed(2)),
                            onTap: () => _open(
                              context,
                              '/products/${product.barcode}',
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
