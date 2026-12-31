import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../auth/people.dart';
import '../../../core/picture.dart';
import '../../../core/format.dart';
import '../../../core/motion.dart';
import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../data/plan.dart';
import '../data/plan_repository.dart';
import '../data/sharing.dart';
import '../data/studio.dart';
import 'plan_widgets.dart';
import 'sharing_widgets.dart';

class _PictureRow extends StatelessWidget {
  const _PictureRow({required this.url, required this.title, required this.subtitle, required this.onTap, this.trailing});
  final String url;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => AppCard(
        onTap: onTap,
        padding: const EdgeInsets.all(10),
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
                width: 96, height: 82, child: ExcludeSemantics(child: AppPicture(url, label: title, fit: BoxFit.cover, width: 260))),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: context.text.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Text(subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
            ]),
          ),
          ?trailing,
        ]),
      );
}

String _on(int ms) => ms == 0 ? '' : ' · ${day(DateTime.fromMillisecondsSinceEpoch(ms))}';

class SavedPlansScreen extends ConsumerStatefulWidget {
  const SavedPlansScreen({super.key});
  @override
  ConsumerState<SavedPlansScreen> createState() => _SavedPlansScreenState();
}

class _SavedPlansScreenState extends ConsumerState<SavedPlansScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Saved plans')),
        body: AsyncView(
          value: ref.watch(allPlansProvider),
          onRetry: () => refreshPlans(ref),
          builder: (plans) {
            final uid = ref.watch(uidProvider), invites = ref.watch(planInvitesProvider).value ?? const <SharedPlan>[];
            if (plans.isEmpty && invites.isEmpty) {
              return EmptyState(
                  icon: Icons.bookmark_border,
                  title: 'Nothing saved yet',
                  body: 'Save a floor plan or room design to find it here and on the web.',
                  action: 'Open Plan AI',
                  onAction: () => context.go('/plan-ai'));
            }
            final found =
                plans.where((p) => '${p.latest.title} ${p.latest.subtitle}'.toLowerCase().contains(_query)).toList();
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              itemCount: found.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                if (i == 0) {
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (final invite in invites) Padding(padding: const EdgeInsets.only(bottom: 12), child: PlanInviteCard(invite)),
                    TextField(
                        decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Search saved plans'),
                        onChanged: (v) => setState(() => _query = v.trim().toLowerCase())),
                    if (found.isEmpty)
                      Padding(
                          padding: const EdgeInsets.only(top: 24),
                          child: Text(plans.isEmpty ? 'Nothing saved yet.' : 'No saved plans match.', textAlign: TextAlign.center)),
                  ]);
                }
                final shared = found[i - 1], plan = shared.latest, versions = shared.versions.length;
                final from = shared.ownerUid == uid || shared.ownerUid.isEmpty
                    ? (shared.shared ? ' · Shared' : '')
                    : ' · From ${ref.watch(personNameProvider(shared.ownerUid)).value ?? nameFromEmail(plan.ownerEmail)}';
                return Appear(key: ValueKey(plan.id), index: i, child: _PictureRow(
                    url: plan.imageUrl,
                    title: plan.title,
                    subtitle: '${plan.subtitle}${_on(plan.savedAt)}${versions > 1 ? ' · $versions versions' : ''}$from',
                    onTap: () => context.push('/saved-plans/${Uri.encodeComponent(plan.id)}')));
              },
            );
          },
        ),
      );
}

class SavedPlanScreen extends ConsumerStatefulWidget {
  const SavedPlanScreen({super.key, required this.id});
  final String id;
  @override
  ConsumerState<SavedPlanScreen> createState() => _SavedPlanScreenState();
}

class _SavedPlanScreenState extends ConsumerState<SavedPlanScreen> {
  late String _id = widget.id;

