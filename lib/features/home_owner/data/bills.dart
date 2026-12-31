import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format.dart';
import '../../../core/providers.dart';
import '../../../core/recurrence.dart';
import 'property.dart';

const billCategories = ['Electricity', 'Water', 'Maintenance', 'Property Tax', 'Gas', 'Internet', 'Other'];
const consumerNumberCategories = {'Electricity', 'Water', 'Gas'};

/// A repeating bill is created this many days before it is due.
const billLeadDays = 7;

/// `vaasal-bills/{id}`
class Bill {
  const Bill(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;

  String get ownerUid => data['userId'] as String? ?? '';
  String? get propertyId => data['propertyId'] as String?;
  String? get propertyTitle => data['propertyTitle'] as String?;
  String? get unitId => data['unitId'] as String?;
  String get title => data['title'] as String? ?? 'Bill';
  String get category => data['category'] as String? ?? 'Other';
  num get amount => data['amount'] as num? ?? 0;
  String get dueDate => data['dueDate'] as String? ?? '';
  String? get paidDate => data['paidDate'] as String?;
  String? get notes => data['notes'] as String?;
  String? get consumerNumber => data['consumerNumber'] as String?;
  String? get attachmentUrl => data['attachmentUrl'] as String?;
  String? get attachmentName => data['attachmentName'] as String?;
  Recurrence? get recurrence => Recurrence.tryParse(data['recurrence']);
  bool get isPaid => data['status'] == 'Paid';

  /// Worked out from the date: a stored "Pending" goes stale the day after it is due.
  bool get isOverdue => !isPaid && dueDate.isNotEmpty && dueDate.compareTo(isoDate(today())) < 0;
}

int _byDue(Bill a, Bill b) => a.dueDate.compareTo(b.dueDate);

/// Every bill on the user's own properties.
final billsProvider = StreamProvider<List<Bill>>((ref) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(const []);
  final query = ref.watch(firestoreProvider).collection('vaasal-bills').where('userId', isEqualTo: uid);
  return watchLive(query, Bill.new).map((l) => l..sort(_byDue));
});

/// Bills of one property. Both fields are filtered because the rules prove an owner's access from
/// one and a collaborator's from the other.
final propertyBillsProvider =
    StreamProvider.autoDispose.family<List<Bill>, ({String ownerUid, String propertyId})>((ref, key) {
  final query = ref.warm().watch(firestoreProvider)
      .collection('vaasal-bills')
      .where('propertyId', isEqualTo: key.propertyId)
      .where('userId', isEqualTo: key.ownerUid);
  return watchLive(query, Bill.new).map((l) => l..sort(_byDue));
});

final billRepositoryProvider = Provider<BillRepository>((ref) => BillRepository(ref.watch(firestoreProvider)));

class BillRepository {
  BillRepository(this._db);
  final FirebaseFirestore _db;
  CollectionReference<Map<String, dynamic>> get _bills => _db.collection('vaasal-bills');

  Future<String> add(Map<String, dynamic> data) async {
    final ref = await _bills.add(withoutNulls({
      ...data,
      if (data['recurrence'] != null) 'isSeriesHead': true,
      'createdAt': nowMs(),
    }));
    return ref.id;
  }

  /// Null values remove the field.
  Future<void> update(Bill bill, Map<String, dynamic> data) {
    final repeats = data['recurrence'] != null;
    return _bills.doc(bill.id).update({
      for (final MapEntry(:key, :value) in data.entries) key: value ?? FieldValue.delete(),
      if (data.containsKey('recurrence')) 'isSeriesHead': repeats && bill.data['nextBillId'] == null,
      'updatedAt': nowMs(),
    });
  }

  Future<void> markPaid(Bill bill) =>
      _bills.doc(bill.id).update({'status': 'Paid', 'paidDate': isoDate(today()), 'updatedAt': nowMs()});

  Future<void> markUnpaid(Bill bill) =>
      _bills.doc(bill.id).update({'status': 'Pending', 'paidDate': FieldValue.delete(), 'updatedAt': nowMs()});

  Future<void> delete(Bill bill) => _bills.doc(bill.id).update({'isDeleted': true, 'updatedAt': nowMs()});

  /// Creates repeating bills that are due soon. There is no server scheduler, so the owner's device
  /// does it. New bills get a fixed id (`<head>_next`), and the transaction stops a second device
  /// from creating or overwriting the same one.
  Future<int> ensureUpcoming(String uid) async {
    final heads = await _bills.where('userId', isEqualTo: uid).where('isSeriesHead', isEqualTo: true).get();
    final horizon = horizonIso(billLeadDays);
    var created = 0;
    for (final doc in heads.docs) {
      try {
        var head = Bill(doc.id, doc.data());
        if (head.data['isDeleted'] == true || head.recurrence == null) {
          await doc.reference.update({'isSeriesHead': false, 'updatedAt': nowMs()});
          continue;
        }
        for (var i = 0; i < maxCatchUp; i++) {
          final due = head.recurrence!.next(head.dueDate);
          if (due == null) {
            await _bills.doc(head.id).update({'isSeriesHead': false, 'updatedAt': nowMs()});
            break;
          }
          if (due.compareTo(horizon) > 0) break;
          final next = await _append(head, due);
          if (next == null) break;
          head = next;
          created++;
        }
      } catch (e) {
        debugPrint('Could not extend repeating bill ${doc.id}: $e');
      }
    }
    return created;
  }

  Future<Bill?> _append(Bill head, String due) {
    final headRef = _bills.doc(head.id), nextRef = _bills.doc('${head.id}_next');
    const copied = ['userId', 'propertyId', 'propertyTitle', 'unitId', 'title', 'category', 'consumerNumber', 'amount', 'notes', 'recurrence'];
    return _db.runTransaction((tx) async {
      // Reading the head is allowed by the rules; reading a next bill that doesn't exist is not.
      final current = (await tx.get(headRef)).data();
      if (current == null || current['isSeriesHead'] != true) return null;
      final data = {
        for (final key in copied) key: ?current[key],
        'dueDate': due,
        'status': 'Pending',
        'isSeriesHead': true,
        'createdAt': nowMs(),
      };
      tx
        ..set(nextRef, data)
        ..update(headRef, {'isSeriesHead': false, 'nextBillId': nextRef.id, 'updatedAt': nowMs()});
      return Bill(nextRef.id, data);
    });
  }
}
