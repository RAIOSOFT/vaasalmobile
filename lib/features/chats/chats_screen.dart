import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/picture.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/auth_repository.dart';
import '../consultants/data/consultant_repository.dart';
import '../marketplace/ui/market_widgets.dart';
import '../plan_ai/ui/sharing_widgets.dart';
import 'chat_list.dart';
import 'chat_widgets.dart';
import 'enquiry.dart';

/// Every conversation in one list. Project chats will join it here.
class ChatsScreen extends ConsumerWidget {
  const ChatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: AppBar(title: const Text('Chats')),
        body: AsyncView(
          value: ref.watch(chatsProvider),
          onRetry: () => refreshChats(ref),
          builder: (chats) => chats.isEmpty
              ? EmptyState(
                  icon: Icons.chat_bubble_outline,
                  title: 'No conversations yet',
                  body: 'Message a consultant or a shop, or share a saved plan, and the conversation stays here.',
                  action: 'Find a consultant',
                  onAction: () => context.go('/explore'))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: chats.length,
                  itemBuilder: (_, i) => Appear(key: ValueKey(chats[i].path), index: i, child: _ChatRow(chats[i]))),
        ),
      );
}

class _ChatRow extends StatelessWidget {
  const _ChatRow(this.chat);
  final ChatEntry chat;

