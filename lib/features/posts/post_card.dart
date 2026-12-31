import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/picture.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../consultants/data/consultant.dart';
import '../consultants/data/consultant_repository.dart';
import '../consultants/ui/follow_button.dart';
import '../marketplace/data/market.dart';
import '../marketplace/ui/ask_shop.dart';
import '../marketplace/ui/market_widgets.dart';
import 'comments.dart';
import 'post.dart';

String counted(int n, String one, [String? many]) => '${grouped(n)} ${n == 1 ? one : many ?? '${one}s'}';

/// Who a post is by, and where their page is.
typedef Author = ({String name, String picture, bool verified, String? path});

Author authorOf(Post post, Consultant? consultant) => switch (post.source) {
      PostSource.vaasal => (name: 'Vaasal', picture: '', verified: true, path: null),
      PostSource.shop => (
          name: post.authorName,
          picture: post.authorPicture,
          verified: false,
          path: post.authorId.isEmpty ? null : '/shop/${post.authorId}'
        ),
      PostSource.consultant => (
          name: consultant?.title ?? 'Consultant',
          picture: consultant?.avatar ?? '',
          verified: consultant?.verified ?? false,
          path: '/consultant/${post.authorId}'
        ),
    };

/// A post, edge to edge: who, picture, actions, words. With [open] the whole text shows and comments
/// are on the page already.
class PostCard extends ConsumerWidget {
  const PostCard(this.post, {super.key, this.open = false});
  final Post post;
  final bool open;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(uidProvider);
    final consultant = post.source == PostSource.consultant ? ref.watch(consultantProvider(post.authorId)).value : null;
    final author = authorOf(post, consultant), product = post.product;
    final own = post.authorId == uid || (consultant?.isOwn(uid) ?? false);
    final counts = post.source == PostSource.vaasal ? ref.watch(vaasalCountsProvider(post.id)).value : null;
    final Liked liked = ref.watch(likesProvider.select((l) => l[post.path])) ??
        (on: counts?.liked ?? post.likedBy.contains(uid), count: counts?.likes ?? post.likes);
    final comments = counts?.comments ?? post.comments.length, latest = post.comments.lastOrNull;
    final muted = context.text.bodySmall?.copyWith(color: context.tones.muted);

    void like(bool on) => guard(context, () => ref.read(likesProvider.notifier).set(post, liked, on: on));
    void talk() => showComments(context, post.path);
    void visit() => author.path == null ? null : context.push(author.path!);
    final canLike = uid != null && (post.source != PostSource.vaasal || counts != null);

    return Material(
      color: context.colors.surfaceContainerLowest,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
          child: Row(children: [
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: author.path == null ? null : visit,
                child: Row(children: [
                  StoryRing(
                      width: 2,
                      fresh: post.source != PostSource.shop,
                      child: post.source == PostSource.vaasal ? const BrandMark(size: 34) : MarketAvatar(author.picture, author.name, radius: 17)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      NameWithTick(author.name, verified: author.verified),
                      Text([if (post.pinned) 'Pinned', if (post.label.isNotEmpty) post.label, if (post.createdAt > 0) ago(post.createdAt)].join(' · '),
                          style: muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ]),
                  ),
                ]),
              ),
            ),
            if (consultant != null && !own) FollowButton(consultant.id, quiet: true),
          ]),
        ),
        // Without a picture, the words are the post.
        if (post.images.isEmpty && post.caption.isNotEmpty)
          Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: Caption('', post.caption, open: open, large: true))
        else if (post.images.isNotEmpty)
          DoubleTapLike(
            onLike: canLike ? () => like(true) : null,
            child: PictureCarousel(post.images,
                label: 'Photo by ${author.name}',
                aspect: post.source == PostSource.consultant ? 4 / 5 : 1,
                onTap: open ? (i) => openPictures(context, post.images, label: 'Photo by ${author.name}', start: i) : null),
          ),
        if (product != null) _ProductStrip(post, product, own: own),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
          child: Row(children: [
            HeartButton(liked: liked.on, onPressed: canLike ? () => like(!liked.on) : null),
            if (post.takesComments) IconButton(tooltip: 'Comments', icon: const Icon(Icons.mode_comment_outlined, size: 25), onPressed: talk),
            Builder(
              builder: (button) => IconButton(
                tooltip: 'Share',
                icon: const Icon(Icons.send_outlined, size: 25),
                onPressed: () {
                  final box = button.findRenderObject() as RenderBox;
                  guard(
                      context,
                      () => SharePlus.instance.share(ShareParams(
                          text: '${author.name} on Vaasal${post.caption.isEmpty ? '' : ':\n${post.caption}'}',
                          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size)));
                },
              ),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 5, children: [
            if (liked.count > 0)
              AnimatedSwitcher(
                  duration: Motion.quick, child: Text(counted(liked.count, 'like'), key: ValueKey(liked.count), style: context.text.titleSmall)),
            if (post.images.isNotEmpty && post.caption.isNotEmpty) Caption(author.name, post.caption, open: open),
            if (post.projectId.isNotEmpty)
              ActionChip(
                  avatar: const Icon(Icons.apartment_outlined, size: 18),
                  label: Text(post.projectName.isEmpty ? 'See the project' : post.projectName, overflow: TextOverflow.ellipsis),
                  onPressed: () => context.push('/consultant/${post.authorId}/project/${post.projectId}')),
            if (!open && comments > 0)
              InkWell(
                onTap: talk,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(comments == 1 ? 'View 1 comment' : 'View all ${grouped(comments)} comments', style: muted),
                ),
              ),
            if (!open && latest != null)
              Text.rich(
                  TextSpan(children: [TextSpan(text: '${latest.author} ', style: context.text.titleSmall), TextSpan(text: latest.text)]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
          ]),
        ),
      ]),
    );
  }
}

