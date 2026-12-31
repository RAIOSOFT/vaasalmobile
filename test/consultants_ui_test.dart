import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vaasal_mobile/core/providers.dart';
import 'package:vaasal_mobile/main.dart';

import 'support.dart';

// One grey pixel, saved the way the web saves small pictures.
const _pixel = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

Future<FakeFirebaseFirestore> _open(WidgetTester tester, {double textScale = 1}) async {
  tester.view
    ..physicalSize = const Size(360, 740)
    ..devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final db = FakeFirebaseFirestore();
  await db.doc('vaasal-users/me').set({
    'displayName': 'Mahesh Iyer', 'username': 'mahesh', 'role': 'user', 'agreementAccepted': true, 'availablecredits': 120,
  });
  await db.doc('vaasal-consultant/anil').set({
    'name': 'Anil Menon', 'firmName': 'Menon and Partners Architecture Studio', 'consultantType': 'Architect', 'category': 'Design Architects',
    'status': 'Approved', 'createdBy': 'anil-uid', 'experienceYears': '10+', 'rating': 4.5, 'reviewCount': 2, 'availableNow': true,
    'location': 'Kochi, Kerala', 'skills': ['Tropical homes', 'Renovation of traditional nalukettu houses'], 'bio': 'We design homes for the monsoon.',
    'serviceLocations': [{'city': 'Thrissur', 'state': 'Kerala'}], 'avatarUrl': _pixel, 'coverImageUrl': _pixel, 'followersCount': 0,
    'socials': {'website': 'menon.example'},
  });
  await db.doc('vaasal-consultant/bina').set({
    'name': 'Bina Das', 'category': 'Structural Engineers', 'status': 'Pending', 'createdBy': 'b', 'location': 'Chennai', 'rating': 5.0, 'reviewCount': 0,
  });
  await db.doc('vaasal-consultant/gone').set({'name': 'Rejected Person', 'status': 'Rejected', 'createdBy': 'g'});
  await db.doc('vaasal-consultant/anil/projects/p1').set({
    'name': 'Courtyard House', 'category': 'Residential', 'city': 'Kochi', 'status': 'Completed', 'coverImage': _pixel, 'galleryImages': [_pixel, 'bad'],
    'beforeAfterImages': [{'before': _pixel, 'after': _pixel}], 'metrics': {'area': '2,400 sq.ft', 'budget': '₹85 lakh'}, 'timestamp': 1,
    'attachments': [{'name': 'Plans.pdf', 'fileUrl': 'https://files.example/a.pdf'}],
  });
  await db.doc('vaasal-consultant/anil/projects/p2').set({'name': 'Private House', 'visibility': 'Private', 'timestamp': 2});
  await db.doc('vaasal-consultant/anil/posts/x').set({
    'caption': 'Roof tiles are up', 'images': [_pixel, _pixel], 'timestamp': nowMs(), 'likes': 0, 'likedByUids': <String>[], 'comments': <Object>[],
    'taggedProjectId': 'p1', 'taggedProjectName': 'Courtyard House',
  });
  await db.collection('vaasal-consultant/anil/reviews').add({'reviewerName': 'Leela', 'rating': 4, 'comment': 'Patient and clear', 'createdAt': 5});
  await tester.pumpWidget(ProviderScope(overrides: [
    firebaseAuthProvider.overrideWithValue(MockFirebaseAuth(signedIn: true, mockUser: MockUser(uid: 'me'))),
    firestoreProvider.overrideWithValue(db),
    prefsProvider.overrideWithValue(await emptyPrefs()),
  ], child: const VaasalApp()));
  await tester.pumpAndSettle();
  return db;
}

