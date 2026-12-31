import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../core/env.dart';
import '../../core/providers.dart';
import '../../core/widgets.dart';
import '../wallet/rewards_repository.dart';
import 'app_user.dart';
import 'people.dart';
import 'username_guard.dart';

final authRepositoryProvider = Provider<AuthRepository>((ref) => AuthRepository(
    ref.watch(firebaseAuthProvider), ref.watch(firestoreProvider), ref.watch(rewardsRepositoryProvider), ref.watch(peopleProvider)));

/// The signed-in user's document, live. Null until it exists.
final appUserProvider = StreamProvider<AppUser?>((ref) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(null);
  return ref
      .watch(firestoreProvider)
      .doc('vaasal-users/$uid')
      .snapshots()
      .map((s) => s.exists ? AppUser(uid, s.data()!) : null);
});

enum Session { loading, signedOut, needsUsername, needsAgreement, admin, ready }

/// Where the person is in the sign-up flow. The router follows this and nothing else.
final sessionProvider = Provider<Session>((ref) {
  final auth = ref.watch(authUserProvider);
  if (!auth.hasValue) return auth.hasError ? Session.signedOut : Session.loading;
  if (auth.value == null) return Session.signedOut;
  final user = ref.watch(appUserProvider).value;
  if (user == null || user.uid != auth.value!.uid) return Session.loading;
  if (user.isAdmin) return Session.admin;
  if (user.username.isEmpty) return Session.needsUsername;
  if (!user.agreementAccepted) return Session.needsAgreement;
  return Session.ready;
});

class AuthRepository {
  AuthRepository(this._auth, this._db, this._rewards, this._people);
  final FirebaseAuth _auth;
  final FirebaseFirestore _db;
  final RewardsRepository _rewards;
  final People _people;

  static bool get phoneConfigured => Env.phoneConfigured(ios: defaultTargetPlatform == TargetPlatform.iOS);
  static bool get googleConfigured =>
      defaultTargetPlatform == TargetPlatform.iOS ? Env.googleIosClientId.isNotEmpty : Env.googleServerClientId.isNotEmpty;

  DocumentReference<Map<String, dynamic>> _user(String uid) => _db.doc('vaasal-users/$uid');

  Future<void> signInWithEmail(String email, String password) => _run(() async {
        final result = await _auth.signInWithEmailAndPassword(email: email.trim(), password: password);
        await ensureUserDocument(result.user!);
      });

  Future<void> register(String name, String email, String password) => _run(() async {
        final result = await _auth.createUserWithEmailAndPassword(email: email.trim(), password: password);
        await ensureUserDocument(result.user!, displayName: name.trim());
      });

  Future<void> resetPassword(String email) => _run(() => _auth.sendPasswordResetEmail(email: email.trim()));

  /// The plugin may be set up only once in the life of the app.
  static Future<GoogleSignIn>? _google;

  static Future<GoogleSignIn> _setUpGoogle() async {
    try {
      await GoogleSignIn.instance.initialize(
        clientId: Env.googleIosClientId.isEmpty ? null : Env.googleIosClientId,
        serverClientId: Env.googleServerClientId.isEmpty ? null : Env.googleServerClientId,
      );
      return GoogleSignIn.instance;
    } catch (_) {
      _google = null;
      rethrow;
    }
  }

  Future<void> signInWithGoogle() => _run(() async {
        final google = await (_google ??= _setUpGoogle());
        final account = await google.authenticate();
        final result =
            await _auth.signInWithCredential(GoogleAuthProvider.credential(idToken: account.authentication.idToken));
        await ensureUserDocument(result.user!);
      });

  /// Sends the SMS code. [onAutoVerified] fires when Android reads the message itself.
  Future<void> sendOtp(String phone,
          {required void Function(String verificationId) onSent,
          required void Function(Object error) onFailed,
          required void Function() onAutoVerified}) =>
      _auth.verifyPhoneNumber(
        phoneNumber: phone,
        verificationCompleted: (credential) async {
          try {
            await _signInWithPhone(credential);
            onAutoVerified();
          } catch (e) {
            onFailed(_readable(e));
          }
        },
        verificationFailed: (e) => onFailed(_readable(e)),
        codeSent: (id, _) => onSent(id),
        codeAutoRetrievalTimeout: (_) {},
      );

  Future<void> confirmOtp(String verificationId, String code) => _run(() =>
      _signInWithPhone(PhoneAuthProvider.credential(verificationId: verificationId, smsCode: code)));

  Future<void> _signInWithPhone(PhoneAuthCredential credential) async =>
      ensureUserDocument((await _auth.signInWithCredential(credential)).user!);

  Future<void> signOut() => _auth.signOut();

  /// Finishes a sign-up that was cut off after the login was created but before the profile was.
  Future<void> retryAccount() => _run(() async {
        final user = _auth.currentUser;
        if (user != null) await ensureUserDocument(user);
      });

