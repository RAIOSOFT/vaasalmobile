import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/picture.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/app_user.dart';
import '../auth/auth_repository.dart';
import '../auth/people.dart';
import '../consultants/data/consultant_repository.dart';
import '../explore/explore_screen.dart';
import '../home_owner/data/bills.dart';
import '../home_owner/data/jobs.dart';
import '../home_owner/data/property_repository.dart';
import '../home_owner/data/rent.dart';
import '../home_owner/ui/bills_view.dart';
import '../home_owner/ui/property_form.dart';
import '../marketplace/data/market.dart';
import '../marketplace/ui/market_tab.dart';
import '../notifications/notifications_screen.dart';
import '../plan_ai/data/sharing.dart';
import '../posts/post.dart';
import '../posts/post_card.dart';
import '../wallet/rewards_repository.dart';
import 'data/feed.dart';
import 'data/job_stories.dart';

/// Creates repeating bills and rent that have come due. Once per sign-in: nothing else schedules them.
final upcomingProvider = FutureProvider<void>((ref) async {
  final uid = ref.watch(appUserProvider.select((u) => u.value?.uid));
  if (uid == null) return;
  await Future.wait([
    ref.read(billRepositoryProvider).ensureUpcoming(uid),
    ref.read(rentRepositoryProvider).ensureUpcoming(uid),
  ]);
});

/// Jobs as stories, what is due, then posts from Vaasal, consultants, shops and shared plans.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});
  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    ref
      ..invalidate(consultantsProvider)
      ..invalidate(promotedProductsProvider)
      ..invalidate(vaasalCountsProvider);
    ref.invalidate(feedProvider);
    await ref.read(feedProvider.future);
    ref.read(likesProvider.notifier).forget();
  }

  Future<void> _more() async {
    try {
      await ref.read(feedProvider.notifier).loadMore();
    } catch (e) {
      debugPrint('More posts failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(upcomingProvider);
    final user = ref.watch(appUserProvider).value;
    final entries = ref.watch(feedEntriesProvider), more = ref.watch(feedProvider).value?.more ?? false;
    final list = entries.value ?? const <FeedEntry>[];
    final products = ref.watch(promotedProductsProvider).value ?? const <Product>[];
    // Sponsored products come after the third post, or at the end of a shorter feed.
    final stripAt = products.isEmpty ? -1 : (list.length < 3 ? list.length : 3);

    return Scaffold(
      // Posts pass behind this strip, not behind the clock.
      body: Stack(children: [
        RefreshIndicator(
        edgeOffset: MediaQuery.paddingOf(context).top + kToolbarHeight,
        onRefresh: _refresh,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.axis == Axis.vertical && n.metrics.extentAfter < 900 && more) unawaited(_more());
            return false;
          },
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverAppBar(
              floating: true,
              snap: true,
              title: Semantics(
                button: true,
                hint: 'Scrolls to the top',
                child: GestureDetector(
                  onTap: () => _scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Motion.curve),
                  child: Text('Vaasal', style: context.text.headlineSmall?.copyWith(color: context.colors.primary)),
                ),
              ),
              actions: [
                const NotificationBell(),
                IconButton(
                    tooltip: 'Profile',
                    onPressed: () => context.push('/profile'),
                    icon: Avatar(user?.photoUrl ?? '', user?.displayName ?? '', radius: 15)),
                const SizedBox(width: 6),
              ],
            ),
            SliverToBoxAdapter(
              child: ColoredBox(
                color: context.colors.surfaceContainerLowest,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const _JobStories(),
                  const _Due(),
                  if (user != null) DailyGift(user),
                ]),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 8)),
            if (entries.hasValue) ...[
              SliverList.builder(
                itemCount: list.length + (stripAt < 0 ? 0 : 1),
                itemBuilder: (_, i) {
                  if (i == stripAt) {
                    return _Gap(
                      child: Material(
                        color: context.colors.surfaceContainerLowest,
                        child: ProductStrip('Sponsored', products,
                            action: 'Shop all', onAction: () {
                          ref.read(exploreTabProvider.notifier).show(ExploreTab.marketplace);
                          context.go('/explore');
                        }),
                      ),
                    );
                  }
                  final entry = list[stripAt >= 0 && i > stripAt ? i - 1 : i];
                  return switch (entry) {
                    PostEntry(:final post) => _Gap(key: ValueKey(post.path), child: Appear(index: i, child: PostCard(post))),
                    PlanEntry(:final plan) => _Gap(key: ValueKey(plan.latest.id), child: Appear(index: i, child: _PlanCard(plan))),
                  };
                },
              ),
              SliverToBoxAdapter(
                  child: more
                      ? LoadMore(onLoad: ref.read(feedProvider.notifier).loadMore, loading: const _PostLoading())
                      : _End(empty: list.isEmpty)),
            ] else if (entries.hasError)
              SliverToBoxAdapter(
                child: EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: "Couldn't load posts",
                    body: errorText(entries.error!),
                    action: 'Try again',
                    onAction: _refresh),
              )
            else
              const SliverToBoxAdapter(child: Column(children: [_PostLoading(), _PostLoading()])),
          ]),
        ),
        ),
        Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: MediaQuery.paddingOf(context).top,
            child: IgnorePointer(child: ColoredBox(color: context.colors.surfaceContainerLowest))),
      ]),
    );
  }
}

