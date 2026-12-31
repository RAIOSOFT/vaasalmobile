import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format.dart';
import '../../../core/providers.dart';
import '../../auth/app_user.dart';
import 'bills.dart';
import 'property.dart';

const jobStatuses = ['Open', 'In Progress', 'Completed'];
const incomeCategories = ['Client payment', 'Rent', 'Advance', 'Refund', 'Sale', 'Other'];
const jobPageSize = 40;

enum JobKind {
  job('Job'),
  expense('Expense'),
  income('Income');

  const JobKind(this.label);
  final String label;
}

/// `vaasal-jobs/{id}`
class Job {
  const Job(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;

  String get ownerUid => data['userId'] as String? ?? '';
  String get propertyId => data['propertyId'] as String? ?? '';
  String? get propertyTitle => data['propertyTitle'] as String?;
  String? get unitId => data['unitId'] as String?;
  String get title => data['title'] as String? ?? 'Job';
  JobKind get kind => JobKind.values.asNameMap()[data['kind']] ?? JobKind.job;
  String get status => data['status'] as String? ?? 'Open';
  String get preview => data['lastEntryPreview'] as String? ?? 'No entries yet';
  int get activeAt => ((data['lastEntryAt'] ?? data['createdAt']) as num?)?.toInt() ?? 0;
  num get materials => data['totalMaterialCost'] as num? ?? 0;
  num get paid => data['totalPaymentAmount'] as num? ?? 0;
  num get received => data['totalIncomeAmount'] as num? ?? 0;
  bool get isArchived => data['isArchived'] == true;
}

/// `vaasal-jobs/{jobId}/entries/{id}` — one message, or one material / payment / income / expense record.
class JobEntry {
  const JobEntry(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;

  String get type => data['type'] as String? ?? 'text';
  String get text => data['text'] as String? ?? '';
  String get authorUid => (data['createdBy'] as Map?)?['uid'] as String? ?? '';
  String get authorName => (data['createdBy'] as Map?)?['name'] as String? ?? '';
  int get createdAt => (data['createdAt'] as num?)?.toInt() ?? 0;

  /// The record under the entry's own type. A text entry keeps a plain string there, so it has none.
  Map<String, dynamic> get details => data[type] is Map ? (data[type] as Map).cast<String, dynamic>() : const {};
  List<Map<String, dynamic>> get attachments {
    final many = data['attachments'] as List?;
    final list = many != null && many.isNotEmpty ? many : [?data['attachment']];
    return [for (final a in list) if (a is Map) a.cast<String, dynamic>()];
  }
}

/// How an entry moves the job's running totals.
Map<String, num> entryTotals(Map<String, dynamic> entry) {
  num of(String key, String field) => ((entry[key] as Map?)?[field] as num?) ?? 0;
  final files = JobEntry('', entry).attachments;
  final bytes = files.fold<num>(0, (total, a) => total + (a['size'] as num? ?? 0));
  return {
    ...switch (entry['type']) {
      'material' => {'totalMaterialCost': of('material', 'cost')},
      'payment' when (entry['payment'] as Map?)?['direction'] == 'received' => {'totalIncomeAmount': of('payment', 'amount')},
      'payment' => {'totalPaymentAmount': of('payment', 'amount')},
      'expense' => {'totalPaymentAmount': of('expense', 'amount')},
      'income' => {'totalIncomeAmount': of('income', 'amount')},
      _ => const <String, num>{},
    },
    'totalAttachmentBytes': bytes,
  }..removeWhere((_, v) => v == 0);
}

String entryPreview(Map<String, dynamic> e) {
  Map<dynamic, dynamic> of(String key) => e[key] as Map? ?? const {};
  String rupees(String key) => '₹${grouped(of(key)['amount'] as num? ?? 0)}';
  return switch (e['type']) {
    'photo' => '📷 Photo',
    'video' => '🎥 Video',
    'file' => '📄 ${of('attachment')['name'] ?? 'File'}',
    'material' => '🧱 ${of('material')['name'] ?? 'Material'}',
    'expense' => '🧾 ${rupees('expense')} ${of('expense')['title'] ?? 'expense'}',
    'payment' when of('payment')['direction'] == 'received' => '📥 ${rupees('payment')} received',
    'payment' => '💰 ${rupees('payment')} payment',
    'income' => '📥 ${rupees('income')} received${of('income')['category'] == null ? '' : ' · ${of('income')['category']}'}',
    _ => (e['text'] as String? ?? '').characters80,
  };
}

extension on String {
  String get characters80 => length <= 80 ? this : String.fromCharCodes(runes.take(80));
}

typedef JobScope = ({String ownerUid, String propertyId});

final jobsProvider = StreamProvider.autoDispose.family<List<Job>, JobScope>((ref, key) {
  final query = ref.warm().watch(firestoreProvider)
      .collection('vaasal-jobs')
      .where('propertyId', isEqualTo: key.propertyId)
      .where('userId', isEqualTo: key.ownerUid);
  return watchLive(query, Job.new).map((l) => l..sort((a, b) => b.activeAt.compareTo(a.activeAt)));
});

/// Every job on the user's own properties, for the home screen.
final myJobsProvider = StreamProvider.autoDispose<List<Job>>((ref) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(const []);
  final query = ref.warm().watch(firestoreProvider).collection('vaasal-jobs').where('userId', isEqualTo: uid);
  return watchLive(query, Job.new).map((l) => l..sort((a, b) => b.activeAt.compareTo(a.activeAt)));
});

final jobProvider = StreamProvider.autoDispose.family<Job?, String>((ref, id) => ref.warm().watch(firestoreProvider)
    .doc('vaasal-jobs/$id')
    .snapshots()
    .map((s) => s.exists ? Job(id, s.data()!) : null));

/// Newest entries first, live. [limit] grows as the reader scrolls back.
final jobEntriesProvider =
    StreamProvider.autoDispose.family<List<JobEntry>, ({String jobId, int limit})>((ref, key) => ref.warm().watch(firestoreProvider)
        .collection('vaasal-jobs/${key.jobId}/entries')
        .orderBy('createdAt', descending: true)
        .limit(key.limit)
        .snapshots()
        .map((s) => [for (final d in s.docs) JobEntry(d.id, d.data())]));

final jobRepositoryProvider =
    Provider<JobRepository>((ref) => JobRepository(ref.watch(firestoreProvider), ref.watch(billRepositoryProvider)));

class JobRepository {
  JobRepository(this._db, this._bills);
  final FirebaseFirestore _db;
  final BillRepository _bills;

