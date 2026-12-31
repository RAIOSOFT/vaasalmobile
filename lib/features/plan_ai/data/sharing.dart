import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/widgets.dart' show AppError;
import '../../auth/app_user.dart';
import 'plan.dart';
import 'plan_repository.dart';

/// "asha.nair@…" reads as "Asha Nair" until the person's own name is known.
String nameFromEmail(String email) => email
    .split('@')
    .first
    .split(RegExp(r'[._]+'))
    .where((s) => s.isNotEmpty)
    .map((s) => s[0].toUpperCase() + s.substring(1))
    .join(' ');

/// A plan with all its versions, and who it is shared with.
class SharedPlan {
  SharedPlan(this.versions, {SavedPlan? access}) : access = access ?? _rootOf(versions);

  /// Latest first.
  final List<SavedPlan> versions;

  /// The copy that says who has access and how many tokens the group has. Each invited person holds
  /// a copy of the plan that goes out of date, so for them this is the owner's, once loaded.
  final SavedPlan access;

  static SavedPlan _rootOf(List<SavedPlan> versions) => versions.firstWhere((v) => v.id == v.rootId, orElse: () => versions.last);

  SavedPlan get latest => versions.first;
  SavedPlan get root => _rootOf(versions);
  String get rootId => latest.rootId;
  String get groupId => root.groupId ?? root.id;
  String get ownerUid => root.ownerUid;
  Set<String> get members => access.accepted;
  Set<String> get waiting => access.invited.difference(access.accepted);
  bool get shared => access.invited.isNotEmpty || access.accepted.isNotEmpty;
  int get tokens => access.groupTokens;

  PlanGroup group([SavedPlan? version]) => PlanGroup(
      id: groupId,
      rootId: root.id,
      planId: (version ?? latest).id,
      ownerUid: ownerUid,
      title: latest.title,
      versionIds: [for (final v in versions) v.id],
      emails: access.invited);
}

/// The copies other people shared with this person, answered or not.
final _copiesProvider = StreamProvider<List<SavedPlan>>((ref) {
  final uid = ref.watch(uidProvider), email = ref.watch(emailProvider);
  // People who sign in by phone have no email to be invited by.
  if (uid == null || email == null || email.isEmpty) return Stream.value(const []);
  return ref
      .watch(firestoreProvider)
      .collection('vaasal-savedplans/$email/savedplans')
      .snapshots()
      .map((s) => [for (final d in s.docs) SavedPlan(d.id, d.data())].where((p) => p.ownerUid != uid).toList());
});

AsyncValue<List<SharedPlan>> _received(Ref ref, {required bool accepted}) {
  final email = ref.watch(emailProvider);
  return ref.watch(_copiesProvider).whenData((copies) => [
        for (final versions in groupVersions(copies))
          if (versions.any((v) => v.accepted.contains(email)) == accepted && versions.any((v) => v.invited.contains(email)))
            SharedPlan(versions),
      ]);
}

/// Plans of other people this person has joined, and those they are invited to.
final sharedWithMeProvider = Provider<AsyncValue<List<SharedPlan>>>((ref) => _received(ref, accepted: true));
final planInvitesProvider = Provider<AsyncValue<List<SharedPlan>>>((ref) => _received(ref, accepted: false));

/// This person's own plans and those shared with them.
final allPlansProvider = Provider<AsyncValue<List<SharedPlan>>>((ref) {
  final mine = ref.watch(savedPlansProvider), others = ref.watch(sharedWithMeProvider);
  if (!mine.hasValue) return mine.hasError ? AsyncError(mine.error!, mine.stackTrace!) : const AsyncLoading();
  if (!others.hasValue && !others.hasError) return const AsyncLoading();
  // Not being able to read shared plans doesn't hide someone's own.
  return AsyncData([for (final v in groupVersions(mine.requireValue)) SharedPlan(v), ...?others.value]
    ..sort((a, b) => b.latest.savedAt - a.latest.savedAt));
});

void refreshPlans(WidgetRef ref) => ref
  ..invalidate(savedPlansProvider)
  ..invalidate(_copiesProvider);

