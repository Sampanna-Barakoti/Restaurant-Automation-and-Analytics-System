import '../../core/theme/app_theme.dart';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// Standard South Asian food marking: green square with dot = veg, red square with triangle = non-veg.
class VegBadge extends StatelessWidget {
  const VegBadge({super.key, required this.isVeg, this.size = 16});
  final bool isVeg;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = isVeg ? AppColors.ok : AppColors.danger;
    return Semantics(
      label: isVeg ? 'Vegetarian' : 'Non-vegetarian',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(border: Border.all(color: color, width: 1.5), borderRadius: BorderRadius.circular(4)),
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
  const MenuImage(
      {super.key, required this.url, this.width, this.height, this.radius = 8, this.fit = BoxFit.cover});
  final String? url;
  final double? width, height;
  final double radius;

  /// cover fills the box and crops; contain shows the whole photo whatever its shape.
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      width: width,
      height: height,
      color: scheme.primaryContainer.withValues(alpha: 0.5),
      alignment: Alignment.center,
      child: Icon(Icons.restaurant, color: scheme.primary.withValues(alpha: 0.45)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: url == null
          ? placeholder
          : fit == BoxFit.contain
              ? SizedBox(
                  width: width,
                  height: height,
                  child: FittedPhoto(url: url!, onError: placeholder),
                )
              : Image.network(
                  url!,
                  width: width,
                  height: height,
                  fit: fit,
                  errorBuilder: (_, _, _) => placeholder,
                  loadingBuilder: (_, child, progress) => progress == null ? child : placeholder,
                ),
    );
  }
}

/// Shows the whole photo whatever its shape. The frame is filled by a soft blurred copy of the same
/// photo, so a wide or tall picture never leaves empty bars around it.
class FittedPhoto extends StatelessWidget {
  const FittedPhoto({super.key, required this.url, this.onError});
  final String url;
  final Widget? onError;

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.expand, children: [
      ClipRect(
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink()),
        ),
      ),
      Image.network(
        url,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => onError ?? const SizedBox.shrink(),
        loadingBuilder: (_, child, progress) => progress == null ? child : (onError ?? const SizedBox.shrink()),
      ),
    ]);
  }
}
