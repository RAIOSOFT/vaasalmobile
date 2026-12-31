import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'env.dart';

FirebaseFirestore get database => FirebaseFirestore.instanceFor(app: Firebase.app(), databaseId: Env.databaseId);

final firebaseAuthProvider = Provider<FirebaseAuth>((ref) => FirebaseAuth.instance);
final firestoreProvider = Provider<FirebaseFirestore>((ref) => database);
final storageProvider = Provider<FirebaseStorage>((ref) => FirebaseStorage.instance);

/// Overridden in `main()` once loaded.
final prefsProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError('prefsProvider'));

final authUserProvider = StreamProvider<User?>((ref) => ref.watch(firebaseAuthProvider).userChanges());

/// The signed-in uid. Data providers watch only this, so a token refresh or profile change never
/// restarts their listeners, while signing out drops every one of them.
final uidProvider = Provider<String?>((ref) => ref.watch(authUserProvider.select((u) => u.value?.uid)));

/// The email this person signed in with. Plans are shared by email, and the rules check this one.
final emailProvider = Provider<String?>((ref) => ref.watch(authUserProvider.select((u) => u.value?.email?.toLowerCase())));

extension Warm on Ref {
  /// Keeps this data for two minutes after its screen closes, so going back shows it at once and reads
  /// nothing again. Signing out still drops it.
  Ref warm() {
    watch(uidProvider);
    final kept = keepAlive();
    Timer? drop;
    onCancel(() => drop = Timer(const Duration(minutes: 2), kept.close));
    onResume(() => drop?.cancel());
    onDispose(() => drop?.cancel());
    return this;
  }
}

int nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Firestore keeps the web app's convention: absent rather than null for optional fields.
Map<String, dynamic> withoutNulls(Map<String, dynamic> data) => {
      for (final MapEntry(:key, :value) in data.entries)
        if (value != null) key: value is Map<String, dynamic> ? withoutNulls(value) : value,
    };