final _ownersCopyProvider = StreamProvider.autoDispose.family<SavedPlan?, ({String uid, String id})>((ref, plan) => ref
    .watch(firestoreProvider)
    .doc('vaasal-savedplans/${plan.uid}/savedplans/${plan.id}')
    .snapshots()
    .map((s) => s.exists ? SavedPlan(s.id, s.data()!) : null));

/// The plan that has [id] as one of its versions.
final planProvider = Provider.autoDispose.family<AsyncValue<SharedPlan?>, String>((ref, id) {
  final uid = ref.watch(uidProvider);
  final found = ref.watch(allPlansProvider).whenData((all) => all.where((p) => p.versions.any((v) => v.id == id)).firstOrNull);
  final plan = found.value;
  if (plan == null || plan.ownerUid == uid || plan.ownerUid.isEmpty) return found;
  final access = ref.watch(_ownersCopyProvider((uid: plan.ownerUid, id: plan.root.id))).value;
  return AsyncData(SharedPlan(plan.versions, access: access));
});

typedef Member = ({String uid, String email, String name, String photoUrl});

/// People who have joined, by email. Who has access comes from the plan, not from here.
final membersProvider = StreamProvider.autoDispose.family<Map<String, Member>, String>((ref, groupId) => ref
    .watch(firestoreProvider)
    .collection('vaasal-collaborators/$groupId/members')
    .snapshots()
    .map((s) => {
          for (final d in s.docs)
            if (d.data()['email'] case final String email)
              email.toLowerCase(): (
                uid: d.id,
                email: email.toLowerCase(),
                name: cleanName(d.data()['name'] as String?),
                photoUrl: d.data()['photoURL'] as String? ?? '',
              ),
        }));

/// `vaasal-collaborators/{group}/messages/{id}`.
class PlanMessage {
  PlanMessage(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;

  String _text(String key) => data[key] is String ? data[key] as String : '';
  String get senderUid => _text('senderUid');
  String get senderName => cleanName(_text('senderName')).isEmpty ? 'Someone' : _text('senderName');
  String get photoUrl => _text('senderPhotoURL');
  String get text => _text('content');
  String get planId => '${data['planId'] ?? ''}';
  bool get fromApp => senderUid == 'system';
  int get at => DateTime.tryParse(_text('timestamp'))?.millisecondsSinceEpoch ?? 0;
  String get picture => _text('generatedPlanUrl');

  /// Drawn by Plan AI, rather than a photo someone sent.
  bool get drawn => picture.isNotEmpty && data['isUploadedImage'] != true;

  /// A place in the web's pin frame, from 0 to 1. It is 300 across and 200 down with the picture centred inside, see `pinFromFrame`.
  ({double x, double y})? get pin => switch ((data['pinX'], data['pinY'])) {
        (final num x, final num y) => (x: (x / 300).clamp(0.0, 1.0), y: (y / 200).clamp(0.0, 1.0)),
        _ => null,
      };

  /// What the services said about this drawing.
  Map<String, dynamic> get notes => {
        for (final key in ['detailedcontent', 'detailcontent', 'aiChanges', 'description', 'suggestedPrompt']) key: data[key],
      };

  bool unread(String? uid) => !fromApp && senderUid != uid && !(data['readBy'] is List && (data['readBy'] as List).contains(uid));
}

Stream<List<PlanMessage>> _messages(Ref ref, String groupId, int limit) => ref
    .watch(firestoreProvider)
    .collection('vaasal-collaborators/$groupId/messages')
    .orderBy('timestamp', descending: true)
    .limit(limit)
    .snapshots()
    .map((s) => [for (final d in s.docs) PlanMessage(d.id, d.data())]);

/// Newest first.
final planMessagesProvider = StreamProvider.autoDispose
    .family<List<PlanMessage>, ({String groupId, int limit})>((ref, page) => _messages(ref, page.groupId, page.limit));

/// The last few messages: enough for the chat list and the unread mark.
final planPreviewProvider = StreamProvider.family<List<PlanMessage>, String>((ref, groupId) => _messages(ref, groupId, 5));

final sharingRepositoryProvider = Provider<SharingRepository>((ref) => SharingRepository(ref.watch(firestoreProvider)));

class SharingRepository {
  SharingRepository(this._db);
  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> _plan(String folder, String id) => _db.doc('vaasal-savedplans/$folder/savedplans/$id');
  DocumentReference<Map<String, dynamic>> _member(String groupId, String uid) =>
      _db.doc('vaasal-collaborators/$groupId/members/$uid');
  CollectionReference<Map<String, dynamic>> _chat(String groupId) => _db.collection('vaasal-collaborators/$groupId/messages');

