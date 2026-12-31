import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/format.dart';
import '../../../core/providers.dart';
import '../../../core/recurrence.dart';
import '../../auth/app_user.dart';
import 'property.dart';

const rentLeadDays = 5;
const rentPageSize = 10;
const rentPaymentModes = ['UPI', 'Bank transfer', 'Cash', 'Cheque', 'Other'];
const _open = ['requested', 'not_received', 'paid'];

enum RentStatus {
  requested('Awaiting payment'),
  paid('Paid, to confirm'),
  received('Received'),
  notReceived('Not received'),
  declined('Declined'),
  cancelled('Cancelled');

  const RentStatus(this.label);
  final String label;
  String get stored => this == notReceived ? 'not_received' : name;
  static RentStatus parse(Object? v) => values.firstWhere((s) => s.stored == v, orElse: () => requested);
}

/// `vaasal-rent-requests/{id}`
class RentRequest {
  const RentRequest(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;

  RentStatus get status => RentStatus.parse(data['status']);
  String get requesterUid => data['requesterUid'] as String? ?? '';
  String get requesterName => data['requesterName'] as String? ?? 'Landlord';
  String get payerUid => data['payerUid'] as String? ?? '';
  String get payerName => data['payerName'] as String? ?? 'Tenant';
  String get propertyId => data['propertyId'] as String? ?? '';
  String get propertyTitle => data['propertyTitle'] as String? ?? '';
  String? get unitId => data['unitId'] as String?;
  String? get unitLabel => data['unitLabel'] as String?;
  String get title => data['title'] as String? ?? 'Rent';
  num get amount => data['amount'] as num? ?? 0;
  String get dueDate => data['dueDate'] as String? ?? '';
  String? get note => data['note'] as String?;
  int get createdAt => (data['createdAt'] as num?)?.toInt() ?? 0;
  int get updatedAt => (data['updatedAt'] as num?)?.toInt() ?? createdAt;
  Recurrence? get recurrence => Recurrence.tryParse(data['recurrence']);
  bool get repeats => recurrence != null && data['isSeriesHead'] == true;
  String get place => [?unitLabel, propertyTitle].join(', ');
  bool get unpaid => status == RentStatus.requested || status == RentStatus.notReceived;
  List<Map<String, dynamic>> get history =>
      [for (final h in data['history'] as List? ?? const []) if (h is Map) h.cast<String, dynamic>()];
}

class PaymentDetails {
  const PaymentDetails({required this.date, required this.mode, this.reference, this.note});
  final DateTime date;
  final String mode;
  final String? reference;
  final String? note;
  Map<String, dynamic> toMap() => withoutNulls({'paidDate': isoDate(date), 'paymentMode': mode, 'paymentRef': reference});
}

String rentTitle(DateTime due, Frequency? frequency) => frequency == Frequency.weekly
    ? 'Rent — week of ${DateFormat('d MMM').format(due)}'
    : 'Rent — ${month(due)}';

StreamProvider<List<RentRequest>> _openFor(String field) => StreamProvider<List<RentRequest>>((ref) {
      final uid = ref.watch(uidProvider);
      if (uid == null) return Stream.value(const []);
      return ref
          .watch(firestoreProvider)
          .collection('vaasal-rent-requests')
          .where(field, isEqualTo: uid)
          .where('status', whereIn: _open)
          .snapshots()
          .map((s) => [for (final d in s.docs) RentRequest(d.id, d.data())]
            ..sort((a, b) => a.dueDate.compareTo(b.dueDate)));
    });

/// Rent the user owes, and rent owed to them, that isn't finished yet.
final rentToPayProvider = _openFor('payerUid');
final rentToCollectProvider = _openFor('requesterUid');

typedef RentScope = ({bool asTenant, String? propertyId, String? unitId});

class RentPage {
  const RentPage(this.items, this.cursor, this.hasMore);
  final List<RentRequest> items;
  final DocumentSnapshot<Map<String, dynamic>>? cursor;
  final bool hasMore;
}

/// Rent history, 10 at a time. Reloads whenever an open request changes.
final rentHistoryProvider =
    AsyncNotifierProvider.autoDispose.family<RentHistory, RentPage, RentScope>(RentHistory.new);

class RentHistory extends AsyncNotifier<RentPage> {
  RentHistory(this.scope);
  final RentScope scope;

