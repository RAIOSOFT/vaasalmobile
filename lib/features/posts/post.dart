import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/widgets.dart';
import '../auth/app_user.dart';

enum PostSource { consultant, vaasal, shop }

/// Something to look at in the feed. Each kind is kept its own way, so likes and comments go to
/// different places: see [PostRepository].
class Post {
  /// `vaasal-consultant/{id}/posts/{post}`: pictures, likes and comments all inside the one document.
  Post(this.path, Map<String, dynamic> d)
      : source = PostSource.consultant,
        images = _pictures(d['images'], d['imageUrl']),
        caption = _text(d['caption']),
        projectId = _text(d['taggedProjectId']),
        projectName = _text(d['taggedProjectName']),
        createdAt = _moment(d['timestamp']),
        likes = _count(d['likes']),
        likedBy = _uids(d),
        comments = _comments(d['comments']),
        authorId = path.split('/').elementAtOrNull(1) ?? '',
        authorName = '',
        authorPicture = '',
        label = '',
        product = null,
        pinned = false,
        shown = true;

  /// `vaasal-posts/{id}`, written by Vaasal's own team. Likes and comments are in collections beside it.
  Post.vaasal(this.path, Map<String, dynamic> d)
      : source = PostSource.vaasal,
        images = _pictures(d['images'], d['imageUrl']),
        caption = [d['content'], d['description'], d['title']].map(_text).firstWhere((s) => s.isNotEmpty, orElse: () => ''),
        projectId = '',
        projectName = '',
        createdAt = _moment(d['createdAt']),
        likes = 0,
        likedBy = const [],
        comments = const [],
        authorId = '',
        authorName = 'Vaasal',
        authorPicture = '',
        label = '',
        product = null,
        pinned = d['isPinned'] == true,
        shown = d['status'] == 'Published';

  /// `vaasal-mpposts/{id}`, by a shop, often about one product. These take likes but no comments.
  Post.shop(this.path, Map<String, dynamic> d)
      : source = PostSource.shop,
        images = _pictures(null, _text(d['mediaUrl']).isEmpty ? d['productImage'] : d['mediaUrl']),
        caption = [d['title'], d['content']].map(_text).where((s) => s.isNotEmpty).toSet().join('\n'),
        projectId = '',
        projectName = '',
        createdAt = _moment(d['createdAt']),
        likes = _count(d['likesCount']),
        likedBy = _uids(d),
        comments = const [],
        authorId = _text(d['businessId']),
        authorName = _text(d['shopName']).isEmpty ? 'Shop' : _text(d['shopName']),
        authorPicture = _text(d['shopLogo']),
        label = _text(d['discountText']).isEmpty
            ? const {'offer': 'Offer', 'new_arrival': 'New arrival', 'clearance': 'Clearance', 'tips': 'Tip', 'project': 'Project'}[d['postType']] ?? ''
            : _text(d['discountText']),
        product = _text(d['productId']).isEmpty || _text(d['productName']).isEmpty
            ? null
            : (
                id: _text(d['productId']),
                name: _text(d['productName']),
                image: _text(d['productImage']),
                price: d['productPrice'] is num ? d['productPrice'] as num : 0,
                was: d['productOriginalPrice'] is num ? d['productOriginalPrice'] as num : 0,
              ),
        pinned = d['pinned'] == true,
        shown = d['status'] == 'published' && d['isDeleted'] != true && !path.split('/').last.startsWith('post_sample_');

  final PostSource source;
  final String path, caption, projectId, projectName;

  /// The consultant's or the shop's id.
  final String authorId;

  /// Empty for consultants: their profile has it.
  final String authorName, authorPicture;

  /// "20% off" or "New arrival", on shop posts.
  final String label;
  final PostProduct? product;
  final List<String> images, likedBy;
  final int createdAt, likes;
  final List<Comment> comments;
  final bool pinned, shown;
  String get id => path.split('/').last;
  bool get takesComments => source != PostSource.shop;
}

typedef PostProduct = ({String id, String name, String image, num price, num was});