  /// Updates what others may see of this person. The account works without it, and the next sign-in or
  /// change tries again, so a failure here blocks nothing.
  Future<void> _publish() async {
    final user = _auth.currentUser;
    if (user == null) return;
    try {
      final data = (await _user(user.uid).get()).data();
      if (data != null) await _people.publish(AppUser(user.uid, data), email: user.email, phone: user.phoneNumber);
    } catch (e) {
      debugPrint('Public details not updated: $e');
    }
  }

  /// Creates the account document on first sign-in, in the exact shape firestore.rules expects.
  Future<void> ensureUserDocument(User user, {String? displayName}) async {
    final ref = _user(user.uid);
    final snap = await ref.get();
    final now = DateTime.now().toUtc().toIso8601String();
    final name = cleanName(displayName ?? user.displayName ?? user.email?.split('@').first);
    if (snap.exists) {
      final data = snap.data()!;
      await ref.set({
        'lastLogin': now,
        if (data['availablecredits'] == null) 'availablecredits': 150,
        if ((data['photoURL'] as String? ?? '').isEmpty && user.photoURL != null) 'photoURL': user.photoURL,
        if (user.phoneNumber != null) ...{'phoneNumber': user.phoneNumber, 'phoneVerified': true},
      }, SetOptions(merge: true));
      await _publish();
      return;
    }
    final providers = user.providerData.map((p) => p.providerId).toSet();
    await ref.set({
      'uid': user.uid,
      'email': user.email ?? '',
      'phoneNumber': user.phoneNumber ?? '',
      'phoneNumber2': '',
      'phoneVerified': user.phoneNumber != null,
      if (user.phoneNumber != null) 'phoneVerifiedAt': now,
      'displayName': name,
      'photoURL': user.photoURL ?? '',
      'role': 'user',
      'availablecredits': 0,
      'tokensPurchased': 0,
      'tokensConsumed': 0,
      'createdAt': now,
      'lastLogin': now,
      'referredByUid': null,
      'authProvider': providers.contains('google.com')
          ? 'google'
          : providers.contains('phone') || (user.email == null && user.phoneNumber != null)
              ? 'phone'
              : 'email',
      'agreementAccepted': false,
      'agreementAcceptedAt': '',
    });
    await _publish();
    // The account works without its welcome bonus, so a failure here must not block sign-in.
    await _rewards.applyWelcomeBonus(user.uid).catchError((Object e) => debugPrint('Welcome bonus not added: $e'));
  }

  Future<bool> isUsernameFree(String username) async =>
      !(await _db.doc('vaasal-usernames/${username.trim().toLowerCase()}').get()).exists;

  /// Reserves the name and puts it on the profile together: the rules refuse the reservation when
  /// someone else holds it, and then neither write happens.
  Future<void> claimUsername(String uid, String username) => _run(() async {
        final name = username.trim().toLowerCase();
        final problem = usernameError(name);
        if (problem != null) throw AppError(problem);
        if (!await isUsernameFree(name)) throw const AppError('That username is taken. Try another.');
        final batch = _db.batch()
          ..set(_db.doc('vaasal-usernames/$name'), {'uid': uid, 'claimedAt': DateTime.now().toUtc().toIso8601String()})
          ..update(_user(uid), {'username': name});
        await batch.commit();
        await _publish();
      });

  Future<void> acceptAgreement(String uid) => _user(uid).update(
      {'agreementAccepted': true, 'agreementAcceptedAt': DateTime.now().toUtc().toIso8601String()});

  Future<void> updateProfile(AppUser user,
      {String? name, String? phone, String? email, String? address, String? pincode, String? photoUrl}) async {
    final verified = _auth.currentUser?.phoneNumber ?? '';
    final same = phoneKey(phone).isNotEmpty && phoneKey(phone) == phoneKey(verified);
    await _user(user.uid).update({
      'displayName': ?name,
      if (phone != null) ...{'phoneNumber': same ? verified : phone, 'phoneVerified': same},
      'email': ?email,
      'address': ?address,
      'pincode': ?pincode,
      'photoURL': ?photoUrl,
    });
    await _publish();
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      throw _readable(e);
    }
  }

  Object _readable(Object e) => switch (e) {
        FirebaseAuthException(:final code) => AppError(switch (code) {
            'invalid-credential' || 'wrong-password' || 'user-not-found' => 'That email and password do not match.',
            'invalid-email' => 'Enter a valid email address.',
            'email-already-in-use' => 'An account with this email already exists. Sign in instead.',
            'weak-password' => 'Use a password with at least 6 characters.',
            'invalid-verification-code' => 'That code is not right. Check the SMS and try again.',
            'session-expired' => 'That code has expired. Request a new one.',
            'invalid-phone-number' => 'Enter a valid mobile number.',
            'too-many-requests' => 'Too many attempts. Wait a few minutes and try again.',
            'network-request-failed' => "You're offline. Check your connection and try again.",
            'user-disabled' => 'This account has been disabled. Contact support@vaasal.com.',
            _ => 'Sign-in failed ($code). Please try again.',
          }),
        GoogleSignInException(code: GoogleSignInExceptionCode.canceled) => const AppError('Google sign-in was cancelled.'),
        GoogleSignInException() => const AppError('Google sign-in failed. Please try again.'),
        _ => e,
      };
}
