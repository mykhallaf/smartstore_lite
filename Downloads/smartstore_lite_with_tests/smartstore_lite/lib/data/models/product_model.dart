class Product {
  final String barcode;
  final String name;
  final String brand;
  final String category;
  final String imageUrl;
  final double price;
  final int lowStockThreshold;
  final int updatedAt;

  const Product({
    required this.barcode,
    required this.name,
    required this.brand,
    required this.category,
    required this.imageUrl,
    required this.price,
    this.lowStockThreshold = 5,
    required this.updatedAt,
  });

  factory Product.fromOpenFoodFactsJson(
    String barcode,
    Map<String, dynamic> json,
  ) {
    final productData = json['product'] as Map<String, dynamic>? ?? {};
    final rawCategories = productData['categories'] as String? ?? '';
    final primaryCategory = rawCategories.isNotEmpty
        ? rawCategories.split(',').first.trim()
        : 'Uncategorized';

    return Product(
      barcode: barcode,
      name: (productData['product_name'] as String?)?.trim().isNotEmpty == true
          ? (productData['product_name'] as String).trim()
          : 'Unknown Product',
      brand: (productData['brands'] as String?)?.trim().isNotEmpty == true
          ? (productData['brands'] as String).split(',').first.trim()
          : 'Generic',
      category: primaryCategory,
      imageUrl: productData['image_front_url'] as String? ??
          productData['image_url'] as String? ??
          '',
      price: 0.0,
      lowStockThreshold: 5,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  factory Product.fromMap(Map<String, dynamic> map) {
    return Product(
      barcode: map['barcode'] as String,
      name: map['name'] as String,
      brand: map['brand'] as String? ?? '',
      category: map['category'] as String? ?? 'Uncategorized',
      imageUrl: map['image_url'] as String? ?? '',
      price: (map['price'] as num).toDouble(),
      lowStockThreshold: map['low_stock_threshold'] as int? ?? 5,
      updatedAt: map['updated_at'] as int? ?? 0,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'barcode': barcode,
      'name': name,
      'brand': brand,
      'category': category,
      'image_url': imageUrl,
      'price': price,
      'low_stock_threshold': lowStockThreshold,
      'updated_at': updatedAt,
    };
  }

  Product copyWith({
    String? name,
    String? brand,
    String? category,
    String? imageUrl,
    double? price,
    int? lowStockThreshold,
    int? updatedAt,
  }) {
    return Product(
      barcode: barcode,
      name: name ?? this.name,
      brand: brand ?? this.brand,
      category: category ?? this.category,
      imageUrl: imageUrl ?? this.imageUrl,
      price: price ?? this.price,
      lowStockThreshold: lowStockThreshold ?? this.lowStockThreshold,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