  /// `vaasal-collaborators/{group}`: whose group it is and which plan has its invite list. The security
  /// rules ask it who may read the chat and join.
  DocumentReference<Map<String, dynamic>> _group(String groupId) => _db.doc('vaasal-collaborators/$groupId');

  /// The group to invite people to. A plan's own id is used until it is shared, and someone else may have
  /// shared a plan saved under the same id; then this one gets a group of its own.
  Future<String> _groupToShare(SharedPlan plan) async {
    if (plan.shared) return plan.groupId;
    try {
      await _group(plan.groupId).get();
      return plan.groupId;
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      return newGroupId();
    }
  }

  /// Cut to milliseconds, as the web writes them, so both sort together.
  static String _now() => DateTime.fromMillisecondsSinceEpoch(nowMs(), isUtc: true).toIso8601String();

  Map<String, dynamic> _memberData(AppUser me, String email, String groupId, String ownerUid) => {
        'uid': me.uid,
        'email': email.toLowerCase(),
        'name': me.displayName,
        // The web gives everyone who joins this role.
        'role': me.uid == ownerUid ? 'Owner' : 'Editor',
        'avatarBg': me.uid == ownerUid
            ? 'linear-gradient(135deg, #ec4899 0%, #8b5cf6 100%)'
            : 'linear-gradient(135deg, #a855f7 0%, #c084fc 100%)',
        'photoURL': me.photoUrl,
        'joinedAt': _now(),
        'planId': groupId,
        'ownerUid': ownerUid,
      };

  Map<String, dynamic> _note(String planId, String text) => {
        'planId': planId,
        'senderName': 'System',
        'senderEmail': 'system@gbot.ai',
        'senderAvatarBg': 'linear-gradient(135deg, #64748b 0%, #475569 100%)',
        'senderUid': 'system',
        'content': text,
        'timestamp': _now(),
        'readBy': <String>[],
      };

  /// A line in the chat about something that has already happened, so failing to write it is no failure.
  Future<void> _tell(String groupId, String planId, String text) async {
    try {
      await _chat(groupId).add(_note(planId, text));
    } catch (e) {
      debugPrint('Chat note not written: $e');
    }
  }

  Future<void> invite(AppUser me, SharedPlan plan, AppUser person) async {
    final email = person.email.trim().toLowerCase();
    if (person.uid == me.uid) throw const AppError('This is your own plan.');
    if (!email.contains('@') || email.contains('/')) {
      throw AppError('${person.displayName} has no email on their account, so plans can\'t be shared with them yet.');
    }
    if (plan.members.contains(email)) throw AppError('${person.displayName} already has this plan.');
    if (plan.waiting.contains(email)) throw AppError('${person.displayName} is already invited.');
    final groupId = await _groupToShare(plan);
    final batch = _db.batch()
      ..set(_group(groupId), {'ownerUid': me.uid, 'rootPlanId': plan.root.id})
      ..set(_member(groupId, me.uid), _memberData(me, me.email, groupId, me.uid), SetOptions(merge: true));
    for (final v in plan.versions) {
      final roles = v.data['collaboratorRoles'];
      final change = {
        'customPlanId': groupId,
        'ownerUid': me.uid,
        'collaborators': [...v.invited, email],
        'collaboratorRoles': {if (roles is Map) ...roles, email: 'Editor'},
        'acceptedCollaborators': [...v.accepted.difference({email})],
      };
      batch
        ..set(_plan(me.uid, v.id), change, SetOptions(merge: true))
        ..set(_plan(email, v.id), {...v.data, ...change});
    }
    await batch.commit();
    await _tell(groupId, plan.latest.id, '${person.displayName} was invited.');
  }

