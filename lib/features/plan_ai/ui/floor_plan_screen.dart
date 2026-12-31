import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/picture.dart';
import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../data/plan.dart';
import '../data/plan_repository.dart';
import '../data/specs.dart';
import '../data/sharing.dart';
import '../data/studio.dart';
import 'plan_widgets.dart';

class FloorPlanScreen extends ConsumerWidget {
  const FloorPlanScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final studio = ref.watch(floorStudioProvider);
    final controller = ref.read(floorStudioProvider.notifier);
    final plan = studio.current;
    final group = plan?.group;
    final saved = ref.watch(allPlansProvider).value?.any((p) => p.versions.any((v) => v.imageUrl == plan?.imageUrl)) ?? false;
    final owner = group == null || group.ownerUid == ref.watch(uidProvider);
    final tokens = group == null ? 'tokens' : 'group tokens';
    final muted = context.text.bodyMedium?.copyWith(color: context.tones.muted);

    Future<void> save() => FormSheet.show<void>(
        context,
        SaveNameSheet(
            name: plan!.spec.title,
            onSave: (name) => ref.read(planRepositoryProvider).savePlan(ref.read(appUserProvider).requireValue!, plan, name)));

    Future<void> saveVersion() => guard(context, () async {
          final shared = ref.read(planProvider(group!.rootId)).value ?? (throw const AppError('This plan is no longer shared.'));
          await ref
              .read(sharingRepositoryProvider)
              .addVersion(ref.read(appUserProvider).requireValue!, shared, imageUrl: plan!.imageUrl, notes: plan.notes);
        }, done: 'Saved as a new version');

    // Kept loaded while this screen is open, for saving a version.
    if (group != null) ref.watch(planProvider(group.rootId));

    return Scaffold(
      appBar: AppBar(title: const Text('Floor plan'), actions: [
        if (plan != null && !studio.busy)
          Builder(
              builder: (button) => IconButton(
                  tooltip: 'Share or save picture',
                  icon: const Icon(Icons.ios_share),
                  onPressed: () => sharePicture(button, ref, plan.imageUrl, plan.spec.title))),
      ]),
      body: ResultList(showing: (studio.busy, studio.index, studio.items.length), children: [
        if (studio.error != null)
          Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ErrorPanel(studio.error!, onRetry: controller.retry, onClose: controller.dismissError)),
        if (studio.busy)
          const WorkingPanel('Drawing your floor plan')
        else if (plan == null)
          EmptyState(
              icon: Icons.architecture,
              title: 'No plan here yet',
              body: 'Set the area, bedrooms and facing, then draw one.',
              action: 'Start a plan',
              onAction: () => context.go('/plan-ai'))
        else ...[
          if (studio.items.length > 1)
            ResultPicker(
                labels: [for (final (i, p) in studio.items.indexed) '${i + 1}. ${_kind(p)}'], index: studio.index, onSelect: controller.select),
          AppCard(
            padding: EdgeInsets.zero,
            child: ColoredBox(
              color: Colors.white,
              child: AspectRatio(aspectRatio: 4 / 3, child: AppPicture(plan.imageUrl, label: '${plan.spec.title} plan', zoom: true)),
            ),
          ),
          const SizedBox(height: 14),
          Text(group?.title ?? plan.spec.title, style: context.text.titleLarge),
          Text('${plan.spec.floorType}${plan.spec.vastu ? ', Vastu followed' : ''}. Tap the plan to zoom in.', style: muted),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: studio.working ? null : () => context.push('/floor-plan/change'),
            child: Text('Change something · ${priceOf(ref, AiJob.changePlan)} $tokens'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: studio.working
                ? null
                : () async {
                    if (await canSpend(context, ref, AiJob.newPlan, ask: 'Draw another layout?', group: group)) unawaited(controller.another(plan));
                  },
            child: Text('Another layout · ${priceOf(ref, AiJob.newPlan)} $tokens'),
          ),
          const SizedBox(height: 8),
          if (owner)
            OutlinedButton(
                onPressed: saved || studio.working ? null : (group == null ? save : saveVersion),
                child: Text(saved ? 'Saved' : group == null ? 'Save plan' : 'Save as a new version')),
          if (group != null && !saved)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                    owner
                        ? 'Everyone on the plan can see this in its chat.'
                        : "This is in the plan's chat, where the owner can save it as a new version.",
                    style: muted)),
          if (plan.changes.isNotEmpty) ...[const SectionTitle('What changed'), Text(plan.changes)],
          const SectionTitle('Details'),
          if (studio.reading)
            Row(children: [
              const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 12),
              Expanded(child: Text('Reading the room sizes from the drawing', style: muted)),
            ])
          else ...[
            if (plan.description.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(plan.description)),
            if (detailRows(plan.details) case final rows when rows.isNotEmpty)
              DetailTable(rows)
            else if (plan.description.isEmpty)
              Text("The room sizes couldn't be read this time. They are printed on the drawing.", style: muted),
          ],
          if (plan.suggestion.isNotEmpty && !studio.reading) ...[
            const SectionTitle('Suggested next change'),
            AppCard(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.only(right: 8), child: Text(plan.suggestion)),
                Wrap(children: [
                  TextButton(
                    onPressed: () async {
                      if (await canSpend(context, ref, AiJob.changePlan, ask: 'Make this change?', group: group)) {
                        unawaited(controller.change(plan, text: plan.suggestion));
                      }
                    },
                    child: Text('Make this change · ${priceOf(ref, AiJob.changePlan)} $tokens'),
                  ),
                  TextButton(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: plan.suggestion));
                        if (context.mounted) toast(context, 'Copied');
                      },
                      child: const Text('Copy')),
                ]),
              ]),
            ),
          ],
        ],
      ]),
    );
  }

  static String _kind(FloorPlan p) => switch (p.kind) { 'alternative' => 'Another layout', 'modification' => 'Changed', _ => 'New plan' };
}

