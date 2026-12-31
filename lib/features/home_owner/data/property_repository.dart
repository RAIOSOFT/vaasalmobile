import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/widgets.dart';
import '../../auth/app_user.dart';
import 'property.dart';

final propertyRepositoryProvider = Provider<PropertyRepository>((ref) => PropertyRepository(ref.watch(firestoreProvider)));

final _ownedProvider = StreamProvider<List<Property>>((ref) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(const []);
  final query = ref.watch(firestoreProvider).collection('vaasal-properties').where('userId', isEqualTo: uid);
  return watchLive(query, Property.new);
});

/// Which properties were shared with this user and accepted, and with what access.
final _sharedAccessProvider = StreamProvider<Map<String, Access>>((ref) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(const {});
  return ref
      .watch(firestoreProvider)
      .collection('vaasal-users/$uid/sharedProperties')
      .where('status', isEqualTo: 'accepted')
      .snapshots()
      .map((s) => {
            for (final d in s.docs)
              if (d.data()['propertyId'] case final String id) id: Access.fromIndex(d.data()),
          });
});

final _sharedPropertyProvider = StreamProvider.family<Property?, String>((ref, id) => ref
    .watch(firestoreProvider)
    .doc('vaasal-properties/$id')
    .snapshots()
    .map((s) => s.exists ? Property(id, s.data()!) : null));

/// Owned and shared properties, most recently changed first. One listener per source for the whole
/// app; every screen reads this same copy.
final propertiesProvider = Provider<AsyncValue<List<Property>>>((ref) {
  final owned = ref.watch(_ownedProvider);
  if (!owned.hasValue) return owned;
  final shared = <Property>[];
  for (final MapEntry(key: id, value: access) in (ref.watch(_sharedAccessProvider).value ?? const {}).entries) {
    final property = ref.watch(_sharedPropertyProvider(id)).value;
    if (property != null && !property.isDeleted) shared.add(property.withAccess(access));
  }
  return AsyncData([...owned.requireValue, ...shared]..sort((a, b) => b.touchedAt.compareTo(a.touchedAt)));
});

final propertyProvider = Provider.family<AsyncValue<Property?>, String>((ref, id) => ref
    .watch(propertiesProvider)
    .whenData((list) => list.where((p) => p.id == id).firstOrNull));

final unitsProvider = StreamProvider.autoDispose.family<List<PropertyUnit>, String>((ref, propertyId) {
  final query = ref.warm().watch(firestoreProvider).collection('vaasal-properties/$propertyId/units');
  return watchLive(query, PropertyUnit.new).map((units) => units
    ..sort((a, b) => (a.data['createdAt'] as num? ?? 0).compareTo(b.data['createdAt'] as num? ?? 0)));
});

class Invite {
  const Invite(this.propertyId, this.title, this.inviter, this.editor, this.invitedAt);
  final String propertyId;
  final String title;
  final String inviter;
  final bool editor;
  final int invitedAt;
}

final invitesProvider = StreamProvider<List<Invite>>((ref) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(const []);
  final db = ref.watch(firestoreProvider);
  return db
      .collection('vaasal-users/$uid/sharedProperties')
      .where('status', isEqualTo: 'pending')
      .snapshots()
      .asyncMap((s) => Future.wait([
            for (final d in s.docs)
              if (d.data()['propertyId'] case final String id)
                db.doc('vaasal-properties/$id').get().then((p) => Invite(
                    id,
                    p.data()?['title'] as String? ?? 'a property',
                    p.data()?['ownerName'] as String? ?? 'The owner',
                    d.data()['role'] != 'viewer',
                    (d.data()['invitedAt'] as num?)?.toInt() ?? 0)),
          ]));
});

class PropertyRepository {
  PropertyRepository(this._db);
  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _properties => _db.collection('vaasal-properties');
  DocumentReference<Map<String, dynamic>> _unit(String propertyId, String unitId) =>
      _db.doc('vaasal-properties/$propertyId/units/$unitId');

  Future<String> add(AppUser owner, Map<String, dynamic> data) async {
    final ref = await _properties.add(withoutNulls({
      ...data,
      'userId': owner.uid,
      'ownerName': owner.displayName,
      'ownerUsername': owner.username,
      'isDeleted': false,
      'createdAt': nowMs(),
    }));
    return ref.id;
  }

  Future<void> update(String id, Map<String, dynamic> data) => _properties.doc(id).update({...data, 'updatedAt': nowMs()});

  Future<void> setArchived(String id, bool archived) => update(
      id, {'isArchived': archived, 'archivedAt': archived ? nowMs() : FieldValue.delete()});

  /// Records are hidden, never erased, so linked bills and jobs stay intact.
  Future<void> delete(String id) => _properties.doc(id).update({'isDeleted': true, 'deletedAt': nowMs()});

  Future<void> addUnit(Property property, Map<String, dynamic> data) =>
      _db.collection('vaasal-properties/${property.id}/units').add(withoutNulls({
            ...data,
            'parentPropertyId': property.id,
            'userId': property.ownerUid,
            'isDeleted': false,
            'createdAt': nowMs(),
          }));

  Future<void> updateUnit(String propertyId, String unitId, Map<String, dynamic> data) =>
      _unit(propertyId, unitId).update({...data, 'updatedAt': nowMs()});

  Future<void> deleteUnit(String propertyId, String unitId) => updateUnit(propertyId, unitId, {'isDeleted': true});

  Future<void> saveTenant(Place place, Tenant? tenant) {
    final data = {
      'status': tenant == null ? 'Available' : 'Rented Out',
      'tenant': tenant?.toMap() ?? FieldValue.delete(),
    };
    return place.unit == null ? update(place.property.id, data) : updateUnit(place.property.id, place.unit!.id, data);
  }

  /// Finds the Vaasal account behind an @username.
  Future<AppUser> findByUsername(String username) async {
    final name = username.trim().replaceFirst('@', '').toLowerCase();
    if (name.isEmpty || name.contains('/')) throw const AppError('Enter a username.');
    final uid = (await _db.doc('vaasal-usernames/$name').get()).data()?['uid'] as String?;
    final user = uid == null ? null : await _db.doc('vaasal-users/$uid').get();
    if (user == null || !user.exists) throw AppError('No Vaasal account is called @$name.');
    return AppUser(uid!, user.data()!);
  }

  Future<void> answerInvite(String uid, String propertyId, {required bool accept}) async {
    final own = _db.doc('vaasal-properties/$propertyId/collaborators/$uid');
    final index = _db.doc('vaasal-users/$uid/sharedProperties/$propertyId');
    final batch = _db.batch();
    if (accept) {
      final change = {'status': 'accepted', 'updatedAt': nowMs()};
      batch
        ..update(own, change)
        ..update(index, change);
    } else {
      batch
        ..delete(own)
        ..delete(index);
    }
    await batch.commit();
  }
}
