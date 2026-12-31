import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format.dart';
import '../../../core/motion.dart';
import '../../../core/picture.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../../marketplace/ui/product_screen.dart' show RoundBack;
import '../data/property.dart';
import '../data/property_repository.dart';
import 'bills_view.dart';
import 'documents_view.dart';
import 'jobs_view.dart';
import 'memories_view.dart';
import 'properties_screen.dart' show PropertyImage;
import 'property_form.dart';
import 'rent_view.dart';

typedef _Section = ({String key, String label, Widget Function(Place) view});

class PropertyScreen extends ConsumerStatefulWidget {
  const PropertyScreen({super.key, required this.id, this.unitId, this.tab});
  final String id;
  final String? unitId;
  final String? tab;
  @override
  ConsumerState<PropertyScreen> createState() => _PropertyScreenState();
}

class _PropertyScreenState extends ConsumerState<PropertyScreen> {
  late String? _unitId = widget.unitId;

  List<_Section> _sections(Place place) {
    final can = place.property.access.canView;
    return [
      if (can(PropertyModule.overview)) (key: 'overview', label: 'Overview', view: _Overview.new),
      if (can(PropertyModule.bills)) (key: 'bills', label: 'Bills', view: BillsView.new),
      if (place.property.access.isOwner && place.isRentedOut) (key: 'rent', label: 'Rent', view: PlaceRentView.new),
      if (can(PropertyModule.jobs)) (key: 'jobs', label: 'Jobs', view: JobsView.new),
      if (can(PropertyModule.documents)) (key: 'documents', label: 'Documents', view: DocumentsView.new),
      if (can(PropertyModule.warranties)) (key: 'warranties', label: 'Warranties', view: WarrantiesView.new),
      if (can(PropertyModule.memories)) (key: 'memories', label: 'Memories', view: MemoriesView.new),
    ];
  }

  Future<void> _menu(Property p, String action) async {
    final repo = ref.read(propertyRepositoryProvider);
    switch (action) {
      case 'edit':
        await FormSheet.show<void>(context, PropertyForm(property: p));
      case 'unit':
        await FormSheet.show<void>(context, UnitForm(p));
      case 'archive':
        await guard(context, () => repo.setArchived(p.id, !p.isArchived), done: p.isArchived ? 'Restored to your properties' : 'Archived');
      case 'delete':
        final sure = await confirm(
          context,
          title: 'Delete ${p.title}?',
          body: 'It is removed for everyone you shared it with.',
          action: 'Delete',
        );
        if (sure && mounted && await guard(context, () => repo.delete(p.id)) && mounted) context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final property = ref.watch(propertyProvider(widget.id));
    final p = property.value;
    if (p == null) {
      return Scaffold(
        appBar: AppBar(),
        body: property.isLoading
            ? const LoadingList()
            : const EmptyState(
                icon: Icons.home_outlined,
                title: 'Property not found',
                body: 'It was deleted, or is no longer shared with you.',
              ),
      );
    }
    final units = (ref.watch(unitsProvider(p.id)).value ?? const <PropertyUnit>[]).where((u) => p.access.canSeeUnit(u.id)).toList();
    final unit = units.where((u) => u.id == _unitId).firstOrNull ?? (p.access.mainProperty ? null : units.firstOrNull);
    final place = Place(p, unit);
    final sections = _sections(place);
    final keys = [for (final s in sections) s.key];
    return DefaultTabController(
      // A new controller when the set of tabs changes (e.g. Rent appears once rented out).
      key: ValueKey(keys.join()),
      length: sections.length,
      initialIndex: keys.indexOf(widget.tab ?? '').clamp(0, sections.isEmpty ? 0 : sections.length - 1),
      child: Scaffold(
        body: PinnedTabs(
          pinnedHeight: MediaQuery.paddingOf(context).top + kToolbarHeight + _barHeight(units),
          pinned: SliverAppBar(
            pinned: true,
            expandedHeight: (p.imageUrl.isEmpty ? 170 : 250) + _barHeight(units),
            leading: const Padding(padding: EdgeInsets.all(6), child: RoundBack()),
            actions: [
              if (p.access.isOwner)
                Material(
                  color: context.colors.surfaceContainerLowest.withValues(alpha: .86),
                  shape: const CircleBorder(),
                  child: PopupMenuButton<String>(
                    tooltip: 'Property options',
                    onSelected: (a) => _menu(p, a),
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'edit', child: Text('Edit property')),
                      const PopupMenuItem(value: 'unit', child: Text('Add unit')),
                      PopupMenuItem(value: 'archive', child: Text(p.isArchived ? 'Restore' : 'Archive')),
                      const PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                ),
              const SizedBox(width: 6),
            ],
            flexibleSpace: _Cover(p, bar: _barHeight(units)),
            bottom: PreferredSize(
              preferredSize: Size.fromHeight(_barHeight(units)),
              child: Material(
                color: context.colors.surfaceContainerLowest,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (units.isNotEmpty)
                      SizedBox(
                        height: 52,
                        child: ListView(
                          primary: false,
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          children: [
                            for (final u in <PropertyUnit?>[if (p.access.mainProperty) null, ...units])
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  showCheckmark: false,
                                  label: Text(u?.label ?? 'Whole property'),
                                  selected: u?.id == unit?.id,
                                  onSelected: (_) => setState(() => _unitId = u?.id),
                                ),
                              ),
                          ],
                        ),
                      ),
                    TabBar(
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      tabs: [for (final s in sections) Tab(text: s.label)],
                    ),
                  ],
                ),
              ),
            ),
          ),
          body: TabBarView(
            children: [for (final s in sections) KeyedSubtree(key: ValueKey('${s.key}/${unit?.id}'), child: s.view(place))],
          ),
        ),
      ),
    );
  }

  static double _barHeight(List<PropertyUnit> units) => units.isEmpty ? 48 : 100;
}

