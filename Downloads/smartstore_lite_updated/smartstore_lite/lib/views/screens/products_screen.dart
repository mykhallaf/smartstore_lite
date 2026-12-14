import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/product_model.dart';
import '../../data/repositories/product_repository.dart';
import '../../services/voice_service.dart';
import '../../viewmodels/product_list_viewmodel.dart';
import 'product_form_screen.dart';
import 'product_image.dart';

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

class _ProductsView extends StatefulWidget {
  const _ProductsView();

  @override
  State<_ProductsView> createState() => _ProductsViewState();
}

class _ProductsViewState extends State<_ProductsView> {
  /// Screens at least this wide show the list and the details side by side.
  static const _wideWidth = 600.0;

  final _searchController = TextEditingController();

  /// The form shown inside this screen. A global key lets Flutter move it,
  /// with everything typed in it, when rotation changes the layout.
  GlobalKey? _formKey;
  String? _selected;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Opens a product, or a new one when [barcode] is null. The form stays
  /// inside this screen in both layouts, so it survives rotation either way.
  void _open(String? barcode) {
    setState(() {
      _selected = barcode;
      _formKey = GlobalKey();
    });
  }

  void _close() {
    setState(() => _formKey = null);
    context.read<ProductListViewModel>().load();
  }

  /// Fills the search box with what was said, e.g. "find Juhayna milk".
  Future<void> _voiceSearch() async {
    final voice = context.read<VoiceService>();
    if (voice.isListening) return voice.stopListening();
    final vm = context.read<ProductListViewModel>();
    await voice.startListening(
      onCommandParsed: (command) {
        if (!mounted) return;
        _searchController.text = command.query;
        vm.search(command.query);
      },
    );
    // Still not listening: the microphone is unavailable or was refused.
    if (mounted && !voice.isListening) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(voice.statusMessage)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= _wideWidth;
        final form = _formKey == null
            ? null
            : ProductFormScreen(
                key: _formKey,
                barcode: _selected,
                onClose: _close,
              );

        if (isWide) {
          return Row(
            children: [
              Expanded(flex: 2, child: _list(isWide: true)),
              const VerticalDivider(width: 1),
              Expanded(
                flex: 3,
                child: form ??
                    const Scaffold(
                      body: Center(child: Text('Select a product')),
                    ),
              ),
            ],
          );
        }

        // Narrow: the form covers the list, and the system back button closes it.
        if (form != null) {
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _close();
            },
            child: form,
          );
        }
        return _list(isWide: false);
      },
    );
  }

  Widget _list({required bool isWide}) {
    final vm = context.watch<ProductListViewModel>();
    final spacing = Theme.of(context).extension<AppSpacing>()!;
    final products = vm.products;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Products'),
        actions: [
          PopupMenuButton<ProductSort>(
            tooltip: 'Sort',
            icon: const Icon(Icons.sort),
            initialValue: vm.sort,
            onSelected: vm.setSort,
            itemBuilder: (_) => [
              for (final sort in ProductSort.values)
                PopupMenuItem(value: sort, child: Text(sort.label)),
            ],
          ),
          IconButton(
            tooltip: vm.isGrid ? 'List view' : 'Grid view',
            icon: Icon(vm.isGrid ? Icons.view_list : Icons.grid_view),
            onPressed: vm.toggleView,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add product',
        onPressed: () => _open(null),
        child: const Icon(Icons.add),
      ),
      // Slivers let the search and filters scroll away on short screens.
      body: SafeArea(
        child: CustomScrollView(
          // Keeps the scroll position while the form covers the list.
          key: const PageStorageKey('products'),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.all(spacing.md),
              sliver: SliverToBoxAdapter(child: _filters(vm, spacing)),
            ),
            if (vm.isLoading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (products.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(vm.errorMessage ?? 'No products found.'),
                ),
              )
            else if (vm.isGrid)
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: spacing.md),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    mainAxisSpacing: spacing.sm,
                    crossAxisSpacing: spacing.sm,
                  ),
                  itemCount: products.length,
                  itemBuilder: (_, i) => _card(products[i], spacing, isWide),
                ),
              )
            else
              SliverList.builder(
                itemCount: products.length,
                itemBuilder: (_, i) => _tile(products[i], isWide),
              ),
          ],
        ),
      ),
    );
  }

  Widget _filters(ProductListViewModel vm, AppSpacing spacing) {
    final voice = context.watch<VoiceService>();
    return Column(
      children: [
        TextField(
          controller: _searchController,
          onChanged: vm.search,
          decoration: InputDecoration(
            labelText: 'Search by name, brand or barcode',
            prefixIcon: const Icon(Icons.search),
            // Shows "Listening...", then what was heard or why it failed.
            helperText:
                voice.statusMessage == 'Ready' ? null : voice.statusMessage,
            suffixIcon: IconButton(
              tooltip: 'Voice search',
              icon: Icon(voice.isListening ? Icons.mic : Icons.mic_none),
              onPressed: _voiceSearch,
            ),
          ),
        ),
        SizedBox(height: spacing.sm),
        Row(
          children: [
            Expanded(
              child: _dropdown(
                label: 'Category',
                value: vm.category,
                options: {for (final c in vm.categories) c: c},
                onChanged: vm.setCategory,
              ),
            ),
            SizedBox(width: spacing.sm),
            Expanded(
              child: _dropdown(
                label: 'Location',
                value: vm.locationId,
                options: {for (final l in vm.locations) l.id: l.name},
                onChanged: vm.setLocation,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// A filter whose first entry, "All", has the value null.
  Widget _dropdown({
    required String label,
    required String? value,
    required Map<String, String> options,
    required ValueChanged<String?> onChanged,
  }) {
    return InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String?>(
          value: value,
          isDense: true,
          isExpanded: true,
          onChanged: onChanged,
          items: [
            const DropdownMenuItem(value: null, child: Text('All')),
            for (final option in options.entries)
              DropdownMenuItem(
                value: option.key,
                child: Text(option.value, overflow: TextOverflow.ellipsis),
              ),
          ],
        ),
      ),
    );
  }

  Widget _tile(Product product, bool isWide) {
    return ListTile(
      leading: const Icon(Icons.inventory_2_outlined),
      title: Text(product.name),
      subtitle: Text('${product.brand} • ${product.category}'),
      trailing: Text(product.price.toStringAsFixed(2)),
      selected: isWide && _formKey != null && _selected == product.barcode,
      onTap: () => _open(product.barcode),
    );
  }

  Widget _card(Product product, AppSpacing spacing, bool isWide) {
    const placeholder = Icon(Icons.inventory_2_outlined);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(product.barcode),
        child: Padding(
          padding: EdgeInsets.all(spacing.sm),
          child: Column(
            children: [
              Expanded(
                child: product.imageUrl.isEmpty
                    ? placeholder
                    : ProductImage(product.imageUrl),
              ),
              Text(
                product.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(product.price.toStringAsFixed(2)),
            ],
          ),
        ),
      ),
    );
  }
}
