import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/picture.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/auth_repository.dart';
import '../home/data/feed.dart';
import 'post.dart';

/// Comments in a sheet over whatever is on screen.
Future<void> showComments(BuildContext context, String path) => showModalBottomSheet<void>(
      useRootNavigator: true, context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: .7,
          minChildSize: .4,
          maxChildSize: .95,
          builder: (_, scroll) => Column(children: [
            Text('Comments', style: context.text.titleMedium),
            const Divider(height: 18),
            Expanded(child: CommentsPanel(path, scroll: scroll)),
          ]),
        ),
      ),
    );

/// The conversation under a post, and the box to join it. [header] scrolls above it.
class CommentsPanel extends ConsumerStatefulWidget {
  const CommentsPanel(this.path, {super.key, this.scroll, this.header});
  final String path;
  final ScrollController? scroll;
  final Widget? header;
  @override
  ConsumerState<CommentsPanel> createState() => _CommentsPanelState();
}

class _CommentsPanelState extends ConsumerState<CommentsPanel> {
  final _text = TextEditingController(), _focus = FocusNode();
  late final _scroll = widget.scroll ?? ScrollController();
  Comment? _replyTo;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    if (widget.scroll == null) _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim(), me = ref.read(appUserProvider).value, to = _replyTo, path = widget.path;
    if (text.isEmpty || _busy || me == null) return;
    setState(() => _busy = true);
    final repo = ref.read(postRepositoryProvider);
    final sent = await guard(context, () => to == null ? repo.comment(path, me, text) : repo.reply(path, me, to.id, text));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (sent) _replyTo = null;
    });
    if (!sent) return;
    _text.clear();
    _focus.unfocus();
    if (path.startsWith('vaasal-posts/')) ref.invalidate(vaasalCountsProvider(path.split('/').last));
    if (to != null) return;
    // A new comment goes last: bring it into view once it is there.
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (mounted && _scroll.hasClients) {
      await _scroll.animateTo(_scroll.position.maxScrollExtent, duration: Motion.normal, curve: Motion.curve);
    }
  }

  @override
  Widget build(BuildContext context) {
    // The feed behind shows the same comments.
    if (widget.path.startsWith('vaasal-consultant/')) {
      ref.listen(postProvider(widget.path), (_, next) {
        if (next.value case final post?) ref.read(feedProvider.notifier).put(post);
      });
    }
    final value = ref.watch(commentsProvider(widget.path)), me = ref.watch(appUserProvider).value;
    final list = value.value ?? const <Comment>[];
    return Column(children: [
      Expanded(
        child: ListView(controller: _scroll, padding: const EdgeInsets.only(bottom: 16), children: [
          ?widget.header,
          if (value.hasError)
            Padding(padding: const EdgeInsets.all(16), child: Text(errorText(value.error!)))
          else if (value.hasValue && list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
              child: Column(spacing: 4, children: [
                Text('No comments yet', style: context.text.titleLarge),
                Text('Start the conversation.', style: TextStyle(color: context.tones.muted)),
              ]),
            ),
          for (final (i, c) in list.indexed)
            Appear(
              key: ValueKey(c.id),
              index: i,
              child: Column(children: [
                _CommentRow(c, onReply: () {
                  setState(() => _replyTo = c);
                  _focus.requestFocus();
                }),
                for (final r in c.replies) Padding(padding: const EdgeInsets.only(left: 44), child: _CommentRow(r)),
              ]),
            ),
        ]),
      ),
      const Divider(),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
          child: Column(children: [
            if (_replyTo case final to?)
              Row(children: [
                Expanded(child: Text('Replying to ${to.author}', style: context.text.bodySmall, overflow: TextOverflow.ellipsis)),
                IconButton(tooltip: 'Cancel reply', icon: const Icon(Icons.close, size: 20), onPressed: () => setState(() => _replyTo = null)),
              ]),
            Row(children: [
              Avatar(me?.photoUrl ?? '', me?.displayName ?? '', radius: 18),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                    controller: _text,
                    focusNode: _focus,
                    minLines: 1,
                    maxLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: pillInput(context, _replyTo == null ? 'Add a comment' : 'Write a reply')),
              ),
              IconButton(
                  tooltip: 'Send', icon: Icon(Icons.arrow_circle_up, size: 32, color: context.colors.primary), onPressed: _busy ? null : _send),
            ]),
          ]),
        ),
      ),
    ]);
  }
}

class _CommentRow extends StatelessWidget {
  const _CommentRow(this.comment, {this.onReply});
  final Comment comment;
  final VoidCallback? onReply;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Avatar(comment.photo, comment.author, radius: 17),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(comment.author, style: context.text.titleSmall),
                if (comment.createdAt case final at?) Text(ago(at), style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
              ]),
              Text(comment.text),
              if (onReply != null)
                TextButton(
                    style: TextButton.styleFrom(
                        padding: EdgeInsets.zero, alignment: Alignment.centerLeft, foregroundColor: context.tones.muted, minimumSize: const Size(48, 40)),
                    onPressed: onReply,
                    child: const Text('Reply')),
            ]),
          ),
        ]),
      );
}