/// The author's name running into the text, cut short until tapped.
class Caption extends StatefulWidget {
  const Caption(this.author, this.text, {super.key, this.open = false, this.large = false});
  final String author, text;
  final bool open, large;
  @override
  State<Caption> createState() => _CaptionState();
}

class _CaptionState extends State<Caption> {
  late bool _open = widget.open;

  @override
  Widget build(BuildContext context) {
    final span = TextSpan(
        style: widget.large ? context.text.bodyLarge : context.text.bodyMedium,
        children: [if (widget.author.isNotEmpty) TextSpan(text: '${widget.author} ', style: context.text.titleSmall), TextSpan(text: widget.text)]);
    final lines = widget.large ? 6 : 2;
    return AnimatedSize(
      duration: Motion.off(context) ? Duration.zero : Motion.normal,
      curve: Motion.curve,
      alignment: Alignment.topLeft,
      child: LayoutBuilder(builder: (context, box) {
        final measure = TextPainter(
            text: span, maxLines: lines, textDirection: Directionality.of(context), textScaler: MediaQuery.textScalerOf(context))
          ..layout(maxWidth: box.maxWidth);
        final long = measure.didExceedMaxLines;
        measure.dispose();
        if (_open || !long) return Text.rich(span);
        return InkWell(
          onTap: () => setState(() => _open = true),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(span, maxLines: lines, overflow: TextOverflow.ellipsis),
            Text('more', style: context.text.bodyMedium?.copyWith(color: context.tones.muted)),
          ]),
        );
      }),
    );
  }
}

class _ProductStrip extends StatelessWidget {
  const _ProductStrip(this.post, this.product, {required this.own});
  final Post post;
  final PostProduct product;
  final bool own;

  @override
  Widget build(BuildContext context) {
    final about = Product.fromPost(product, shopId: post.authorId, shopName: post.authorName);
    return Material(
      color: context.colors.primary.withValues(alpha: .09),
      child: InkWell(
        onTap: () => context.push('/product/${Uri.encodeComponent(product.id)}'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                Text(product.name, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                PriceLine(about),
              ]),
            ),
            if (!own) AskShopButton(about, label: 'Ask shop'),
          ]),
        ),
      ),
    );
  }
}

/// A name with a tick for people and shops Vaasal has checked.
class NameWithTick extends StatelessWidget {
  const NameWithTick(this.name, {super.key, required this.verified, this.style, this.maxLines = 1});
  final String name;
  final bool verified;
  final TextStyle? style;
  final int maxLines;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(child: Text(name, style: style ?? context.text.titleSmall, maxLines: maxLines, overflow: TextOverflow.ellipsis)),
        if (verified)
          Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(Icons.verified, size: (style?.fontSize ?? 14) + 2, color: context.colors.primary, semanticLabel: 'Verified')),
      ]);
}
