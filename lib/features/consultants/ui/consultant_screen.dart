import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format.dart';
import '../../../core/motion.dart';
import '../../../core/picture.dart';
import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../../chats/enquiry.dart';
import '../../chats/first_message.dart';
import '../../posts/post.dart';
import '../../posts/post_card.dart';
import '../data/consultant.dart';
import '../data/consultant_repository.dart';
import 'follow_button.dart';

class ConsultantScreen extends ConsumerWidget {
  const ConsultantScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(consultantProvider(id));
    final c = value.value;
    if (c == null) {
      return Scaffold(
        appBar: AppBar(),
        body: AsyncView(
            value: value,
            onRetry: () => ref.invalidate(consultantsProvider),
            builder: (_) => const EmptyState(
                icon: Icons.person_off_outlined, title: 'Consultant not found', body: 'They may have left Vaasal.')),
      );
    }
    final reviews = ref.watch(reviewsProvider(id)).value;
    final own = c.isOwn(ref.watch(uidProvider));
    final tabs = [
      ('Projects', _Projects(id)),
      ('Posts', _Posts(c)),
      ('About', _About(c)),
      if (reviews != null) ('Reviews', _Reviews(reviews)),
    ];
    return DefaultTabController(
      key: ValueKey(tabs.length),
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(title: Text(c.title, overflow: TextOverflow.ellipsis)),
        body: PinnedTabs(
          headers: [SliverToBoxAdapter(child: _Header(c, own: own))],
          pinned: PinnedTabBar([for (final (label, _) in tabs) label]),
          pinnedHeight: PinnedTabBar.height,
          body: TabBarView(children: [for (final (_, view) in tabs) view]),
        ),
      ),
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header(this.c, {required this.own});
  final Consultant c;
  final bool own;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final followers = ref.watch(followerCountProvider(c.id)).value;
    final posts = ref.watch(postCountProvider(c.id)).value;
    final projects = ref.watch(projectsProvider(c.id)).value?.length;
    return ColoredBox(
      color: context.colors.surfaceContainerLowest,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (c.cover.isNotEmpty) AspectRatio(aspectRatio: 2.6, child: AppPicture(c.cover, label: 'Cover photo', fit: BoxFit.cover, width: 1100)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [
            Row(spacing: 18, children: [
              StoryRing(child: Avatar(c.avatar, c.title, radius: 40)),
              Expanded(
                child: StatRow([
                  if (projects != null) (grouped(projects), projects == 1 ? 'Project' : 'Projects'),
                  if (posts != null) (grouped(posts), posts == 1 ? 'Post' : 'Posts'),
                  if (followers != null) (grouped(followers), followers == 1 ? 'Follower' : 'Followers'),
                ]),
              ),
            ]),
            Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              NameWithTick(c.firm.isNotEmpty && c.name.isNotEmpty ? c.name : c.title,
                  verified: c.verified, style: context.text.titleMedium, maxLines: 2),
              Text([c.kind, c.experience].where((s) => s.isNotEmpty).join(' · ')),
              if (c.place.isNotEmpty) Text(c.place, style: TextStyle(color: context.tones.muted)),
              if (c.rated)
                Text('${c.rating.toStringAsFixed(1)} from ${counted(c.reviewCount, 'review')}', style: TextStyle(color: context.tones.muted)),
            ]),
            if (c.bio.isNotEmpty) Text(c.bio, maxLines: 3, overflow: TextOverflow.ellipsis),
            if (own || c.availableNow)
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (own) Pill('Your public profile', color: context.colors.secondary),
                if (c.availableNow) Pill('Taking new work', color: context.tones.success),
              ]),
            if (!own)
              Row(spacing: 10, children: [
                Expanded(child: FollowButton(c.id)),
                Expanded(child: _AskButton(c)),
              ]),
          ]),
        ),
      ]),
    );
  }
}

/// Opens the conversation with this consultant, or asks for the first message.
class _AskButton extends ConsumerStatefulWidget {
  const _AskButton(this.c);
  final Consultant c;
  @override
  ConsumerState<_AskButton> createState() => _AskButtonState();
}

class _AskButtonState extends ConsumerState<_AskButton> {
  bool _busy = false;

  Future<void> _open() async {
    final me = ref.read(appUserProvider).value, repo = ref.read(enquiryRepositoryProvider);
    if (me == null) return;
    setState(() => _busy = true);
    Enquiry? chat;
    final found = await guard(context, () async => chat = await repo.find(me.uid, widget.c.id));
    if (!mounted) return;
    setState(() => _busy = false);
    if (!found) return;
    var id = chat?.id;
    if (chat == null || chat!.messages.isEmpty) {
      id = null;
      await FormSheet.show<void>(
        context,
        FirstMessage(widget.c.name.isEmpty ? widget.c.title : widget.c.name, hint: 'What you want to build, where, and when', (text) async {
          if (chat case final empty?) {
            await repo.send(me, empty, text);
            id = empty.id;
          } else {
            id = await repo.start(me, widget.c, text);
          }
        }),
      );
    }
    if (id != null && mounted) await context.push('/chat/$id');
  }

  @override
  Widget build(BuildContext context) => OutlinedButton(onPressed: _busy ? null : _open, child: const Text('Message'));
}

