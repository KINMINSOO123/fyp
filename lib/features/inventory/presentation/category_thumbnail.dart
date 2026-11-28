import 'package:flutter/material.dart';

import '../../../core/theme/bakery_theme.dart';

class CategoryThumbnail extends StatelessWidget {
  const CategoryThumbnail({this.url, this.size = 56, super.key});
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    const fallback = ColoredBox(
      color: BakeryColors.background,
      child: Center(
        child: Icon(Icons.bakery_dining_outlined, color: BakeryColors.primary),
      ),
    );
    final source = url;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox.square(
        dimension: size,
        child: source == null || source.isEmpty
            ? fallback
            : Image.network(
                source,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}
