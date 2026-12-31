import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/picture.dart';
import '../../../core/format.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../data/plan.dart';
import '../data/plan_repository.dart';
import '../data/prompts.dart';
import '../data/studio.dart';
import 'plan_ai_screen.dart';
import 'plan_widgets.dart';

class RoomDesignScreen extends ConsumerWidget {
  const RoomDesignScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final studio = ref.watch(roomStudioProvider);
    final controller = ref.read(roomStudioProvider.notifier);
    final design = studio.current;
    final saved = ref.watch(savedPlansProvider).value?.any((p) => p.imageUrl == design?.imageUrl) ?? false;

    return Scaffold(
      appBar: AppBar(title: const Text('Room design'), actions: [
        if (design != null && !studio.busy)
          Builder(
              builder: (button) => IconButton(
                  tooltip: 'Share or save picture',
                  icon: const Icon(Icons.ios_share),
                  onPressed: () => sharePicture(button, ref, design.imageUrl, design.spec.title))),
      ]),
      body: ResultList(showing: (studio.busy, studio.index, studio.items.length), children: [
        if (studio.error != null)
          Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ErrorPanel(studio.error!, onRetry: controller.retry, onClose: controller.dismissError)),
        if (studio.busy)
          const WorkingPanel('Designing your room')
        else if (design == null)
          EmptyState(
              icon: Icons.weekend_outlined,
              title: 'No design here yet',
              body: 'Add a photo of a room and choose a style.',
              action: 'Start a design',
              onAction: () => context.go('/plan-ai'))
        else ...[
          if (studio.items.length > 1)
            ResultPicker(
                labels: [for (final (i, d) in studio.items.indexed) '${i + 1}. ${d.spec.style}'], index: studio.index, onSelect: controller.select),
          BeforeAfter(key: ValueKey(design.imageUrl), design),
          const SizedBox(height: 14),
          Text(design.spec.title, style: context.text.titleLarge),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: studio.working ? null : () => FormSheet.show<void>(context, _RestyleSheet(design)),
            child: Text('Change the design · ${priceOf(ref, AiJob.changeRoom)} tokens'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: saved
                ? null
                : () => FormSheet.show<void>(
                    context,
                    SaveNameSheet(
                        name: design.spec.title,
                        onSave: (name) =>
                            ref.read(planRepositoryProvider).saveRoom(ref.read(appUserProvider).requireValue!, design, name))),
            child: Text(saved ? 'Saved' : 'Save design'),
          ),
          const SectionTitle('Details'),
          DetailTable([
            ('Colours', design.spec.palette),
            ('Lighting', design.spec.lighting),
            ('Room area', '${grouped(design.spec.area)} sqft'),
            ('Budget', money(design.spec.budget)),
            if (design.spec.request.isNotEmpty) ('You asked for', design.spec.request),
          ]),
        ],
      ]),
    );
  }
}

/// The new design over the picture it came from. Drag to compare.
class BeforeAfter extends StatefulWidget {
  const BeforeAfter(this.design, {super.key});
  final RoomDesign design;
  @override
  State<BeforeAfter> createState() => _BeforeAfterState();
}

class _BeforeAfterState extends State<BeforeAfter> {
  double _split = .5;

  @override
  Widget build(BuildContext context) {
    final d = widget.design;
    if (d.beforeUrl.isEmpty) return AppPicture(d.imageUrl, label: d.spec.title, zoom: true);
    final before = d.fromPhoto ? 'Your photo' : 'Before';
    return Column(children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: AspectRatio(
          aspectRatio: 4 / 3,
          child: LayoutBuilder(
            builder: (context, box) => Stack(fit: StackFit.expand, children: [
              AppPicture(d.imageUrl, label: d.spec.title, fit: BoxFit.cover, zoom: true),
              ClipRect(clipper: _Left(_split), child: IgnorePointer(child: AppPicture(d.beforeUrl, label: before, fit: BoxFit.cover))),
              Positioned(
                left: box.maxWidth * _split - 24,
                top: 0,
                bottom: 0,
                width: 48,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (e) => setState(() => _split = (_split + e.delta.dx / box.maxWidth).clamp(0, 1)),
                  child: ExcludeSemantics(
                    child: Stack(alignment: Alignment.center, children: [
                      Container(width: 3, color: Colors.white),
                      const CircleAvatar(
                          radius: 18, backgroundColor: Colors.white, child: Icon(Icons.swap_horiz, color: Brand.tealDeep)),
                    ]),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
      // The same control for people who can't drag the handle.
      Slider(value: _split, semanticFormatterCallback: (v) => '${(v * 100).round()}% $before', onChanged: (v) => setState(() => _split = v)),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Flexible(child: Text(before, style: context.text.bodySmall)),
        const SizedBox(width: 12),
        Flexible(child: Text('New design', style: context.text.bodySmall, textAlign: TextAlign.end)),
      ]),
    ]);
  }
}

class _Left extends CustomClipper<Rect> {
  const _Left(this.share);
  final double share;
  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * share, size.height);
  @override
  bool shouldReclip(_Left old) => old.share != share;
}

class _RestyleSheet extends ConsumerStatefulWidget {
  const _RestyleSheet(this.design);
  final RoomDesign design;
  @override
  ConsumerState<_RestyleSheet> createState() => _RestyleSheetState();
}

class _RestyleSheetState extends ConsumerState<_RestyleSheet> {
  late final _fields = RoomFields(widget.design.spec);

  @override
  void dispose() {
    _fields.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Change the design',
        saveLabel: 'Change design · ${priceOf(ref, AiJob.changeRoom)} tokens',
        onSave: () async {
          final price = (ref.read(pricesProvider).value ?? const {})[AiJob.changeRoom] ?? AiJob.changeRoom.fallback;
          final balance = ref.read(appUserProvider).value?.tokens ?? 0;
          if (balance < price) throw AppError('This needs $price tokens. You have ${grouped(balance)}.');
          unawaited(ref.read(roomStudioProvider.notifier).restyle(widget.design, _fields.spec));
        },
        children: [
          if (ref.watch(promptsProvider).value case final prompts?) RoomFieldsView(_fields, prompts: prompts, changing: true),
        ],
      );
}
