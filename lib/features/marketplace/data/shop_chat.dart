import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../auth/app_user.dart';
import '../../chats/enquiry.dart' show Message;
import '../../posts/post.dart' show messageClock;
import 'market.dart';

/// `vaasal-enquiries/{id}_sent` and `{id}_received`: the customer's and the shop's own copy of one
/// conversation about a product. Each side reads its own.
class ShopChat {
  ShopChat(this.docId, this.data)
      : id = data['id'] as String? ?? docId.split('_').first,
        received = data['type'] == 'received',
        productName = '${data['productName'] ?? ''}',
        price = data['productPrice'] is num ? data['productPrice'] as num : 0,
        shopName = '${data['supplier'] ?? ''}',
        customerName = '${data['customerName'] ?? ''}',
        image = '${data['image'] ?? ''}',
        shopId = '${data['businessid'] ?? ''}',
        customerUid = '${data['customerUid'] ?? ''}',
        productId = '${data['productId'] ?? ''}',
        status = '${data['status'] ?? 'Pending'}',
        lastMessage = '${data['lastMessage'] ?? ''}',
        unread = data['unreadCount'] is num ? (data['unreadCount'] as num).toInt() : 0,
        messages = [for (final m in (data['messages'] as List? ?? const []).whereType<Map<String, dynamic>>()) Message(m)];
  final String docId;
  final Map<String, dynamic> data;
  final String id, productName, shopName, customerName, image, shopId, customerUid, productId, status, lastMessage;

  /// True on the shop's copy.
  final bool received;
  final num price;
  final int unread;
  final List<Message> messages;

  int get updatedAt => data['updatedAt'] is num ? (data['updatedAt'] as num).toInt() : messages.lastOrNull?.sentAt ?? 0;
  String get otherName => received ? (customerName.isEmpty ? 'Customer' : customerName) : (shopName.isEmpty ? 'Shop' : shopName);
  bool mine(String? uid) => uid != null && (received ? shopId : customerUid) == uid;
}

/// This person's shop conversations, as a customer and as a shop, newest first. The web starts one
/// before anything is said; those are left out.
final shopChatsProvider = StreamProvider<List<ShopChat>>((ref) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(const []);
  return ref
      .watch(firestoreProvider)
      .collection('vaasal-enquiries')
      .where(Filter.or(Filter.and(Filter('customerUid', isEqualTo: uid), Filter('type', isEqualTo: 'sent')),
          Filter.and(Filter('businessid', isEqualTo: uid), Filter('type', isEqualTo: 'received'))))
      .snapshots()
      .map((s) => [for (final d in s.docs) ShopChat(d.id, d.data())].where((c) => c.mine(uid) && c.messages.isNotEmpty).toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)));
});

final shopChatProvider = StreamProvider.autoDispose.family<ShopChat?, String>((ref, docId) => ref
    .watch(firestoreProvider)
    .doc('vaasal-enquiries/$docId')
    .snapshots()
    .map((s) => s.exists ? ShopChat(s.id, s.data()!) : null));

final shopChatRepositoryProvider = Provider((ref) => ShopChatRepository(ref.watch(firestoreProvider)));

class ShopChatRepository {
  ShopChatRepository(this._db);
  final FirebaseFirestore _db;
  DocumentReference<Map<String, dynamic>> _doc(String id, {required bool received}) =>
      _db.doc('vaasal-enquiries/${id}_${received ? 'received' : 'sent'}');

  /// The conversation this person already has about a product.
  Future<ShopChat?> find(String uid, String productId) async {
    final rows = await _db.collection('vaasal-enquiries').where('customerUid', isEqualTo: uid).where('productId', isEqualTo: productId).get();
    final found = [for (final d in rows.docs) ShopChat(d.id, d.data())].where((c) => !c.received).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return found.firstOrNull;
  }

  /// Starts a conversation with its first message, in both copies at once. The web picks one of
  /// 90,000 ids and can overwrite someone else's; these don't repeat.
  Future<String> start(AppUser me, Product about, String text) async {
    final id = 'ENQ-${_db.collection('vaasal-enquiries').doc().id}';
    final both = {
      'id': id,
      'productId': about.id,
      'productName': about.name,
      'productPrice': about.price,
      'supplier': about.shopName,
      'customerName': me.displayName,
      'image': about.image,
      'date': _clock(),
      'lastMessage': text,
      'messages': [_message(me.displayName, 'buyer', text)],
      'businessid': about.shopId,
      'customerUid': me.uid,
      'updatedAt': nowMs(),
    };
    final sent = _doc(id, received: false);
    await (_db.batch()
          ..set(sent, {...both, 'type': 'sent', 'status': 'Pending', 'unreadCount': 0})
          ..set(_doc(id, received: true), {...both, 'type': 'received', 'status': 'New', 'unreadCount': 1}))
        .commit();
    return sent.id;
  }

  Future<void> send(AppUser me, ShopChat chat, String text) async {
    final message = _message(chat.received ? chat.shopName : me.displayName, chat.received ? 'seller' : 'buyer', text);
    final change = {
      'messages': FieldValue.arrayUnion([message]),
      'lastMessage': text,
      'date': _clock(),
      'updatedAt': nowMs(),
      if (chat.received) 'status': 'Responded',
    };
    final theirs = _doc(chat.id, received: !chat.received), batch = _db.batch();
    batch.update(_db.doc('vaasal-enquiries/${chat.docId}'), change);
    // The web makes the shop's copy only with the first message.
    if ((await theirs.get()).exists) {
      batch.update(theirs, {...change, 'unreadCount': FieldValue.increment(1)});
    } else {
      batch.set(theirs, {
        ...chat.data,
        ...change,
        'messages': [...?(chat.data['messages'] as List?), message],
        'type': chat.received ? 'sent' : 'received',
        'status': chat.received ? 'Responded' : 'New',
        'unreadCount': 1,
      });
    }
    return batch.commit();
  }

  Future<void> markRead(ShopChat chat) => _db.doc('vaasal-enquiries/${chat.docId}').update({'unreadCount': 0});

  Map<String, String> _message(String name, String sender, String text) =>
      {'id': 'msg-${nowMs()}-${Random().nextInt(1000)}', 'sender': sender, 'senderName': name, 'text': text, 'timestamp': _clock()};

  /// "02:05 pm", as this part of the web writes it.
  String _clock() => messageClock(DateTime.now()).toLowerCase();
}
