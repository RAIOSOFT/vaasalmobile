import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vaasal_mobile/core/providers.dart';
import 'package:vaasal_mobile/features/home/data/feed.dart';
import 'package:vaasal_mobile/features/marketplace/data/market.dart';
import 'package:vaasal_mobile/features/marketplace/data/shop_chat.dart';
import 'package:vaasal_mobile/features/auth/app_user.dart';
import 'package:vaasal_mobile/features/marketplace/ui/market_tab.dart';
import 'package:vaasal_mobile/features/posts/post.dart';
import 'package:vaasal_mobile/main.dart';

import 'support.dart';

const _pixel = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

Future<FakeFirebaseFirestore> _data() async {
  final db = FakeFirebaseFirestore();
  await db.doc('vaasal-users/me').set({
    'displayName': 'Mahesh Iyer', 'username': 'mahesh', 'role': 'user', 'agreementAccepted': true, 'availablecredits': 120, 'pincode': '682001',
  });
  await db.doc('vaasal-categories/tiles').set({'id': 'tiles', 'label': 'Tiles and natural stone', 'icon': '🧱'});
  await db.doc('vaasal-mpusers/shop').set({
    'name': 'Kochi Tile and Natural Stone House', 'logo': '🧱', 'banner': 'linear-gradient(red, blue)', 'pincode': '682001', 'contact': '9876500000',
    'location': 'Kochi', 'category': 'Tiles', 'rating': 5, 'reviewCount': 0, 'yearsInBusiness': 12, 'operatingHours': '9 to 7',
    'description': 'Floor tiles.', 'gst': 'SECRET-GST',
  });
  for (var i = 0; i < 30; i++) {
    await db.doc('vaasal-mpproducts/t${'$i'.padLeft(2, '0')}').set({
      'name': i == 27 ? 'Terracotta roof tile' : 'Tile $i', 'supplier': 'Kochi Tile and Natural Stone House', 'businessid': 'shop', 'category': 'tiles',
      'price': i == 0 ? 0 : 60, 'originalPrice': 80, 'image': i.isEven ? _pixel : '🧱', 'rating': 5, 'reviewCount': 0,
      if (i == 3) 'isPromoted': true,
      if (i == 4) 'isDeleted': true,
    });
  }
  await db.doc('vaasal-mpposts/o').set({
    'businessId': 'shop', 'shopName': 'Kochi Tile and Natural Stone House', 'shopLogo': '🧱', 'content': 'Half price on Sunday', 'status': 'published',
    'postType': 'offer', 'mediaUrl': _pixel, 'productId': 't01', 'productName': 'Tile 1', 'productPrice': 60, 'productOriginalPrice': 80,
    'createdAt': '2026-05-01T10:00:00.000Z', 'likesCount': 0, 'likedByUids': <String>[],
  });
  return db;
}

Future<void> _open(WidgetTester tester, FakeFirebaseFirestore db, {double textScale = 1}) async {
  tester.view
    ..physicalSize = const Size(360, 740)
    ..devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(ProviderScope(overrides: [
    firebaseAuthProvider.overrideWithValue(MockFirebaseAuth(signedIn: true, mockUser: MockUser(uid: 'me'))),
    firestoreProvider.overrideWithValue(db),
    prefsProvider.overrideWithValue(await emptyPrefs()),
  ], child: const VaasalApp()));
  await tester.pumpAndSettle();
}

