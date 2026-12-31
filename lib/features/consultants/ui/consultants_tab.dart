import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/motion.dart';
import '../../../core/picture.dart';
import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../../posts/post_card.dart';
import '../data/consultant.dart';
import '../data/consultant_repository.dart';
import '../data/search.dart';
import 'follow_button.dart';

const _categories = [
  'Structural Engineers', 'Design Architects', 'MEP Specialists', 'Interior & Landscape', 'Vastu & Green Building', 'Project Managers',
];
const _regions = [
  'Thiruvananthapuram', 'Kochi', 'Kozhikode', 'Thrissur', 'Kollam', 'Kottayam', 'Kannur', 'Palakkad', 'Alappuzha', 'Malappuram',
  'Bengaluru', 'Chennai',
];

/// Everyone who takes work, to search and filter.
class ConsultantsTab extends ConsumerStatefulWidget {
  const ConsultantsTab({super.key});
  @override
  ConsumerState<ConsultantsTab> createState() => _ConsultantsTabState();
}

class _ConsultantsTabState extends ConsumerState<ConsultantsTab> with AutomaticKeepAliveClientMixin {
  final _search = TextEditingController();
  String? _category, _region;
  bool _following = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _clear() => setState(() {
        _search.clear();
        _category = _region = null;
        _following = false;
      });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final uid = ref.watch(uidProvider), followed = ref.watch(followedProvider);
    return Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Name, skill or place',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(tooltip: 'Clear search', icon: const Icon(Icons.close), onPressed: () => setState(_search.clear)),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(spacing: 8, children: [
            MenuAnchor(
              menuChildren: [
                MenuItemButton(onPressed: () => setState(() => _region = null), child: const Text('Any place')),
                for (final r in _regions) MenuItemButton(onPressed: () => setState(() => _region = r), child: Text(r)),
              ],
              builder: (_, menu, _) => ActionChip(
                avatar: const Icon(Icons.place_outlined, size: 18),
                label: Text(_region ?? 'Any place'),
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              ),
            ),
            if (followed.isNotEmpty || _following)
              FilterChip(label: const Text('Following'), selected: _following, onSelected: (v) => setState(() => _following = v)),
            for (final c in _categories)
              FilterChip(label: Text(c), selected: _category == c, onSelected: (v) => setState(() => _category = v ? c : null)),
          ]),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: AsyncView(
            value: ref.watch(consultantsProvider),
            onRetry: () => ref.invalidate(consultantsProvider),
            builder: (all) {
              final shown = [
                for (final c in all)
                  if ((_category == null || c.category == _category) &&
                      (!_following || followed.contains(c.id)) &&
                      (_region == null || servesPlace(c, _region!)) &&
                      matchesSearch(c, _search.text))
                    c,
              ];
              return RefreshIndicator(
                onRefresh: () => ref.refresh(consultantsProvider.future),
                child: shown.isEmpty
                    ? EmptyState(
                        icon: Icons.person_search_outlined,
                        title: all.isEmpty ? 'No consultants yet' : 'No one matches',
                        body: all.isEmpty ? 'Architects, engineers and designers appear here.' : 'Try another place, or fewer filters.',
                        action: all.isEmpty ? null : 'Clear filters',
                        onAction: _clear)
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                        itemCount: shown.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (_, i) => Appear(
                            key: ValueKey(shown[i].id),
                            index: i,
                            child: _ConsultantCard(shown[i],
                                own: shown[i].isOwn(uid), following: followed.contains(shown[i].id), region: _region))),
              );
            },
          ),
        ),
      ]);
  }
}

class _ConsultantCard extends StatelessWidget {
  const _ConsultantCard(this.c, {required this.own, required this.following, this.region});
  final Consultant c;
  final bool own, following;
  final String? region;

  @override
  Widget build(BuildContext context) {
    final muted = context.text.bodySmall?.copyWith(color: context.tones.muted);
    final facts = [
      if (c.rated) '${c.rating.toStringAsFixed(1)} from ${c.reviewCount} ${c.reviewCount == 1 ? 'review' : 'reviews'}',
      if (c.experience.isNotEmpty) c.experience,
    ].join(' · ');
    return AppCard(
      padding: EdgeInsets.zero,
      onTap: () => context.push('/consultant/${c.id}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (c.cover.isNotEmpty)
          ExcludeSemantics(child: AspectRatio(aspectRatio: 2.6, child: AppPicture(c.cover, label: '', fit: BoxFit.cover, width: 1000))),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            StoryRing(fresh: c.verified, child: Avatar(c.avatar, c.title, radius: 26)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [
                NameWithTick(c.title, verified: c.verified, maxLines: 2),
                Text(c.kind, style: context.text.bodySmall),
                if (region != null) Text('Serves $region', style: muted) else if (c.place.isNotEmpty) Text(c.place, style: muted),
                if (facts.isNotEmpty) Text(facts, style: muted),
                if (own || c.availableNow || following)
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Wrap(spacing: 6, runSpacing: 6, children: [
                      if (own) Pill('Your profile', color: context.colors.secondary),
                      if (c.availableNow) Pill('Taking new work', color: context.tones.success),
                      if (following) Pill('Following', color: context.tones.muted),
                    ]),
                  ),
              ]),
            ),
            if (!own) FollowButton(c.id, quiet: true),
          ]),
        ),
      ]),
    );
  }
}
