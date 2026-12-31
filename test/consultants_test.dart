import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaasal_mobile/features/auth/app_user.dart';
import 'package:vaasal_mobile/features/chats/enquiry.dart';
import 'package:vaasal_mobile/features/consultants/data/consultant.dart';
import 'package:vaasal_mobile/features/consultants/data/search.dart';
import 'package:vaasal_mobile/features/posts/post.dart';

void main() {
  Consultant person(Map<String, dynamic> d) => Consultant('c', {'name': 'Anil Menon', ...d});

  group('consultant', () {
    test('reads what the web has saved over time, and invents nothing', () {
      final c = person({'specialization': 'Vastu, Interiors', 'experienceYears': 5, 'rating': 5.0, 'reviewCount': 0, 'location': 'India'});
      expect(c.skills, ['Vastu', 'Interiors']);
      expect(c.experience, '5 years of experience');
      expect(c.rated, isFalse, reason: 'the web gives every new profile 5.0');
      expect(c.place, '');
      final empty = Consultant('x', {'skills': null, 'socials': 'bad', 'serviceLocations': 'bad', 'rating': 'bad'});
      expect([empty.title, empty.kind, empty.skills, empty.links, empty.serves], ['Consultant', 'Consultant', isEmpty, isEmpty, isEmpty]);
    });

    test('opens only web links', () {
      final c = person({
        'socials': {'website': 'menon.example', 'instagram': 'javascript://x.example/%0aalert(1)', 'facebook': 'tel://123.4', 'linkedin': 'https://in.example/a'},
      });
      expect(c.links, {'Website': 'https://menon.example', 'LinkedIn': 'https://in.example/a'});
    });

    test('hides private and deleted projects', () {
      bool shown(Map<String, dynamic> d) => Project('p', d).shown;
      expect(shown({}), isTrue);
      expect(shown({'visibility': 'Public'}), isTrue);
      expect(shown({'visibility': 'Private'}), isFalse);
      expect(shown({'isDeleted': true}), isFalse);
    });

    test('experience', () {
      expect([for (final v in ['10+', '10+ Years', 1, 'Fresher', '', null, 0]) experienceText(v)],
          ['10+ years of experience', '10+ years of experience', '1 year of experience', 'Fresher', '', '', '']);
    });
  });

  group('search', () {
    final c = person({
      'role': 'Architect', 'skills': ['Tropical homes'], 'location': 'Thrissur', 'pincode': '680001',
      'serviceLocations': [
        {'city': 'Ernakulam', 'state': 'Kerala'}, {'placeName': 'Palakkad town', 'pincode': '678001'}, 'Bangalore',
      ],
    });
    for (final (query, found) in [
      ('anil', true), ('tropical', true), ('Kochi', true), ('cochin', true), ('Bengaluru', true), ('blr', true), ('Kerala', true),
      ('680001', true), ('678001', true), ('architect in kochi', true), ('Architect, Palghat', true), ('', true), ('  ', true),
      ('Pala', false), ('Chennai', false), ('architect in chennai', false), ('town', false), ('682001', false),
    ]) {
      test('"$query" ${found ? 'finds' : 'does not find'} them', () => expect(matchesSearch(c, query), found));
    }
  });

  group('posts', () {
    late FakeFirebaseFirestore db;
    final me = AppUser('me', {'displayName': 'Mahesh', 'username': 'mahesh'});
    setUp(() async {
      db = FakeFirebaseFirestore();
      await db.doc('p/1').set({'likes': 1, 'likedByUids': ['a'], 'comments': [{'id': '1', 'content': 'Nice', 'author': 'A', 'replies': <Object>[]}]});
    });
    Future<Post> read() async => Post('p/1', (await db.doc('p/1').get()).data()!);

    test('like and unlike keep the others', () async {
      final repo = PostRepository(db);
      await repo.setLike(await read(), 'me', on: true);
      await repo.setLike(await read(), 'me', on: true);
      expect([(await read()).likes, (await read()).likedBy], [2, ['a', 'me']]);
      await repo.setLike(await read(), 'me', on: false);
      expect([(await read()).likes, (await read()).likedBy], [1, ['a']]);
    });

    test('comments go last, replies under their comment', () async {
      final repo = PostRepository(db);
      await repo.comment('p/1', me, 'Where is this?');
      await repo.reply('p/1', me, '1', 'Agreed');
      final post = await read();
      expect([for (final c in post.comments) c.text], ['Nice', 'Where is this?']);
      expect(post.comments.first.replies.single.text, 'Agreed');
      expect((await db.doc('p/1').get()).data()?['lastReplyIndex'], 0);
    });

    test('older posts with one picture', () {
      expect(Post('p', {'imageUrl': 'https://x.example/a.jpg', 'images': <Object>[]}).images, ['https://x.example/a.jpg']);
      expect(Post('p', {}).images, isEmpty);
    });
  });

  group('chat', () {
    test('clock text matches the web', () {
      expect([for (final h in [0, 9, 12, 23]) messageClock(DateTime(2026, 1, 1, h, 5))], ['12:05 AM', '09:05 AM', '12:05 PM', '11:05 PM']);
    });

    test('messages go to the other person', () async {
      final db = FakeFirebaseFirestore(), repo = EnquiryRepository(db);
      final customer = AppUser('me', {'displayName': 'Mahesh'}), consultant = AppUser('them', {'displayName': 'Anil'});
      final id = await repo.start(customer, person({'createdBy': 'them'}), 'Hello');
      Future<Enquiry> read() async => (await repo.find('me', 'c'))!;
      expect((await read()).id, id);
      expect((await read()).unread('them'), isTrue);
      await repo.markRead('them', await read());
      await repo.send(consultant, await read(), 'Hi, tell me more');
      final chat = await read();
      expect([chat.unreadFor, chat.lastMessage], [['me'], 'Hi, tell me more']);
      expect([for (final m in chat.messages) m.sender], ['buyer', 'seller']);
      await repo.decide(chat, 'Confirmed', 'Mahesh confirmed the consultation.');
      expect(((await read()).status, (await read()).messages.last.sender), ('Confirmed', 'system'));
    });
  });
}