class _Gap extends StatelessWidget {
  const _Gap({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => RepaintBoundary(child: Padding(padding: const EdgeInsets.only(bottom: 8), child: child));
}

/// The end of the feed, with somewhere to go next.
class _End extends ConsumerWidget {
  const _End({required this.empty});
  final bool empty;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
        padding: const EdgeInsets.fromLTRB(32, 28, 32, 36),
        child: Column(spacing: 6, children: [
          Icon(empty ? Icons.dynamic_feed_outlined : Icons.check_circle_outline, size: 40, color: context.colors.primary),
          Text(empty ? 'No posts yet' : "You're all caught up", style: context.text.titleMedium),
          Text('Follow consultants and shops to see their work here.',
              textAlign: TextAlign.center, style: context.text.bodyMedium?.copyWith(color: context.tones.muted)),
          TextButton(onPressed: () {
                ref.read(exploreTabProvider.notifier).show(ExploreTab.consultants);
                context.go('/explore');
              }, child: const Text('Explore consultants')),
        ]),
      );
}

class _PostLoading extends StatelessWidget {
  const _PostLoading();
  @override
  Widget build(BuildContext context) => _Gap(
        child: ColoredBox(
          color: context.colors.surfaceContainerLowest,
          child: const Shimmer(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: EdgeInsets.all(12),
                child: Row(spacing: 10, children: [
                  Bone.circle(38),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 7, children: [Bone(width: 130, height: 12), Bone(width: 70, height: 10)]),
                ]),
              ),
              AspectRatio(aspectRatio: 1, child: Bone(radius: 0)),
              Padding(
                padding: EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [Bone(width: 220, height: 12), Bone(width: 150, height: 12)]),
              ),
            ]),
          ),
        ),
      );
}