  @override
  Widget build(BuildContext context) => AsyncView(
        value: ref.watch(planProvider(_id)),
        builder: (shared) {
          if (shared == null) {
            return Scaffold(
                appBar: AppBar(), body: const EmptyState(icon: Icons.bookmark_border, title: 'Plan not found', body: 'It may have been removed.'));
          }
          final versions = shared.versions, plan = versions.firstWhere((p) => p.id == _id);
          final rows = detailRows(plan.details), changes = plan.toFloorPlan().changes;
          final mine = shared.ownerUid.isEmpty || shared.ownerUid == ref.watch(uidProvider);
          return Scaffold(
            appBar: AppBar(title: Text(plan.isRoom ? 'Room design' : 'Floor plan'), actions: [
              Builder(
                  builder: (button) => IconButton(
                      tooltip: 'Share or save picture',
                      icon: const Icon(Icons.ios_share),
                      onPressed: () => sharePicture(button, ref, plan.imageUrl, plan.title))),
              if (!mine)
                PopupMenuButton<VoidCallback>(
                    tooltip: 'Plan options',
                    onSelected: (action) => action(),
                    itemBuilder: (_) => [PopupMenuItem(value: () => leavePlan(context, ref, shared), child: const Text('Leave plan'))]),
            ]),
            body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
              if (versions.length > 1)
                ResultPicker(
                    labels: [for (final v in versions) 'Version ${v.version}'],
                    index: versions.indexOf(plan),
                    onSelect: (i) => setState(() => _id = versions[i].id)),
              AppCard(
                padding: EdgeInsets.zero,
                child: AspectRatio(aspectRatio: 4 / 3, child: AppPicture(plan.imageUrl, label: plan.title, zoom: true)),
              ),
              const SizedBox(height: 14),
              Text(plan.title, style: context.text.titleLarge),
              Text('${plan.subtitle}${_on(plan.savedAt)}', style: context.text.bodyMedium?.copyWith(color: context.tones.muted)),
              const SizedBox(height: 14),
              if (shared.shared) ...[
                FilledButton(
                    onPressed: () => context.push('/plan-chat/${Uri.encodeComponent(plan.id)}'), child: const Text('Open chat')),
                const SizedBox(height: 8),
              ],
              if (!plan.isRoom)
                OutlinedButton(
                  onPressed: () {
                    ref.read(floorStudioProvider.notifier).open(plan.toFloorPlan(shared.shared ? shared.group(plan) : null));
                    context.push('/floor-plan');
                  },
                  child: const Text('Change with AI'),
                ),
              if (changes.isNotEmpty) ...[const SectionTitle('What changed'), Text(changes)],
              const SectionTitle('People'),
              PlanPeople(shared),
              if (shared.shared && !plan.isRoom) ...[const SizedBox(height: 10), GroupTokens(shared)],
              if (rows.isNotEmpty) ...[const SectionTitle('Details'), DetailTable(rows)],
            ]),
          );
        },
      );
}

class PlanHistoryScreen extends ConsumerWidget {
  const PlanHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: AppBar(title: const Text('Plan AI history')),
        body: AsyncView(
          value: ref.watch(planHistoryProvider),
          onRetry: () => ref.invalidate(planHistoryProvider),
          builder: (items) {
            if (items.isEmpty) {
              return const EmptyState(
                  icon: Icons.history, title: 'No history yet', body: 'Every plan and design you make is kept here, saved or not.');
            }
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final h = items[i];
                return _PictureRow(
                  url: h.imageUrl,
                  title: h.title,
                  subtitle: '${h.action} · ${ago(h.at)}',
                  onTap: () {
                    if (h.isRoom) {
                      ref.read(roomStudioProvider.notifier).open(h.room);
                      context.push('/room-design');
                    } else {
                      ref.read(floorStudioProvider.notifier).open(h.plan);
                      context.push('/floor-plan');
                    }
                  },
                  trailing: IconButton(
                    tooltip: 'Remove from history',
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () async {
                      if (!await confirm(context,
                          title: 'Remove from history?', body: 'A saved copy stays in your saved plans.', action: 'Remove')) {
                        return;
                      }
                      if (context.mounted) {
                        await guard(context, () => ref.read(planRepositoryProvider).hideHistory(ref.read(uidProvider)!, h.id), done: 'Removed');
                      }
                    },
                  ),
                );
              },
            );
          },
        ),
      );
}
