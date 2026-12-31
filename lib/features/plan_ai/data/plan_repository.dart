import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format.dart';
import '../../../core/providers.dart';
import '../../auth/app_user.dart';
import 'plan.dart';

String newGroupId() => 'group_${nowMs()}_${Random().nextInt(1 << 32).toRadixString(36)}';

/// What costs tokens. Prices are set by admins on the web; [fallback] applies until one is.
enum AiJob {
  newPlan('vihara', 'generate_floorplan', 'generate', 50),
  changePlan('vihara', 'modify_floorplan', 'modify', 30),
  newRoom('vimana', 'generate_roomdesign', 'generate', 50),
  changeRoom('vimana', 'restyle_interior', 'modify', 30);

  const AiJob(this.bit, this.key, this.action, this.fallback);
  final String bit;
  final String key;
  final String action;
  final int fallback;
}

typedef Prices = Map<AiJob, int>;

/// Reads `vaasal-admin-token-consumption-config`, whose rows are found by id or by their own key fields.
Prices readPrices(Map<String, Map<String, dynamic>> rows) {
  final prices = <String, int>{};
  for (final MapEntry(key: id, value: row) in rows.entries) {
    final tokens = num.tryParse('${row['tokensConsumed']}');
    if (row['isActive'] == false || tokens == null) continue;
    prices[id] = tokens.round();
    if (row['operationKey'] case final String key) {
      prices[key] = tokens.round();
      if (row['aiBit'] case final String bit) prices['$bit-$key'] = tokens.round();
    }
  }
  return {
    for (final job in AiJob.values)
      job: prices['${job.bit}-${job.key}'] ??
          prices[job.key] ??
          // An older name for the same thing.
          (job == AiJob.newRoom ? prices['vimana-generate_interior'] ?? prices['generate_interior'] : null) ??
          job.fallback,
  };
}

const _priceRows = 'vaasal-admin-token-consumption-config';

final pricesProvider = StreamProvider<Prices>((ref) {
  if (ref.watch(uidProvider) == null) return Stream.value(readPrices(const {}));
  return ref
      .watch(firestoreProvider)
      .collection(_priceRows)
      .snapshots()
      .map((s) => readPrices({for (final d in s.docs) d.id: d.data()}));
});

final savedPlansProvider = StreamProvider<List<SavedPlan>>((ref) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(const []);
  return ref
      .watch(firestoreProvider)
      .collection('vaasal-savedplans/$uid/savedplans')
      .snapshots()
      .map((s) => [for (final d in s.docs) SavedPlan(d.id, d.data())].where((p) => !p.isPropertyPlan).toList());
});

final planHistoryProvider = StreamProvider.autoDispose<List<PlanHistory>>((ref) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.warm().watch(firestoreProvider)
      .collection('vaasal-users/$uid/planai-history')
      .orderBy('timestamp', descending: true)
      .limit(60)
      .snapshots()
      .map((s) => [for (final d in s.docs) PlanHistory(d.id, d.data())]
          .where((h) => h.data['isDeleted'] != true && h.imageUrl.isNotEmpty)
          .toList());
});

final planRepositoryProvider = Provider<PlanRepository>((ref) => PlanRepository(ref.watch(firestoreProvider)));

/// `plan_1790000000000_417`, the shape the web uses.
String newId(String kind) => '${kind}_${nowMs()}_${Random().nextInt(1000)}';

class PlanRepository {
  PlanRepository(this._db);
  final FirebaseFirestore _db;

  /// The price right now. Asked for directly: a live provider is paused while no screen shows it.
  Future<int> price(AiJob job) async {
    try {
      final rows = await _db.collection(_priceRows).get().timeout(const Duration(seconds: 10));
      return readPrices({for (final d in rows.docs) d.id: d.data()})[job]!;
    } catch (_) {
      return job.fallback;
    }
  }

  /// Takes the tokens and logs the use together, from the balance at that moment, so two devices
  /// working at once are both charged.
  Future<void> charge(String uid, AiJob job, int cost, String prompt) {
    final user = _db.doc('vaasal-users/$uid');
    return _db.runTransaction((tx) async {
      final balance = AppUser(uid, (await tx.get(user)).data() ?? const {}).tokens;
      tx
        ..update(user, {'availablecredits': max(0, balance - cost)})
        ..set(_db.doc('vaasal-usage-history/${newId('Usage')}'), {
          'userid': uid,
          'creditsDeducted': cost,
          'originalCost': cost,
          'action': job.action,
          'prompt': prompt,
          'opKey': job.key,
          'aiBit': job.bit,
          'fromCache': false,
          'cdate': nowMs(),
          'timestamp': DateTime.now().toUtc().toIso8601String(),
        });
    });
  }

  Future<String> _addHistory(String uid, Map<String, dynamic> entry) async {
    final now = DateTime.now().toUtc();
    final ref = await _db.collection('vaasal-users/$uid/planai-history').add({
      'userId': uid,
      'timestamp': now.millisecondsSinceEpoch,
      'createdAt': now.toIso8601String(),
      ...entry,
    });
    return ref.id;
  }

