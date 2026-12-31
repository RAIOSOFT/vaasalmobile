import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vaasal_mobile/core/format.dart';
import 'package:vaasal_mobile/core/providers.dart';
import 'package:vaasal_mobile/features/plan_ai/data/prompts.dart';
import 'package:vaasal_mobile/main.dart';

import 'support.dart';

const _me = {
  'displayName': 'Mahesh Iyer', 'username': 'mahesh', 'role': 'user', 'agreementAccepted': true, 'availablecredits': 120,
};

Future<FakeFirebaseFirestore> _open(WidgetTester tester, {Map<String, dynamic>? user, bool signedIn = true, double textScale = 1}) async {
  tester.view
    ..physicalSize = const Size(360, 740)
    ..devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final db = FakeFirebaseFirestore();
  if (user != null) await db.doc('vaasal-users/me').set(user);
  await db.doc('vaasal-admin-config/daily-gift').set({'isEnabled': true, 'dailyTokens': 5});
  await tester.pumpWidget(ProviderScope(overrides: [
    firebaseAuthProvider.overrideWithValue(MockFirebaseAuth(signedIn: signedIn, mockUser: MockUser(uid: 'me'))),
    firestoreProvider.overrideWithValue(db),
    prefsProvider.overrideWithValue(await emptyPrefs()),
    promptsProvider.overrideWith((ref) => PlanPrompts.parse(File('assets/prompts/plan_ai.json').readAsStringSync())),
  ], child: const VaasalApp()));
  await tester.pumpAndSettle();
  return db;
}

Future<void> _seed(FakeFirebaseFirestore db) async {
  await db.doc('vaasal-properties/p1').set({
    'userId': 'me', 'title': 'Lake View House', 'propertyType': 'House', 'status': 'Rented Out',
    'address': '12 Lake Road, near the old post office', 'city': 'Kochi', 'isDeleted': false, 'createdAt': 1,
    'tenant': {'name': 'Ravi Kumar', 'rentAmount': 18000, 'phone': '9876543210'},
  });
  await db.doc('vaasal-bills/b1').set({
    'userId': 'me', 'propertyId': 'p1', 'propertyTitle': 'Lake View House', 'title': 'KSEB bill', 'category': 'Electricity',
    'amount': 2450, 'status': 'Pending', 'dueDate': isoDate(today()),
  });
}