Finder _tab(String label) => find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('search, open a product and its shop, ask a question at ${scale}x text', (tester) async {
      final db = await _data();
      await _open(tester, db, textScale: scale);
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$f');
      }

      await tap(_tab('Explore'));
      await tap(find.widgetWithText(Tab, 'Marketplace'));
      await tester.scrollUntilVisible(find.text('Shops near you'), 100, scrollable: find.descendant(of: find.byType(MarketTab), matching: find.byType(Scrollable)).first);
      await tester.drag(find.byType(MarketTab), const Offset(0, 2000));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'terracotta');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.text('Tile 1'), findsNothing);
      await tap(find.text('Terracotta roof tile'));
      expect(find.text('25% off'), findsWidgets);
      expect(find.textContaining('review'), findsNothing);

      await tap(find.text('Message shop'));
      await tap(find.text('Is this in stock?'));
      await tap(find.text('Send'));
      expect(find.text('Is this in stock?'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'I need 12 boxes');
      await tap(find.byTooltip('Send'));
      expect(find.text('I need 12 boxes'), findsOneWidget);
      final copies = (await db.collection('vaasal-enquiries').get()).docs.map((d) => ShopChat(d.id, d.data())).toList()
        ..sort((a, b) => a.docId.compareTo(b.docId));
      expect([for (final c in copies) (c.received, c.unread, c.messages.length)], [(true, 2, 2), (false, 0, 2)]);

      await tap(find.text('Kochi Tile and Natural Stone House').first);
      for (final tab in ['Posts', 'About', 'Products']) {
        await tap(find.widgetWithText(Tab, tab));
      }
      expect(find.textContaining('SECRET'), findsNothing);
      for (var i = 0; i < 3; i++) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await tap(_tab('Chats'));
      expect(find.text('Terracotta roof tile · I need 12 boxes'), findsOneWidget);
    });
  }

  testWidgets('a shop post on home leads to its product, and the profile lists every part of the app', (tester) async {
    await _open(tester, await _data(), textScale: 2);
    final home = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Ask shop'), 200, scrollable: home);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Ask shop'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Out from under the top bar.
    await tester.drag(home, const Offset(0, 250));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tile 1').first);
    await tester.pumpAndSettle();
    expect(find.text('Message shop'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Shop all'), 200, scrollable: home);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Shop all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shop all'));
    await tester.pumpAndSettle();
    expect(find.text('Tiles, cement, a shop'), findsOneWidget);
    await tester.tap(_tab('Home'));
    await tester.pumpAndSettle();
    await tester.drag(home, const Offset(0, 3000));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Consultants'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a shop answers a customer', (tester) async {
    final db = await _data();
    final repo = ShopChatRepository(db);
    await repo.start(AppUser('leela', {'displayName': 'Leela'}), Product('x', {'name': 'Door', 'businessid': 'me', 'supplier': 'My shop'}), 'Teak?');
    await _open(tester, db);
    await tester.tap(_tab('Chats'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leela'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Yes');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final mine = (await repo.find('leela', 'x'))!;
    expect((mine.status, mine.unread, mine.messages.last.sender), ('Responded', 1, 'seller'));
  });

  group('data', () {
    ProviderContainer container(FakeFirebaseFirestore db) {
      final c = ProviderContainer(overrides: [
        firebaseAuthProvider.overrideWithValue(MockFirebaseAuth(signedIn: true, mockUser: MockUser(uid: 'me'))),
        firestoreProvider.overrideWithValue(db),
      ]);
      addTearDown(c.dispose);
      return c;
    }

    test('products come a page at a time, without repeats or deleted ones', () async {
      final c = container(await _data()), provider = productsProvider((category: 'tiles', nearby: false, words: ''));
      c.listen(provider, (_, _) {});
      expect((await c.read(provider.future)).items.length, lessThan(13));
      while (c.read(provider).requireValue.more) {
        await c.read(provider.notifier).loadMore();
      }
      final ids = [for (final p in c.read(provider).requireValue.items) p.id];
      expect((ids.length, ids.toSet().length, ids.contains('t04')), (29, 29, false));
    });

    test('the feed mixes every kind, newest first, pinned on top, and pages to the end', () async {
      final db = FakeFirebaseFirestore();
      await db.doc('vaasal-consultant/c').set({'name': 'Anil', 'status': 'Approved', 'createdBy': 'x'});
      await db.doc('vaasal-consultant/no').set({'name': 'Turned down', 'status': 'Rejected', 'createdBy': 'y'});
      await db.doc('vaasal-consultant/no/posts/p').set({'caption': 'hidden', 'timestamp': 99000});
      for (var i = 0; i < 10; i++) {
        await db.doc('vaasal-consultant/c/posts/p$i').set({'caption': 'c$i', 'timestamp': i * 3000});
        await db.doc('vaasal-posts/p$i').set({'content': 'v$i', 'status': i == 5 ? 'Draft' : 'Published', 'createdAt': i * 3000 + 1000, 'isPinned': i == 0});
        await db.doc('vaasal-mpposts/p$i').set({
          'content': 's$i', 'status': 'published', 'businessId': 'b', 'createdAt': DateTime.fromMillisecondsSinceEpoch(i * 3000 + 2000, isUtc: true).toIso8601String(),
        });
      }
      final c = container(db)
        ..listen(uidProvider, (_, _) {})
        ..listen(feedProvider, (_, _) {});
      while (c.read(uidProvider) == null) {
        await Future<void>.delayed(Duration.zero);
      }
      final first = await c.read(feedProvider.future);
      expect([for (final p in first.posts) p.caption], ['v0', 's9', 'v9', 'c9', 's8', 'v8', 'c8', 's7', 'v7']);
      while (c.read(feedProvider).requireValue.more) {
        await c.read(feedProvider.notifier).loadMore();
      }
      final all = c.read(feedProvider).requireValue.posts, times = [for (final p in all.skip(1)) p.createdAt];
      expect((all.length, {for (final p in all) p.path}.length), (29, 29));
      expect(times, [...times]..sort((a, b) => b.compareTo(a)));
    });

    test('a like shows at once, and goes back if it could not be saved', () async {
      final c = container(FakeFirebaseFirestore())..listen(uidProvider, (_, _) {});
      while (c.read(uidProvider) == null) {
        await Future<void>.delayed(Duration.zero);
      }
      c.listen(likesProvider, (_, _) {});
      final post = Post('vaasal-consultant/c/posts/gone', {'likes': 3});
      final saving = c.read(likesProvider.notifier).set(post, (on: false, count: 3), on: true);
      expect(c.read(likesProvider)[post.path], (on: true, count: 4));
      await expectLater(saving, throwsA(anything));
      expect(c.read(likesProvider)[post.path], (on: false, count: 3));
    });
  });
}
