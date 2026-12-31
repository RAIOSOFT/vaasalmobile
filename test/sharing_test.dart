import 'dart:convert';
import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vaasal_mobile/core/providers.dart';
import 'package:vaasal_mobile/core/uploads.dart';
import 'package:vaasal_mobile/features/auth/app_user.dart';
import 'package:vaasal_mobile/features/plan_ai/data/plan.dart';
import 'package:vaasal_mobile/features/plan_ai/data/plan_api.dart';
import 'package:vaasal_mobile/features/plan_ai/data/prompts.dart';
import 'package:vaasal_mobile/features/plan_ai/data/sharing.dart';
import 'package:vaasal_mobile/features/plan_ai/ui/plan_widgets.dart';
import 'package:vaasal_mobile/main.dart';

import 'support.dart';

const _pixel = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
final _meera = AppUser('meera', const {'displayName': 'Meera Nair', 'email': 'Meera@example.test', 'availablecredits': 200});
final _asha = AppUser('asha', const {'displayName': 'Asha Pillai', 'email': 'asha.p@example.test', 'availablecredits': 10});

Future<FakeFirebaseFirestore> _data() async {
  final db = FakeFirebaseFirestore();
  for (final (user, handle) in [(_meera, 'meera'), (_asha, 'asha')]) {
    await db.doc('vaasal-users/${user.uid}').set({...user.data, 'username': handle, 'role': 'user', 'agreementAccepted': true});
    await db.doc('vaasal-usernames/$handle').set({'uid': user.uid, 'email': user.email.toLowerCase()});
    await db.doc('vaasal-people/${user.uid}').set({'name': user.name, 'photoURL': '', 'username': handle});
  }
  await db.doc('vaasal-savedplans/meera/savedplans/plan_1').set({
    'id': 'plan_1', 'title': 'Lake house', 'category': 'Floor Plan', 'imagearray': [_pixel], 'planType': 'generation', 'cdate': 1790000000000,
    'desc': '{"floorType":"Ground + 1 floor","builtupArea":"2,450 sqft (228 sqm)","directionFacing":"East","bedrooms":4}',
    'collaborators': <String>[], 'acceptedCollaborators': <String>[], 'ownerEmail': 'Meera@example.test', 'ownerUid': 'meera',
    'customPlanId': null, 'version': 1, 'subversion': false,
  });
  return db;
}

Future<Map<String, dynamic>> _row(FakeFirebaseFirestore db, String path) async => (await db.doc(path).get()).data() ?? const {};
Future<List<PlanMessage>> _chat(FakeFirebaseFirestore db) async =>
    [for (final d in (await db.collection('vaasal-collaborators/plan_1/messages').orderBy('timestamp').get()).docs) PlanMessage(d.id, d.data())];

/// The plan as it stands in the owner's folder.
Future<SharedPlan> _plan(FakeFirebaseFirestore db) async => SharedPlan(groupVersions(
    [for (final d in (await db.collection('vaasal-savedplans/meera/savedplans').get()).docs) SavedPlan(d.id, d.data())]).single);

Future<void> _open(WidgetTester tester, FakeFirebaseFirestore db, AppUser me, {double textScale = 1}) async {
  tester.view
    ..physicalSize = const Size(360, 740)
    ..devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  // Pictures from the web are cached on disk.
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
  final prompts = File('assets/prompts/plan_ai.json').readAsStringSync();
  var drawings = 0;
  final services = MockClient((request) async => http.Response(
      jsonEncode(request.url.path == '/generatePlan'
          ? {'imageurl': 'https://img.test/new${++drawings}.png'}
          : {'response': jsonEncode({'detailedcontent': {'bedrooms': 4}, 'aiChanges': 'The kitchen is wider.'})}),
      200));
  await tester.pumpWidget(ProviderScope(key: UniqueKey(), overrides: [
    firebaseAuthProvider.overrideWithValue(MockFirebaseAuth(signedIn: true, mockUser: MockUser(uid: me.uid, email: me.email))),
    firestoreProvider.overrideWithValue(db),
    prefsProvider.overrideWithValue(await emptyPrefs()),
    uploaderProvider.overrideWithValue(_Uploads()),
    httpClientProvider.overrideWithValue(services),
    planUrlsProvider.overrideWithValue((
      similar: 'https://ai.test/relevant', draw: 'https://ai.test/generatePlan', describe: 'https://ai.test/describe',
      compare: 'https://ai.test/compare', room: 'https://ai.test/room',
    )),
    promptsProvider.overrideWith((ref) => PlanPrompts.parse(prompts)),
  ], child: const VaasalApp()));
  await tester.pumpAndSettle();
}

