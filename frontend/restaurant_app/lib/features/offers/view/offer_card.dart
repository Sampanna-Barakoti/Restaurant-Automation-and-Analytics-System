import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/offers_api.dart';

/// One offer as a card: the photo behind the text when there is one, otherwise solid brand orange.
class OfferCard extends StatelessWidget {
  const OfferCard({super.key, required this.offer, this.height = 168, this.showDetails = false});
  final Offer offer;
  final double height;
  final bool showDetails;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final image = offer.fullImageUrl;
    return Container(
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: AppColors.orange, borderRadius: BorderRadius.circular(16)),
      child: Stack(fit: StackFit.expand, children: [
        if (image != null) ...[
          Image.network(image, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink()),
          // A flat dark layer keeps white text readable on any photo.
          const ColoredBox(color: Color(0x66000000)),
        ],
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.end, children: [
            if (offer.badge != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                child: Text(offer.badge!,
                    style: theme.textTheme.labelMedium?.copyWith(color: AppColors.orangeText, fontWeight: FontWeight.w600)),
              ),
            if (offer.badge != null) const SizedBox(height: 8),
            Text(offer.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w600)),
            if (offer.description != null) ...[
              const SizedBox(height: 4),
              Text(offer.description!,
                  maxLines: showDetails ? 4 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white)),
            ],
            if (showDetails && offer.validity != null) ...[
              const SizedBox(height: 8),
              Text(offer.validity!, style: theme.textTheme.labelMedium?.copyWith(color: Colors.white)),
            ],
          ]),
        ),
      ]),
    );
  }
}
