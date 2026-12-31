import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format.dart';
import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../../chats/chat_widgets.dart';
import '../data/shop_chat.dart';
import 'market_widgets.dart';

/// One conversation about a product, from either side.
class ShopChatScreen extends ConsumerStatefulWidget {
  const ShopChatScreen({super.key, required this.id});
  final String id;
  @override
  ConsumerState<ShopChatScreen> createState() => _ShopChatScreenState();
}

class _ShopChatScreenState extends ConsumerState<ShopChatScreen> {
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    ref.listenManual(shopChatProvider(widget.id), fireImmediately: true, (_, next) {
      final chat = next.value;
      if (chat == null || chat.unread == 0 || !chat.mine(ref.read(uidProvider))) return;
      // Reading works without this; the next opening tries again.
      ref.read(shopChatRepositoryProvider).markRead(chat).catchError((Object e) => debugPrint('Mark read failed: $e'));
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send(ShopChat chat) async {
    final text = _text.text.trim(), me = ref.read(appUserProvider).value;
    if (text.isEmpty || me == null) return;
    _text.clear();
    final sent = await guard(context, () => ref.read(shopChatRepositoryProvider).send(me, chat, text));
    if (!sent && mounted && _text.text.isEmpty) _text.text = text;
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(shopChatProvider(widget.id)), chat = value.value;
    if (chat == null || !chat.mine(ref.watch(uidProvider))) {
      return Scaffold(
        appBar: AppBar(),
        body: AsyncView(
            value: value,
            onRetry: () => ref.invalidate(shopChatProvider(widget.id)),
            builder: (_) => const EmptyState(
                icon: Icons.chat_bubble_outline, title: 'Conversation not found', body: 'It may have been deleted.')),
      );
    }
    final messages = chat.messages.reversed.toList(), general = chat.productId.startsWith('shop-');
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: chat.received || chat.shopId.isEmpty ? null : () => context.push('/shop/${chat.shopId}'),
          child: Text(chat.otherName, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
      body: Column(children: [
        Material(
          color: context.colors.surfaceContainerLowest,
          child: InkWell(
            onTap: general ? null : () => context.push('/product/${Uri.encodeComponent(chat.productId)}'),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 10),
              child: Row(spacing: 12, children: [
                ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox.square(dimension: 48, child: ProductPicture(chat.image, chat.productName, width: 200))),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(chat.productName, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                    if (chat.price > 0) Text(money(chat.price), style: context.text.bodySmall),
                  ]),
                ),
                if (!general) const Icon(Icons.chevron_right),
              ]),
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            reverse: true,
            padding: const EdgeInsets.all(16),
            itemCount: messages.length,
            itemBuilder: (_, i) {
              final m = messages[i], at = m.sentAt;
              return ChatBubble(
                  key: ValueKey(m.id),
                  mine: m.sender == (chat.received ? 'seller' : 'buyer'),
                  sentAt: at,
                  time: at == null ? m.clockText : sentTime(at),
                  children: [Text(m.text)]);
            },
          ),
        ),
        MessageBar(controller: _text, onSend: () => _send(chat)),
      ]),
    );
  }
}
