import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../auth/app_user.dart';
import '../consultants/data/consultant.dart';
import '../posts/post.dart' show messageClock;

/// `vaasal-consultant-enquiries/{id}`: one conversation between a customer and a consultant.
class Enquiry {
  Enquiry(this.id, Map<String, dynamic> d)
      : consultantId = d['consultantId'] as String? ?? '',
        consultantUid = d['consultantCreatedBy'] as String? ?? '',
        consultantName = d['consultantName'] as String? ?? '',
        customerUid = d['customerUid'] as String? ?? '',
        customerName = d['customerName'] as String? ?? '',
        status = d['status'] as String? ?? 'Pending',
        lastMessage = d['lastMessage'] as String? ?? '',
        updatedAt = (d['timestamp'] as num?)?.toInt() ?? 0,
        unreadFor = [...?(d['unreadForUids'] as List?)?.whereType<String>()],
        messages = [for (final m in (d['messages'] as List? ?? const []).whereType<Map<String, dynamic>>()) Message(m)];

  final String id, consultantId, consultantUid, consultantName, customerUid, customerName, status, lastMessage;
  final int updatedAt;
  final List<String> unreadFor;
  final List<Message> messages;

  bool isCustomer(String? uid) => customerUid == uid;
  bool unread(String? uid) => unreadFor.contains(uid);
  bool get open => status != 'Confirmed' && status != 'Rejected';
  String otherName(String? uid) =>
      isCustomer(uid) ? (consultantName.isEmpty ? 'Consultant' : consultantName) : (customerName.isEmpty ? 'Customer' : customerName);
}

class Message {
  Message(Map<String, dynamic> d)
      : id = d['id'] as String? ?? '',
        sender = d['sender'] as String? ?? '',
        senderName = d['senderName'] as String? ?? '',
        text = d['text'] as String? ?? '',
        clockText = d['timestamp'] as String? ?? '';
  final String id, senderName, text, clockText;

  /// buyer (the customer), seller (the consultant) or system.
  final String sender;

  /// The id holds the moment of sending: msg-1735550000000-123.
  int? get sentAt => switch (id.split('-')) { [_, final ms, ...] when ms.length == 13 => int.tryParse(ms), _ => null };
}

Stream<List<Enquiry>> _mine(Ref ref, String field) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(const []);
  return ref
      .watch(firestoreProvider)
      .collection('vaasal-consultant-enquiries')
      .where(field, isEqualTo: uid)
      .snapshots()
      .map((s) => [for (final d in s.docs) Enquiry(d.id, d.data())]);
}

final sentEnquiriesProvider = StreamProvider<List<Enquiry>>((ref) => _mine(ref, 'customerUid'));
final receivedEnquiriesProvider = StreamProvider<List<Enquiry>>((ref) => _mine(ref, 'consultantCreatedBy'));

/// Every enquiry, newest first. The web creates a thread before anything is said; those are left out.
final enquiriesProvider = Provider<AsyncValue<List<Enquiry>>>((ref) {
  final sent = ref.watch(sentEnquiriesProvider), received = ref.watch(receivedEnquiriesProvider);
  for (final side in [sent, received]) {
    if (side.hasValue) continue;
    return side.hasError ? AsyncError(side.error!, side.stackTrace!) : const AsyncLoading();
  }
  final all = {for (final e in [...sent.requireValue, ...received.requireValue]) if (e.messages.isNotEmpty) e.id: e};
  return AsyncData(all.values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)));
});

final enquiryProvider = StreamProvider.autoDispose.family<Enquiry?, String>((ref, id) => ref
    .watch(firestoreProvider)
    .doc('vaasal-consultant-enquiries/$id')
    .snapshots()
    .map((s) => s.exists ? Enquiry(s.id, s.data()!) : null));

final enquiryRepositoryProvider = Provider((ref) => EnquiryRepository(ref.watch(firestoreProvider)));

class EnquiryRepository {
  EnquiryRepository(this._db);
  final FirebaseFirestore _db;
  CollectionReference<Map<String, dynamic>> get _enquiries => _db.collection('vaasal-consultant-enquiries');

  /// Adds one message. The web rewrites the whole list, which drops a message when both people send
  /// at once; adding to it does not.
  Future<void> send(AppUser me, Enquiry chat, String text) {
    final other = chat.isCustomer(me.uid) ? chat.consultantUid : chat.customerUid;
    return _enquiries.doc(chat.id).update({
      'messages': FieldValue.arrayUnion([_message(me, chat.isCustomer(me.uid) ? 'buyer' : 'seller', text)]),
      'lastMessage': text,
      'timestamp': nowMs(),
      'unreadForUids': [if (other.isNotEmpty) other],
    });
  }

  /// This person's conversation with a consultant, if they have one. There is one per pair.
  Future<Enquiry?> find(String uid, String consultantId) async {
    final rows = await _enquiries.where('customerUid', isEqualTo: uid).where('consultantId', isEqualTo: consultantId).get();
    final found = [for (final d in rows.docs) Enquiry(d.id, d.data())]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return found.firstOrNull;
  }

  /// The first message to a consultant starts the conversation. The web picks one of 90,000 ids and
  /// can overwrite someone else's thread; these ids do not repeat.
  Future<String> start(AppUser me, Consultant to, String text) async {
    final doc = _enquiries.doc('ENQ-${_enquiries.doc().id}');
    await doc.set({
      'id': doc.id,
      'consultantId': to.id,
      'consultantName': to.name.isEmpty ? to.title : to.name,
      'consultantRole': to.role,
      'consultantCreatedBy': to.ownerUid,
      'customerUid': me.uid,
      'customerName': me.displayName,
      'projectName': 'General Enquiry',
      'consultationDate': '',
      'consultationTime': '',
      'notes': '',
      'status': 'Pending',
      'timestamp': nowMs(),
      'date': messageClock(DateTime.now()),
      'lastMessage': text,
      'unreadForUids': [if (to.ownerUid.isNotEmpty) to.ownerUid],
      'messages': [_message(me, 'buyer', text)],
    });
    return doc.id;
  }

  Future<void> markRead(String uid, Enquiry chat) => _enquiries.doc(chat.id).update({'unreadForUids': FieldValue.arrayRemove([uid])});

  /// The customer's decision, told to the consultant inside the conversation.
  Future<void> decide(Enquiry chat, String status, String note) => _enquiries.doc(chat.id).update({
        'status': status,
        'messages': FieldValue.arrayUnion([
          {'id': 'system-${nowMs()}', 'sender': 'system', 'senderName': 'System', 'text': note, 'timestamp': messageClock(DateTime.now())},
        ]),
        'lastMessage': note,
        'timestamp': nowMs(),
        'unreadForUids': [if (chat.consultantUid.isNotEmpty) chat.consultantUid],
      });

  Map<String, String> _message(AppUser me, String sender, String text) => {
        'id': 'msg-${nowMs()}-${Random().nextInt(1000)}',
        'sender': sender,
        'senderName': me.displayName,
        'text': text,
        'timestamp': messageClock(DateTime.now()),
      };
}
