import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../auth/app_user.dart';
import '../../auth/auth_repository.dart';
import '../../posts/post.dart';
import 'consultant.dart';

CollectionReference<Map<String, dynamic>> _all(FirebaseFirestore db) => db.collection('vaasal-consultant');

/// Everyone listed, read once and kept until refreshed. Search needs the whole list, and it changes
/// too rarely to be worth a live listener.
final consultantsProvider = FutureProvider<List<Consultant>>((ref) async {
  final uid = ref.watch(uidProvider);
  if (uid == null) return const [];
  final rows = await _all(ref.watch(firestoreProvider)).get();
  final list = [for (final d in rows.docs) Consultant(d.id, d.data())].where((c) => c.listed).toList();
  int rank(Consultant c) => c.isOwn(uid) ? 0 : c.verified ? 1 : 2;
  return list..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : a.title.toLowerCase().compareTo(b.title.toLowerCase()));
});

final consultantProvider = Provider.family<AsyncValue<Consultant?>, String>(
    (ref, id) => ref.watch(consultantsProvider).whenData((l) => l.where((c) => c.id == id).firstOrNull));

/// Counted by the server: the follower documents hold people's contact details and are not needed.
final followerCountProvider = FutureProvider.autoDispose.family<int, String>((ref, id) async =>
    (await _all(ref.warm().watch(firestoreProvider)).doc(id).collection('followers').count().get()).count ?? 0);

final postCountProvider = FutureProvider.autoDispose.family<int, String>((ref, id) async =>
    (await _all(ref.warm().watch(firestoreProvider)).doc(id).collection('posts').count().get()).count ?? 0);

final followedProvider = Provider<Set<String>>((ref) =>
    ref.watch(appUserProvider.select((u) => (u.value?.followedConsultants ?? const []).join('\n'))).split('\n').where((s) => s.isNotEmpty).toSet());

final projectsProvider = FutureProvider.autoDispose.family<List<Project>, String>((ref, id) async {
  final rows = await _all(ref.warm().watch(firestoreProvider)).doc(id).collection('projects').get();
  final list = [for (final d in rows.docs) Project(d.id, d.data())].where((p) => p.shown).toList();
  return list..sort((a, b) => a.featured != b.featured ? (a.featured ? -1 : 1) : b.createdAt.compareTo(a.createdAt));
});

String postsPath(String consultantId) => 'vaasal-consultant/$consultantId/posts';

/// Posts carry their pictures inside the document, so they are read a page at a time.
final consultantPostsProvider = FutureProvider.autoDispose.family<List<Post>, ({String id, int limit})>((ref, q) async {
  final rows = await ref.warm().watch(firestoreProvider).collection(postsPath(q.id)).orderBy('timestamp', descending: true).limit(q.limit).get();
  return [for (final d in rows.docs) Post(d.reference.path, d.data())];
});

/// Null when reviews can't be read. The web's security rules have no entry for them yet and refuse;
/// everything about reviews stays hidden until they do.
final reviewsProvider = FutureProvider.autoDispose.family<List<Review>?, String>((ref, id) async {
  try {
    final rows =
        await _all(ref.warm().watch(firestoreProvider)).doc(id).collection('reviews').orderBy('createdAt', descending: true).limit(50).get();
    return [for (final d in rows.docs) Review(d.data())];
  } on FirebaseException catch (e) {
    if (e.code == 'permission-denied') return null;
    rethrow;
  }
});

final consultantRepositoryProvider = Provider((ref) => ConsultantRepository(ref.watch(firestoreProvider)));

class ConsultantRepository {
  ConsultantRepository(this._db);
  final FirebaseFirestore _db;

  /// The three places the web keeps a follow, changed together. Unlike the web this leaves out the
  /// follower's email and phone.
  Future<void> follow(AppUser me, String consultantId, {required bool on}) {
    final consultant = _all(_db).doc(consultantId), follower = consultant.collection('followers').doc(me.uid);
    final now = DateTime.now();
    final batch = _db.batch()
      ..update(_db.doc('vaasal-users/${me.uid}'),
          {'followedConsultants': on ? FieldValue.arrayUnion([consultantId]) : FieldValue.arrayRemove([consultantId])})
      ..update(consultant, {'followersCount': FieldValue.increment(on ? 1 : -1)});
    if (on) {
      batch.set(follower, {
        'userid': me.uid,
        'name': me.displayName,
        'date': '${now.day}/${now.month}/${now.year}',
        'time': '${now.hour}:${'${now.minute}'.padLeft(2, '0')}',
      });
    } else {
      batch.delete(follower);
    }
    return batch.commit();
  }

  /// One review per person; writing again replaces it.
  Future<void> review(AppUser me, String consultantId, int stars, String comment) =>
      _all(_db).doc(consultantId).collection('reviews').doc(me.uid).set({
        'id': me.uid,
        'reviewerId': me.uid,
        'reviewerName': me.displayName,
        'reviewerPhotoUrl': me.photoUrl,
        'rating': stars,
        'comment': comment,
        'createdAt': nowMs(),
      });
}
