import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../auth/auth_repository.dart';
import '../../posts/post.dart';

String _s(Object? v) => v == null || v is Map || v is List ? '' : '$v'.trim();
num _n(Object? v) => v is num ? v : num.tryParse(_s(v).replaceAll(',', '')) ?? 0;

/// `vaasal-mpproducts/{id}`.
class Product {
  Product(this.id, Map<String, dynamic> d)
      : name = _s(d['name']).isEmpty ? 'Product' : _s(d['name']),
        brand = _s(d['brand']),
        shopName = _s(d['supplier']),
        shopId = _s(d['businessid']),
        image = _s(d['image']),
        badge = _s(d['badge']),
        category = _s(d['category']),
        subcategory = _s(d['subcategory']),
        description = _s(d['description']),
        price = _n(d['price']),
        was = _n(d['originalPrice']),
        inStock = d['inStock'] != false,
        rating = _n(d['rating']),
        reviewCount = _n(d['reviewCount']).toInt(),
        promoted = d['isPromoted'] == true && (DateTime.tryParse(_s(d['promotionExpiry']))?.isAfter(DateTime.now()) ?? true),
        shown = d['isDeleted'] != true;

  /// A product as a shop's post describes it.
  Product.fromPost(PostProduct p, {required this.shopId, required this.shopName})
      : id = p.id,
        name = p.name,
        image = p.image,
        price = p.price,
        was = p.was,
        brand = '',
        badge = '',
        category = '',
        subcategory = '',
        description = '',
        inStock = true,
        rating = 0,
        reviewCount = 0,
        promoted = false,
        shown = true;

  /// For a question to the shop that isn't about one product.
  Product.anything({required this.shopId, required this.shopName, required this.image})
      : id = 'shop-$shopId',
        name = 'General enquiry',
        price = 0,
        was = 0,
        brand = '',
        badge = '',
        category = '',
        subcategory = '',
        description = '',
        inStock = true,
        rating = 0,
        reviewCount = 0,
        promoted = false,
        shown = true;

  final String id, name, brand, shopName, shopId, image, badge, category, subcategory, description;
  final num price, was, rating;
  final int reviewCount;
  final bool inStock, promoted, shown;

  /// Percent off, or 0.
  int get off => was > price && price > 0 ? ((was - price) * 100 / was).round() : 0;

  /// The web gives every new product 5 stars; only shown once someone has reviewed it.
  bool get rated => reviewCount > 0 && rating > 0;

  bool matches(String words) => words
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .every((w) => '$name $brand $category $subcategory $shopName'.toLowerCase().contains(w));
}

/// `vaasal-mpusers/{uid}`. Only what a shop shows its customers is read here.
class Shop {
  Shop(this.id, Map<String, dynamic> d)
      : name = _s(d['name']).isEmpty ? 'Shop' : _s(d['name']),
        logo = _s(d['logo']),
        banner = _s(d['banner']),
        category = _s(d['category']),
        location = _s(d['location']),
        description = _s(d['description']),
        address = _s(d['address']),
        pincode = _s(d['pincode']),
        phone = _s(d['contact']),
        hours = _s(d['operatingHours']),
        website = _site(_s(d['website'])),
        years = _n(d['yearsInBusiness']).toInt(),
        verified = d['verified'] == true,
        rating = _n(d['rating']),
        reviewCount = _n(d['reviewCount']).toInt();
  final String id, name, logo, banner, category, location, description, address, pincode, phone, hours;
  final Uri? website;
  final int years, reviewCount;
  final num rating;
  final bool verified;
  bool get rated => reviewCount > 0 && rating > 0;

  static Uri? _site(String raw) {
    final uri = raw.isEmpty ? null : Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
    return uri != null && const {'http', 'https'}.contains(uri.scheme) && uri.host.contains('.') ? uri : null;
  }
}

typedef MarketCategory = ({String id, String label, String icon});

final marketCategoriesProvider = FutureProvider<List<MarketCategory>>((ref) async {
  final rows = await ref.watch(firestoreProvider).collection('vaasal-categories').get();
  return [
    for (final d in rows.docs)
      if (d.data()['active'] != false && _s(d.data()['label']).isNotEmpty)
        (id: _s(d.data()['id']).isEmpty ? d.id : _s(d.data()['id']), label: _s(d.data()['label']), icon: _s(d.data()['icon'])),
  ]..sort((a, b) => a.label.compareTo(b.label));
});

