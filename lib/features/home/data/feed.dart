import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../consultants/data/consultant_repository.dart';
import '../../plan_ai/data/sharing.dart';
import '../../posts/post.dart';

const _pageSize = 8;

/// One line of the feed: a post, or a plan people are working on together.
sealed class FeedEntry {
  const FeedEntry();
  int get at;
}

class PostEntry extends FeedEntry {
  const PostEntry(this.post);
  final Post post;
  @override
  int get at => post.createdAt;
}

class PlanEntry extends FeedEntry {
  const PlanEntry(this.plan);
  final SharedPlan plan;
  @override
  int get at => plan.latest.savedAt;
}

typedef _Page = ({List<Post> posts, DocumentSnapshot<Map<String, dynamic>>? last, bool more});

/// Posts of one kind, newest first, read a few at a time.
class _Source {
  _Source(this._load);
  final Future<_Page> Function(DocumentSnapshot<Map<String, dynamic>>? after) _load;
  final ready = <Post>[];
  DocumentSnapshot<Map<String, dynamic>>? _last;
  bool _more = true;
  Object? error;

  /// Makes sure the newest unread post is known, or that there are none left.
  Future<void> fill() async {
    while (ready.isEmpty && _more) {
      try {
        final page = await _load(_last);
        ready.addAll(page.posts);
        _last = page.last;
        _more = page.more;
      } catch (e) {
        // One kind of post failing doesn't empty the feed.
        debugPrint('Feed source failed: $e');
        error = e;
        _more = false;
      }
    }
  }
}

typedef Feed = ({List<Post> posts, bool more});

class FeedNotifier extends AsyncNotifier<Feed> {
  List<_Source> _sources = const [];
  bool _loading = false;

  FirebaseFirestore get _db => ref.read(firestoreProvider);

  @override
  Future<Feed> build() async {
    if (ref.watch(uidProvider) == null) return (posts: const <Post>[], more: false);
    final db = ref.watch(firestoreProvider);
    _loading = false;
    final pinned = await db.collection('vaasal-posts').where('isPinned', isEqualTo: true).limit(5).get().then(
        (s) => [for (final d in s.docs) Post.vaasal(d.reference.path, d.data())].where((p) => p.shown).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        onError: (Object _) => <Post>[]);
    _sources = [
      _Source((after) => _paged(db.collection('vaasal-posts').orderBy('createdAt', descending: true), after, 6, Post.vaasal,
          (p) => p.shown && !p.pinned)),
      _Source((after) => _paged(db.collection('vaasal-mpposts').orderBy('createdAt', descending: true), after, 6, Post.shop, (p) => p.shown)),
      _Source(_consultants),
    ];
    final first = await _next();
    if (first.isEmpty && pinned.isEmpty) {
      if (_sources.map((s) => s.error).nonNulls.firstOrNull case final error?) throw error;
    }
    return (posts: [...pinned, ...first], more: _left);
  }

  bool get _left => _sources.any((s) => s.ready.isNotEmpty || s._more);

  Future<void> loadMore() async {
    final now = state.value;
    if (now == null || !now.more || _loading) return;
    _loading = true;
    final sources = _sources;
    try {
      final next = await _next();
      // Refreshed meanwhile: these belong to the old list.
      if (identical(sources, _sources)) state = AsyncData((posts: [...now.posts, ...next], more: _left));
    } finally {
      _loading = false;
    }
  }

  /// The next few posts across every kind, newest first.
  Future<List<Post>> _next() async {
    final sources = _sources, page = <Post>[];
    while (page.length < _pageSize) {
      await Future.wait(sources.map((s) => s.fill()));
      _Source? newest;
      for (final s in sources) {
        if (s.ready.isNotEmpty && (newest == null || s.ready.first.createdAt > newest.ready.first.createdAt)) newest = s;
      }
      if (newest == null) break;
      page.add(newest.ready.removeAt(0));
    }
    return page;
  }

  Future<_Page> _paged(Query<Map<String, dynamic>> query, DocumentSnapshot<Map<String, dynamic>>? after, int size,
      Post Function(String path, Map<String, dynamic> data) read, bool Function(Post) keep) async {
    final rows = await (after == null ? query : query.startAfterDocument(after)).limit(size).get();
    return (
      posts: [for (final d in rows.docs) read(d.reference.path, d.data())].where(keep).toList(),
      last: rows.docs.lastOrNull ?? after,
      more: rows.docs.length == size,
    );
  }

  /// Consultants' posts carry their pictures inside, so only a few at a time. Asking for the newest
  /// across everyone needs an index that the web doesn't have; without it, ask each consultant.
  Future<_Page> _consultants(DocumentSnapshot<Map<String, dynamic>>? after) async {
    final people = {for (final c in await ref.read(consultantsProvider.future)) c.id};
    try {
      return await _paged(_db.collectionGroup('posts').orderBy('timestamp', descending: true), after, 4, Post.new,
          (p) => p.path.startsWith('vaasal-consultant/') && people.contains(p.authorId));
    } on FirebaseException catch (e) {
      if (e.code != 'failed-precondition' || after != null) rethrow;
    }
    final followed = ref.read(followedProvider);
    final ask = [...people.where(followed.contains), ...people.where((id) => !followed.contains(id))].take(24);
    final found = await Future.wait(ask.map((id) => _paged(
        _db.collection(postsPath(id)).orderBy('timestamp', descending: true), null, 2, Post.new, (_) => true)));
    return (
      posts: [for (final page in found) ...page.posts]..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      last: null,
      more: false,
    );
  }

  /// Puts back a post that changed while it was open.
  void put(Post post) {
    final now = state.value;
    if (now == null || !now.posts.any((p) => p.path == post.path)) return;
    state = AsyncData((posts: [for (final p in now.posts) p.path == post.path ? post : p], more: now.more));
  }
}

final feedProvider = AsyncNotifierProvider<FeedNotifier, Feed>(FeedNotifier.new);

/// Posts with shared plans slotted in by date.
final feedEntriesProvider = Provider<AsyncValue<List<FeedEntry>>>((ref) {
  final plans = (ref.watch(allPlansProvider).value ?? const <SharedPlan>[]).where((p) => p.shared && p.latest.imageUrl.isNotEmpty).toList();
  return ref.watch(feedProvider).whenData((feed) {
    final entries = <FeedEntry>[], waiting = [...plans];
    for (final post in feed.posts) {
      while (!post.pinned && waiting.isNotEmpty && waiting.first.latest.savedAt > post.createdAt) {
        entries.add(PlanEntry(waiting.removeAt(0)));
      }
      entries.add(PostEntry(post));
    }
    return [...entries, if (!feed.more) for (final p in waiting) PlanEntry(p)];
  });
});
