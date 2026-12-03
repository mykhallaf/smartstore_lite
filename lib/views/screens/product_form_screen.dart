import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/validators.dart';
import '../../data/models/product_model.dart';
import '../../data/repositories/product_repository.dart';
import '../../viewmodels/product_form_viewmodel.dart';
import 'product_image.dart';

class ProductFormScreen extends StatelessWidget {
  /// Null when adding a new product.
  final String? barcode;

  /// Set when the form is shown inside the products screen. It is then called
  /// to close the form, instead of popping a route.
  final VoidCallback? onClose;

  const ProductFormScreen({super.key, this.barcode, this.onClose});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (context) => ProductFormViewModel(
        context.read<ProductRepository>(),
        barcode: barcode,
      ),
      child: _ProductForm(onClose: onClose),
    );
  }
}

class _ProductForm extends StatefulWidget {
  final VoidCallback? onClose;

  const _ProductForm({this.onClose});

  @override
  State<_ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<_ProductForm> {
  final _formKey = GlobalKey<FormState>();
  final _barcode = TextEditingController();
  final _name = TextEditingController();
  final _brand = TextEditingController();
  final _category = TextEditingController();
  final _price = TextEditingController();
  final _threshold = TextEditingController(text: '5');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final vm = context.read<ProductFormViewModel>();
      _barcode.text = vm.barcode ?? '';
      await vm.load();
      final product = vm.product;
      if (!mounted) return;
      if (!vm.isEditing) _threshold.text = '${vm.defaultThreshold}';
      if (product == null) return;
      _fillDetails(product);
      _price.text = product.price.toString();
      _threshold.text = product.lowStockThreshold.toString();
    });
  }

  @override
  void dispose() {
    for (final controller in [
      _barcode,
      _name,
      _brand,
      _category,
      _price,
      _threshold,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _fillDetails(Product product) {
    _name.text = product.name;
    _brand.text = product.brand;
    _category.text = product.category;
  }

  Future<void> _lookup() async {
    final found =
        await context.read<ProductFormViewModel>().lookup(_barcode.text);
    if (mounted && found != null) _fillDetails(found);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final saved = await context.read<ProductFormViewModel>().save(
          code: _barcode.text,
          name: _name.text,
          brand: _brand.text,
          category: _category.text,
          price: _price.text,
          threshold: _threshold.text,
        );
    if (!mounted || !saved) return;
    final close = widget.onClose;
    if (close != null) return close();
    // A notification can open this screen with nothing underneath it.
    context.canPop() ? context.pop() : context.go('/products');
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<ProductFormViewModel>();
    final theme = Theme.of(context);
    final spacing = theme.extension<AppSpacing>()!;
    final gap = SizedBox(height: spacing.md);
    final imageUrl = vm.product?.imageUrl ?? '';

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: widget.onClose == null,
        leading: widget.onClose == null
            ? null
            : CloseButton(onPressed: widget.onClose),
        title: Text(vm.isEditing ? 'Product details' : 'Add product'),
      ),
      // Outside the scrolling form, so Save is always visible.
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.all(spacing.md),
          child: FilledButton(
            onPressed: vm.isBusy ? null : _save,
            child: const Text('Save'),
          ),
        ),
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            padding: EdgeInsets.all(spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (vm.isBusy) const LinearProgressIndicator(),
                if (vm.message != null)
                  Text(
                    vm.message!,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.error),
                  ),
                if (imageUrl.isNotEmpty) ProductImage(imageUrl, height: 160),
                gap,
                TextFormField(
                  controller: _barcode,
                  enabled: !vm.isEditing,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'Barcode (EAN-13)'),
                  validator: vm.isEditing ? null : Validators.validateBarcode,
                ),
                if (!vm.isEditing) ...[
                  gap,
                  OutlinedButton.icon(
                    onPressed: vm.isBusy ? null : _lookup,
                    icon: const Icon(Icons.cloud_download_outlined),
                    label: const Text('Fill from barcode'),
                  ),
                ],
                gap,
                TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Name'),
                  validator: (v) => Validators.validateRequiredText(v, 'Name'),
                ),
                gap,
                TextFormField(
                  controller: _brand,
                  decoration: const InputDecoration(labelText: 'Brand'),
                ),
                gap,
                TextFormField(
                  controller: _category,
                  decoration: const InputDecoration(labelText: 'Category'),
                ),
                gap,
                TextFormField(
                  controller: _price,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Price'),
                  validator: Validators.validatePrice,
                ),
                gap,
                TextFormField(
                  controller: _threshold,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'Low-stock threshold'),
                  validator: Validators.validatePositiveQuantity,
                ),
                if (vm.stock.isNotEmpty) ...[
                  gap,
                  Text('Quantity by location',
                      style: theme.textTheme.titleMedium),
                  for (final entry in vm.stock.entries)
                    ListTile(
                      title: Text(entry.key.name),
                      trailing: Text('${entry.value}'),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
