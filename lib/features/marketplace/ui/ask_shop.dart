import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../../chats/first_message.dart';
import '../data/market.dart';
import '../data/shop_chat.dart';
import 'market_widgets.dart';

const shopQuestions = ['Is this in stock?', 'Please send me a quote.', 'Do you deliver to my area?'];

/// Opens the conversation about a product, or asks for its first message. Hidden on one's own products.
class AskShopButton extends ConsumerStatefulWidget {
  const AskShopButton(this.product, {super.key, required this.label, this.wide = false});
  final Product product;
  final String label;
  final bool wide;
  @override
  ConsumerState<AskShopButton> createState() => _AskShopButtonState();
}

class _AskShopButtonState extends ConsumerState<AskShopButton> {
  bool _busy = false;

  Future<void> _open() async {
    final me = ref.read(appUserProvider).value, repo = ref.read(shopChatRepositoryProvider), product = widget.product;
    if (me == null || _busy) return;
    setState(() => _busy = true);
    ShopChat? chat;
    final looked = await guard(context, () async => chat = await repo.find(me.uid, product.id));
    if (!mounted) return;
    setState(() => _busy = false);
    if (!looked) return;
    var id = chat?.docId;
    if (chat == null || chat!.messages.isEmpty) {
      id = null;
      await FormSheet.show<void>(
        context,
        FirstMessage(
          product.shopName.isEmpty ? 'the shop' : product.shopName,
          (text) async {
            if (chat case final empty?) {
              await repo.send(me, empty, text);
              id = empty.docId;
            } else {
              id = await repo.start(me, product, text);
            }
          },
          hint: 'How much you need, where, and by when',
          ideas: shopQuestions,
          about: Row(spacing: 12, children: [
            ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox.square(dimension: 52, child: ProductPicture(product.image, product.name, width: 200))),
            Expanded(child: Text(product.name, style: context.text.titleSmall)),
          ]),
        ),
      );
    }
    if (id != null && mounted) await context.push('/shop-chat/$id');
  }

  @override
  Widget build(BuildContext context) {
    final shop = widget.product.shopId;
    if (shop.isEmpty || shop == ref.watch(uidProvider)) return const SizedBox.shrink();
    return widget.wide
        ? BusyButton(label: widget.label, busy: _busy, onPressed: _open)
        : TextButton(onPressed: _busy ? null : _open, child: Text(widget.label));
  }
}