CollectionReference<Map<String, dynamic>> _products(Ref ref) => ref.watch(firestoreProvider).collection('vaasal-mpproducts');
List<Product> _read(QuerySnapshot<Map<String, dynamic>> rows) =>
    [for (final d in rows.docs) Product(d.id, d.data())].where((p) => p.shown).toList();

/// Products whose shops paid to be seen first.
final promotedProductsProvider = FutureProvider<List<Product>>((ref) async =>
    _read(await _products(ref).where('isPromoted', isEqualTo: true).limit(12).get()).where((p) => p.promoted).toList());

final productProvider = FutureProvider.autoDispose.family<Product?, String>((ref, id) async {
  final row = await _products(ref.warm()).doc(id).get();
  final product = row.exists ? Product(id, row.data()!) : null;
  return product?.shown ?? false ? product : null;
});

final shopProductsProvider = FutureProvider.autoDispose.family<List<Product>, String>(
    (ref, shopId) async => _read(await _products(ref.warm()).where('businessid', isEqualTo: shopId).limit(40).get()));

final shopProvider = FutureProvider.family<Shop?, String>((ref, id) async {
  if (id.isEmpty) return null;
  final row = await ref.watch(firestoreProvider).doc('vaasal-mpusers/$id').get();
  return row.exists ? Shop(id, row.data()!) : null;
});

final shopPostsProvider = FutureProvider.autoDispose.family<List<Post>, String>((ref, id) async {
  final rows = await ref.warm().watch(firestoreProvider).collection('vaasal-mpposts').where('businessId', isEqualTo: id).limit(30).get();
  return [for (final d in rows.docs) Post.shop(d.reference.path, d.data())].where((p) => p.shown).toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
});

/// Shops at this person's own pincode.
final nearbyShopsProvider = FutureProvider<List<Shop>>((ref) async {
  final pincode = ref.watch(appUserProvider.select((u) => u.value?.pincode ?? ''));
  if (pincode.isEmpty) return const [];
  final rows = await ref.watch(firestoreProvider).collection('vaasal-mpusers').where('pincode', isEqualTo: pincode).limit(10).get();
  return [for (final d in rows.docs) Shop(d.id, d.data())];
});

typedef MarketFilter = ({String? category, bool nearby, String words});
typedef Products = ({List<Product> items, bool more});

/// Products carry their photo inside, so they come a page at a time. Firestore can't search words, so
/// a search keeps reading pages until it has found enough.
class ProductsNotifier extends AsyncNotifier<Products> {
  ProductsNotifier(this.filter);
  final MarketFilter filter;
  DocumentSnapshot<Map<String, dynamic>>? _last;
  bool _loading = false;

  @override
  Future<Products> build() async {
    _last = null;
    _loading = false;
    Query<Map<String, dynamic>> query = _products(ref);
    if (filter.category case final id?) query = query.where('category', isEqualTo: id);
    if (filter.nearby) {
      final shops = await ref.watch(nearbyShopsProvider.future);
      if (shops.isEmpty) return (items: const <Product>[], more: false);
      query = query.where('businessid', whereIn: [for (final s in shops) s.id]);
    }
    _query = query;
    return _next(const []);
  }

  late Query<Map<String, dynamic>> _query;

  Future<Products> _next(List<Product> before) async {
    const size = 12;
    final found = <Product>[];
    var more = true;
    while (more && found.length < 6) {
      final query = _last == null ? _query : _query.startAfterDocument(_last!);
      final rows = await query.limit(size).get();
      _last = rows.docs.lastOrNull ?? _last;
      more = rows.docs.length == size;
      found.addAll(_read(rows).where((p) => p.matches(filter.words)));
    }
    return (items: [...before, ...found], more: more);
  }

  Future<void> loadMore() async {
    final now = state.value;
    if (now == null || !now.more || _loading) return;
    _loading = true;
    try {
      final next = await _next(now.items);
      if (ref.mounted) state = AsyncData(next);
    } finally {
      _loading = false;
    }
  }
}

final productsProvider =
    AsyncNotifierProvider.autoDispose.family<ProductsNotifier, Products, MarketFilter>(ProductsNotifier.new);