  Future<void> accept(AppUser me, String email, SharedPlan plan) async {
    if (plan.ownerUid.isEmpty) throw const AppError('This invite is out of date. Ask for a new one.');
    final batch = _db.batch()..set(_member(plan.groupId, me.uid), _memberData(me, email, plan.groupId, plan.ownerUid));
    for (final v in plan.versions.where((v) => !v.accepted.contains(email))) {
      final change = {'acceptedCollaborators': FieldValue.arrayUnion([email])};
      batch
        ..update(_plan(plan.ownerUid, v.id), change)
        ..update(_plan(email, v.id), change);
    }
    await batch.commit();
    await _tell(plan.groupId, plan.latest.id, '${me.displayName} joined.');
  }

  /// Declines an invite, or leaves a plan joined earlier.
  Future<void> leave(AppUser me, String email, SharedPlan plan) async {
    final joined = plan.versions.any((v) => v.accepted.contains(email));
    final batch = _db.batch();
    if (joined) {
      batch
        ..set(_chat(plan.groupId).doc(), _note(plan.latest.id, '${me.displayName} left.'))
        ..delete(_member(plan.groupId, me.uid));
    }
    for (final v in plan.versions) {
      batch.delete(_plan(email, v.id));
      if (plan.ownerUid.isEmpty) continue;
      batch.update(_plan(plan.ownerUid, v.id), {
        'collaborators': FieldValue.arrayRemove([email]),
        'acceptedCollaborators': FieldValue.arrayRemove([email]),
      });
    }
    await batch.commit();
  }

  /// Takes away the plan and stops an unanswered invite.
  Future<void> remove(SharedPlan plan, String email, String name) async {
    final entries = await _group(plan.groupId).collection('members').where('email', isEqualTo: email).get();
    final batch = _db.batch();
    for (final entry in entries.docs) {
      batch.delete(entry.reference);
    }
    for (final v in plan.versions) {
      batch
        ..delete(_plan(email, v.id))
        ..update(_plan(plan.ownerUid, v.id), {
          'collaborators': FieldValue.arrayRemove([email]),
          'acceptedCollaborators': FieldValue.arrayRemove([email]),
        });
    }
    await batch.commit();
    await _tell(plan.groupId, plan.latest.id, '$name was removed.');
  }

  /// Returns the id of the message. Every message has its own id; the web numbers them, and two
  /// people sending at once can overwrite each other.
  Future<String> send(AppUser me, PlanGroup group, String text,
      {({double x, double y})? pin, String? picture, bool drawn = false, Map<String, dynamic> notes = const {}}) async {
    final doc = _chat(group.id).doc();
    await doc.set({
      'planId': group.planId,
      'senderName': me.displayName,
      'senderEmail': me.email.toLowerCase(),
      'senderAvatarBg': 'linear-gradient(135deg, #a855f7 0%, #c084fc 100%)',
      'senderUid': me.uid,
      'senderPhotoURL': me.photoUrl,
      'content': text,
      'timestamp': _now(),
      'readBy': [me.uid],
      if (pin != null) ...{'pinX': (pin.x * 300).round(), 'pinY': (pin.y * 200).round()},
      if (picture != null) ...{'generatedPlanUrl': picture, 'isUploadedImage': !drawn},
      ...notes,
    });
    return doc.id;
  }

  Future<void> edit(String groupId, String messageId, Map<String, dynamic> change) => _chat(groupId).doc(messageId).update(change);

  Future<void> markRead(String uid, String groupId, Iterable<PlanMessage> messages) {
    final batch = _db.batch();
    for (final m in messages) {
      batch.update(_chat(groupId).doc(m.id), {'readBy': FieldValue.arrayUnion([uid])});
    }
    return batch.commit();
  }

  Future<int> balance(PlanGroup group) async =>
      SavedPlan(group.rootId, (await _plan(group.ownerUid, group.rootId).get()).data() ?? const {}).groupTokens;