String _text(Object? v) => v == null || v is Map || v is List ? '' : '$v'.trim();
int _count(Object? v) => v is num ? v.toInt() : 0;
List<String> _uids(Map<String, dynamic> d) => [if (d['likedByUids'] case final List<dynamic> l) ...l.whereType<String>()];
List<Comment> _comments(Object? v) => [if (v is List) for (final c in v.whereType<Map<String, dynamic>>()) Comment(c)];

/// Pictures that can be shown: the web also saves an emoji where a product has no photo.
List<String> _pictures(Object? many, Object? one) => [
      for (final i in many is List && many.isNotEmpty ? many : [one])
        if (i is String && (i.startsWith('http') || i.startsWith('data:image'))) i,
    ];

/// Saved as milliseconds or as text, depending on who wrote it.
int _moment(Object? v) => switch (v) {
      num() => v.toInt(),
      String() => DateTime.tryParse(v)?.millisecondsSinceEpoch ?? 0,
      Timestamp() => v.millisecondsSinceEpoch,
      _ => 0,
    };

class Comment {
  Comment(Map<String, dynamic> d, {String? key})
      : id = key ?? _text(d['id']),
        author = [d['username'], d['author'], d['userName']].map(_text).firstWhere((s) => s.isNotEmpty, orElse: () => 'user'),
        text = [d['content'], d['text']].map(_text).firstWhere((s) => s.isNotEmpty, orElse: () => ''),
        photo = [d['photoURL'], d['userPhotoURL']].map(_text).firstWhere((s) => s.isNotEmpty, orElse: () => ''),
        _saved = _moment(d['createdAt']),
        replies = _comments(d['replies']);
  final String id, author, text, photo;
  final int _saved;
  final List<Comment> replies;

  /// Inside a consultant's post, ids are the moment of writing.
  int? get createdAt => _saved > 0 ? _saved : (id.length == 13 ? int.tryParse(id) : null);
}

final postProvider = StreamProvider.autoDispose.family<Post?, String>((ref, path) => ref
    .watch(firestoreProvider)
    .doc(path)
    .snapshots()
    .map((s) => s.exists ? Post(path, s.data()!) : null));

/// Everything said under a post, oldest first, live while it is open.
final commentsProvider = StreamProvider.autoDispose.family<List<Comment>, String>((ref, path) {
  final db = ref.watch(firestoreProvider);
  if (!path.startsWith('vaasal-posts/')) return db.doc(path).snapshots().map((s) => _comments(s.data()?['comments']));
  return db.collection('vaasal-posts-comments').where('postId', isEqualTo: path.split('/').last).snapshots().map((s) => [
        for (final d in s.docs)
          if (d.data()['isDeleted'] != true) Comment(d.data(), key: d.id),
      ]..sort((a, b) => (a.createdAt ?? 0).compareTo(b.createdAt ?? 0)));
});

typedef Counts = ({int likes, bool liked, int comments});

/// Likes and comments on one of Vaasal's own posts, counted by the server.
final vaasalCountsProvider = FutureProvider.family<Counts, String>((ref, id) async {
  final db = ref.watch(firestoreProvider), uid = ref.watch(uidProvider);
  final comments = db.collection('vaasal-posts-comments').where('postId', isEqualTo: id);
  final (likes, mine, all, deleted) = await (
    db.collection('vaasal-posts-likes').where('postId', isEqualTo: id).count().get(),
    db.doc('vaasal-posts-likes/${id}_$uid').get(),
    comments.count().get(),
    comments.where('isDeleted', isEqualTo: true).count().get(),
  ).wait;
  return (likes: likes.count ?? 0, liked: mine.exists, comments: (all.count ?? 0) - (deleted.count ?? 0));
});

typedef Liked = ({bool on, int count});

/// Likes this person has just changed, by post path. The heart answers at once and the save follows.
class Likes extends Notifier<Map<String, Liked>> {
  final _saving = <String>{};

  @override
  Map<String, Liked> build() {
    ref.watch(uidProvider);
    return const {};
  }

