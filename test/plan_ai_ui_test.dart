import 'dart:convert';
import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vaasal_mobile/core/providers.dart';
import 'package:vaasal_mobile/core/uploads.dart';
import 'package:vaasal_mobile/core/widgets.dart';
import 'package:vaasal_mobile/features/plan_ai/data/plan_api.dart';
import 'package:vaasal_mobile/features/plan_ai/data/prompts.dart';
import 'package:vaasal_mobile/main.dart';

import 'support.dart';

class _Services {
  final calls = <(String, Map<String, dynamic>)>[];
  bool down = false;

  late final client = MockClient((request) async {
    final body = jsonDecode(request.body) as Map<String, dynamic>, path = request.url.path;
    calls.add((path, body));
    if (down && path != '/relevant/plans') return http.Response('{"error":"internal"}', 500);
    final n = calls.length;
    return http.Response(
        jsonEncode(switch (path) {
          '/generatePlan' => {'imageurl': 'https://img.test/plan$n.png'},
          '/room' => {'success': true, 'imageUrl': 'https://img.test/room$n.png'},
          '/describe' || '/compare' => {
              'response': jsonEncode({
                'detailedcontent': {'bedrooms': 3, 'kitchenSize': 'Large', 'remarks': ''},
                'description': {'bedrooms': 3},
                'aiChanges': path == '/compare' ? 'The stairs moved east.' : 'Should not show for a new plan.',
                'suggestedPrompt': 'Add a balcony to the main bedroom.',
              }),
            },
          _ => {'status': false},
        }),
        200);
  });
}