/// The property's photo with its name on it, folding into a plain title as the page scrolls.
class _Cover extends StatelessWidget {
  const _Cover(this.property, {required this.bar});
  final Property property;

  /// Height of the tabs below the photo.
  final double bar;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final top = MediaQuery.paddingOf(context).top, folded = top + kToolbarHeight + bar;
      final open = ((box.maxHeight - folded) / 90).clamp(0.0, 1.0);
      final place = property.location.isEmpty ? property.type : property.location;
      return Stack(
        fit: StackFit.expand,
        children: [
          if (open > 0)
            Positioned.fill(
              bottom: bar,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PictureHero(tag: 'property-${property.id}', child: PropertyImage(property.imageUrl)),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: [.3, 1],
                          colors: [Colors.transparent, Color(0xC4000000)],
                        ),
                      ),
                    ),
                    if (open > .5)
                      Align(
                        alignment: Alignment.bottomLeft,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                property.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.headlineSmall?.copyWith(color: Colors.white),
                              ),
                              Text(
                                place,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.bodyMedium?.copyWith(color: Colors.white),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const ClockShade(),
                    // Covering the photo is cheaper than making it see-through on every frame.
                    if (open < 1) ColoredBox(color: context.colors.surfaceContainerLowest.withValues(alpha: 1 - open)),
                  ],
                ),
            ),
          if (open <= .5)
            Positioned(
              top: top,
              left: 64,
              right: 64,
              height: kToolbarHeight,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Opacity(
                  opacity: 1 - open * 2,
                  child: Text(property.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleLarge),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _Overview extends ConsumerWidget {
  const _Overview(this.place);
  final Place place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = place.property, owner = p.access.isOwner, tenant = place.tenant;
    String text(String key) => (place.unit?.data[key] ?? (place.unit == null ? p.data[key] : null))?.toString() ?? '';
    final facts = [
      ('Type', p.type),
      ('Status', place.unit?.status ?? p.status),
      ('Address', [text('address'), text('city'), text('state'), text('pincode')].where((s) => s.isNotEmpty).join(', ')),
      ('Size', text('sizeArea')),
      ('Electricity no.', text('electricityConsumerNumber')),
      ('Water no.', text('waterConsumerNumber')),
      ('Gas no.', text('gasConsumerNumber')),
      ('Land tax no.', text('landTaxNumber')),
      ('Notes', place.unit == null ? text('description') : text('notes')),
    ].where((f) => f.$2.isNotEmpty);
    final amenities = place.unit == null
        ? p.amenities
        : [
            for (final a in place.unit!.data['amenities'] as List? ?? const [])
              if (a is Map) a.cast<String, dynamic>(),
          ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        AppCard(
          child: Column(
            children: [
              for (final (label, value) in facts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 112,
                        child: Text(label, style: TextStyle(color: context.tones.muted)),
                      ),
                      Expanded(child: SelectableText(value)),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (tenant != null)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  spacing: 12,
                  children: [
                    Avatar('', tenant.name, radius: 20),
                    Expanded(child: Text('Tenant: ${tenant.name}', style: context.text.titleMedium)),
                    if (tenant.isLinked) Pill('@${tenant.username ?? 'linked'}', color: context.tones.success),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    if (tenant.rentAmount != null) '${money(tenant.rentAmount!)} a month',
                    if (tenant.leaseEnd != null) 'lease ends ${dayFromIso(tenant.leaseEnd)}',
                  ].join(' · '),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  children: [
                    if (tenant.phone?.isNotEmpty ?? false)
                      TextButton(
                        onPressed: () => guard(context, () => launchUrl(Uri(scheme: 'tel', path: tenant.phone))),
                        child: const Text('Call'),
                      ),
                    if (owner) ...[
                      TextButton(onPressed: () => FormSheet.show<void>(context, TenantForm(place)), child: const Text('Edit')),
                      TextButton(
                        onPressed: () async {
                          final sure = await confirm(
                            context,
                            title: 'Remove ${tenant.name}?',
                            body: 'Rent already recorded is kept.',
                            action: 'Remove',
                          );
                          if (sure && context.mounted) {
                            await guard(
                              context,
                              () => ref.read(propertyRepositoryProvider).saveTenant(place, null),
                              done: 'Tenant removed',
                            );
                          }
                        },
                        child: const Text('Remove'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          )
        else if (owner)
          OutlinedButton(
            onPressed: () => FormSheet.show<void>(context, TenantForm(place)),
            child: Text(place.unit == null ? 'Add tenant' : 'Add tenant to ${place.unit!.label}'),
          ),
        if (owner && place.unit != null) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => FormSheet.show<void>(context, UnitForm(p, unit: place.unit)),
                  child: const Text('Edit unit'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    final sure = await confirm(
                      context,
                      title: 'Delete ${place.unit!.label}?',
                      body: 'Its bills and jobs are kept on record.',
                      action: 'Delete',
                    );
                    if (sure && context.mounted) {
                      await guard(
                        context,
                        () => ref.read(propertyRepositoryProvider).deleteUnit(p.id, place.unit!.id),
                        done: 'Unit deleted',
                      );
                    }
                  },
                  child: const Text('Delete unit'),
                ),
              ),
            ],
          ),
        ],
        if (amenities.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text('Amenities and assets', style: context.text.titleMedium),
          const SizedBox(height: 8),
          for (final a in amenities)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(a['name'] as String? ?? 'Item'),
              subtitle: Text([a['category'], a['area'], a['condition']].whereType<String>().where((s) => s.isNotEmpty).join(' · ')),
            ),
        ],
      ],
    );
  }
}
