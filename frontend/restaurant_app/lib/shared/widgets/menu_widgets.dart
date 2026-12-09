import 'package:flutter/material.dart';

/// Standard South Asian food marking: green square with dot = veg, red square with triangle = non-veg.
class VegBadge extends StatelessWidget {
  const VegBadge({super.key, required this.isVeg, this.size = 16});
  final bool isVeg;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = isVeg ? const Color(0xFF2E7D32) : const Color(0xFFC62828);
    return Semantics(
      label: isVeg ? 'Vegetarian' : 'Non-vegetarian',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(border: Border.all(color: color, width: 1.5), borderRadius: BorderRadius.circular(2)),
        alignment: Alignment.center,
        child: isVeg
            ? Container(width: size * .5, height: size * .5, decoration: BoxDecoration(color: color, shape: BoxShape.circle))
            : Icon(Icons.change_history, size: size * .7, color: color),
      ),
    );
  }
}

/// Network food image with a neutral placeholder when missing or failing to load.
class MenuImage extends StatelessWidget {
  const MenuImage({super.key, required this.url, this.width, this.height, this.radius = 8});
  final String? url;
  final double? width, height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      width: width,
      height: height,
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.restaurant, color: scheme.outline),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: url == null
          ? placeholder
          : Image.network(
              url!,
              width: width,
              height: height,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => placeholder,
              loadingBuilder: (_, child, progress) => progress == null ? child : placeholder,
            ),
    );
  }
}
