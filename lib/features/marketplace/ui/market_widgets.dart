import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format.dart';
import '../../../core/motion.dart';
import '../../../core/picture.dart';
import '../../../core/theme.dart';
import '../data/market.dart';

bool isPicture(String s) => s.startsWith('http') || s.startsWith('data:image');

/// The web saves an emoji where a shop or product has no picture.
String _emoji(String s) => s.isEmpty || isPicture(s) || s.startsWith('/') || s.characters.length > 2 || s.runes.first < 0x2000 ? '' : s;

/// A shop's logo, or a person's photo, or a first letter.
class MarketAvatar extends StatelessWidget {
  const MarketAvatar(this.logo, this.name, {super.key, this.radius = 22});
  final String logo, name;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final emoji = _emoji(logo);
    return emoji.isEmpty
        ? Avatar(isPicture(logo) ? logo : '', name, radius: radius)
        : ExcludeSemantics(
            child: CircleAvatar(
                radius: radius,
                backgroundColor: context.colors.primary.withValues(alpha: .12),
                child: Text(emoji, textScaler: TextScaler.noScaling, style: TextStyle(fontSize: radius))));
  }
}

class ProductPicture extends StatelessWidget {
  const ProductPicture(this.image, this.name, {super.key, this.width = 600, this.preview});
  final String image, name;
  final int width;
  final int? preview;

  @override
  Widget build(BuildContext context) => isPicture(image)
      ? AppPicture(image, label: name, fit: BoxFit.cover, width: width, preview: preview)
      : ColoredBox(
          color: context.colors.primary.withValues(alpha: .08),
          child: Center(
            child: _emoji(image).isEmpty
                ? Icon(Icons.inventory_2_outlined, size: 40, color: context.colors.primary)
                : ExcludeSemantics(child: Text(_emoji(image), textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 52)))),
        );
}

/// Price, old price and percent off.
class PriceLine extends StatelessWidget {
  const PriceLine(this.product, {super.key, this.large = false});
  final Product product;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final style = large ? context.text.headlineSmall : context.text.titleSmall;
    if (product.price <= 0) return Text('Ask for the price', style: large ? context.text.titleMedium : context.text.bodySmall);
    return Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(money(product.price), style: style),
      if (product.off > 0) ...[
        Text(money(product.was),
            semanticsLabel: 'Was ${money(product.was)}',
            style: context.text.bodySmall?.copyWith(color: context.tones.muted, decoration: TextDecoration.lineThrough)),
        Text('${product.off}% off', style: context.text.labelMedium?.copyWith(color: context.tones.success, fontWeight: FontWeight.w700)),
      ],
    ]);
  }
}

/// A product in a grid or a strip: a square picture with its name and price under it.
class ProductTile extends StatelessWidget {
  const ProductTile(this.product, {super.key, this.heroTag, this.showShop = true, this.tagged = true});
  final Product product;

  /// Marks a sponsored product. Off where the heading already says so.
  final bool tagged;

  /// Set where the picture should grow into the product's own page.
  final String? heroTag;
  final bool showShop;

  @override
  Widget build(BuildContext context) {
    final picture = ExcludeSemantics(child: ProductPicture(product.image, product.name)), tag = heroTag;
    final badge = tagged && product.promoted ? 'Sponsored' : product.badge;
    final muted = context.text.bodySmall?.copyWith(color: context.tones.muted);
    return Pressable(
      child: Semantics(
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => context.push('/product/${Uri.encodeComponent(product.id)}', extra: (product: product, tag: heroTag)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [
            AspectRatio(
              aspectRatio: 1,
              child: Stack(fit: StackFit.expand, children: [
                if (tag == null)
                  ClipRRect(borderRadius: BorderRadius.circular(18), child: picture)
                else
                  PictureHero(tag: tag, radius: 18, child: picture),
                if (badge.isNotEmpty)
                  Positioned(
                    left: 8,
                    top: 8,
                    right: 8,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .62), borderRadius: BorderRadius.circular(20)),
                        child: Text(badge,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.labelSmall?.copyWith(color: Colors.white)),
                      ),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 4),
            Text(product.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
            if (showShop && product.shopName.isNotEmpty) Text(product.shopName, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
            PriceLine(product),
            if (!product.inStock) Text('Out of stock', style: context.text.bodySmall?.copyWith(color: context.tones.danger)),
          ]),
        ),
      ),
    );
  }
}

/// Two products side by side, as tall as they need to be.
class ProductRow extends StatelessWidget {
  const ProductRow(this.left, this.right, {super.key, this.heroes = false, this.showShop = true});
  final Product left;
  final Product? right;
  final bool heroes, showShop;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
          for (final p in [left, right])
            Expanded(
                child: p == null ? const SizedBox.shrink() : ProductTile(p, heroTag: heroes ? 'product-${p.id}' : null, showShop: showShop)),
        ]),
      );
}

/// Grey shapes the size of the product grid.
class ProductsLoading extends StatelessWidget {
  const ProductsLoading({super.key});
  @override
  Widget build(BuildContext context) => Shimmer(
        child: Column(children: [
          for (var row = 0; row < 2; row++)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Row(spacing: 14, children: [
                for (var i = 0; i < 2; i++)
                  const Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 9, children: [
                      AspectRatio(aspectRatio: 1, child: Bone(radius: 18)),
                      Bone(height: 13, width: 110),
                      Bone(height: 12, width: 70),
                    ]),
                  ),
              ]),
            ),
        ]),
      );
}

/// A heading with an optional action on the right.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.action, this.onAction});
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: Text(text, style: context.text.titleMedium))),
          if (action != null) TextButton(onPressed: onAction, child: Text(action!)) else const SizedBox(height: 40),
        ]),
      );
}
