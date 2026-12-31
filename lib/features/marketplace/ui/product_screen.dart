import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/motion.dart';
import '../../../core/picture.dart';
import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../../posts/post_card.dart';
import '../data/market.dart';
import 'ask_shop.dart';
import 'market_tab.dart';
import 'market_widgets.dart';

/// What the page a product was opened from already had: the product, and the tag its picture flies by.
typedef KnownProduct = ({Product product, String? tag});

class ProductScreen extends ConsumerWidget {
  const ProductScreen({super.key, required this.id, this.known});
  final String id;

  /// Shown while the latest is read.
  final KnownProduct? known;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(productProvider(id)), p = value.isLoading ? value.value ?? known?.product : value.value;
    if (p == null) {
      return Scaffold(
        appBar: AppBar(),
        body: AsyncView(
            value: value,
            loading: const Padding(padding: EdgeInsets.only(top: 16), child: ProductsLoading()),
            onRetry: () => ref.invalidate(productProvider(id)),
            builder: (_) => const EmptyState(
                icon: Icons.inventory_2_outlined, title: 'Product not found', body: 'The shop may have removed it.')),
      );
    }
    final shop = ref.watch(shopProvider(p.shopId)).value;
    final others = (ref.watch(shopProductsProvider(p.shopId)).value ?? const <Product>[]).where((o) => o.id != p.id).take(10).toList();
    final muted = context.text.bodyMedium?.copyWith(color: context.tones.muted);
    final phone = shop?.phone ?? '';
    return Scaffold(
      body: CustomScrollView(slivers: [
        SliverAppBar(
          pinned: true,
          expandedHeight: MediaQuery.sizeOf(context).width * .9,
          leading: const Padding(padding: EdgeInsets.all(6), child: RoundBack()),
          flexibleSpace: FlexibleSpaceBar(
            background: Stack(fit: StackFit.expand, children: [
              Semantics(
              button: isPicture(p.image),
              hint: isPicture(p.image) ? 'Opens full screen' : null,
              child: GestureDetector(
                onTap: isPicture(p.image) ? () => openPictures(context, [p.image], label: p.name) : null,
                child: PictureHero(tag: known?.tag ?? 'product-${p.id}', child: ProductPicture(p.image, p.name, width: 1200, preview: 600)),
              ),
            ),
              const ClockShade(),
            ]),
          ),
        ),
        SliverToBoxAdapter(
          child: Appear(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
                if (p.brand.isNotEmpty) Text(p.brand, style: muted),
                Text(p.name, style: context.text.headlineSmall),
                PriceLine(p, large: true),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  Pill(p.inStock ? 'In stock' : 'Out of stock', color: p.inStock ? context.tones.success : context.tones.danger),
                  if (p.rated)
                    Pill('${p.rating.toStringAsFixed(1)} from ${counted(p.reviewCount, 'review')}', color: context.colors.secondary),
                  if (p.subcategory.isNotEmpty) Pill(p.subcategory, color: context.tones.muted),
                ]),
                if (p.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(p.description)),
              ]),
            ),
          ),
        ),
        if (shop != null)
          SliverToBoxAdapter(
            child: Appear(
              index: 1,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: AppCard(
                  padding: const EdgeInsets.all(12),
                  onTap: () => context.push('/shop/${shop.id}', extra: shop),
                  child: Row(spacing: 12, children: [
                    MarketAvatar(shop.logo, shop.name, radius: 24),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        NameWithTick(shop.name, verified: shop.verified),
                        if (shop.location.isNotEmpty) Text(shop.location, style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
                      ]),
                    ),
                    const Icon(Icons.chevron_right),
                  ]),
                ),
              ),
            ),
          ),
        if (others.isNotEmpty) SliverToBoxAdapter(child: ProductStrip('More from this shop', others, showShop: false)),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ]),
      bottomNavigationBar: ShopActions(p, phone: phone),
    );
  }
}

/// Message and call, along the bottom of a product or a shop.
class ShopActions extends ConsumerWidget {
  const ShopActions(this.product, {super.key, required this.phone});
  final Product product;
  final String phone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (product.shopId.isEmpty || product.shopId == ref.watch(uidProvider)) return const SizedBox.shrink();
    return Material(
        color: context.colors.surfaceContainerLowest,
        child: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Row(spacing: 10, children: [
            Expanded(child: AskShopButton(product, label: 'Message shop', wide: true)),
            if (phone.isNotEmpty)
              IconButton.outlined(
                  tooltip: 'Call shop',
                  style: IconButton.styleFrom(minimumSize: const Size.square(50)),
                  icon: const Icon(Icons.call_outlined),
                  onPressed: () => guard(context, () => launchUrl(Uri(scheme: 'tel', path: phone)))),
          ]),
        ),
      );
  }
}

/// The back button on top of a picture.
class RoundBack extends StatelessWidget {
  const RoundBack({super.key});
  @override
  Widget build(BuildContext context) => Material(
      color: context.colors.surfaceContainerLowest.withValues(alpha: .86), shape: const CircleBorder(), child: const BackButton());
}
