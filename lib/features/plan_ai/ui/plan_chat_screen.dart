import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/picture.dart';
import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../../core/uploads.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../../chats/chat_widgets.dart';
import '../data/sharing.dart';
import 'plan_widgets.dart';

const _page = 60;

/// The conversation about a shared plan: messages, photos, comments pinned to a place, and drawings.
class PlanChatScreen extends ConsumerStatefulWidget {
  const PlanChatScreen({super.key, required this.id});

  /// Any version of the plan.
  final String id;
  @override
  ConsumerState<PlanChatScreen> createState() => _PlanChatScreenState();
}

class _PlanChatScreenState extends ConsumerState<PlanChatScreen> {
  final _text = TextEditingController();
  final _marked = <String>{};
  int _limit = _page;
  bool _uploading = false;

  /// Kept while a longer page loads, so asking for earlier messages doesn't blank the screen.
  List<PlanMessage> _shown = const [];

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _markRead(String groupId, List<PlanMessage> messages) {
    final uid = ref.read(uidProvider);
    final fresh = [for (final m in messages) if (m.unread(uid) && _marked.add(m.id)) m];
    if (uid == null || fresh.isEmpty) return;
    // Reading works without this; the next opening tries again.
    ref.read(sharingRepositoryProvider).markRead(uid, groupId, fresh).catchError((Object e) => debugPrint('Mark read failed: $e'));
  }

  Future<bool> _post(SharedPlan plan, String text, {String? picture}) => guard(
      context, () => ref.read(sharingRepositoryProvider).send(ref.read(appUserProvider).requireValue!, plan.group(), text, picture: picture));

  Future<void> _send(SharedPlan plan) async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    _text.clear();
    if (!await _post(plan, text) && mounted && _text.text.isEmpty) _text.text = text;
  }

  Future<void> _photo(SharedPlan plan, Future<List<PickedMedia>> Function(Uploader) pick) async {
    await guard(context, () async {
      final uploader = ref.read(uploaderProvider), photo = (await pick(uploader)).firstOrNull;
      if (photo == null) return;
      if (!photo.isImage) throw const AppError('Choose a photo.');
      if (mounted) setState(() => _uploading = true);
      final url = (await uploader.upload('chat_attachments', photo)).url;
      if (mounted) await _post(plan, 'Shared a photo', picture: url);
    });
    if (mounted) setState(() => _uploading = false);
  }

  @override
  Widget build(BuildContext context) {
    final found = ref.watch(planProvider(widget.id)), plan = found.value;
    if (plan == null) {
      return Scaffold(
        appBar: AppBar(),
        body: AsyncView(
            value: found,
            onRetry: () => refreshPlans(ref),
            builder: (_) => const EmptyState(
                icon: Icons.chat_bubble_outline, title: 'Chat not found', body: 'The plan may no longer be shared with you.')),
      );
    }
    final page = (groupId: plan.groupId, limit: _limit);
    ref.listen(planMessagesProvider(page), (_, next) {
      if (next.value case final messages?) _markRead(plan.groupId, messages);
    });
    final loading = ref.watch(planMessagesProvider(page));
    if (loading.value case final messages?) _shown = messages;
    final messages = _shown, people = plan.members.length + 1;
    final numbers = {for (final v in plan.versions) v.id: v.version};

    Widget item(IconData icon, String label, VoidCallback onPressed) =>
        MenuItemButton(leadingIcon: Icon(icon), onPressed: onPressed, child: Text(label));

    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(plan.latest.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleMedium),
          Text(people == 1 ? 'Only you so far' : '$people people', style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
        ]),
        actions: [
          IconButton(
              tooltip: 'Open the plan',
              icon: const Icon(Icons.architecture),
              onPressed: () => context.push('/saved-plans/${Uri.encodeComponent(plan.latest.id)}')),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: messages.isEmpty
              ? AsyncView(
                  value: loading,
                  onRetry: () => ref.invalidate(planMessagesProvider(page)),
                  builder: (_) => const EmptyState(
                      icon: Icons.chat_bubble_outline, title: 'No messages yet', body: 'Say what you think, or pin a comment to a room.'))
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.all(16),
                  itemCount: messages.length + 1,
                  itemBuilder: (_, i) {
                    if (i == messages.length) {
                      return messages.length < _limit
                          ? const SizedBox.shrink()
                          : TextButton(onPressed: () => setState(() => _limit += _page), child: const Text('Show earlier messages'));
                    }
                    final m = messages[i], version = numbers[m.planId];
                    final older = i + 1 < messages.length ? numbers[messages[i + 1].planId] : null;
                    final message = _PlanBubble(m, plan: plan);
                    // Only worth saying once there is more than one version to talk about.
                    if (numbers.length < 2 || version == null || version == older) return message;
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [ChatNote('About version $version'), message]);
                  },
                ),
        ),
        if (_uploading) const LinearProgressIndicator(),
        MessageBar(
          controller: _text,
          onSend: () => _send(plan),
          leading: MenuAnchor(
            menuChildren: [
              item(Icons.push_pin_outlined, 'Pin a comment',
                  () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _PinScreen(plan)))),
              item(Icons.photo_camera_outlined, 'Take photo', () => _photo(plan, (u) => u.takePhoto())),
              item(Icons.photo_library_outlined, 'Photos', () => _photo(plan, (u) => u.pickPhotos(limit: 1))),
            ],
            builder: (_, menu, _) => IconButton(
                tooltip: 'Add to message',
                icon: const Icon(Icons.add_circle_outline),
                onPressed: _uploading ? null : () => menu.isOpen ? menu.close() : menu.open()),
          ),
        ),
      ]),
    );
  }
}

