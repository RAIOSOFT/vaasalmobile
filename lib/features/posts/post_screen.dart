import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets.dart';
import '../consultants/data/consultant_repository.dart';
import 'comments.dart';
import 'post.dart';
import 'post_card.dart';

/// One consultant's post with everything said about it.
class PostScreen extends ConsumerWidget {
  const PostScreen({super.key, required this.consultantId, required this.id});
  final String consultantId, id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '${postsPath(consultantId)}/$id';
    return Scaffold(
      appBar: AppBar(title: const Text('Post')),
      body: AsyncView(
        value: ref.watch(postProvider(path)),
        onRetry: () => ref.invalidate(postProvider(path)),
        builder: (post) => post == null
            ? const EmptyState(icon: Icons.image_not_supported_outlined, title: 'Post not found', body: 'It may have been deleted.')
            : CommentsPanel(path, header: PostCard(post, open: true)),
      ),
    );
  }
}