  /// [from] is what is on screen now.
  Future<void> set(Post post, Liked from, {required bool on}) async {
    final uid = ref.read(uidProvider);
    if (uid == null || from.on == on) return;
    state = {...state, post.path: (on: on, count: from.count + (on ? 1 : -1))};
    // Tapped again while saving: the loop below picks up the newest wish.
    if (!_saving.add(post.path)) return;
    var saved = from.on;
    try {
      for (var wish = on; wish != saved; wish = state[post.path]?.on ?? saved) {
        await ref.read(postRepositoryProvider).setLike(post, uid, on: wish);
        saved = wish;
      }
    } catch (_) {
      state = {...state, post.path: (on: saved, count: from.count + (saved == from.on ? 0 : (saved ? 1 : -1)))};
      rethrow;
    } finally {
      _saving.remove(post.path);
    }
  }

  /// Fresh counts are being read from the server.
  void forget() => state = {for (final MapEntry(:key, :value) in state.entries) if (_saving.contains(key)) key: value};
}

final likesProvider = NotifierProvider<Likes, Map<String, Liked>>(Likes.new);

final postRepositoryProvider = Provider((ref) => PostRepository(ref.watch(firestoreProvider)));

/// Same steps as the web's PostInteractionsService and PostsService. The rules accept only a person's own like, or
/// one comment or reply added at the end.
class PostRepository {
  PostRepository(this._db);
  final FirebaseFirestore _db;

  Future<void> setLike(Post post, String uid, {required bool on}) {
    if (post.source == PostSource.vaasal) {
      final like = _db.doc('vaasal-posts-likes/${post.id}_$uid');
      return on ? like.set({'userId': uid, 'postId': post.id, 'likedAt': nowMs()}) : like.delete();
    }
    final field = post.source == PostSource.shop ? 'likesCount' : 'likes';
    return _change(post.path, (d) {
      final before = [...?(d['likedByUids'] as List?)];
      if (before.contains(uid) == on) return null;
      final count = _count(d[field]);
      return {
        'likedByUids': on ? (before..add(uid)) : (before..removeWhere((u) => u == uid)),
        field: on ? count + 1 : (count > 0 ? count - 1 : 0),
      };
    });
  }

  Future<void> comment(String path, AppUser me, String text) async {
    if (!path.startsWith('vaasal-posts/')) {
      return _change(path, (d) => {'comments': [...?(d['comments'] as List?), _entry(me, text)]});
    }
    await _db.collection('vaasal-posts-comments').add({
      'postId': path.split('/').last,
      'userId': me.uid,
      'userName': me.displayName,
      'username': me.username,
      'userPhotoURL': me.photoUrl,
      'text': text,
      'createdAt': nowMs(),
    });
  }

  Future<void> reply(String path, AppUser me, String commentId, String text) {
    if (path.startsWith('vaasal-posts/')) {
      return _change('vaasal-posts-comments/$commentId', (d) => {'replies': [...?(d['replies'] as List?), _entry(me, text)]});
    }
    return _change(path, (d) {
      final comments = [...?(d['comments'] as List?)];
      final i = comments.indexWhere((c) => c is Map && '${c['id']}' == commentId);
      if (i < 0) throw const AppError('This comment is no longer there.');
      final old = comments[i] as Map<String, dynamic>;
      comments[i] = {...old, 'replies': [...?(old['replies'] as List?), _entry(me, text)]};
      return {'comments': comments, 'lastReplyIndex': i};
    });
  }

  Map<String, Object> _entry(AppUser me, String text) => {
        'id': '${nowMs()}',
        'author': me.displayName,
        'username': me.username,
        'content': text,
        'time': messageClock(DateTime.now()),
        'photoURL': me.photoUrl,
      };

  /// When someone else changes the post at the same moment the rules refuse ours, so start again
  /// from the newest copy.
  Future<void> _change(String path, Map<String, Object>? Function(Map<String, dynamic>) edit) async {
    final ref = _db.doc(path);
    for (var attempt = 1;; attempt++) {
      try {
        return await _db.runTransaction((tx) async {
          final data = (await tx.get(ref)).data();
          if (data == null) throw const AppError('This post was removed.');
          if (edit(data) case final change?) tx.update(ref, change);
        });
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied' || attempt == 4) rethrow;
        await Future<void>.delayed(Duration(milliseconds: attempt * 200));
      }
    }
  }
}

/// "02:05 PM", as the web saves next to each message.
String messageClock(DateTime t) =>
    '${'${(t.hour + 11) % 12 + 1}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