class _PlanBubble extends ConsumerWidget {
  const _PlanBubble(this.message, {required this.plan});
  final PlanMessage message;
  final SharedPlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (message.fromApp) return ChatNote(message.text);
    final uid = ref.watch(uidProvider), mine = message.senderUid == uid, changes = '${message.notes['aiChanges'] ?? ''}'.trim();
    final kept = plan.versions.where((v) => v.imageUrl == message.picture).firstOrNull;
    final about = plan.versions.where((v) => v.id == message.planId).firstOrNull ?? plan.latest;

    Future<void> keep() async {
      final next = plan.versions.map((v) => v.version).fold(1, (a, b) => a > b ? a : b) + 1;
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Save as version $next?'),
          content: const Text('Everyone on this plan gets it. Earlier versions stay.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save version')),
          ],
        ),
      );
      if (sure != true || !context.mounted) return;
      await guard(
          context,
          () => ref
              .read(sharingRepositoryProvider)
              .addVersion(ref.read(appUserProvider).requireValue!, plan, imageUrl: message.picture, notes: message.notes),
          done: 'Saved as version $next');
    }

    return ChatBubble(
      mine: mine,
      time: sentTime(message.at),
      sentAt: message.at,
      onLongPress: !mine || message.picture.isNotEmpty ? null : () => FormSheet.show<void>(context, _EditSheet(message, groupId: plan.groupId)),
      children: [
        if (!mine) Text(message.senderName, style: context.text.labelMedium?.copyWith(color: context.colors.primary)),
        if (message.picture.isNotEmpty)
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AspectRatio(
                aspectRatio: 4 / 3,
                child: AppPicture(message.picture, label: message.drawn ? 'New drawing' : 'Photo', fit: BoxFit.cover, zoom: true, width: 900)),
          ),
        Text(message.text),
        if (message.drawn && changes.isNotEmpty)
          Builder(builder: (context) => Text(changes, style: context.text.bodySmall?.copyWith(color: context.tones.muted))),
        if (message.pin case final pin?)
          TextButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => _PinnedScreen(url: about.imageUrl, x: pin.x, y: pin.y, by: message.senderName, text: message.text))),
              icon: const Icon(Icons.push_pin_outlined, size: 18),
              label: const Text('See where')),
        if (message.drawn)
          if (kept != null)
            Builder(builder: (context) => Text('Saved as version ${kept.version}', style: context.text.labelMedium))
          else if (plan.ownerUid == uid)
            TextButton(onPressed: keep, child: const Text('Save as a new version')),
      ],
    );
  }
}

class _EditSheet extends ConsumerStatefulWidget {
  const _EditSheet(this.message, {required this.groupId});
  final PlanMessage message;
  final String groupId;
  @override
  ConsumerState<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends ConsumerState<_EditSheet> {
  late final _text = TextEditingController(text: widget.message.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
      title: 'Edit message',
      onSave: () => ref.read(sharingRepositoryProvider).edit(widget.groupId, widget.message.id, {'content': _text.text.trim()}),
      children: [AppField('Message', _text, required: true, lines: 5)]);
}

/// Shows the place a comment is about.
class _PinnedScreen extends StatelessWidget {
  const _PinnedScreen({required this.url, required this.x, required this.y, required this.by, required this.text});
  final String url;
  final double x;
  final double y;
  final String by;
  final String text;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pinned comment')),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          ColoredBox(color: Colors.white, child: MarkedPlan(url, framed: true, marks: [Offset(x, y)])),
          const SizedBox(height: 16),
          Text(by, style: context.text.labelMedium?.copyWith(color: context.colors.primary)),
          Text(text, style: context.text.bodyLarge),
        ]),
      );
}

/// Taps a place on the latest version and says something about it.
class _PinScreen extends ConsumerStatefulWidget {
  const _PinScreen(this.plan);
  final SharedPlan plan;
  @override
  ConsumerState<_PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends ConsumerState<_PinScreen> {
  final _text = TextEditingController(), _focus = FocusNode();

  /// In the web's pin frame.
  Offset? _place;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final place = _place, text = _text.text.trim();
    if (place == null) return toast(context, 'Tap the plan to choose a place');
    if (text.isEmpty) return toast(context, 'Write your comment');
    final sent = await guard(
        context,
        () => ref
            .read(sharingRepositoryProvider)
            .send(ref.read(appUserProvider).requireValue!, widget.plan.group(), text, pin: (x: place.dx, y: place.dy)));
    if (sent && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pin a comment')),
        body: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
              Text('Tap the place you mean.', style: context.text.bodyMedium?.copyWith(color: context.tones.muted)),
              const SizedBox(height: 10),
              ColoredBox(
                color: Colors.white,
                child: MarkedPlan(widget.plan.latest.imageUrl, framed: true, marks: [?_place], onTap: (tap, size) {
                  final at = Offset((tap.localPosition.dx / size.width).clamp(0.0, 1.0), (tap.localPosition.dy / size.height).clamp(0.0, 1.0));
                  setState(() => _place = pinToFrame(at, size));
                  _focus.requestFocus();
                }),
              ),
            ]),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
                TextField(
                    controller: _text,
                    focusNode: _focus,
                    minLines: 1,
                    maxLines: 3,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(labelText: 'Comment', hintText: 'Can this window be wider?')),
                FilledButton(onPressed: _send, child: const Text('Send comment')),
              ]),
            ),
          ),
        ]),
      );
}
