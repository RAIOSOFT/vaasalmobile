import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vaasal_mobile/core/motion.dart';
import 'package:vaasal_mobile/core/picture.dart';
import 'package:vaasal_mobile/core/providers.dart';
import 'package:vaasal_mobile/features/marketplace/data/market.dart';
import 'package:vaasal_mobile/features/marketplace/ui/product_screen.dart';
import 'package:vaasal_mobile/main.dart';

import 'support.dart';

String _pixel() =>
    ['data:image/png;base64,', 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='].join();

void main() {
  testWidgets('a picture saved as text is unpacked once', (tester) async {
    expect(pictureProvider(_pixel()), pictureProvider(_pixel()));
    expect(pictureProvider('data:image/png;base64,other'), isNot(pictureProvider(_pixel())));
    expect(pictureProvider(''), isNull);

    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(home: AppPicture(_pixel(), label: 'one')));
      await precacheImage(ResizeImage.resizeIfNeeded(1600, null, pictureProvider(_pixel())!), tester.element(find.byType(AppPicture)));
    });
    // Shown again elsewhere, it is there on the first frame.
    await tester.pumpWidget(MaterialApp(home: Center(child: AppPicture(_pixel(), label: 'two'))));
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
  });

  testWidgets('a damaged picture says so', (tester) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(const MaterialApp(home: AppPicture('data:image/png;base64,***', label: 'x')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(find.text("Picture couldn't load"), findsOneWidget);
  });

  testWidgets('a product opens with what was on screen, its picture flying across', (tester) async {
    tester.view
      ..physicalSize = const Size(360, 740)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = FakeFirebaseFirestore();
    await db.doc('vaasal-users/me').set({'displayName': 'Me', 'username': 'me', 'role': 'user', 'agreementAccepted': true});
    await db.doc('vaasal-mpproducts/a').set({'name': 'Grey tile', 'supplier': 'Shop', 'businessid': 's', 'price': 60, 'image': _pixel()});
    await tester.pumpWidget(ProviderScope(overrides: [
      firebaseAuthProvider.overrideWithValue(MockFirebaseAuth(signedIn: true, mockUser: MockUser(uid: 'me'))),
      firestoreProvider.overrideWithValue(db),
      prefsProvider.overrideWithValue(await emptyPrefs()),
    ], child: const VaasalApp()));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Explore')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Marketplace'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grey tile'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.descendant(of: find.byType(ProductScreen), matching: find.byType(PictureHero)), findsOneWidget);
    expect(find.descendant(of: find.byType(ProductScreen), matching: find.byType(Shimmer)), findsNothing);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('data stays for a while after its screen closes, but not past signing out', () async {
    final db = FakeFirebaseFirestore(), auth = MockFirebaseAuth(signedIn: true, mockUser: MockUser(uid: 'me'));
    await db.doc('vaasal-mpproducts/a').set({'name': 'Grey tile', 'businessid': 's', 'price': 60});
    final box = ProviderContainer(overrides: [firebaseAuthProvider.overrideWithValue(auth), firestoreProvider.overrideWithValue(db)]);
    addTearDown(box.dispose);
    final user = box.listen(uidProvider, (_, _) {});
    await box.read(authUserProvider.future);
    expect(user.read(), 'me');
    final open = box.listen(shopProductsProvider('s'), (_, _) {});
    expect(await box.read(shopProductsProvider('s').future), hasLength(1));
    open.close();
    await Future<void>.delayed(Duration.zero);
    await box.pump();

    await db.doc('vaasal-mpproducts/b').set({'name': 'Blue tile', 'businessid': 's', 'price': 60});
    expect(await box.read(shopProductsProvider('s').future), hasLength(1), reason: 'kept, not read again');
    await auth.signOut();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await box.read(shopProductsProvider('s').future), hasLength(2), reason: 'read afresh after signing out');
  });
}
