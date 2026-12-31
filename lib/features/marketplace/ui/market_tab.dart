import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/motion.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../data/market.dart';
import 'market_widgets.dart';

/// Products to browse by category, place or search, with nearby shops on top.
class MarketTab extends ConsumerStatefulWidget {
  const MarketTab({super.key});
  @override
  ConsumerState<MarketTab> createState() => _MarketTabState();
}

class _MarketTabState extends ConsumerState<MarketTab> with AutomaticKeepAliveClientMixin {
  final _search = TextEditingController();
  Timer? _typing;
  MarketFilter _filter = (category: null, nearby: false, words: '');

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _set({String? Function()? category, bool? nearby, String? words}) => setState(() => _filter = (
        category: category == null ? _filter.category : category(),
        nearby: nearby ?? _filter.nearby,
        words: words ?? _filter.words,
      ));

  /// Each search reads products, so wait for a pause in typing.
  void _type(String text) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 450), () => _set(words: text.trim()));
    setState(() {});
  }

  void _clear() {
    _typing?.cancel();
    _search.clear();
    setState(() => _filter = (category: null, nearby: false, words: ''));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final provider = productsProvider(_filter), value = ref.watch(provider);
    final items = value.value?.items ?? const <Product>[], more = value.value?.more ?? false;
    final categories = ref.watch(marketCategoriesProvider).value ?? const <MarketCategory>[];
    final nearby = ref.watch(nearbyShopsProvider).value ?? const <Shop>[];
    final promoted = ref.watch(promotedProductsProvider).value ?? const <Product>[];
    final browsing = _filter == (category: null, nearby: false, words: '');

    return RefreshIndicator(
      onRefresh: () {
        ref
          ..invalidate(promotedProductsProvider)
          ..invalidate(nearbyShopsProvider)
          ..invalidate(marketCategoriesProvider);
        return ref.refresh(provider.future);
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.axis == Axis.vertical && n.metrics.extentAfter < 600 && more) unawaited(_more(provider));
          return false;
        },
        child: CustomScrollView(
          key: const PageStorageKey('market'),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onChanged: _type,
                  decoration: InputDecoration(
                    hintText: 'Tiles, cement, a shop',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _search.clear();
                              _type('');
                            }),
                  ),
                ),
              ),
            ),
            if (categories.isNotEmpty || nearby.isNotEmpty)
              SliverToBoxAdapter(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Row(spacing: 8, children: [
                    if (nearby.isNotEmpty)
                      FilterChip(
                          avatar: const Icon(Icons.place_outlined, size: 18),
                          showCheckmark: false,
                          label: const Text('Near me'),
                          selected: _filter.nearby,
                          onSelected: (v) => _set(nearby: v)),
                    for (final c in categories)
                      FilterChip(
                          showCheckmark: false,
                          avatar: c.icon.isEmpty
                              ? null
                              : ExcludeSemantics(
                                  child: Text(c.icon, textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 15, height: 1.1))),
                          label: Text(c.label),
                          selected: _filter.category == c.id,
                          onSelected: (v) => _set(category: () => v ? c.id : null)),
                  ]),
                ),
              ),
            if (browsing && promoted.isNotEmpty) SliverToBoxAdapter(child: ProductStrip('Sponsored', promoted)),
            if (browsing && nearby.isNotEmpty) SliverToBoxAdapter(child: _Shops(nearby)),
            SliverToBoxAdapter(child: SectionTitle(browsing ? 'All products' : 'Results')),
            if (value.hasValue && items.isEmpty)
              SliverToBoxAdapter(
                child: EmptyState(
                    icon: Icons.storefront_outlined,
                    title: browsing ? 'No products yet' : 'Nothing matches',
                    body: browsing ? 'Products from shops appear here.' : 'Try another word, or fewer filters.',
                    action: browsing ? null : 'Clear filters',
                    onAction: _clear),
              )
            else if (value.hasValue)
              SliverList.builder(
                itemCount: (items.length + 1) ~/ 2,
                itemBuilder: (_, i) => Appear(
                    key: ValueKey(items[i * 2].id),
                    index: i,
                    child: ProductRow(items[i * 2], items.elementAtOrNull(i * 2 + 1), heroes: true)),
              )
            else if (value.hasError)
              SliverToBoxAdapter(
                child: EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: "Couldn't load products",
                    body: errorText(value.error!),
                    action: 'Try again',
                    onAction: () => ref.invalidate(provider)),
              ),
            if (more)
              SliverToBoxAdapter(child: LoadMore(key: ValueKey(_filter), onLoad: ref.read(provider.notifier).loadMore, loading: const ProductsLoading()))
            else if (!value.hasValue && !value.hasError)
              const SliverToBoxAdapter(child: ProductsLoading()),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
          ],
        ),
      ),
    );
  }

  Future<void> _more(AsyncNotifierProvider<ProductsNotifier, Products> provider) async {
    try {
      await ref.read(provider.notifier).loadMore();
    } catch (e) {
      debugPrint('More products failed: $e');
    }
  }
}

/// Products swiped sideways.
class ProductStrip extends StatelessWidget {
  const ProductStrip(this.title, this.products, {super.key, this.action, this.onAction, this.showShop = true});
  final String title;
  final List<Product> products;
  final String? action;
  final VoidCallback? onAction;
  final bool showShop;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SectionTitle(title, action: action, onAction: onAction),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
            for (final p in products) SizedBox(width: 148, child: ProductTile(p, heroTag: 'strip-$title-${p.id}', showShop: showShop, tagged: title != 'Sponsored')),
          ]),
        ),
      ]);
}

class _Shops extends StatelessWidget {
  const _Shops(this.shops);
  final List<Shop> shops;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SectionTitle('Shops near you'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final s in shops)
              Pressable(
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => context.push('/shop/${s.id}', extra: s),
                  child: Container(
                    width: 92,
                    padding: const EdgeInsets.all(6),
                    child: Column(spacing: 6, children: [
                      StoryRing(child: MarketAvatar(s.logo, s.name, radius: 31)),
                      Text(s.name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: context.text.labelMedium),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      ]);
}