void main() {
  testWidgets('signed out: opens on sign-in and checks the form', (tester) async {
    await _open(tester, signedIn: false);
    expect(find.text('Sign in to Vaasal'), findsOneWidget);
    await tester.tap(find.text('Sign in'));
    await tester.pump();
    expect(find.text('Enter a valid email address'), findsOneWidget);
  });

  testWidgets('a new person claims a username, accepts the terms and lands on home', (tester) async {
    final db = await _open(tester, user: {'displayName': 'Asha', 'role': 'user', 'agreementAccepted': false});
    expect(find.text('Choose your username'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Asha_K');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Claim username'));
    await tester.pumpAndSettle();
    expect(find.text('I have read and agree to these terms'), findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(find.text('Accept and continue'));
    await tester.pumpAndSettle();
    expect(find.text('Add your first property'), findsOneWidget);
    expect((await db.doc('vaasal-usernames/asha_k').get()).data()?['uid'], 'me');
  });

  testWidgets('admins are sent to the web console', (tester) async {
    await _open(tester, user: {..._me, 'role': 'admin'});
    expect(find.text('Admin accounts use the web console'), findsOneWidget);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('every tab and property section fits a small phone at ${scale}x text', (tester) async {
      final db = await _open(tester, user: _me, textScale: scale);
      await _seed(db);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Home');
      expect(find.text('Bills to pay'), findsOneWidget);
      for (final tab in ['Plan AI', 'Explore', 'Chats', 'Properties']) {
        await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tab)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: tab);
      }
      await tester.tap(find.text('Lake View House').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Overview');
      await tester.scrollUntilVisible(find.text('Tenant: Ravi Kumar'), 100, scrollable: find.byType(Scrollable).first);
      for (final tab in ['Bills', 'Rent', 'Jobs', 'Documents', 'Warranties', 'Memories']) {
        final target = find.widgetWithText(Tab, tab);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: tab);
      }
    });
  }

  testWidgets('a landlord opens Rent and confirms a payment', (tester) async {
    final db = await _open(tester, user: _me);
    await _seed(db);
    for (final (i, status) in ['requested', 'paid', 'received'].indexed) {
      await db.doc('vaasal-rent-requests/r$i').set({
        'requesterUid': 'me', 'requesterName': 'Mahesh', 'payerUid': 't', 'payerName': 'Ravi', 'propertyId': 'p1', 'unitId': null,
        'propertyTitle': 'Lake View House', 'title': 'Rent $i', 'amount': 18000, 'status': status, 'dueDate': isoDate(today()), 'createdAt': i,
      });
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Rent to collect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rent to collect'));
    await tester.pumpAndSettle();
    expect(find.text('To collect'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Received'));
    await tester.pumpAndSettle();
    expect((await db.doc('vaasal-rent-requests/r1').get()).data()?['status'], 'received');
  });

  testWidgets('a job thread shows every kind of entry, and sends a note', (tester) async {
    final db = await _open(tester, user: _me);
    await _seed(db);
    await db.doc('vaasal-jobs/j1').set({
      'userId': 'me', 'propertyId': 'p1', 'propertyTitle': 'Lake View House', 'title': 'Roof', 'kind': 'job', 'status': 'Open', 'createdAt': 1,
    });
    final entries = [
      {'type': 'text', 'text': 'Starts Monday'},
      {'type': 'material', 'material': {'name': 'Tiles', 'cost': 400}},
      {'type': 'payment', 'payment': {'amount': 300, 'paidTo': 'Suresh'}},
      {'type': 'income', 'income': {'amount': 200, 'source': 'Insurer'}},
      {'type': 'expense', 'expense': {'title': 'Lorry', 'amount': 100}},
      {'type': 'file', 'attachment': {'name': 'quote.pdf', 'url': 'x', 'type': 'application/pdf'}},
    ];
    for (final (i, e) in entries.indexed) {
      await db.collection('vaasal-jobs/j1/entries').add({...e, 'createdAt': i + 2, 'createdBy': {'uid': 'me', 'name': 'Mahesh'}});
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Roof'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final text in ['Starts Monday', 'Tiles', 'Payment to Suresh', 'Received from Insurer', 'Lorry', 'quote.pdf']) {
      expect(find.text(text, skipOffstage: false), findsOneWidget, reason: text);
    }
    await tester.enterText(find.byType(TextField), 'Done for today');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(find.text('Done for today'), findsOneWidget);
    expect((await db.doc('vaasal-jobs/j1').get()).data()?['lastEntryPreview'], 'Done for today');
  });

  testWidgets('marks a bill paid from home', (tester) async {
    final db = await _open(tester, user: _me);
    await _seed(db);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bills to pay'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('KSEB bill'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as paid'));
    await tester.pumpAndSettle();
    expect((await db.doc('vaasal-bills/b1').get()).data()?['status'], 'Paid');
    expect(find.text('KSEB bill'), findsNothing);
    expect(find.text('All paid.'), findsOneWidget);
  });

  testWidgets('a tenant without a property still sees rent to pay, and profile opens from home', (tester) async {
    final db = await _open(tester, user: _me);
    await db.doc('vaasal-rent-requests/r').set({
      'requesterUid': 'l', 'requesterName': 'Asha', 'payerUid': 'me', 'payerName': 'Mahesh', 'propertyId': 'x', 'unitId': null,
      'propertyTitle': 'Palm Flat', 'title': 'January rent', 'amount': 12000, 'status': 'requested', 'dueDate': isoDate(today()), 'createdAt': 1,
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rent to pay'));
    await tester.pumpAndSettle();
    expect(find.text('January rent'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('@mahesh'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Sign out'), 100, scrollable: find.byType(Scrollable).first);
    expect(tester.takeException(), isNull);
  });
}
