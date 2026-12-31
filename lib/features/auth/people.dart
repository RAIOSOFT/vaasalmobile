import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import 'app_user.dart';

final peopleProvider = Provider<People>((ref) => People(ref.watch(firestoreProvider)));

/// Someone's name from their public card, or null if they have none. Read once.
final personNameProvider = FutureProvider.family<String?, String>((ref, uid) async =>
    switch ((await ref.watch(peopleProvider).card(uid))?.name) { null || '' => null, final name => name });

/// The last 10 digits, or '' when it is not a full number.
String phoneKey(String? phone) {
  final digits = (phone ?? '').replaceAll(RegExp(r'\D'), '');
  return digits.length >= 10 ? digits.substring(digits.length - 10) : '';
}

/// Other people. `vaasal-people/{uid}` has their name, photo and username; the rest of an account is only
/// for its owner. Someone is found by their exact username, `vaasal-usernames/{username}`.
class People {
  People(this._db);
  final FirebaseFirestore _db;

  /// Without an email: that comes with [byUsername].
  Future<AppUser?> card(String uid, {String email = ''}) async {
    final card = (await _db.doc('vaasal-people/$uid').get()).data();
    return card == null
        ? null
        : AppUser(uid, {'displayName': card['name'], 'photoURL': card['photoURL'], 'username': card['username'], 'email': email});
  }

  /// With the email their plan invites go to, or none if they sign in without one.
  Future<AppUser?> byUsername(String username) async {
    final name = username.trim().replaceFirst('@', '').toLowerCase();
    if (name.isEmpty || name.contains('/')) return null;
    final found = (await _db.doc('vaasal-usernames/$name').get()).data();
    final uid = found?['uid'] as String?;
    if (uid == null) return null;
    final email = found!['email'] as String? ?? '';
    return await card(uid, email: email) ?? AppUser(uid, {'username': name, 'email': email});
  }

  /// Copies what others may see or search by out of a person's own document. [email] and [phone] are what
  /// they sign in with. Writes nothing when it is all there already: `publicCopy` remembers what was copied
  /// last. The website (people.service.ts) builds the same text; keep the two in step.
  Future<void> publish(AppUser me, {String? email, String? phone}) async {
    final login = (email ?? '').toLowerCase(), handle = me.username.toLowerCase();
    final provider = me.data['authProvider'] as String? ?? '';
    final main = phoneKey(me.phone), second = phoneKey(me.data['phoneNumber2'] as String?);
    final phones = {
      if (second.isNotEmpty) second: (main: false, verified: false),
      if (main.isNotEmpty) main: (main: true, verified: me.phoneVerified && phoneKey(phone) == main),
    };
    final order = [if (main.isNotEmpty) main, if (second.isNotEmpty && second != main) second];
    final copy = [
      me.name, me.photoUrl, handle, login, provider,
      for (final key in order) '$key:${phones[key]!.main ? 'main' : 'second'}:${phones[key]!.verified ? 'verified' : ''}',
    ].join('\n');
    final before = me.data['publicCopy'] as String? ?? '';
    if (before == copy) return;

    DocumentReference<Map<String, dynamic>> number(String key) => _db.doc('vaasal-phones/$key/people/${me.uid}');
    final batch = _db.batch()
      ..update(_db.doc('vaasal-users/${me.uid}'), {'publicCopy': copy})
      ..set(_db.doc('vaasal-people/${me.uid}'), {'name': me.name, 'photoURL': me.photoUrl, 'username': handle});
    if (handle.isNotEmpty) batch.set(_db.doc('vaasal-usernames/$handle'), {'uid': me.uid, 'email': login}, SetOptions(merge: true));
    if (login.isNotEmpty && !login.contains('/')) batch.set(_db.doc('vaasal-emails/$login'), {'uid': me.uid});
    for (final line in before.split('\n').skip(5)) {
      final key = line.split(':').first;
      if (key.isNotEmpty && !phones.containsKey(key)) batch.delete(number(key));
    }
    for (final MapEntry(:key, :value) in phones.entries) {
      batch.set(number(key), {'main': value.main, 'verified': value.verified, 'provider': provider});
    }
    await batch.commit();
  }
}