  Future<String> logPlan(String uid, FloorPlan plan, {required String prompt, String? fromUrl}) => _addHistory(uid, {
        'prompt': prompt,
        'actionType': switch (plan.kind) { 'alternative' => 'alternative', 'modification' => 'modify', _ => 'generate' },
        'inputImageUrl': fromUrl,
        'responseImageUrl': plan.imageUrl,
        'planName': plan.spec.title,
        'planId': plan.id,
        'floors': plan.spec.floors,
        'totalArea': plan.spec.area,
        'configuration': plan.spec.bhk,
        'facingDirection': plan.spec.facing,
        'model': 'vihara',
        ...plan.notes,
      });

  /// The notes arrive after the drawing, so they are added to its history line.
  Future<void> updateLog(String uid, String historyId, FloorPlan plan) =>
      _db.doc('vaasal-users/$uid/planai-history/$historyId').update(plan.notes);

  Future<String> logRoom(String uid, RoomDesign d, {required AiJob job}) => _addHistory(uid, {
        'prompt': d.spec.request,
        'actionType': job.action,
        'inputImageUrl': d.beforeUrl,
        'responseImageUrl': d.imageUrl,
        'planName': 'Vimana ${d.spec.title}',
        'totalArea': d.spec.area,
        'model': 'vimana',
        'detailedcontent': {
          'roomType': d.spec.room,
          'designStyle': d.spec.style,
          'area': d.spec.area,
          'budget': d.spec.budget,
          'palette': d.spec.palette,
          'lighting': d.spec.lighting,
          'prompt': d.spec.request,
          'referenceLabel': d.fromPhoto ? 'ORIGINAL PHOTO' : 'LAST RENDER',
        },
      });

  Future<void> hideHistory(String uid, String id) =>
      _db.doc('vaasal-users/$uid/planai-history/$id').update({'isDeleted': true, 'deletedAt': nowMs()});

  Future<void> _save(AppUser user, String id, String title, Map<String, dynamic> plan) async {
    await _db.doc('vaasal-savedplans/${user.uid}/savedplans/$id').set({
      'id': id,
      'title': title,
      'collaborators': <String>[],
      'acceptedCollaborators': <String>[],
      'ownerEmail': user.email,
      'ownerUid': user.uid,
      'customPlanId': null,
      'cdate': nowMs(),
      'version': 1,
      'subversion': false,
      ...plan,
    });
    try {
      await _makeGroup(user, id, id);
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      // Someone else saved a plan under this id first, so this one gets a group of its own.
      final group = newGroupId();
      await _makeGroup(user, group, id);
      await _db.doc('vaasal-savedplans/${user.uid}/savedplans/$id').update({'customPlanId': group});
    }
  }

  /// The plan's group, with the owner as its first member, which sharing on the web relies on.
  Future<void> _makeGroup(AppUser user, String groupId, String planId) {
    final batch = _db.batch()
      ..set(_db.doc('vaasal-collaborators/$groupId'), {'ownerUid': user.uid, 'rootPlanId': planId})
      ..set(_db.doc('vaasal-collaborators/$groupId/members/${user.uid}'), {
        'uid': user.uid,
        'email': user.email.toLowerCase(),
        'name': user.displayName,
        'role': 'Owner',
        'avatarBg': 'linear-gradient(135deg, #ec4899 0%, #8b5cf6 100%)',
        'photoURL': user.photoUrl,
        'joinedAt': DateTime.now().toUtc().toIso8601String(),
        'planId': groupId,
        'ownerUid': user.uid,
      });
    return batch.commit();
  }

  Future<void> savePlan(AppUser user, FloorPlan plan, String title) => _save(user, plan.id, title, {
        'desc': const JsonEncoder.withIndent('    ').convert({
          'floorType': plan.spec.floorType,
          'builtupArea': '${plan.spec.area} sqft',
          'directionFacing': plan.spec.facingLabel,
          'parkingSpaces': num.tryParse('${plan.details['parkingSpaces']}') ?? 0,
          'bedrooms': plan.spec.bedrooms,
          'plantitle': '',
        }),
        'category': 'Floor Plan',
        'imagearray': [plan.imageUrl],
        'originalImageUrl': plan.imageUrl,
        'planType': plan.kind,
        'detailcontent': plan.details.isEmpty ? null : plan.details,
        'detailedcontent': plan.details.isEmpty ? null : plan.details,
      });

  Future<void> saveRoom(AppUser user, RoomDesign design, String title) {
    final s = design.spec;
    final cost = '${money(s.budget)} (~${money((s.budget / s.area).round())}/sqft)';
    final details = {
      'Style & Room': '${s.style} • ${s.room}',
      'Design Style': s.style,
      'Room Type': s.room,
      'Lighting Mood': s.lighting,
      'Color Palette': s.palette,
      'Room Area': '${s.area} SQFT',
      'Estimated Cost': cost,
    };
    return _save(user, design.id, title, {
      'desc': '${s.style} • ${s.room} | Lighting: ${s.lighting} | Palette: ${s.palette} | Area: ${s.area} SQFT | Cost: $cost',
      'category': 'Room Design',
      'imagearray': [design.imageUrl],
      'originalImageUrl': design.imageUrl,
      'planType': 'generation',
      'detailcontent': details,
      'detailedcontent': details,
    });
  }
}
