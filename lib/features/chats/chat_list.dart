import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../marketplace/data/shop_chat.dart';
import '../plan_ai/data/sharing.dart';
import 'enquiry.dart';

/// A line on the Chats tab, whichever part of the app the conversation belongs to.
class ChatEntry {
  const ChatEntry({required this.title, required this.about, required this.at, required this.unread, required this.path, this.icon, this.picture = ''});
  final String title;
  final String about;
  final int at;
  final bool unread;
  final String path;

  /// For conversations about a thing rather than with one person.
  final IconData? icon;

  /// The product a shop conversation is about.
  final String picture;
}

final _planChatsProvider = Provider<AsyncValue<List<ChatEntry>>>((ref) {
  final uid = ref.watch(uidProvider);
  return ref.watch(allPlansProvider).whenData((plans) {
    final entries = <ChatEntry>[];
    for (final plan in plans) {
      // Only plans that are or were shared, so nothing is loaded for someone's private ones.
      if (!plan.shared && plan.root.groupId == null) continue;
      final messages = ref.watch(planPreviewProvider(plan.groupId)).value ?? const [];
      final last = messages.firstOrNull;
      if (last == null && !plan.shared) continue;
      entries.add(ChatEntry(
        title: plan.latest.title,
        about: switch (last) {
          null => 'No messages yet',
          PlanMessage(fromApp: true) => last.text,
          _ => '${last.senderUid == uid ? 'You' : last.senderName}: ${last.text}',
        },
        at: last?.at ?? plan.latest.savedAt,
        unread: messages.any((m) => m.unread(uid)),
        path: '/plan-chat/${Uri.encodeComponent(plan.latest.id)}',
        icon: Icons.architecture,
      ));
    }
    return entries;
  });
});

/// Every conversation, newest first.
final chatsProvider = Provider<AsyncValue<List<ChatEntry>>>((ref) {
  final uid = ref.watch(uidProvider);
  final enquiries = ref.watch(enquiriesProvider).whenData((all) => [
        for (final e in all)
          ChatEntry(
            title: e.otherName(uid),
            about: '${e.isCustomer(uid) ? '' : 'Customer · '}${e.lastMessage}',
            at: e.updatedAt,
            unread: e.unread(uid),
            path: '/chat/${e.id}',
          ),
      ]);
  final plans = ref.watch(_planChatsProvider);
  for (final side in [enquiries, plans]) {
    if (side.hasValue) continue;
    return side.hasError ? AsyncError(side.error!, side.stackTrace!) : const AsyncLoading();
  }
  final shops = ref.watch(shopChatsProvider);
  if (!shops.hasValue && !shops.hasError) return const AsyncLoading();
  return AsyncData([
    ...enquiries.requireValue,
    ...plans.requireValue,
    for (final c in shops.value ?? const <ShopChat>[])
      ChatEntry(
          title: c.otherName,
          about: '${c.productName} · ${c.lastMessage}',
          at: c.updatedAt,
          unread: c.unread > 0,
          path: '/shop-chat/${c.docId}',
          icon: Icons.storefront_outlined,
          picture: c.image),
  ]..sort((a, b) => b.at.compareTo(a.at)));
});

final unreadChatsProvider = Provider<int>((ref) => ref.watch(chatsProvider).value?.where((c) => c.unread).length ?? 0);

void refreshChats(WidgetRef ref) {
  refreshPlans(ref);
  ref
    ..invalidate(shopChatsProvider)
    ..invalidate(sentEnquiriesProvider)
    ..invalidate(receivedEnquiriesProvider);
}
