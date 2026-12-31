import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/motion.dart';
import '../../../core/router.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../data/property.dart';
import '../data/property_repository.dart';
import 'property_form.dart';

class PropertiesScreen extends ConsumerStatefulWidget {
  const PropertiesScreen({super.key});
  @override
  ConsumerState<PropertiesScreen> createState() => _PropertiesScreenState();
}

class _PropertiesScreenState extends ConsumerState<PropertiesScreen> {
  String _search = '';
  bool _archived = false;

  void _add() => FormSheet.show<void>(context, const PropertyForm());

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Properties'), actions: [
          IconButton(tooltip: 'Add property', icon: const Icon(Icons.add), onPressed: _add),
        ]),
        body: AsyncView(
          value: ref.watch(propertiesProvider),
          builder: (all) {
            if (all.isEmpty) {
              return EmptyState(
                  icon: Icons.apartment, title: 'No properties yet', body: 'Add a home, shop or plot you own or manage.',
                  action: 'Add property', onAction: _add);
            }
            final hasArchived = all.any((p) => p.isArchived);
            final words = _search.toLowerCase();
            final list = all
                .where((p) => p.isArchived == (_archived && hasArchived))
                .where((p) => '${p.title} ${p.location} ${p.type}'.toLowerCase().contains(words))
                .toList();
            return CustomScrollView(slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                sliver: SliverToBoxAdapter(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    TextField(
                        onChanged: (v) => setState(() => _search = v.trim()),
                        decoration: const InputDecoration(hintText: 'Search properties', prefixIcon: Icon(Icons.search))),
                    if (hasArchived) ...[
                      const SizedBox(height: 8),
                      FilterChip(label: const Text('Archived'), selected: _archived, onSelected: (v) => setState(() => _archived = v)),
                    ],
                  ]),
                ),
              ),
              if (list.isEmpty)
                const SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(icon: Icons.search_off, title: 'No matches', body: 'Try a different name or place.')),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverList.separated(
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 16),
                    itemBuilder: (_, i) => Appear(key: ValueKey(list[i].id), index: i, child: _PropertyCard(list[i]))),
              ),
            ]);
          },
        ),
      );
}

class _PropertyCard extends StatelessWidget {
  const _PropertyCard(this.property);
  final Property property;

  @override
  Widget build(BuildContext context) => AppCard(
        padding: EdgeInsets.zero,
        onTap: () => context.push(propertyPath(property.id)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AspectRatio(
              aspectRatio: property.imageUrl.isEmpty ? 3.4 : 16 / 9, child: PictureHero(tag: 'property-${property.id}', child: PropertyImage(property.imageUrl))),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(property.title, style: context.text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(property.location.isEmpty ? property.type : property.location,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                Pill(property.status, color: property.isRentedOut ? context.tones.success : context.colors.primary),
                if (!property.access.isOwner) Pill(property.access.editor ? 'Shared, can edit' : 'Shared, view only', color: context.colors.secondary),
              ]),
            ]),
          ),
        ]),
      );
}

/// A property's photo, or a drawn stand-in in the brand's colours.
class PropertyImage extends StatelessWidget {
  const PropertyImage(this.url, {super.key});
  final String url;

  @override
  Widget build(BuildContext context) {
    const placeholder = DecoratedBox(
        decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Brand.teal, Brand.tealDeep])),
        child: Center(child: Icon(Icons.home_work_outlined, size: 44, color: Colors.white38)));
    return url.isEmpty
        ? placeholder
        : CachedNetworkImage(
            imageUrl: url, fit: BoxFit.cover, memCacheWidth: 1200, placeholder: (_, _) => placeholder, errorWidget: (_, _, _) => placeholder);
  }
}