  @override
  Future<RentPage> build() {
    ref.warm().watch(scope.asTenant ? rentToPayProvider : rentToCollectProvider);
    return _load(null, const []);
  }

  bool _loadingMore = false;

  Future<void> loadMore() async {
    final page = state.value;
    if (page == null || !page.hasMore || _loadingMore) return;
    _loadingMore = true;
    try {
      final next = await _load(page.cursor, page.items);
      if (ref.mounted) state = AsyncData(next);
    } finally {
      _loadingMore = false;
    }
  }

  Future<RentPage> _load(DocumentSnapshot<Map<String, dynamic>>? after, List<RentRequest> before) async {
    final uid = ref.read(uidProvider);
    if (uid == null) return const RentPage([], null, false);
    var query = ref
        .read(firestoreProvider)
        .collection('vaasal-rent-requests')
        .where(scope.asTenant ? 'payerUid' : 'requesterUid', isEqualTo: uid);
    if (scope.propertyId != null) {
      query = query.where('propertyId', isEqualTo: scope.propertyId);
      query = scope.unitId == null ? query.where('unitId', isNull: true) : query.where('unitId', isEqualTo: scope.unitId);
    }
    query = query.orderBy('createdAt', descending: true).limit(rentPageSize);
    final snap = await (after == null ? query : query.startAfterDocument(after)).get();
    return RentPage([...before, for (final d in snap.docs) RentRequest(d.id, d.data())],
        snap.docs.lastOrNull ?? after, snap.docs.length == rentPageSize);
  }
}

final rentRepositoryProvider = Provider<RentRepository>((ref) => RentRepository(ref.watch(firestoreProvider)));

/// Each side may only make its own changes; firestore.rules checks the exact fields, so every write
/// here touches only what its step allows.
class RentRepository {
  RentRepository(this._db);
  final FirebaseFirestore _db;
  CollectionReference<Map<String, dynamic>> get _requests => _db.collection('vaasal-rent-requests');

  Future<RentRequest> create(AppUser landlord, Place place,
      {required num amount, required DateTime due, Frequency? repeat, DateTime? until, String? note}) async {
    final ref = _requests.doc();
    final tenant = place.tenant;
    final now = nowMs();
    final data = {
      ...withoutNulls({
        'requesterUid': landlord.uid,
        'requesterName': landlord.displayName,
        'requesterUsername': landlord.username,
        'payerUid': tenant?.userId ?? '',
        'payerName': tenant?.name ?? 'Tenant',
        'payerUsername': tenant?.username,
        'propertyId': place.property.id,
        'propertyTitle': place.property.title,
        'unitLabel': place.unit?.label,
        'title': rentTitle(due, repeat),
        'amount': amount,
        'dueDate': isoDate(due),
        'note': note,
        'status': 'requested',
        if (repeat != null) ...{
          'recurrence': Recurrence.from(repeat, due, until: until).toMap(),
          'seriesId': ref.id,
          'isSeriesHead': true,
        },
        'createdAt': now,
        'updatedAt': now,
      }),
      // Always present: "the property's own rent" is queried as unitId == null.
      'unitId': place.unitId,
    };
    await ref.set(data);
    return RentRequest(ref.id, data);
  }

  Future<void> _change(RentRequest r, RentStatus to, String byUid, String byName,
      {Map<String, dynamic> fields = const {}, PaymentDetails? payment, String? note}) {
    final now = nowMs();
    return _requests.doc(r.id).update({
      ...fields,
      'status': to.stored,
      'updatedAt': now,
      'history': FieldValue.arrayUnion([
        withoutNulls({'action': to.stored, 'byUid': byUid, 'byName': byName, 'at': now, ...?payment?.toMap(), 'note': note}),
      ]),
    });
  }

  Future<void> markPaid(RentRequest r, PaymentDetails p) => _change(r, RentStatus.paid, r.payerUid, r.payerName,
      fields: {...p.toMap(), 'paidAt': nowMs(), 'payerNote': ?p.note}, payment: p, note: p.note);

  Future<void> decline(RentRequest r, String? note) => _change(r, RentStatus.declined, r.payerUid, r.payerName,
      fields: {'payerNote': ?note}, note: note);