  @override
  Widget build(BuildContext context) {
    final muted = context.text.bodySmall?.copyWith(color: context.tones.muted);
    return InkWell(
      onTap: () => context.push(chat.path),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        child: Row(spacing: 14, children: [
          StoryRing(
            width: 2,
            fresh: chat.unread,
            child: isPicture(chat.picture)
                ? MarketAvatar(chat.picture, chat.title, radius: 25)
                : chat.icon == null
                    ? Avatar('', chat.title, radius: 25)
                    : CircleAvatar(
                        radius: 25,
                        backgroundColor: context.colors.primary.withValues(alpha: .14),
                        foregroundColor: context.colors.primary,
                        child: Icon(chat.icon)),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              Text(chat.title, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(chat.about,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: chat.unread ? muted?.copyWith(color: context.colors.onSurface, fontWeight: FontWeight.w700) : muted),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, spacing: 6, children: [
            Text(ago(chat.at), style: context.text.labelSmall?.copyWith(color: chat.unread ? context.colors.primary : context.tones.muted)),
            if (chat.unread) Badge(smallSize: 10, backgroundColor: context.colors.primary, child: Semantics(label: 'Unread')),
          ]),
        ]),
      ),
    );
  }
}

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.id});
  final String id;
  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    ref.listenManual(enquiryProvider(widget.id), fireImmediately: true, (_, next) {
      final chat = next.value, uid = ref.read(uidProvider);
      if (chat == null || uid == null || !chat.unread(uid)) return;
      // Reading works without this; the next opening tries again.
      ref.read(enquiryRepositoryProvider).markRead(uid, chat).catchError((Object e) => debugPrint('Mark read failed: $e'));
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send(Enquiry chat) async {
    final text = _text.text.trim(), me = ref.read(appUserProvider).value;
    if (text.isEmpty || me == null) return;
    _text.clear();
    final sent = await guard(context, () => ref.read(enquiryRepositoryProvider).send(me, chat, text));
    if (!sent && mounted && _text.text.isEmpty) _text.text = text;
  }

  Future<void> _decide(Enquiry chat, String status) async {
    final hire = status == 'Confirmed', me = ref.read(appUserProvider).value, name = chat.otherName(me?.uid);
    if (me == null) return;
    final sure = await confirm(context,
        title: hire ? 'Confirm $name?' : 'Decline $name?',
        body: hire ? 'They are told you want to work with them. You can keep chatting.' : 'They are told you are not going ahead. You can still chat.',
        action: hire ? 'Confirm' : 'Decline',
        cancel: 'Not now');
    if (!sure || !mounted) return;
    final done = await guard(
        context,
        () => ref.read(enquiryRepositoryProvider).decide(
            chat, status, hire ? '${me.displayName} confirmed the consultation.' : '${me.displayName} is not going ahead.'));
    if (done && mounted) await _review(chat);
  }

  Future<void> _review(Enquiry chat) async {
    if (ref.read(reviewsProvider(chat.consultantId)).value == null) return;
    await FormSheet.show<void>(context, _ReviewForm(chat));
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(uidProvider), value = ref.watch(enquiryProvider(widget.id));
    final chat = value.value;
    if (chat == null || (uid != chat.customerUid && uid != chat.consultantUid)) {
      return Scaffold(
        appBar: AppBar(),
        body: AsyncView(
            value: value,
            onRetry: () => ref.invalidate(enquiryProvider(widget.id)),
            builder: (_) => const EmptyState(
                icon: Icons.chat_bubble_outline, title: 'Conversation not found', body: 'It may have been deleted.')),
      );
    }
    final customer = chat.isCustomer(uid);
    final canReview = customer && ref.watch(reviewsProvider(chat.consultantId)).value != null;
    final messages = chat.messages.reversed.toList();
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(chat.otherName(uid), maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleMedium),
          Text(
              switch (chat.status) {
                'Confirmed' => 'Confirmed',
                'Rejected' => 'Not going ahead',
                _ => customer ? 'Your enquiry' : 'Customer enquiry',
              },
              style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
        ]),
        actions: [
          if (customer)
            PopupMenuButton<VoidCallback>(
              tooltip: 'Conversation options',
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                PopupMenuItem(value: () => context.push('/consultant/${chat.consultantId}'), child: const Text('View profile')),
                PopupMenuItem(
                    value: () => sharePlanWith(context, ref, uid: chat.consultantUid, name: chat.otherName(uid)),
                    child: const Text('Share a saved plan')),
                if (chat.open) ...[
                  PopupMenuItem(value: () => _decide(chat, 'Confirmed'), child: const Text('Confirm consultant')),
                  PopupMenuItem(value: () => _decide(chat, 'Rejected'), child: const Text('Decline')),
                ] else if (canReview)
                  PopupMenuItem(value: () => _review(chat), child: const Text('Write a review')),
              ],
            ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: ListView.builder(
            reverse: true,
            padding: const EdgeInsets.all(16),
            itemCount: messages.length,
            itemBuilder: (_, i) => _Bubble(messages[i], mine: messages[i].sender == (customer ? 'buyer' : 'seller')),
          ),
        ),
        MessageBar(controller: _text, onSend: () => _send(chat)),
      ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.message, {required this.mine});
  final Message message;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    if (message.sender == 'system') return ChatNote(message.text);
    final at = message.sentAt;
    return ChatBubble(mine: mine, sentAt: at, time: at == null ? message.clockText : sentTime(at), children: [Text(message.text)]);
  }
}

class _ReviewForm extends ConsumerStatefulWidget {
  const _ReviewForm(this.chat);
  final Enquiry chat;
  @override
  ConsumerState<_ReviewForm> createState() => _ReviewFormState();
}

class _ReviewFormState extends ConsumerState<_ReviewForm> {
  final _comment = TextEditingController();
  int _stars = 0;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_stars == 0) throw const AppError('Choose from 1 to 5 stars.');
    final id = widget.chat.consultantId;
    await ref.read(consultantRepositoryProvider).review(ref.read(appUserProvider).value!, id, _stars, _comment.text.trim());
    ref.invalidate(reviewsProvider(id));
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Review ${widget.chat.consultantName}',
        saveLabel: 'Post review',
        onSave: _save,
        children: [
          Row(children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                  tooltip: i == 1 ? '1 star' : '$i stars',
                  isSelected: i <= _stars,
                  iconSize: 32,
                  color: context.colors.secondary,
                  icon: Icon(i <= _stars ? Icons.star : Icons.star_border),
                  onPressed: () => setState(() => _stars = i)),
          ]),
          AppField('Comment', _comment, lines: 4),
        ],
      );
}