/// Ask for changes: tap rooms on the plan to mark them, describe the change, or both.
class ChangePlanScreen extends ConsumerStatefulWidget {
  const ChangePlanScreen({super.key});
  @override
  ConsumerState<ChangePlanScreen> createState() => _ChangePlanScreenState();
}

class _ChangePlanScreenState extends ConsumerState<ChangePlanScreen> {
  final _text = TextEditingController();
  final _marks = <({double x, double y, TextEditingController note, FocusNode focus})>[];

  @override
  void dispose() {
    _text.dispose();
    for (final m in _marks) {
      m.note.dispose();
      m.focus.dispose();
    }
    super.dispose();
  }

  void _add(TapUpDetails tap, Size size) {
    final mark = (
      x: (tap.localPosition.dx / size.width).clamp(0.0, 1.0),
      y: (tap.localPosition.dy / size.height).clamp(0.0, 1.0),
      note: TextEditingController(),
      focus: FocusNode(),
    );
    setState(() => _marks.add(mark));
    mark.focus.requestFocus();
  }

  Future<void> _send(FloorPlan plan) async {
    final text = _text.text.trim();
    if (text.isEmpty && _marks.every((m) => m.note.text.trim().isEmpty)) {
      return toast(context, _marks.isEmpty ? 'Say what to change, or tap a room to mark it' : 'Say what to change at the marked place');
    }
    if (!await canSpend(context, ref, AiJob.changePlan, group: plan.group) || !mounted) return;
    unawaited(ref
        .read(floorStudioProvider.notifier)
        .change(plan, text: text, marks: [for (final m in _marks) PlanMark(m.x, m.y, m.note.text.trim())]));
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final plan = ref.watch(floorStudioProvider.select((s) => s.current));
    if (plan == null) return Scaffold(appBar: AppBar(), body: const SizedBox.shrink());
    final tokens = plan.group == null ? 'tokens' : 'group tokens';
    return Scaffold(
      appBar: AppBar(title: const Text('Change the plan')),
      body: Column(children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .38),
          child: ClipRect(
            child: ColoredBox(
              color: Colors.white,
              child: InteractiveViewer(
                maxScale: 5,
                child: Center(child: MarkedPlan(plan.imageUrl, marks: [for (final m in _marks) Offset(m.x, m.y)], onTap: _add)),
              ),
            ),
          ),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 16), children: [
            Text('Tap a room to mark it. Pinch to zoom.', style: context.text.bodyMedium?.copyWith(color: context.tones.muted)),
            const SizedBox(height: 14),
            for (final (i, m) in _marks.indexed)
              Padding(
                key: ObjectKey(m.note),
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(children: [
                  MarkDot(i + 1),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                        controller: m.note,
                        focusNode: m.focus,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(labelText: 'Change at mark ${i + 1}', hintText: 'Make this bathroom bigger')),
                  ),
                  IconButton(
                    tooltip: 'Remove mark ${i + 1}',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      setState(() => _marks.removeAt(i));
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        m.note.dispose();
                        m.focus.dispose();
                      });
                    },
                  ),
                ]),
              ),
            AppField(_marks.isEmpty ? 'What should change?' : 'Anything else?', _text, lines: 4, hint: 'Add a balcony to the main bedroom'),
          ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                    onPressed: () => _send(plan), child: Text('Change plan · ${priceOf(ref, AiJob.changePlan)} $tokens'))),
          ),
        ),
      ]),
    );
  }
}
