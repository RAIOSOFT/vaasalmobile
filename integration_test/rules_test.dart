// Runs the app's own repositories against the web app's security rules, in the local emulators:
//   tool/emulators.sh ../gbot
//   flutter test integration_test --dart-define-from-file=env/emulator.json -d <simulator>
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vaasal_mobile/core/bootstrap.dart';
import 'package:vaasal_mobile/core/env.dart';
import 'package:vaasal_mobile/core/format.dart';
import 'package:vaasal_mobile/core/providers.dart';
import 'package:vaasal_mobile/core/recurrence.dart';
import 'package:vaasal_mobile/core/uploads.dart';
import 'package:vaasal_mobile/features/auth/app_user.dart';
import 'package:vaasal_mobile/features/auth/auth_repository.dart';
import 'package:vaasal_mobile/features/auth/people.dart';
import 'package:vaasal_mobile/features/chats/enquiry.dart';
import 'package:vaasal_mobile/features/consultants/data/consultant.dart';
import 'package:vaasal_mobile/features/consultants/data/consultant_repository.dart';
import 'package:vaasal_mobile/features/home/data/feed.dart';
import 'package:vaasal_mobile/features/home_owner/data/bills.dart';
import 'package:vaasal_mobile/features/home_owner/data/documents.dart';
import 'package:vaasal_mobile/features/home_owner/data/jobs.dart';
import 'package:vaasal_mobile/features/home_owner/data/memories.dart';
import 'package:vaasal_mobile/features/home_owner/data/property.dart';
import 'package:vaasal_mobile/features/home_owner/data/property_repository.dart';
import 'package:vaasal_mobile/features/home_owner/data/rent.dart';
import 'package:vaasal_mobile/features/marketplace/data/market.dart';
import 'package:vaasal_mobile/features/marketplace/data/shop_chat.dart';
import 'package:vaasal_mobile/features/plan_ai/data/plan.dart';
import 'package:vaasal_mobile/features/plan_ai/data/plan_api.dart';
import 'package:vaasal_mobile/features/plan_ai/data/plan_repository.dart';
import 'package:vaasal_mobile/features/plan_ai/data/sharing.dart';
import 'package:vaasal_mobile/features/plan_ai/data/specs.dart';
import 'package:vaasal_mobile/features/plan_ai/data/studio.dart';
import 'package:vaasal_mobile/features/posts/post.dart';
import 'package:vaasal_mobile/features/wallet/rewards_repository.dart';
import 'package:vaasal_mobile/features/wallet/wallet_screen.dart';

final _run = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
const _password = 'local-test-only';

Object _value(Object? v) => switch (v) {
      bool() => {'booleanValue': v},
      int() => {'integerValue': '$v'},
      Map() => {'mapValue': {'fields': {for (final e in v.entries) '${e.key}': _value(e.value)}}},
      List() => {'arrayValue': {'values': [for (final x in v) _value(x)]}},
      _ => {'stringValue': '$v'},
    };

/// Writes as an administrator, past the rules: for data the web app or its admins create.
Future<void> _asAdmin(String path, Map<String, Object?> data) async {
  final r = await http.patch(
      Uri.parse('http://${Env.emulatorHost}:8080/v1/projects/${Env.projectId}/databases/(default)/documents/$path'),
      headers: {'Authorization': 'Bearer owner', 'Content-Type': 'application/json'},
      body: jsonEncode({'fields': {for (final e in data.entries) e.key: _value(e.value)}}));
  if (r.statusCode != 200) throw StateError(r.body);
}

