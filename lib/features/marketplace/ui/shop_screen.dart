import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format.dart';
import '../../../core/motion.dart';
import '../../../core/picture.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../../posts/post.dart';
import '../../posts/post_card.dart';
import '../data/market.dart';
import 'market_widgets.dart';
import 'product_screen.dart';

class ShopScreen extends ConsumerWidget {
  const ShopScreen({super.key, required this.id, this.known});
  final String id;

  /// The shop as the last page had it, shown while the latest is read.
  final Shop? known;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(shopProvider(id)), shop = value.isLoading ? value.value ?? known : value.value;
    if (shop == null) {
      return Scaffold(
        appBar: AppBar(),
        body: AsyncView(
            value: value,
            onRetry: () => ref.invalidate(shopProvider(id)),
            builder: (_) =>
                const EmptyState(icon: Icons.storefront_outlined, title: 'Shop not found', body: 'It may have left Vaasal.')),
      );
    }
    final products = ref.watch(shopProductsProvider(id)), posts = ref.watch(shopPostsProvider(id));
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(title: Text(shop.name, overflow: TextOverflow.ellipsis)),
        body: PinnedTabs(
          headers: [SliverToBoxAdapter(child: _Header(shop, products: products.value?.length, posts: posts.value?.length))],
          pinned: const PinnedTabBar(['Products', 'Posts', 'About']),
          pinnedHeight: PinnedTabBar.height,
          body: TabBarView(children: [
            AsyncView(
              value: products,
              onRetry: () => ref.invalidate(shopProductsProvider(id)),
              loading: const Padding(padding: EdgeInsets.only(top: 16), child: ProductsLoading()),
              builder: (list) => list.isEmpty
                  ? const EmptyState(icon: Icons.inventory_2_outlined, title: 'No products yet', body: 'Message the shop to ask what they sell.')
                  : ListView.builder(
                      padding: const EdgeInsets.only(top: 16),
                      itemCount: (list.length + 1) ~/ 2,
                      itemBuilder: (_, i) => Appear(
                          index: i, child: ProductRow(list[i * 2], list.elementAtOrNull(i * 2 + 1), heroes: true, showShop: false))),
            ),
            AsyncView<List<Post>>(
              value: posts,
              onRetry: () => ref.invalidate(shopPostsProvider(id)),
              builder: (list) => list.isEmpty
                  ? const EmptyState(icon: Icons.photo_outlined, title: 'No posts yet', body: 'Offers and new arrivals appear here.')
                  : ListView.separated(
                      padding: EdgeInsets.zero,
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (_, i) => PostCard(list[i])),
            ),
            _About(shop),
          ]),
        ),
        bottomNavigationBar:
            ShopActions(Product.anything(shopId: shop.id, shopName: shop.name, image: shop.logo), phone: shop.phone),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.shop, {required this.products, required this.posts});
  final Shop shop;
  final int? products, posts;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: context.colors.surfaceContainerLowest,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (isPicture(shop.banner))
            AspectRatio(aspectRatio: 2.6, child: AppPicture(shop.banner, label: 'Shop banner', fit: BoxFit.cover, width: 1100)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [
              Row(spacing: 18, children: [
                StoryRing(child: MarketAvatar(shop.logo, shop.name, radius: 38)),
                Expanded(
                  child: StatRow([
                    if (products != null) (grouped(products!), products == 1 ? 'Product' : 'Products'),
                    if (posts != null) (grouped(posts!), posts == 1 ? 'Post' : 'Posts'),
                    if (shop.rated) (shop.rating.toStringAsFixed(1), 'Rating') else if (shop.years > 0) ('${shop.years}', shop.years == 1 ? 'Year' : 'Years'),
                  ]),
                ),
              ]),
              NameWithTick(shop.name, verified: shop.verified, style: context.text.titleMedium, maxLines: 2),
              if (shop.category.isNotEmpty || shop.location.isNotEmpty)
                Text([shop.category, shop.location].where((s) => s.isNotEmpty).join(' · '), style: TextStyle(color: context.tones.muted)),
              if (shop.description.isNotEmpty) Text(shop.description, maxLines: 3, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
      );
}

class _About extends StatelessWidget {
  const _About(this.shop);
  final Shop shop;

  @override
  Widget build(BuildContext context) {
    final address = [shop.address, shop.pincode].where((s) => s.isNotEmpty).join(', ');
    final rows = [
      if (address.isNotEmpty) (Icons.place_outlined, 'Address', address, null),
      if (shop.hours.isNotEmpty) (Icons.schedule, 'Hours', shop.hours, null),
      if (shop.years > 0) (Icons.workspace_premium_outlined, 'In business', counted(shop.years, 'year'), null),
      if (shop.website case final site?) (Icons.language, 'Website', site.host, site),
    ];
    if (rows.isEmpty && shop.description.isEmpty) {
      return const EmptyState(icon: Icons.info_outline, title: 'Nothing added yet', body: 'Send a message to learn more.');
    }
    return ListView(padding: const EdgeInsets.symmetric(vertical: 12), children: [
      if (shop.description.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 12), child: Text(shop.description)),
      for (final (icon, label, value, link) in rows)
        ListTile(
          leading: IconTile(icon, size: 40),
          title: Text(label),
          subtitle: Text(value),
          trailing: link == null ? null : const Icon(Icons.open_in_new, size: 20),
          onTap: link == null ? null : () => guard(context, () => launchUrl(link, mode: LaunchMode.externalApplication)),
        ),
    ]);
  }
}