class _Uploads implements Uploader {
  @override
  Future<StoredFile> upload(String folder, PickedMedia media, {int index = 0, String? fileName}) async =>
      StoredFile(name: media.name, url: 'https://img.test/$folder/$fileName', path: '$folder/$fileName', size: media.bytes.length, type: media.type);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<(FakeFirebaseFirestore, _Services)> _open(WidgetTester tester, {int tokens = 200, double textScale = 1}) async {
  tester.view
    ..physicalSize = const Size(360, 740)
    ..devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final db = FakeFirebaseFirestore(), services = _Services();
  await db.doc('vaasal-users/me').set({
    'displayName': 'Mahesh Iyer', 'username': 'mahesh', 'role': 'user', 'agreementAccepted': true, 'availablecredits': tokens, 'email': 'me@example.test',
  });
  final prompts = File('assets/prompts/plan_ai.json').readAsStringSync();
  await tester.pumpWidget(ProviderScope(overrides: [
    firebaseAuthProvider.overrideWithValue(MockFirebaseAuth(signedIn: true, mockUser: MockUser(uid: 'me'))),
    firestoreProvider.overrideWithValue(db),
    prefsProvider.overrideWithValue(await emptyPrefs()),
    httpClientProvider.overrideWithValue(services.client),
    uploaderProvider.overrideWithValue(_Uploads()),
    planUrlsProvider.overrideWithValue((
      similar: 'https://ai.test/relevant', draw: 'https://ai.test/generatePlan', describe: 'https://ai.test/describe',
      compare: 'https://ai.test/compare', room: 'https://ai.test/room',
    )),
    promptsProvider.overrideWith((ref) => PlanPrompts.parse(prompts)),
  ], child: const VaasalApp()));
  await tester.pumpAndSettle();
  await _tap(tester, find.descendant(of: find.byType(NavigationBar), matching: find.text('Plan AI')));
  return (db, services);
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// Scrolls the screen on top to something further down its list.
Future<void> _reach(WidgetTester tester, Finder target) async {
  await tester.dragUntilVisible(target, find.byType(ListView).last, const Offset(0, -120));
  await tester.pumpAndSettle();
}

Future<num> _balance(FakeFirebaseFirestore db) async => (await db.doc('vaasal-users/me').get()).data()!['availablecredits'] as num;
Future<List<Map<String, dynamic>>> _rows(FakeFirebaseFirestore db, String path) async =>
    [for (final d in (await db.collection(path).get()).docs) d.data()];

void main() {
  testWidgets('draws a plan, takes the tokens, changes it and saves it', (tester) async {
    final (db, services) = await _open(tester);
    await _tap(tester, find.text('2'));
    await _tap(tester, find.text('South'));
    await _reach(tester, find.text('Draw plan · 50 tokens'));
    await _tap(tester, find.text('Draw plan · 50 tokens'));

    expect(find.text('2 BHK, South facing, 1,500 sqft'), findsOneWidget);
    expect(services.calls.map((c) => c.$1), ['/relevant/plans', '/generatePlan', '/describe']);
    expect(services.calls[1].$2['prompt'], contains('SOUTH-FACING'));
    expect(await _balance(db), 150);
    final use = (await _rows(db, 'vaasal-usage-history')).single;
    expect((use['userid'], use['creditsDeducted'], use['aiBit'], use['opKey'], use['action']), ('me', 50, 'vihara', 'generate_floorplan', 'generate'));
    var history = await _rows(db, 'vaasal-users/me/planai-history');
    expect((history.single['actionType'], history.single['configuration'], history.single['detailedcontent']['kitchenSize']), ('generate', '2', 'Large'));
    expect(find.text('Should not show for a new plan.'), findsNothing);

    await _tap(tester, find.text('Change something · 30 tokens'));
    await tester.enterText(find.widgetWithText(TextField, 'What should change?'), 'Bigger kitchen');
    await _tap(tester, find.text('Change plan · 30 tokens'));
    expect(await _balance(db), 120);
    expect(services.calls.last.$1, '/compare');
    expect(services.calls[3].$2['prompt'], contains('General Request: Bigger kitchen'));
    expect(find.text('2. Changed'), findsOneWidget);
    await _reach(tester, find.text('The stairs moved east.'));

    await _tap(tester, find.text('Save plan'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Save'));
    final saved = (await _rows(db, 'vaasal-savedplans/me/savedplans')).single;
    expect((saved['ownerEmail'], saved['planType'], saved['category'], (saved['imagearray'] as List).length), ('me@example.test', 'modification', 'Floor Plan', 1));
    expect(jsonDecode(saved['desc'] as String)['bedrooms'], 2);
    expect(find.text('Saved'), findsOneWidget);
    expect((await _rows(db, 'vaasal-collaborators/${saved['id']}/members')).single['role'], 'Owner');
  });

  testWidgets('a failed plan costs nothing and can be tried again', (tester) async {
    final (db, services) = await _open(tester);
    services.down = true;
    await _reach(tester, find.text('Draw plan · 50 tokens'));
    await _tap(tester, find.text('Draw plan · 50 tokens'));
    expect(find.text("Plan AI couldn't finish this. Please try again."), findsOneWidget);
    expect(await _balance(db), 200);
    expect(await _rows(db, 'vaasal-usage-history'), isEmpty);
    services.down = false;
    await _tap(tester, find.text('Try again'));
    expect(find.text('3 BHK, North facing, 1,500 sqft'), findsOneWidget);
    expect(await _balance(db), 150);
  });

  testWidgets('without enough tokens nothing is sent', (tester) async {
    final (db, services) = await _open(tester, tokens: 20);
    await _reach(tester, find.text('Draw plan · 50 tokens'));
    await _tap(tester, find.text('Draw plan · 50 tokens'));
    expect(find.text('This needs 50 tokens. You have 20.'), findsOneWidget);
    expect(services.calls, isEmpty);
    await _tap(tester, find.text('See my tokens'));
    expect(find.text('tokens available'), findsOneWidget);
    expect(await _balance(db), 20);
  });

  testWidgets('designs a room from a sample and restyles it', (tester) async {
    final (db, services) = await _open(tester);
    await _tap(tester, find.text('Room design'));
    await _reach(tester, find.text('Design room · 50 tokens'));
    await _tap(tester, find.text('Design room · 50 tokens'));
    expect(services.calls, isEmpty, reason: 'A photo is needed first');
    expect(find.text('Add a photo or choose a sample'), findsOneWidget);
    await _tap(tester, find.text('Sample'));
    await _tap(tester, find.text('Studio Kitchen'));
    await _reach(tester, find.text('Design room · 50 tokens'));
    await _tap(tester, find.text('Design room · 50 tokens'));
    expect(find.text('Kitchen - Modern Minimalist'), findsOneWidget);
    expect((services.calls.single.$2['roomType'], services.calls.single.$2['isModification']), ('Kitchen', false));
    expect(await _balance(db), 150);

    await _tap(tester, find.text('Change the design · 30 tokens'));
    await _tap(tester, find.text('Contemporary Chandelier'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Change design · 30 tokens'));
    expect((services.calls.last.$2['isModification'], services.calls.last.$2['imageUrl']), (true, 'https://img.test/room1.png'));
    expect(services.calls.last.$2['prompt'], contains('"Contemporary Chandelier"'));
    expect(await _balance(db), 120);
    expect((await _rows(db, 'vaasal-users/me/planai-history')).map((h) => h['model']), everyElement('vimana'));
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('every Plan AI screen fits a small phone at ${scale}x text', (tester) async {
      final (_, _) = await _open(tester, textScale: scale);
      void fits(String screen) {
        final e = tester.takeException();
        expect(e, isNull, reason: '$screen: ${e is FlutterError ? e.toStringDeep() : ''}');
      }

      fits('Floor plan form');
      await _reach(tester, find.textContaining('Draw plan'));
      await _tap(tester, find.textContaining('Draw plan'));
      fits('Floor plan');
      await _reach(tester, find.text('Copy'));
      fits('Floor plan, lower half');
      await tester.dragUntilVisible(find.textContaining('Change something'), find.byType(ListView).last, const Offset(0, 120));
      await _tap(tester, find.textContaining('Change something'));
      fits('Change the plan');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Save plan'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Save'));
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.dragUntilVisible(find.text('Room design'), find.byType(ListView).first, const Offset(0, 120));
      await _tap(tester, find.text('Room design'));
      await _tap(tester, find.text('Sample'));
      await _tap(tester, find.text('Blank Bedroom'));
      fits('Room form');
      await _reach(tester, find.textContaining('Design room'));
      await _tap(tester, find.textContaining('Design room'));
      fits('Room design');
      await _reach(tester, find.textContaining('Change the design'));
      await _tap(tester, find.textContaining('Change the design'));
      fits('Restyle sheet');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      await _tap(tester, find.byTooltip('History'));
      expect(find.byType(AppCard), findsNWidgets(2));
      fits('History');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Saved plans'));
      fits('Saved plans');
      await _tap(tester, find.byType(AppCard).last);
      await _reach(tester, find.text('Details'));
      fits('Saved plan');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _tap(tester, find.byIcon(Icons.toll_outlined));
      expect(find.text('Floor plan'), findsWidgets);
      fits('Tokens');
    });
  }
}
