import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'env.dart';
import 'providers.dart';

/// Used until the mobile apps are registered in Firebase. It lets the SDK start; phone sign-in,
/// Google sign-in and push need the real id in `env/*.json`.
String _appId() {
  final ios = defaultTargetPlatform == TargetPlatform.iOS;
  final id = ios ? Env.iosAppId : Env.androidAppId;
  if (id.isNotEmpty) return id;
  return '1:${Env.senderId}:${ios ? 'ios' : 'android'}:0000000000000000000000';
}

Future<SharedPreferences> bootstrap() async {
  if (!Env.isConfigured) {
    throw StateError('Start the app with --dart-define-from-file=env/staging.json');
  }
  final prefs = SharedPreferences.getInstance();
  await Firebase.initializeApp(
    options: FirebaseOptions(
      apiKey: Env.apiKey,
      appId: _appId(),
      messagingSenderId: Env.senderId,
      projectId: Env.projectId,
      authDomain: Env.authDomain,
      storageBucket: Env.storageBucket,
      iosClientId: Env.googleIosClientId.isEmpty ? null : Env.googleIosClientId,
    ),
  );
  // Same as the web app: a disk cache, so reopening a screen costs no reads and works offline.
  database.settings = const Settings(
    persistenceEnabled: !Env.useEmulator,
    cacheSizeBytes: 100 * 1024 * 1024,
  );
  if (Env.useEmulator) {
    database.useFirestoreEmulator(Env.emulatorHost, 8080);
    await FirebaseAuth.instance.useAuthEmulator(Env.emulatorHost, 9099);
    await FirebaseStorage.instance.useStorageEmulator(Env.emulatorHost, 9199);
  }
  return prefs;
}
