import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../data/consultant_repository.dart';

class FollowButton extends ConsumerStatefulWidget {
  const FollowButton(this.id, {super.key, this.quiet = false});
  final String id;

  /// Small, and gone once this person already follows them.
  final bool quiet;
  @override
  ConsumerState<FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends ConsumerState<FollowButton> {
  bool _busy = false;

  Future<void> _toggle(bool on) async {
    final me = ref.read(appUserProvider).value;
    if (me == null || _busy) return;
    HapticFeedback.selectionClick();
    setState(() => _busy = true);
    final done = await guard(context, () => ref.read(consultantRepositoryProvider).follow(me, widget.id, on: on));
    if (!mounted) return;
    if (done) ref.invalidate(followerCountProvider(widget.id));
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final following = ref.watch(followedProvider.select((f) => f.contains(widget.id)));
    if (widget.quiet) return following ? const SizedBox.shrink() : TextButton(onPressed: () => _toggle(true), child: const Text('Follow'));
    return following
        ? OutlinedButton(onPressed: () => _toggle(false), child: const Text('Following'))
        : FilledButton(onPressed: () => _toggle(true), child: const Text('Follow'));
  }
}