class _Projects extends ConsumerWidget {
  const _Projects(this.id);
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncView(
        value: ref.watch(projectsProvider(id)),
        onRetry: () => ref.invalidate(projectsProvider(id)),
        builder: (list) => list.isEmpty
            ? const EmptyState(icon: Icons.apartment_outlined, title: 'No projects yet', body: 'Finished and current work appears here.')
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: list.length,
                separatorBuilder: (_, _) => const SizedBox(height: 14),
                itemBuilder: (_, i) => Appear(index: i, child: _ProjectCard(id, list[i]))),
      );
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard(this.consultantId, this.p);
  final String consultantId;
  final Project p;

  @override
  Widget build(BuildContext context) => AppCard(
        padding: EdgeInsets.zero,
        onTap: () => context.push('/consultant/$consultantId/project/${p.id}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (p.cover.isNotEmpty) 
            ExcludeSemantics(
                child: PictureHero(
                    tag: 'project-${p.id}',
                    child: AspectRatio(aspectRatio: 4 / 3, child: AppPicture(p.cover, label: p.name, fit: BoxFit.cover, width: 1000)))),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [
              Text(p.name, style: context.text.titleSmall),
              if ([p.category, p.place, p.status].any((s) => s.isNotEmpty))
                Text([p.category, p.place, p.status].where((s) => s.isNotEmpty).join(' · '),
                  style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
            ]),
          ),
        ]),
      );
}

const _postPage = 6;

class _Posts extends ConsumerStatefulWidget {
  const _Posts(this.c);
  final Consultant c;
  @override
  ConsumerState<_Posts> createState() => _PostsState();
}

class _PostsState extends ConsumerState<_Posts> {
  int _limit = _postPage;
  List<Post>? _shown;

  @override
  Widget build(BuildContext context) {
    final provider = consultantPostsProvider((id: widget.c.id, limit: _limit));
    final value = ref.watch(provider);
    // A bigger page is a new request; keep showing the last one until it answers.
    if (value.value case final fresh?) _shown = fresh;
    final list = _shown;
    if (list == null) return AsyncView(value: value, onRetry: () => ref.invalidate(provider), builder: (_) => const SizedBox());
    if (list.isEmpty) return const EmptyState(icon: Icons.photo_outlined, title: 'No posts yet', body: 'Photos and updates appear here.');
    return CustomScrollView(slivers: [
      SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 2, crossAxisSpacing: 2),
        itemCount: list.length,
        itemBuilder: (_, i) => Appear(index: i, child: _PostTile(list[i], by: widget.c.title)),
      ),
      if (list.length >= _limit)
        SliverToBoxAdapter(child: TextButton(onPressed: () => setState(() => _limit += _postPage), child: const Text('Show more'))),
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ]);
  }
}

/// A post in the grid: its first picture, or its words.
class _PostTile extends StatelessWidget {
  const _PostTile(this.post, {required this.by});
  final Post post;
  final String by;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: InkWell(
          onTap: () => context.push('/consultant/${post.authorId}/post/${post.id}'),
          child: Stack(fit: StackFit.expand, children: [
            if (post.images.isEmpty)
              Container(
                  color: context.colors.primary.withValues(alpha: .12),
                  padding: const EdgeInsets.all(8),
                  child: Text(post.caption, overflow: TextOverflow.fade, style: context.text.bodySmall))
            else
              AppPicture(post.images.first, label: post.caption.isEmpty ? 'Post by $by' : post.caption, fit: BoxFit.cover, width: 400),
            if (post.images.length > 1)
              const Positioned(
                  top: 6, right: 6, child: Icon(Icons.collections, size: 18, color: Colors.white, shadows: [Shadow(blurRadius: 6, color: Colors.black54)])),
          ]),
        ),
      );
}

class _About extends StatelessWidget {
  const _About(this.c);
  final Consultant c;

  @override
  Widget build(BuildContext context) {
    final areas = c.serves.map((p) => p.label).where((l) => l.isNotEmpty).toSet();
    Widget section(String title, Widget child) => Padding(
          padding: const EdgeInsets.only(bottom: 22),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
            Semantics(header: true, child: Text(title, style: context.text.titleMedium)),
            child,
          ]),
        );
    Widget chips(Iterable<String> labels) =>
        Wrap(spacing: 8, runSpacing: 8, children: [for (final l in labels) Pill(l, color: context.tones.muted)]);
    final sections = [
      if (c.bio.isNotEmpty) section('About', Text(c.bio)),
      if (c.skills.isNotEmpty) section('Skills', chips(c.skills)),
      if (areas.isNotEmpty) section('Works in', chips(areas)),
      if (c.languages.isNotEmpty) section('Languages', Text(c.languages.join(', '))),
      if (c.links.isNotEmpty)
        section(
          'Links',
          Column(children: [
            for (final MapEntry(:key, :value) in c.links.entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(key),
                subtitle: Text(Uri.parse(value).host),
                trailing: const Icon(Icons.open_in_new, size: 20),
                onTap: () => guard(context, () => launchUrl(Uri.parse(value), mode: LaunchMode.externalApplication)),
              ),
          ]),
        ),
    ];
    return sections.isEmpty
        ? const EmptyState(icon: Icons.info_outline, title: 'Nothing added yet', body: 'Send a message to learn more.')
        : ListView(padding: const EdgeInsets.all(16), children: sections);
  }
}

class _Reviews extends StatelessWidget {
  const _Reviews(this.list);
  final List<Review> list;

  @override
  Widget build(BuildContext context) => list.isEmpty
      ? const EmptyState(icon: Icons.star_outline, title: 'No reviews yet', body: 'Customers can review once they confirm the consultant in chat.')
      : ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: list.length,
          separatorBuilder: (_, _) => const Divider(height: 28),
          itemBuilder: (_, i) {
            final r = list[i];
            return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
              Text(r.name, style: context.text.titleSmall),
              Text('${r.rating} out of 5 · ${ago(r.createdAt)}', style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
              if (r.comment.isNotEmpty) Text(r.comment),
            ]);
          });
}