  DocumentReference<Map<String, dynamic>> _job(String id) => _db.doc('vaasal-jobs/$id');

  Future<String> add(Place place, String title, JobKind kind) async {
    final ref = await _db.collection('vaasal-jobs').add(withoutNulls({
          'userId': place.property.ownerUid,
          'propertyId': place.property.id,
          'propertyTitle': place.property.title,
          'unitId': place.unitId,
          'title': title,
          'kind': kind.name,
          'status': 'Open',
          'createdAt': nowMs(),
        }));
    return ref.id;
  }

  Future<void> update(String id, Map<String, dynamic> data) => _job(id).update({...data, 'updatedAt': nowMs()});

  /// Saves the entry and the job's preview and totals together, so they can't disagree.
  Future<void> addEntry(AppUser author, String jobId, Map<String, dynamic> entry) {
    final now = nowMs();
    final data = withoutNulls({
      ...entry,
      'createdBy': {'uid': author.uid, 'name': author.displayName},
      'createdAt': now,
    });
    final batch = _db.batch()
      ..set(_job(jobId).collection('entries').doc(), data)
      ..update(_job(jobId), {
        'lastEntryPreview': entryPreview(data),
        'lastEntryAt': now,
        'updatedAt': now,
        for (final MapEntry(:key, :value) in entryTotals(data).entries) key: FieldValue.increment(value),
      });
    return batch.commit();
  }

  /// An expense is also a bill, so it shows in the property's bills.
  Future<void> addExpense(AppUser author, Job job,
      {required String title, required String category, required num amount, required DateTime date,
      required bool paid, String? notes, List<Map<String, dynamic>> attachments = const []}) async {
    final iso = isoDate(date), status = paid ? 'Paid' : 'Pending', file = attachments.firstOrNull;
    final billId = await _bills.add({
      'userId': job.ownerUid, 'propertyId': job.propertyId, 'propertyTitle': job.propertyTitle, 'unitId': job.unitId,
      'title': title, 'category': category, 'amount': amount, 'dueDate': iso, 'paidDate': paid ? iso : null,
      'status': status, 'notes': notes, 'jobId': job.id, 'jobTitle': job.title,
      'attachmentUrl': file?['url'], 'attachmentName': file?['name'], 'attachmentStoragePath': file?['storagePath'],
    });
    await addEntry(author, job.id, {
      'type': 'expense',
      'expense': {'billId': billId, 'title': title, 'category': category, 'amount': amount, 'date': iso, 'status': status, 'notes': notes},
      if (attachments.isNotEmpty) ...{'attachment': file, 'attachments': attachments},
    });
  }

  Future<void> deleteEntry(String jobId, JobEntry entry) {
    final batch = _db.batch()
      ..delete(_job(jobId).collection('entries').doc(entry.id))
      ..update(_job(jobId), {
        'updatedAt': nowMs(),
        for (final MapEntry(:key, :value) in entryTotals(entry.data).entries) key: FieldValue.increment(-value),
      });
    return batch.commit();
  }
}