/// Nothing here uploads; drawings come back as web addresses.
class _Uploads implements Uploader {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Finder _tab(String label) => find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

void main() {
  test('a saved plan is read back as something to draw changes to', () async {
    final plan = (await _plan(await _data())).latest.toFloorPlan();
    expect((plan.spec.area, plan.spec.floors, plan.spec.bhk, plan.spec.facing), (2450, 2, '4+', 'EAST'));
    final bare = SavedPlan('x', const {'title': 'Old plan'}).toFloorPlan().spec;
    expect((bare.area, bare.floors, bare.bhk, bare.facing), (1500, 1, '3', 'NORTH'));
  });

  test('pins sit in the same place as on the web, whatever the shape of the picture', () {
    // The web draws a square picture 200 wide in a frame 300 wide, so its right edge is at 250.
    expect(pinToFrame(const Offset(1, .25), const Size(400, 400)).dx * 300, closeTo(250, .001));
    expect(pinToFrame(const Offset(1, .25), const Size(400, 400)).dy, .25);
    expect(pinToFrame(const Offset(.2, 0), const Size(300, 100)).dy * 200, closeTo(50, .001));
    expect(pinToFrame(const Offset(.2, .7), const Size(300, 200)), const Offset(.2, .7));
    for (final size in const [Size(300, 500), Size(300, 200), Size(900, 200)]) {
      final back = pinFromFrame(pinToFrame(const Offset(.3, .8), size), size);
      expect(back.dx, closeTo(.3, .0001));
      expect(back.dy, closeTo(.8, .0001));
    }
    expect(pinFromFrame(const Offset(0, .5), const Size(200, 400)), const Offset(0, .5));
    expect(pinFromFrame(const Offset(.4, .5), Size.zero), const Offset(.4, .5));
  });

  test('pins use the web\'s 300 by 200 grid, and odd messages do not break the chat', () {
    expect(PlanMessage('a', const {'pinX': 150, 'pinY': 50}).pin, (x: .5, y: .25));
    expect(PlanMessage('a', const {'pinX': 900, 'pinY': -4}).pin, (x: 1.0, y: 0.0));
    final odd = PlanMessage('b', const {'content': 5, 'timestamp': 'soon', 'planId': 12, 'pinX': 3});
    expect((odd.text, odd.at, odd.planId, odd.pin, odd.senderName), ('', 0, '12', null, 'Someone'));
  });

  test('invite, join, leave and remove keep both copies in step', () async {
    final db = await _data(), sharing = SharingRepository(db);
    await sharing.invite(_meera, await _plan(db), _asha);
    var plan = await _plan(db);
    expect([plan.waiting.toList(), plan.members.toList()], [['asha.p@example.test'], <String>[]]);
    // The web finds the group by customPlanId, and shows the invited person their own copy.
    final copy = await _row(db, 'vaasal-savedplans/asha.p@example.test/savedplans/plan_1');
    expect([copy['customPlanId'], copy['title'], copy['ownerUid'], copy['collaborators'], copy['collaboratorRoles']],
        ['plan_1', 'Lake house', 'meera', ['asha.p@example.test'], {'asha.p@example.test': 'Editor'}]);
    await expectLater(sharing.invite(_meera, plan, _asha), throwsA(isA<Exception>()));
    await expectLater(sharing.invite(_meera, plan, _meera), throwsA(isA<Exception>()));
    await expectLater(sharing.invite(_meera, plan, AppUser('p', const {'displayName': 'Phone Only'})), throwsA(isA<Exception>()));

    final invite = SharedPlan([SavedPlan('plan_1', copy)]);
    await sharing.accept(_asha, 'asha.p@example.test', invite);
    plan = await _plan(db);
    expect([plan.waiting.toList(), plan.members.toList()], [<String>[], ['asha.p@example.test']]);
    expect((await _row(db, 'vaasal-collaborators/plan_1/members/asha'))['role'], 'Editor');

    final joined = SharedPlan([SavedPlan('plan_1', await _row(db, 'vaasal-savedplans/asha.p@example.test/savedplans/plan_1'))]);
    await sharing.leave(_asha, 'asha.p@example.test', joined);
    expect((await _plan(db)).shared, isFalse);
    expect(await _row(db, 'vaasal-collaborators/plan_1/members/asha'), isEmpty);
    expect(await _row(db, 'vaasal-savedplans/asha.p@example.test/savedplans/plan_1'), isEmpty);

    await sharing.invite(_meera, await _plan(db), _asha);
    await sharing.remove(await _plan(db), 'asha.p@example.test', 'Asha');
    expect((await _plan(db)).shared, isFalse);
    expect((await _chat(db)).map((m) => m.text), containsAll(['Asha Pillai was invited.', 'Asha Pillai joined.', 'Asha Pillai left.', 'Asha was removed.']));
  });

  test('group tokens move once, never below zero, and every copy shows the same balance', () async {
    final db = await _data(), sharing = SharingRepository(db);
    await sharing.invite(_meera, await _plan(db), _asha);
    await sharing.accept(_asha, 'asha.p@example.test',
        SharedPlan([SavedPlan('plan_1', await _row(db, 'vaasal-savedplans/asha.p@example.test/savedplans/plan_1'))]));
    await expectLater(sharing.addTokens(_meera, (await _plan(db)).group(), 500), throwsA(isA<Exception>()));
    await sharing.addTokens(_meera, (await _plan(db)).group(), 80);
    expect((await _row(db, 'vaasal-users/meera'))['availablecredits'], 120);
    expect(await sharing.addVersion(_meera, await _plan(db), imageUrl: 'https://img.test/2.png', notes: const {'aiChanges': 'Wider'}), 2);

    var plan = await _plan(db);
    expect([plan.versions.length, plan.latest.version, plan.latest.rootId, plan.groupId, plan.latest.groupTokens], [2, 2, 'plan_1', 'plan_1', 80]);
    await expectLater(sharing.addVersion(_meera, plan, imageUrl: 'https://img.test/2.png', notes: const {}), throwsA(isA<Exception>()));
    await expectLater(sharing.addVersion(_asha, plan, imageUrl: 'https://img.test/3.png', notes: const {}), throwsA(isA<Exception>()));

    await sharing.charge('asha', 'asha.p@example.test', plan.group(), 30);
    for (final folder in ['meera', 'asha.p@example.test']) {
      for (final v in plan.versions) {
        expect((await _row(db, 'vaasal-savedplans/$folder/savedplans/${v.id}'))['groupTokenPool'], 50, reason: '$folder ${v.id}');
      }
    }
    expect((await _row(db, 'vaasal-users/asha'))['availablecredits'], 10);
    await sharing.charge('asha', 'asha.p@example.test', plan.group(), 90);
    plan = await _plan(db);
    expect(plan.tokens, 0);
  });

  for (final scale in [1.0, 2.0]) {
    Future<void> tap(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$f');
      sleep(const Duration(milliseconds: 2)); // Messages are ordered by the millisecond.
    }

    Future<void> reach(WidgetTester tester, Finder f) async {
      await tester.dragUntilVisible(f, find.byType(ListView).last, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$f');
    }

    testWidgets('the owner shares a plan, chats, adds tokens and keeps a change at ${scale}x text', (tester) async {
      final db = await _data(), sharing = SharingRepository(db);
      await _open(tester, db, _meera, textScale: scale);
      await tap(tester, _tab('Chats'));
      expect(find.text('No conversations yet'), findsOneWidget);
      await tap(tester, _tab('Plan AI'));
      await tap(tester, find.byTooltip('Saved plans'));
      await tap(tester, find.text('Lake house'));
      expect(find.text('Open chat', skipOffstage: false), findsNothing);
      await reach(tester, find.text('Share plan'));
      await tap(tester, find.text('Share plan'));
      await tester.enterText(find.byType(TextFormField), 'nobody');
      await tap(tester, find.text('Invite'));
      expect(find.text('No Vaasal account is called @nobody.'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '@Asha');
      await tap(tester, find.text('Invite'));
      await reach(tester, find.text('Invited, not joined yet'));

      await sharing.accept(_asha, 'asha.p@example.test',
          SharedPlan([SavedPlan('plan_1', await _row(db, 'vaasal-savedplans/asha.p@example.test/savedplans/plan_1'))]));
      sleep(const Duration(milliseconds: 2));
      await sharing.send(_asha, (await _plan(db)).group(), 'Can the kitchen be wider?', pin: (x: .5, y: .5));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      await reach(tester, find.text('Asha Pillai'));
      await reach(tester, find.text('0 group tokens'));
      await tap(tester, find.text('Add tokens'));
      await tester.enterText(find.byType(TextFormField), '500');
      await tap(tester, find.widgetWithText(FilledButton, 'Add tokens'));
      expect(find.text('You have 200'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '60');
      await tap(tester, find.widgetWithText(FilledButton, 'Add tokens'));
      expect(find.text('60 group tokens', skipOffstage: false), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('Shared', findRichText: true), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(NavigationBar), matching: find.text('1')), findsWidgets);
      await tap(tester, _tab('Chats'));
      await tap(tester, find.text('Asha Pillai: Can the kitchen be wider?'));
      expect(find.text('2 people'), findsOneWidget);
      expect((await _chat(db)).last.unread('meera'), isFalse);
      await tap(tester, find.text('See where'));
      expect(find.text('Pinned comment'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Yes, let us try');
      await tap(tester, find.byTooltip('Send'));
      expect(find.text('Yes, let us try'), findsOneWidget);

      await tester.longPress(find.text('Yes, let us try'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Yes, trying now');
      await tap(tester, find.text('Save'));
      expect(find.text('Yes, trying now'), findsOneWidget);

      await tap(tester, find.byTooltip('Add to message'));
      await tap(tester, find.text('Pin a comment'));
      await tap(tester, find.text('Send comment'));
      expect(find.text('Tap the plan to choose a place'), findsOneWidget);
      // Pictures decode outside the test's own clock.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      await tap(tester, find.byType(Image).last);
      await tester.enterText(find.byType(TextField), 'This wall');
      await tap(tester, find.text('Send comment'));
      final pin = (await _chat(db)).last.pin!;
      expect([pin.x, pin.y], [closeTo(.5, .02), closeTo(.5, .02)]);

      await tap(tester, find.byTooltip('Open the plan'));
      await reach(tester, find.text('Change with AI'));
      await tap(tester, find.text('Change with AI'));
      await reach(tester, find.text('Change something · 30 group tokens'));
      await tap(tester, find.text('Change something · 30 group tokens'));
      await tester.enterText(find.byType(TextFormField), 'Make the kitchen wider');
      await tap(tester, find.text('Change plan · 30 group tokens'));
      expect((await _plan(db)).tokens, 30);
      expect((await _row(db, 'vaasal-users/meera'))['availablecredits'], 140);
      final drawn = (await _chat(db)).last;
      expect([drawn.text, drawn.drawn, drawn.notes['aiChanges']], ['Changed the plan: Make the kitchen wider', true, 'The kitchen is wider.']);

      await reach(tester, find.text('Save as a new version'));
      await tap(tester, find.text('Save as a new version'));
      expect((await _plan(db)).latest.version, 2);
      expect((await _row(db, 'vaasal-savedplans/asha.p@example.test/savedplans/${(await _plan(db)).latest.id}'))['version'], 2);
      expect(find.widgetWithText(OutlinedButton, 'Saved'), findsOneWidget);
    });

    testWidgets('an invited person joins, asks for tokens and leaves at ${scale}x text', (tester) async {
      final db = await _data(), sharing = SharingRepository(db);
      await sharing.invite(_meera, await _plan(db), _asha);
      await _open(tester, db, _asha, textScale: scale);
      expect(find.byTooltip('Notifications, 1 waiting'), findsOneWidget);
      await tap(tester, find.byTooltip('Notifications, 1 waiting'));
      expect(find.text('Meera Nair shared Lake house'), findsOneWidget);
      await tap(tester, find.text('Join'));
      expect(find.text('Nothing waiting'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle(const Duration(seconds: 5));

      await tap(tester, _tab('Chats'));
      await tap(tester, find.text('Lake house'));
      expect(find.text('Asha Pillai joined.'), findsOneWidget);
      await tap(tester, find.byTooltip('Open the plan'));
      await reach(tester, find.text('Change with AI'));
      await tap(tester, find.text('Change with AI'));
      await reach(tester, find.textContaining('Another layout · '));
      await tap(tester, find.textContaining('Another layout · '));
      expect(find.text('Not enough group tokens'), findsOneWidget);
      await tap(tester, find.text('Ask the owner'));
      expect((await _chat(db)).last.text, startsWith('Please add tokens'));
      expect(find.text('Save as a new version', skipOffstage: false), findsNothing);

      // What the owner changes shows without the invited person's own copy changing.
      await sharing.addTokens(_meera, (await _plan(db)).group(), 50);
      await db.doc('vaasal-savedplans/asha.p@example.test/savedplans/plan_1').update({'groupTokenPool': 0});
      await tester.pumpAndSettle(const Duration(seconds: 5));
      await tap(tester, find.textContaining('Another layout · '));
      await tap(tester, find.text('Use 50 tokens'));
      expect((await _plan(db)).tokens, 0);
      expect((await _row(db, 'vaasal-users/asha'))['availablecredits'], 10);
      expect((await _chat(db)).last.picture, 'https://img.test/new1.png');

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip('Plan options'));
      await tap(tester, find.text('Leave plan'));
      await tap(tester, find.text('Leave'));
      expect(tester.takeException(), isNull);
      expect(find.text('Chat not found'), findsOneWidget);
      expect((await _plan(db)).shared, isFalse);
    });
  }
}