  Map<String, dynamic> _usage(String uid, int tokens, String action, String key, String prompt) => {
        'userid': uid,
        'creditsDeducted': tokens,
        'action': action,
        'prompt': prompt,
        'opKey': key,
        'aiBit': 'vihara',
        'cdate': nowMs(),
        'timestamp': _now(),
      };

  /// Moves the owner's own tokens to the group.
  Future<void> addTokens(AppUser me, PlanGroup group, int amount) async {
    final user = _db.doc('vaasal-users/${me.uid}'), root = _plan(group.ownerUid, group.rootId);
    final pool = await _db.runTransaction((tx) async {
      final balance = AppUser(me.uid, (await tx.get(user)).data() ?? const {}).tokens;
      final pool = SavedPlan(root.id, (await tx.get(root)).data() ?? const {}).groupTokens;
      if (amount <= 0 || balance < amount) throw const AppError("You don't have that many tokens.");
      tx
        ..update(user, {'availablecredits': balance - amount})
        ..update(root, {'groupTokenPool': pool + amount})
        ..set(_db.doc('vaasal-usage-history/${newId('Usage')}'),
            _usage(me.uid, amount, 'refill_group_token_pool', 'group_refill', 'Added $amount tokens to the group of ${group.title}'));
      return pool + amount;
    });
    await _copyPool(group, pool, group.emails);
  }

  /// Takes the cost of a drawing from the group.
  Future<void> charge(String uid, String email, PlanGroup group, int cost) async {
    final root = _plan(group.ownerUid, group.rootId), member = _member(group.id, uid);
    final pool = await _db.runTransaction((tx) async {
      final before = SavedPlan(root.id, (await tx.get(root)).data() ?? const {}).groupTokens;
      final left = before > cost ? before - cost : 0;
      tx
        ..update(root, {'groupTokenPool': left})
        ..set(member, {'uid': uid, 'tokensConsumedInGroup': FieldValue.increment(cost)}, SetOptions(merge: true))
        ..set(_db.doc('vaasal-usage-history/${newId('Usage')}'),
            _usage(uid, cost, 'consume_group_tokens', 'group_regeneration', 'Changed ${group.title} with group tokens'));
      return left;
    });
    await _copyPool(group, pool, uid == group.ownerUid ? group.emails : {email});
  }

  /// The web keeps the balance on every version and every copy. The one on the owner's first version
  /// is the real one here; the rest follow it for the web's sake.
  Future<void> _copyPool(PlanGroup group, int pool, Set<String> emails) => Future.wait([
        for (final id in group.versionIds) ...[
          if (id != group.rootId) _plan(group.ownerUid, id),
          for (final email in emails) _plan(email, id),
        ],
      ].map((doc) => doc.update({'groupTokenPool': pool}).catchError((Object e) => debugPrint('Balance not copied: $e'))));

  /// Keeps a drawing as the plan's next version, for everyone. Only the owner may.
  Future<int> addVersion(AppUser me, SharedPlan plan, {required String imageUrl, required Map<String, dynamic> notes}) async {
    if (me.uid != plan.ownerUid) throw const AppError('Only the owner can save a new version.');
    if (plan.versions.any((v) => v.imageUrl == imageUrl)) throw const AppError('This is already a version.');
    final number = plan.versions.map((v) => v.version).fold(1, (a, b) => a > b ? a : b) + 1;
    final id = '${nowMs()}';
    final data = {
      ...plan.access.data,
      'id': id,
      'customPlanId': plan.groupId,
      'parentId': plan.rootId,
      'subversion': true,
      'version': number,
      'cdate': nowMs(),
      'imagearray': [imageUrl],
      'originalImageUrl': imageUrl,
      ...notes,
    };
    final batch = _db.batch()..set(_plan(me.uid, id), data);
    for (final email in plan.access.invited) {
      batch.set(_plan(email, id), data);
    }
    await batch.commit();
    await _tell(plan.groupId, id, '${me.displayName} saved version $number.');
    return number;
  }
}
