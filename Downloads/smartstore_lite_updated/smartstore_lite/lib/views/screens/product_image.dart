import 'package:flutter/material.dart';

/// A product photo from the network, with a spinner while it loads and an icon
/// if it cannot be loaded (for example when offline).
class ProductImage extends StatelessWidget {
  final String url;
  final double? height;

  const ProductImage(this.url, {super.key, this.height});

  @override
  Widget build(BuildContext context) {
    return Image.network(
      url,
      height: height,
      loadingBuilder: (_, child, progress) => progress == null
          ? child
          : SizedBox(
              height: height,
              child: const Center(child: CircularProgressIndicator()),
            ),
      errorBuilder: (_, __, ___) =>
          const Icon(Icons.image_not_supported_outlined),
    );
  }
}