/// Work in progress as a row of circles, ringed when something was added since the last look.
class _JobStories extends ConsumerWidget {
  const _JobStories();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = (ref.watch(myJobsProvider).value ?? const <Job>[]).where((j) => !j.isArchived && j.status != 'Completed').take(12).toList();
    final properties = ref.watch(propertiesProvider).value;
    if (properties == null || (jobs.isEmpty && properties.isNotEmpty)) return const SizedBox(height: 4);
    if (properties.isEmpty) return const _FirstProperty();
    final seen = ref.watch(seenJobsProvider);
    String picture(Job j) => properties.where((p) => p.id == j.propertyId).firstOrNull?.imageUrl ?? '';
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (i, j) in jobs.indexed)
          Appear(
            index: i,
            child: Pressable(
              scale: .93,
              child: Semantics(
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => context.push('/job/${j.id}'),
                  child: Container(
                    width: 84,
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Column(spacing: 5, children: [
                      StoryRing(fresh: j.activeAt > (seen[j.id] ?? 0), child: _JobPicture(picture(j))),
                      Text(j.title, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: context.text.labelMedium),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class _JobPicture extends StatelessWidget {
  const _JobPicture(this.url);
  final String url;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CircleAvatar(
          radius: 31,
          backgroundColor: context.colors.primary.withValues(alpha: .13),
          foregroundImage: url.isEmpty ? null : pictureProvider(url),
          onForegroundImageError: url.isEmpty || pictureProvider(url) == null ? null : (_, _) {},
          child: Icon(Icons.handyman_outlined, size: 27, color: context.colors.primary),
        ),
      );
}

class _FirstProperty extends StatelessWidget {
  const _FirstProperty();
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: AppCard(
          onTap: () => FormSheet.show<void>(context, const PropertyForm()),
          child: Row(spacing: 14, children: [
            const IconTile(Icons.add_home_outlined, size: 48),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                Text('Add your first property', style: context.text.titleSmall),
                Text('Keep its bills, rent, repairs and papers together.',
                    style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
              ]),
            ),
            const Icon(Icons.chevron_right),
          ]),
        ),
      );
}

/// Money that needs moving, one tile each. Tiles with nothing due are left out.
class _Due extends ConsumerWidget {
  const _Due();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bills = (ref.watch(billsProvider).value ?? const <Bill>[]).where((b) => !b.isPaid);
    final toPay = (ref.watch(rentToPayProvider).value ?? const <RentRequest>[]).where((r) => r.unpaid);
    final toCollect = ref.watch(rentToCollectProvider).value ?? const <RentRequest>[];
    num total(Iterable<num> values) => values.fold<num>(0, (a, b) => a + b);
    final late = bills.where((b) => b.isOverdue).length;
    final tiles = [
      if (bills.isNotEmpty)
        (Icons.receipt_long_outlined, 'Bills to pay', total(bills.map((b) => b.amount)), late > 0 ? '$late overdue' : '${bills.length} open', late > 0,
            () => showBillsDue(context)),
      if (toPay.isNotEmpty)
        (Icons.key_outlined, 'Rent to pay', total(toPay.map((r) => r.amount)), '${toPay.length} open', false, () => context.push<void>('/rent')),
      if (toCollect.isNotEmpty)
        (Icons.payments_outlined, 'Rent to collect', total(toCollect.map((r) => r.amount)), '${toCollect.length} open', false,
            () => context.push<void>('/rent')),
    ];
    if (tiles.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
      child: Row(spacing: 10, children: [
        for (final (i, (icon, label, amount, note, urgent, onTap)) in tiles.indexed)
          Appear(
            index: i + 1,
            child: Pressable(
              child: Material(
                color: (urgent ? context.colors.secondary : context.colors.primary).withValues(alpha: .11),
                borderRadius: BorderRadius.circular(18),
                clipBehavior: Clip.antiAlias,
                child: Semantics(
                  button: true,
                  child: InkWell(
                    onTap: onTap,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 18, 10),
                      child: Row(spacing: 10, children: [
                        Icon(icon, color: urgent ? context.colors.secondary : context.colors.primary),
                        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(label, style: context.text.labelMedium),
                          Text(money(amount), style: context.text.titleMedium),
                          Text(note, style: context.text.labelSmall?.copyWith(color: urgent ? context.colors.secondary : context.tones.muted)),
                        ]),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Every unpaid bill across properties, in a sheet.
Future<void> showBillsDue(BuildContext context) => showModalBottomSheet<void>(
      useRootNavigator: true, context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => Consumer(builder: (context, ref, _) {
        final bills = (ref.watch(billsProvider).value ?? const <Bill>[]).where((b) => !b.isPaid).toList();
        return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 20), children: [
          Text('Bills to pay', style: context.text.titleLarge),
          const SizedBox(height: 12),
          if (bills.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Text('All paid.', textAlign: TextAlign.center)),
          for (final b in bills)
            Padding(key: ValueKey(b.id), padding: const EdgeInsets.only(bottom: 10), child: BillTile(b, showProperty: true)),
        ]);
      }),
    );

/// A plan people are working on together, shown like a post.
class _PlanCard extends ConsumerWidget {
  const _PlanCard(this.plan);
  final SharedPlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = plan.latest, mine = plan.ownerUid == ref.watch(uidProvider);
    final owner = mine ? 'You' : ref.watch(personNameProvider(plan.ownerUid)).value ?? nameFromEmail(latest.ownerEmail);
    final last = ref.watch(planPreviewProvider(plan.groupId)).value?.firstOrNull;
    final muted = context.text.bodySmall?.copyWith(color: context.tones.muted);
    void open() => context.push('/plan-chat/${Uri.encodeComponent(latest.id)}');
    return Material(
      color: context.colors.surfaceContainerLowest,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(spacing: 10, children: [
            StoryRing(width: 2, child: Avatar('', owner, radius: 17)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(owner, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text('Shared a plan · ${ago(latest.savedAt)}', style: muted),
              ]),
            ),
          ]),
        ),
        Semantics(
          button: true,
          child: GestureDetector(
              onTap: open, child: AspectRatio(aspectRatio: 4 / 3, child: ColoredBox(color: Colors.white, child: AppPicture(latest.imageUrl, label: latest.title)))),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(latest.title, style: context.text.titleSmall),
                if (last != null)
                  Text(last.fromApp ? last.text : '${last.senderName}: ${last.text}', maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
              ]),
            ),
            TextButton(onPressed: open, child: const Text('Open chat')),
          ]),
        ),
      ]),
    );
  }
}

class DailyGift extends ConsumerStatefulWidget {
  const DailyGift(this.user, {super.key});
  final AppUser user;
  @override
  ConsumerState<DailyGift> createState() => _DailyGiftState();
}

class _DailyGiftState extends ConsumerState<DailyGift> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(dailyGiftProvider).value ?? 0;
    if (tokens <= 0 || widget.user.lastDailyReward.startsWith(isoDate(today()))) return const SizedBox.shrink();
    final streak = nextStreak(widget.user.lastDailyReward, widget.user.dailyStreak, today());
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Row(children: [
          IconTile(Icons.redeem, color: context.colors.secondary, size: 38),
          const SizedBox(width: 12),
          Expanded(child: Text("Today's gift: $tokens tokens (day $streak)", style: context.text.titleSmall)),
          TextButton(
            onPressed: _busy
                ? null
                : () async {
                    HapticFeedback.mediumImpact();
                    setState(() => _busy = true);
                    await guard(context, () => ref.read(rewardsRepositoryProvider).claimDaily(widget.user),
                        done: '$tokens tokens added');
                    if (mounted) setState(() => _busy = false);
                  },
            child: const Text('Collect'),
          ),
        ]),
      ),
    );
  }
}