Finder _tab(String label) => find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('find, follow and message a consultant at ${scale}x text', (tester) async {
      final db = await _open(tester, textScale: scale);
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$f');
      }

      await tap(_tab('Explore'));
      expect(find.text('Rejected Person', skipOffstage: false), findsNothing);
      await tester.enterText(find.byType(TextField), 'architect in thrissur');
      await tester.pumpAndSettle();
      expect(find.text('Bina Das', skipOffstage: false), findsNothing);
      await tap(find.text('Menon and Partners Architecture Studio'));

      await tap(find.widgetWithText(FilledButton, 'Follow'));
      expect(find.text('Following'), findsWidgets);
      expect((await db.doc('vaasal-users/me').get()).data()?['followedConsultants'], ['anil']);
      final follower = (await db.doc('vaasal-consultant/anil/followers/me').get()).data()!;
      expect(follower.keys, isNot(contains('email')));

      expect(find.text('Private House', skipOffstage: false), findsNothing);
      for (final tab in ['Posts', 'About', 'Reviews', 'Projects']) {
        await tap(find.widgetWithText(Tab, tab));
      }
      await tester.dragUntilVisible(find.text('Courtyard House'), find.byType(NestedScrollView), const Offset(0, -150));
      await tap(find.text('Courtyard House'));
      await tester.scrollUntilVisible(find.text('Plans.pdf'), 200, scrollable: find.byType(Scrollable).first);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.dragUntilVisible(find.text('Message'), find.byType(NestedScrollView), const Offset(0, 200));
      await tap(find.text('Message'));
      await tap(find.text('Send'));
      expect(find.text('Enter message'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), 'Can you see my plot?');
      await tap(find.text('Send'));
      expect(find.text('Can you see my plot?'), findsOneWidget);
      expect(find.text('Your enquiry'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'It is in Kochi');
      await tap(find.byTooltip('Send'));
      expect(find.text('It is in Kochi'), findsOneWidget);
      expect((await db.collection('vaasal-consultant-enquiries').get()).docs, hasLength(1));
    });
  }

  testWidgets('a post from someone followed shows on home, and takes likes, comments and replies', (tester) async {
    final db = await _open(tester);
    await db.doc('vaasal-users/me').update({'followedConsultants': ['anil']});
    await tester.pumpAndSettle();
    final home = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.byTooltip('Like'), 200, scrollable: home);
    expect(find.textContaining('Roof tiles are up', findRichText: true), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Like'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Like'));
    await tester.pumpAndSettle();
    expect(find.text('1 like'), findsOneWidget);
    expect((await db.doc('vaasal-consultant/anil/posts/x').get()).data()?['likedByUids'], ['me']);
    await tester.tap(find.byTooltip('Comments'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Which tiles?');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(find.text('Reply'), find.byType(ListView).last, const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();
    expect(find.text('Replying to mahesh'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Found them');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final post = (await db.doc('vaasal-consultant/anil/posts/x').get()).data()!;
    expect(((post['comments'] as List).single as Map)['replies'], hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a consultant sees a customer enquiry as unread, reads it and answers', (tester) async {
    final db = await _open(tester);
    await db.doc('vaasal-consultant-enquiries/ENQ-1').set({
      'id': 'ENQ-1', 'consultantId': 'mine', 'consultantName': 'Me', 'consultantCreatedBy': 'me', 'customerUid': 'leela', 'customerName': 'Leela',
      'status': 'Pending', 'timestamp': 5, 'lastMessage': 'Are you free in May?', 'unreadForUids': ['me'],
      'messages': [{'id': 'msg-1', 'sender': 'buyer', 'senderName': 'Leela', 'text': 'Are you free in May?', 'timestamp': '09:00 AM'}],
    });
    await db.doc('vaasal-consultant-enquiries/ENQ-2').set({'customerUid': 'me', 'consultantName': 'Never written to', 'messages': <Object>[]});
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(NavigationBar), matching: find.text('1')), findsWidgets);
    await tester.tap(_tab('Chats'));
    await tester.pumpAndSettle();
    expect(find.text('Never written to'), findsNothing);
    await tester.tap(find.text('Leela'));
    await tester.pumpAndSettle();
    expect((await db.doc('vaasal-consultant-enquiries/ENQ-1').get()).data()?['unreadForUids'], isEmpty);
    await tester.enterText(find.byType(TextField), 'Yes, from the 5th');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final data = (await db.doc('vaasal-consultant-enquiries/ENQ-1').get()).data()!;
    expect([data['unreadForUids'], ((data['messages'] as List).last as Map)['sender']], [['leela'], 'seller']);
  });

  testWidgets('a customer confirms the consultant and leaves a review', (tester) async {
    final db = await _open(tester);
    await db.doc('vaasal-consultant-enquiries/ENQ-1').set({
      'id': 'ENQ-1', 'consultantId': 'anil', 'consultantName': 'Anil Menon', 'consultantCreatedBy': 'anil-uid', 'customerUid': 'me',
      'customerName': 'Mahesh', 'status': 'Pending', 'timestamp': 5, 'lastMessage': 'Hi', 'unreadForUids': <String>[],
      'messages': [{'id': 'msg-1', 'sender': 'buyer', 'senderName': 'Mahesh', 'text': 'Hi', 'timestamp': '09:00 AM'}],
    });
    await tester.pumpAndSettle();
    await tester.tap(_tab('Chats'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Anil Menon'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Conversation options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm consultant'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Post review'));
    await tester.pumpAndSettle();
    expect(find.text('Choose from 1 to 5 stars.'), findsOneWidget);
    await tester.tap(find.byTooltip('4 stars'));
    await tester.tap(find.text('Post review'));
    await tester.pumpAndSettle();
    expect((await db.doc('vaasal-consultant/anil/reviews/me').get()).data()?['rating'], 4);
    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.text('Mahesh Iyer confirmed the consultation.'), findsOneWidget);
  });
}