  Future<void> confirmReceived(RentRequest r) =>
      _change(r, RentStatus.received, r.requesterUid, r.requesterName, fields: {'receivedAt': nowMs()});

  Future<void> markNotReceived(RentRequest r, String? note) => _change(
      r, RentStatus.notReceived, r.requesterUid, r.requesterName, fields: {'receivedNote': ?note}, note: note);

  /// The landlord records money already handed over.
  Future<void> recordReceived(RentRequest r, PaymentDetails p) => _change(
      r, RentStatus.received, r.requesterUid, r.requesterName,
      fields: {...p.toMap(), 'receivedAt': nowMs(), 'receivedNote': ?p.note}, payment: p, note: p.note);

  Future<void> cancel(RentRequest r) => _change(r, RentStatus.cancelled, r.requesterUid, r.requesterName);

  Future<void> stopRepeating(RentRequest r) => _requests
      .doc(r.id)
      .update({'isSeriesHead': false, 'recurrence': FieldValue.delete(), 'updatedAt': nowMs()});

  /// Creates repeating rent that is due soon, from the landlord's device.
  Future<int> ensureUpcoming(String uid) async {
    final heads = await _requests.where('requesterUid', isEqualTo: uid).where('isSeriesHead', isEqualTo: true).get();
    final horizon = horizonIso(rentLeadDays);
    var created = 0;
    for (final doc in heads.docs) {
      try {
        var head = RentRequest(doc.id, doc.data());
        final ended = {RentStatus.cancelled, RentStatus.declined}.contains(head.status);
        if (ended || head.recurrence == null) {
          await doc.reference.update({'isSeriesHead': false, 'updatedAt': nowMs()});
          continue;
        }
        for (var i = 0; i < maxCatchUp; i++) {
          final due = head.recurrence!.next(head.dueDate);
          if (due == null) {
            await _requests.doc(head.id).update({'isSeriesHead': false, 'updatedAt': nowMs()});
            break;
          }
          if (due.compareTo(horizon) > 0) break;
          final next = await _append(head, due);
          if (next == null) break;
          head = next;
          created++;
        }
      } catch (e) {
        debugPrint('Could not extend repeating rent ${doc.id}: $e');
      }
    }
    return created;
  }

  Future<RentRequest?> _append(RentRequest head, String due) {
    final headRef = _requests.doc(head.id), nextRef = _requests.doc('${head.id}_next');
    const copied = [
      'requesterUid', 'requesterName', 'requesterUsername', 'payerUid', 'payerName', 'payerUsername',
      'propertyId', 'propertyTitle', 'unitLabel', 'amount', 'note', 'recurrence',
    ];
    return _db.runTransaction((tx) async {
      final current = (await tx.get(headRef)).data();
      if (current == null || current['isSeriesHead'] != true) return null;
      final now = nowMs();
      final data = {
        for (final key in copied) key: ?current[key],
        'unitId': current['unitId'],
        'title': rentTitle(parseIsoDate(due)!, head.recurrence!.frequency),
        'dueDate': due,
        'status': 'requested',
        'seriesId': current['seriesId'] ?? head.id,
        'isSeriesHead': true,
        'createdAt': now,
        'updatedAt': now,
      };
      tx
        ..set(nextRef, data)
        ..update(headRef, {'isSeriesHead': false, 'nextRequestId': nextRef.id, 'updatedAt': now});
      return RentRequest(nextRef.id, data);
    });
  }

  /// Once a tenant is linked to a Vaasal account, hands them the rent recorded before that.
  Future<void> handOverToTenant(String landlordUid, Place place, Tenant tenant) async {
    if (!tenant.isLinked || tenant.userId == landlordUid) return;
    var query = _requests
        .where('requesterUid', isEqualTo: landlordUid)
        .where('propertyId', isEqualTo: place.property.id);
    query = place.unitId == null ? query.where('unitId', isNull: true) : query.where('unitId', isEqualTo: place.unitId);
    final snap = await query.where('payerUid', isEqualTo: '').limit(300).get();
    if (snap.docs.isEmpty) return;
    final batch = _db.batch();
    for (final d in snap.docs) {
      batch.update(d.reference, {
        'payerUid': tenant.userId, 'payerName': tenant.name, 'payerUsername': tenant.username, 'updatedAt': nowMs(),
      });
    }
    await batch.commit();
  }
}