final _refused = throwsA(isA<FirebaseException>().having((e) => e.code, 'code', anyOf('permission-denied', 'unauthorized')));

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  FirebaseFirestore db() => FirebaseFirestore.instance;
  late ProviderContainer app;
  late AppUser owner, tenant;

  Future<AppUser> me() async {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    return AppUser(uid, (await db().doc('vaasal-users/$uid').get()).data()!);
  }

  Future<AppUser> become(String who) async {
    await app.read(authRepositoryProvider).signInWithEmail('$who-$_run@example.test', _password);
    final user = await me();
    // The providers follow the auth stream; wait until they have caught up.
    while (app.read(uidProvider) != user.uid) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return user;
  }

  /// The provider's value once [ready]. A listener may first answer from the local cache.
  Future<T> live<T>(StreamProvider<T> provider, [bool Function(T)? ready]) async {
    final sub = app.listen(provider, (_, _) {});
    try {
      for (final clock = Stopwatch()..start(); clock.elapsed < const Duration(seconds: 5);) {
        final state = app.read(provider);
        if (state.hasError) throw state.error!;
        if (state.hasValue && (ready == null || ready(state.requireValue))) return state.requireValue;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      throw StateError('Never became ready. Last value: ${app.read(provider)}');
    } finally {
      sub.close();
    }
  }

  Future<Property> property(String id) async => Property(id, (await db().doc('vaasal-properties/$id').get()).data()!);
  final photo = PickedMedia(name: 'tap.jpg', type: 'image/jpeg', bytes: Uint8List.fromList(List.filled(300, 7)));

  setUpAll(() async {
    if (!Env.useEmulator) throw StateError('Emulators only: use env/emulator.json');
    await bootstrap();
    app = ProviderContainer()..listen(uidProvider, (_, _) {});
    await _asAdmin('vaasal-admin-config/welcome-bonus', {'bonusTokens': 150});
    await _asAdmin('vaasal-admin-config/daily-gift', {'isEnabled': true, 'dailyTokens': 5});
    for (final who in ['owner', 'tenant']) {
      await app.read(authRepositoryProvider).register('$who person', '$who-$_run@example.test', _password);
    }
  });

  test('sign-up: account, welcome bonus, username, agreement', () async {
    final auth = app.read(authRepositoryProvider);
    for (final who in ['tenant', 'owner']) {
      final user = await become(who);
      expect(user.tokens, 150);
      await auth.claimUsername(user.uid, '${who}_$_run');
      await auth.acceptAgreement(user.uid);
      expect((await me()).username, '${who}_$_run');
    }
    owner = await me();
    await auth.updateProfile(owner, name: 'Olive Owner', address: '1 Lake Road', pincode: '682001');
    owner = await me();
    expect(owner.displayName, 'Olive Owner');
    tenant = await app.read(propertyRepositoryProvider).findByUsername('@tenant_$_run');
    await expectLater(auth.claimUsername(owner.uid, 'tenant_$_run'), throwsA(anything));
    await expectLater(db().doc('vaasal-users/${owner.uid}').update({'availablecredits': 99999}), _refused);
  });

  test('profiles: others find a person and see their card, nothing more', () async {
    tenant = await become('tenant');
    final auth = app.read(authRepositoryProvider), digits = '${9000000000 + DateTime.now().millisecondsSinceEpoch % 999999999}';
    await auth.updateProfile(tenant, phone: '+91 $digits', address: 'A private address');
    final other = tenant.uid;

    owner = await become('owner');
    final people = app.read(peopleProvider);
    await expectLater(db().doc('vaasal-users/$other').get(), _refused);
    final card = (await people.card(other))!, found = (await people.byUsername('@TENANT_$_run'))!;
    expect((card.name, card.username, card.email, card.phone), ('tenant person', 'tenant_$_run', '', ''));
    expect((found.uid, found.name, found.email), (other, 'tenant person', 'tenant-$_run@example.test'));
    expect(await people.byUsername('nobody_$_run'), null);
    Future<List<String>> withNumber(String n) async => [for (final d in (await db().collection('vaasal-phones/$n/people').get()).docs) d.id];
    expect(await withNumber(digits), [other]);
    expect((await db().doc('vaasal-emails/tenant-$_run@example.test').get()).data(), {'uid': other});

    // A changed number is no longer found under the old one.
    tenant = await become('tenant');
    await auth.updateProfile(tenant, phone: '');
    expect(await withNumber(digits), isEmpty);
    expect((await me()).address, 'A private address');
    owner = await become('owner');
  });

  test('daily gift: once a day', () async {
    final rewards = app.read(rewardsRepositoryProvider);
    expect(await rewards.claimDaily(owner), 5);
    await expectLater(rewards.claimDaily(owner), _refused);
    owner = await me();
    expect((owner.tokens, owner.dailyStreak), (155, 1));
    expect(await rewards.claimDaily(owner), 0);
  });

  late Property home;
  late Place flat;

  test('property, unit and tenant', () async {
    final repo = app.read(propertyRepositoryProvider);
    final id = await repo.add(owner, {'title': 'Lake View', 'propertyType': 'House', 'status': 'Self Occupied', 'address': '1 Lake Road'});
    home = await property(id);
    await repo.addUnit(home, {'houseNumber': 'Flat 1', 'status': 'Available'});
    var unit = (await live(unitsProvider(id), (u) => u.isNotEmpty)).single;
    await repo.saveTenant(Place(home, unit), const Tenant(name: 'Tina', rentAmount: 9000));
    unit = (await live(unitsProvider(id), (u) => u.single.isRentedOut)).single;
    expect(unit.isRentedOut, isTrue);
    flat = Place(home, unit);
    await repo.setArchived(id, true);
    await repo.setArchived(id, false);
    expect((await property(id)).isArchived, isFalse);
  });

  test('rent: asked, paid, not received, paid again, received', () async {
    final rent = app.read(rentRepositoryProvider), repo = app.read(propertyRepositoryProvider);
    await become('owner');
    // Recorded before the tenant had an account, then handed over once linked.
    final early = await rent.create(owner, flat, amount: 9000, due: today());
    await rent.recordReceived(early, PaymentDetails(date: today(), mode: 'Cash'));
    final linked = Tenant(name: 'Tina', rentAmount: 9000, userId: tenant.uid, username: tenant.username);
    await repo.saveTenant(flat, linked);
    await rent.handOverToTenant(owner.uid, flat, linked);
    flat = Place(home, (await live(unitsProvider(home.id), (u) => u.single.tenant!.isLinked)).single);
    final asked = await rent.create(owner, flat, amount: 9000, due: today());

    await become('tenant');
    var mine = (await live(rentToPayProvider, (l) => l.length == 1)).single;
    expect(mine.id, asked.id);
    await expectLater(rent.confirmReceived(mine), _refused);
    await expectLater(db().doc('vaasal-rent-requests/${mine.id}').update({'amount': 1}), _refused);
    await rent.markPaid(mine, PaymentDetails(date: today(), mode: 'UPI', reference: 'r1', note: 'sent'));

    await become('owner');
    await rent.markNotReceived((await live(rentToCollectProvider, (l) => l.length == 1 && l.single.status == RentStatus.paid)).single, 'nothing yet');
    await become('tenant');
    mine = (await live(rentToPayProvider, (l) => l.length == 1 && l.single.status == RentStatus.notReceived)).single;
    expect(mine.status, RentStatus.notReceived);
    await rent.markPaid(mine, PaymentDetails(date: today(), mode: 'Bank transfer'));
    await become('owner');
    await rent.confirmReceived((await live(rentToCollectProvider, (l) => l.length == 1 && l.single.status == RentStatus.paid)).single);

    final scope = (asTenant: false, propertyId: home.id, unitId: flat.unitId);
    final sub = app.listen(rentHistoryProvider(scope), (_, _) {});
    final page = await app.read(rentHistoryProvider(scope).future);
    sub.close();
    expect(page.items.map((r) => r.status), [RentStatus.received, RentStatus.received]);
    expect(page.items.map((r) => r.payerUid).toSet(), {tenant.uid});
    expect(page.items.first.history.map((h) => h['action']), ['paid', 'not_received', 'paid', 'received']);
  });

  test('repeating rent: catches up, can be declined, cancelled and stopped', () async {
    final rent = app.read(rentRepositoryProvider), t = today();
    await become('owner');
    final start = DateTime(t.year, t.month, t.day - 14);
    final head = await rent.create(owner, flat, amount: 500, due: start, repeat: Frequency.weekly);
    expect(await rent.ensureUpcoming(owner.uid), 2);
    expect(await rent.ensureUpcoming(owner.uid), 0);
    final open = await live(rentToCollectProvider, (l) => l.length == 3);
    await rent.stopRepeating(open.last);
    await rent.cancel(open.last);
    await become('tenant');
    await rent.decline((await live(rentToPayProvider, (l) => l.length == 2)).firstWhere((r) => r.id == head.id), 'moved out');
    await live(rentToPayProvider, (l) => l.length == 1);
  });

  test('bills: add, edit, pay, repeat, delete', () async {
    final bills = app.read(billRepositoryProvider), t = today();
    await become('owner');
    Future<List<Bill>> here(int count) =>
        live(propertyBillsProvider((ownerUid: owner.uid, propertyId: home.id)), (l) => l.length == count);
    final start = DateTime(t.year, t.month, t.day - 7);
    await bills.add({
      'userId': owner.uid, 'propertyId': home.id, 'propertyTitle': home.title, 'title': 'Water', 'category': 'Water', 'amount': 100,
      'dueDate': isoDate(start), 'status': 'Pending', 'recurrence': Recurrence.from(Frequency.weekly, start).toMap(),
    });
    expect(await bills.ensureUpcoming(owner.uid), 2);
    final list = await here(3);
    await bills.markPaid(list.first);
    await bills.markUnpaid(list.first);
    await bills.update(list.first, {'amount': 120, 'notes': null, 'recurrence': null});
    await bills.delete(list.last);
    expect((await here(2)).map((b) => b.amount), [120, 100]);
  });

  late String jobId;

  test('job thread: totals follow entries, an expense becomes a bill, photos upload', () async {
    final jobs = app.read(jobRepositoryProvider), uploader = app.read(uploaderProvider);
    await become('owner');
    jobId = await jobs.add(Place(home), 'Bathroom', JobKind.job);
    Future<Job> job() async => Job(jobId, (await db().doc('vaasal-jobs/$jobId').get()).data()!);
    await jobs.addEntry(owner, jobId, {'type': 'material', 'material': {'name': 'Tiles', 'cost': 4000}});
    await jobs.addEntry(owner, jobId, {'type': 'payment', 'payment': {'amount': 1500, 'paidTo': 'Mason'}});
    await jobs.addExpense(owner, await job(), title: 'Transport', category: 'Maintenance', amount: 300, date: today(), paid: true);
    for (final folder in ['job-photos', 'job-files', 'job-material-attachments', 'job-expense-attachments', 'job-income-attachments', 'job-payment-attachments']) {
      final stored = await uploader.upload('$folder/${owner.uid}/$jobId', photo);
      if (folder == 'job-photos') await jobs.addEntry(owner, jobId, {'type': 'photo', 'attachment': stored.toAttachment()});
    }
    var now = await job();
    expect((now.materials, now.paid, now.preview), (4000, 1800, '📷 Photo'));
    final entries = await live(jobEntriesProvider((jobId: jobId, limit: 40)), (l) => l.length == 4);
    await jobs.deleteEntry(jobId, entries.firstWhere((e) => e.type == 'material'));
    await jobs.update(jobId, {'status': 'Completed'});
    now = await job();
    expect((now.materials, now.status), (0, 'Completed'));
    await live(billsProvider, (l) => l.where((b) => b.data['jobId'] == jobId).length == 1);
  });

  test('documents: encrypted on the way up, readable only by the owner', () async {
    final docs = app.read(documentRepositoryProvider);
    await become('owner');
    final deed = PickedMedia(name: 'deed.pdf', type: 'application/pdf', bytes: Uint8List.fromList(utf8.encode('the sale deed')));
    await docs.add(owner, [deed], title: 'Sale deed', type: 'Title deed', place: Place(home));
    await docs.add(owner, const [], title: 'Fridge', type: 'warranty', place: Place(home), extra: {'expiryDate': '2030-01-01'});
    final list = await live(propertyDocumentsProvider((ownerUid: owner.uid, propertyId: home.id)), (l) => l.length == 2);
    expect(list.where((d) => d.isWarranty).single.title, 'Fridge');
    final saved = list.firstWhere((d) => !d.isWarranty);
    final path = saved.files.single['storagePath'] as String;
    final raw = await FirebaseStorage.instance.ref(path).getData();
    expect(utf8.decode(raw!, allowMalformed: true), isNot(contains('sale deed')));
    expect(utf8.decode(await docs.open(saved, saved.files.single)), 'the sale deed');
    expect((await me()).storageUsed, deed.bytes.length);
    await become('tenant');
    await expectLater(FirebaseStorage.instance.ref(path).getData(), _refused);
    await become('owner');
    await docs.delete(saved);
    expect((await me()).storageUsed, 0);
  });

  test('memories and the other upload folders', () async {
    final uploader = app.read(uploaderProvider);
    await become('owner');
    final memories = app.read(memoryRepositoryProvider), key = (ownerUid: owner.uid, propertyId: home.id);
    await memories.add(owner.uid, Place(home), [photo], caption: 'Housewarming', date: today());
    final saved = (await live(memoriesProvider(key), (l) => l.isNotEmpty)).single;
    expect(saved.images, hasLength(1));
    await memories.delete(saved.id);
    await uploader.upload('bill-attachments/${owner.uid}', photo);
    await uploader.upload('vaasal-properties/${owner.uid}/${home.id}', photo);
    await uploader.upload('profile_avatars', photo, fileName: 'avatar_${owner.uid}_1.jpg');
  });

  test('sharing: invite, accept, and only the shared parts', () async {
    final share = {'role': 'viewer', 'status': 'pending', 'invitedAt': 1, 'permissions': {'overview': true, 'bills': true, 'jobs': false}};
    await _asAdmin('vaasal-properties/${home.id}/collaborators/${tenant.uid}', {...share, 'uid': tenant.uid});
    await _asAdmin('vaasal-users/${tenant.uid}/sharedProperties/${home.id}', {...share, 'propertyId': home.id});
    await become('tenant');
    final invite = (await live(invitesProvider, (l) => l.isNotEmpty)).single;
    expect((invite.title, invite.editor), ('Lake View', false));
    await app.read(propertyRepositoryProvider).answerInvite(tenant.uid, home.id, accept: true);

    final sub = app.listen(propertiesProvider, (_, _) {});
    for (var i = 0; i < 250 && (app.read(propertiesProvider).value ?? const []).isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final shared = app.read(propertiesProvider).value!.single;
    sub.close();
    expect((shared.access.isOwner, shared.access.canEdit(PropertyModule.bills)), (false, false));
    final bills = await live(propertyBillsProvider((ownerUid: owner.uid, propertyId: home.id)), (l) => l.isNotEmpty);
    await expectLater(app.read(billRepositoryProvider).markPaid(bills.first), _refused);
    await expectLater(db().collection('vaasal-jobs').where('propertyId', isEqualTo: home.id).where('userId', isEqualTo: owner.uid).get(), _refused);
    await expectLater(app.read(propertyRepositoryProvider).update(home.id, {'title': 'Mine now'}), _refused);
  });

  test('Plan AI: draw, mark and change a plan, design a room, save, history, tokens', () async {
    owner = await become('owner');
    // A real picture, so marking it exercises the phone's own image code.
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 800, 600), Paint()..color = const Color(0xFFDDEEFF));
    final image = await recorder.endRecording().toImage(800, 600);
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    final asked = <String, Map<String, dynamic>>{};
    final client = MockClient((request) async {
      if (request.method == 'GET') return http.Response.bytes(png, 200);
      expect(request.headers['Authorization'], startsWith('Bearer ey'));
      final path = request.url.path;
      asked[path] = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
          jsonEncode(switch (path) {
            // One picture arrives as data rather than a link, and has to be stored first.
            '/draw' => asked.containsKey('/compare') || asked['/draw']!['prompt'].toString().startsWith('MODIFICATION')
                ? {'image': base64Encode(png)}
                : {'imageurl': 'https://img.test/plan.png'},
            '/room' => {'imageUrl': 'https://img.test/room.png'},
            '/describe' || '/compare' => {'response': '{"detailedcontent":{"bedrooms":3},"aiChanges":"Wider hall","suggestedPrompt":"Add a porch"}'},
            _ => <String, dynamic>{},
          }),
          200);
    });
    final scope = ProviderContainer(overrides: [
      httpClientProvider.overrideWithValue(client),
      planUrlsProvider.overrideWithValue((
        similar: 'https://ai.test/similar', draw: 'https://ai.test/draw', describe: 'https://ai.test/describe',
        compare: 'https://ai.test/compare', room: 'https://ai.test/room',
      )),
    ])
      ..listen(uidProvider, (_, _) {});
    addTearDown(scope.dispose);
    while (scope.read(uidProvider) != owner.uid) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await db().doc('vaasal-usage-history/none-${owner.uid}').set({'userid': owner.uid, 'creditsDeducted': 0, 'cdate': 1});
    await _asAdmin('vaasal-admin-token-consumption-config/vihara-generate_floorplan', {'tokensConsumed': 40, 'isActive': true});
    await _asAdmin('vaasal-admin-token-consumption-config/vihara-modify_floorplan', {'tokensConsumed': 30, 'isActive': true});
    final start = (await me()).tokens;

    final floor = scope.read(floorStudioProvider.notifier), rooms = scope.read(roomStudioProvider.notifier);
    await floor.create(const PlanSpec(area: 1200));
    expect(scope.read(floorStudioProvider).error, isNull);
    final plan = scope.read(floorStudioProvider).current!;
    expect((plan.details['bedrooms'], (await me()).tokens), (3, start - 40));

    await floor.change(plan, text: 'Bigger hall', marks: const [PlanMark(.25, .5, 'Add a window')]);
    expect(scope.read(floorStudioProvider).error, isNull);
    final changed = scope.read(floorStudioProvider).current!;
    expect(asked['/draw']!['imageurl'], contains('plan_modifications'));
    expect((changed.changes, changed.imageUrl.contains('floor-plans')), ('Wider hall', true));
    expect((await me()).tokens, start - 70);

    await rooms.create(const RoomSpec(), photo: PickedMedia(name: 'room.png', bytes: png, type: 'image/png'));
    expect(scope.read(roomStudioProvider).error, isNull);
    final design = scope.read(roomStudioProvider).current!;
    expect(asked['/room']!['imageUrl'], contains('vimana-uploads'));

    final repository = scope.read(planRepositoryProvider);
    await repository.savePlan(owner, changed, 'My plan');
    await repository.saveRoom(owner, design, 'My room');
    expect((await live(savedPlansProvider, (l) => l.length == 2)).map((p) => p.title), unorderedEquals(['My plan', 'My room']));

    final history = await live(planHistoryProvider, (l) => l.length == 3);
    expect(history.first.isRoom, isTrue);
    await repository.hideHistory(owner.uid, history.first.id);
    expect(await live(planHistoryProvider, (l) => l.length == 2), hasLength(2));
    final used = await live(usageProvider, (l) => l.length == 4);
    expect(used.fold<num>(0, (total, u) => total + (u['creditsDeducted'] as num)), 40 + 30 + AiJob.newRoom.fallback);

    // Someone else can't read any of it, or take this person's tokens.
    await become('tenant');
    await expectLater(db().collection('vaasal-savedplans/${owner.uid}/savedplans').get(), _refused);
    await expectLater(db().collection('vaasal-users/${owner.uid}/planai-history').get(), _refused);
    await expectLater(repository.charge(owner.uid, AiJob.newPlan, 5, ''), _refused);
    await become('owner');
  });

  test('consultants: list, follow, like, comment, reply, enquiry chat', () async {
    owner = await become('owner');
    tenant = await become('tenant');
    final id = 'consultant-$_run', post = '${postsPath(id)}/p1';
    await _asAdmin('vaasal-consultant/$id',
        {'name': 'Anil', 'status': 'Approved', 'createdBy': tenant.uid, 'followersCount': 0, 'rating': 5, 'reviewCount': 0});
    await _asAdmin('vaasal-consultant/$id/projects/a', {'name': 'House', 'visibility': 'Public', 'timestamp': 1});
    await _asAdmin(post, {'caption': 'Roof', 'timestamp': 1, 'likes': 0, 'likedByUids': <Object>[], 'comments': <Object>[]});

    owner = await become('owner');
    app.invalidate(consultantsProvider);
    Future<T> read<T>(FutureProvider<T> provider) async {
      final sub = app.listen(provider, (_, _) {});
      try {
        return await app.read(provider.future);
      } finally {
        sub.close();
      }
    }

    final consultant = (await read(consultantsProvider)).firstWhere((c) => c.id == id);
    expect((await read(projectsProvider(id))).single.name, 'House');
    expect((await read(consultantPostsProvider((id: id, limit: 5)))).single.caption, 'Roof');

    final consultants = app.read(consultantRepositoryProvider);
    Future<Object?> count() async => (await db().doc('vaasal-consultant/$id').get()).data()?['followersCount'];
    await consultants.follow(owner, id, on: true);
    expect((await count(), (await me()).followedConsultants.contains(id), await read(followerCountProvider(id))), (1, true, 1));
    await consultants.follow(owner, id, on: false);
    expect((await count(), (await me()).followedConsultants.contains(id)), (0, false));

    final posts = app.read(postRepositoryProvider);
    Future<Post> now() async => Post(post, (await db().doc(post).get()).data()!);
    await posts.setLike(await now(), owner.uid, on: true);
    await posts.comment(post, owner, 'Which tiles?');
    await posts.comment(post, owner, 'And who laid them?');
    final before = Post(post, (await db().doc(post).get()).data()!);
    await posts.reply(post, owner, before.comments.first.id, 'Found them');
    final after = Post(post, (await db().doc(post).get()).data()!);
    expect((after.likes, after.comments.length, after.comments.first.replies.length), (1, 2, 1));
    await posts.setLike(await now(), owner.uid, on: false);
    expect((await now()).likes, 0);

    // The security rules say nothing about reviews, so they refuse them. When this starts failing the
    // rule has been added: the app shows reviews by itself, and this should check them instead.
    expect(await read(reviewsProvider(id)), isNull);
    await expectLater(consultants.review(owner, id, 5, 'Great'), _refused);

    final chats = app.read(enquiryRepositoryProvider);
    expect(await chats.find(owner.uid, id), isNull);
    final chatId = await chats.start(owner, consultant, 'Can you see my plot?');
    final sent = await live(sentEnquiriesProvider, (l) => l.any((e) => e.id == chatId));
    expect(sent.every((e) => e.customerUid == owner.uid), isTrue);

    tenant = await become('tenant');
    final received = (await live(receivedEnquiriesProvider, (l) => l.any((e) => e.id == chatId))).firstWhere((e) => e.id == chatId);
    expect(received.unread(tenant.uid), isTrue);
    await chats.markRead(tenant.uid, received);
    await chats.send(tenant, received, 'Yes, on Friday');

    owner = await become('owner');
    final answered = await chats.find(owner.uid, id);
    expect((answered!.messages.length, answered.unread(owner.uid)), (2, true));
    await chats.decide(answered, 'Confirmed', 'Confirmed.');
    expect((await chats.find(owner.uid, id))!.status, 'Confirmed');
    expect(Consultant(id, (await db().doc('vaasal-consultant/$id').get()).data()!).verified, isTrue);
  });

  test('home feed: posts of every kind, likes and comments on them', () async {
    owner = await become('owner');
    tenant = await become('tenant');
    final at = DateTime.now().millisecondsSinceEpoch;
    await _asAdmin('vaasal-consultant/feed-$_run', {'name': 'Leela', 'status': 'Approved', 'createdBy': tenant.uid});
    await _asAdmin('vaasal-consultant/feed-$_run/posts/a', {'caption': 'By a consultant', 'timestamp': at, 'likes': 0});
    await _asAdmin('vaasal-posts/v$_run', {'content': 'By Vaasal', 'status': 'Published', 'createdAt': at + 1});
    await _asAdmin('vaasal-posts/d$_run', {'content': 'A draft', 'status': 'Draft', 'createdAt': at + 2});
    await _asAdmin('vaasal-mpposts/s$_run', {'content': 'By a shop', 'status': 'published', 'businessId': tenant.uid, 'shopName': 'Tile House',
      'createdAt': DateTime.now().toUtc().toIso8601String(), 'likesCount': 0, 'likedByUids': <Object>[]});

    owner = await become('owner');
    app
      ..invalidate(consultantsProvider)
      ..invalidate(feedProvider);
    final sub = app.listen(feedProvider, (_, _) {});
    final feed = (await app.read(feedProvider.future)).posts;
    sub.close();
    // Newest wins: earlier runs leave posts with the same words.
    final found = {for (final p in feed.reversed) p.caption: p};
    expect(found.keys, containsAll(['By a consultant', 'By Vaasal', 'By a shop']));
    expect(found.keys, isNot(contains('A draft')));

    final posts = app.read(postRepositoryProvider);
    final vaasal = found['By Vaasal']!, shop = found['By a shop']!;
    Future<Counts> counts() async {
      app.invalidate(vaasalCountsProvider);
      final sub = app.listen(vaasalCountsProvider(vaasal.id), (_, _) {});
      try {
        return await app.read(vaasalCountsProvider(vaasal.id).future);
      } finally {
        sub.close();
      }
    }

    for (final post in [vaasal, shop]) {
      await posts.setLike(post, owner.uid, on: true);
      await posts.setLike(post, owner.uid, on: true);
    }
    await posts.comment(vaasal.path, owner, 'Useful');
    expect(await counts(), (likes: 1, liked: true, comments: 1));
    Future<int> shopLikes() async => Post.shop(shop.path, (await db().doc(shop.path).get()).data()!).likes;
    expect(await shopLikes(), 1);
    final said = await live(commentsProvider(vaasal.path), (l) => l.isNotEmpty);

    tenant = await become('tenant');
    await posts.reply(vaasal.path, tenant, said.single.id, 'I agree');
    await posts.reply(vaasal.path, tenant, said.single.id, 'Very');
    final after = await live(commentsProvider(vaasal.path), (l) => l.isNotEmpty && l.single.replies.length == 2);
    expect(after.single.replies.last.text, 'Very');

    owner = await become('owner');
    for (final post in [vaasal, shop]) {
      await posts.setLike(post, owner.uid, on: false);
    }
    expect((await counts()).likes, 0);
    expect(await shopLikes(), 0);
  });

  test('marketplace: browse, and an enquiry answered by the shop', () async {
    owner = await become('owner');
    tenant = await become('tenant');
    await _asAdmin('vaasal-mpusers/${tenant.uid}', {'name': 'Tile House', 'pincode': '682001'});
    await _asAdmin('vaasal-mpproducts/p$_run', {'name': 'Grey tile $_run', 'price': 60, 'category': 'tiles-$_run', 'supplier': 'Tile House',
      'businessid': tenant.uid, 'isPromoted': true});

    owner = await become('owner');
    Future<T> read<T>(ProviderListenable<AsyncValue<T>> provider) async {
      final sub = app.listen(provider, (_, _) {});
      try {
        for (final clock = Stopwatch()..start(); clock.elapsed < const Duration(seconds: 5);) {
          final state = app.read(provider);
          if (state.hasError) throw state.error!;
          if (state.hasValue) return state.requireValue;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        throw StateError('Never loaded');
      } finally {
        sub.close();
      }
    }

    app
      ..invalidate(shopProvider)
      ..invalidate(promotedProductsProvider);
    final product = (await read(productsProvider((category: 'tiles-$_run', nearby: false, words: 'grey')))).items.single;
    expect((await read(shopProvider(product.shopId)))!.name, 'Tile House');
    expect((await read(shopProductsProvider(tenant.uid))).map((p) => p.id), contains(product.id));
    expect((await read(promotedProductsProvider)).map((p) => p.id), contains(product.id));

    final chats = app.read(shopChatRepositoryProvider);
    expect(await chats.find(owner.uid, product.id), isNull);
    await chats.start(owner, product, 'Is this in stock?');
    final mine = await chats.find(owner.uid, product.id);
    expect((mine!.messages.length, mine.unread, mine.received), (1, 0, false));

    tenant = await become('tenant');
    final theirs = (await live(shopChatsProvider, (l) => l.any((c) => c.id == mine.id))).single;
    expect((theirs.received, theirs.unread), (true, 1));
    await chats.markRead(theirs);
    await chats.send(tenant, theirs, 'Yes, 40 boxes');

    owner = await become('owner');
    final answered = (await live(shopChatsProvider, (l) => l.any((c) => c.messages.length == 2))).single;
    expect((answered.status, answered.unread, answered.lastMessage), ('Responded', 1, 'Yes, 40 boxes'));
  });

  test('shared plans: invite, join, chat, group tokens, versions, leave', () async {
    owner = await become('owner');
    final sharing = app.read(sharingRepositoryProvider), id = 'shared-$_run';
    await app.read(planRepositoryProvider).savePlan(owner,
        FloorPlan(id: id, imageUrl: 'https://img.test/1.png', spec: const PlanSpec(), kind: 'generation'), 'Shared plan');
    Future<SharedPlan> plan([bool Function(SharedPlan p)? ready]) async {
      SharedPlan? found;
      final sub = app.listen(planProvider(id), (_, next) => found = next.value, fireImmediately: true);
      try {
        for (final clock = Stopwatch()..start(); clock.elapsed < const Duration(seconds: 8);) {
          if (found case final p? when ready == null || ready(p)) return p;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        throw StateError('The plan never became ready: ${app.read(planProvider(id))}');
      } finally {
        sub.close();
      }
    }

    final invited = tenant.email.toLowerCase();
    await sharing.invite(owner, await plan(), tenant);
    await sharing.addTokens(owner, (await plan((p) => p.waiting.contains(invited))).group(), 20);
    expect((await me()).tokens, owner.tokens - 20);

    tenant = await become('tenant');
    SharedPlan? invite;
    final sub = app.listen(planInvitesProvider, (_, next) => invite = next.value?.where((p) => p.rootId == id).firstOrNull, fireImmediately: true);
    while (invite == null) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    sub.close();
    // Not a member yet, so the chat is closed to writing.
    await expectLater(sharing.send(tenant, invite!.group(), 'Hello'), _refused);
    await sharing.accept(tenant, invited, invite!);

    // A member sees the owner's balance, talks, and spends the group's tokens but not anyone's own.
    var joined = await plan((p) => p.members.contains(invited) && p.tokens == 20);
    final message = await sharing.send(tenant, joined.group(), 'Wider kitchen?', pin: (x: .5, y: .5));
    await sharing.edit(joined.groupId, message, {'content': 'A wider kitchen?'});
    await sharing.charge(tenant.uid, invited, joined.group(), 15);
    joined = await plan((p) => p.tokens == 5);
    expect((await me()).tokens, tenant.tokens);
    await expectLater(db().doc('vaasal-savedplans/${owner.uid}/savedplans/$id').update({'title': 'Mine now'}), _refused);
    await expectLater(db().doc('vaasal-savedplans/${owner.uid}/savedplans/new').set({'ownerUid': owner.uid, 'parentId': id}), _refused);
    await FirebaseStorage.instance.ref('chat_attachments/$id.png').putData(
        Uint8List.fromList(List.filled(300, 7)), SettableMetadata(contentType: 'image/png'));

    owner = await become('owner');
    final unread = await live(planPreviewProvider(id), (l) => l.any((m) => m.id == message));
    expect(unread.firstWhere((m) => m.id == message).unread(owner.uid), isTrue);
    await sharing.markRead(owner.uid, id, unread.where((m) => m.unread(owner.uid)));
    expect(await sharing.addVersion(owner, await plan((p) => p.tokens == 5), imageUrl: 'https://img.test/2.png', notes: const {}), 2);
    // The web's way of giving one member tokens. The rules refuse it, so the app has one balance for the group.
    await expectLater(
        db().doc('vaasal-collaborators/$id/members/${tenant.uid}').set({'allocatedTokens': 5, 'ownerUid': owner.uid}, SetOptions(merge: true)),
        _refused);

    tenant = await become('tenant');
    joined = await plan((p) => p.versions.length == 2);
    expect(joined.latest.version, 2);
    await sharing.charge(tenant.uid, invited, joined.group(), 5);
    await sharing.leave(tenant, invited, joined);
    await expectLater(db().doc('vaasal-savedplans/${owner.uid}/savedplans/$id').get(), _refused);

    owner = await become('owner');
    final left = await plan((p) => !p.shared);
    expect(left.tokens, 0);
    await sharing.invite(owner, left, tenant);
    await sharing.remove(await plan((p) => p.waiting.contains(invited)), invited, tenant.displayName);
    expect((await plan((p) => !p.shared)).versions, hasLength(2));
  });

  test('shared plans: a plan id that another group already uses', () async {
    tenant = await become('tenant');
    owner = await become('owner');
    final sharing = app.read(sharingRepositoryProvider), id = 'twice-$_run', invited = tenant.email.toLowerCase();
    await _asAdmin('vaasal-collaborators/$id', {'ownerUid': 'someone-else', 'rootPlanId': id});
    await app.read(planRepositoryProvider).savePlan(owner,
        FloorPlan(id: id, imageUrl: 'https://img.test/1.png', spec: const PlanSpec(), kind: 'generation'), 'Same id');
    final folder = db().collection('vaasal-savedplans/${owner.uid}/savedplans');
    Future<SharedPlan> saved() async => SharedPlan([SavedPlan(id, (await folder.doc(id).get()).data()!)]);

    await sharing.invite(owner, await saved(), tenant);
    final shared = await saved();
    expect(shared.groupId, isNot(id));
    expect(shared.waiting, {invited});

    tenant = await become('tenant');
    await sharing.accept(tenant, invited, shared);
    await sharing.send(tenant, shared.group(), 'Hello');

    owner = await become('owner');
    await sharing.remove(await saved(), invited, tenant.displayName);
    tenant = await become('tenant');
    await expectLater(sharing.send(tenant, shared.group(), 'Still here?'), _refused);
  });
}
