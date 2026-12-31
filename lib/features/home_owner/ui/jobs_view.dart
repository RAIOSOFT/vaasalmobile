import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format.dart';
import '../../../core/motion.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../data/jobs.dart';
import '../data/property.dart';

class JobsView extends ConsumerStatefulWidget {
  const JobsView(this.place, {super.key});
  final Place place;
  @override
  ConsumerState<JobsView> createState() => _JobsViewState();
}

class _JobsViewState extends ConsumerState<JobsView> {
  bool _archived = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.place.property, canEdit = p.access.canEdit(PropertyModule.jobs);
    void add() => FormSheet.show<void>(context, _JobForm(widget.place));
    return Scaffold(
      floatingActionButton: canEdit ? FloatingActionButton.extended(heroTag: null, onPressed: add, icon: const Icon(Icons.add), label: const Text('Job')) : null,
      body: AsyncView(
        value: ref.watch(jobsProvider((ownerUid: p.ownerUid, propertyId: p.id))),
        builder: (all) {
          final here = all.where((j) => widget.place.holds(j.unitId)).toList();
          if (here.isEmpty) {
            return EmptyState(
                icon: Icons.handyman_outlined, title: 'No jobs yet',
                body: 'Track a repair or project: materials, payments, photos and notes in one thread.',
                action: canEdit ? 'Start a job' : null, onAction: add);
          }
          final hasArchived = here.any((j) => j.isArchived);
          final list = here.where((j) => j.isArchived == (_archived && hasArchived)).toList();
          return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
            if (hasArchived)
              Align(
                  alignment: Alignment.centerLeft,
                  child: FilterChip(label: const Text('Archived'), selected: _archived, onSelected: (v) => setState(() => _archived = v))),
            for (final (i, j) in list.indexed)
              Padding(
                key: ValueKey(j.id),
                padding: const EdgeInsets.only(top: 10),
                child: Appear(
                  index: i,
                  child: AppCard(
                    padding: const EdgeInsets.all(14),
                    onTap: () => context.push('/job/${j.id}'),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
                      IconTile(Icons.handyman_outlined, color: jobColor(context, j.status)),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [
                          Text(j.title, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                          Text('${j.preview} · ${ago(j.activeAt)}',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
                          if (jobTotals(j).isNotEmpty) Text(jobTotals(j), style: context.text.bodySmall),
                          const SizedBox(height: 2),
                          Pill(j.status, color: jobColor(context, j.status)),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

Color jobColor(BuildContext context, String status) => switch (status) {
      'Completed' => context.tones.success,
      'In Progress' => context.colors.primary,
      _ => context.tones.warning,
    };

String jobTotals(Job j) => [
      if (j.materials > 0) 'Materials ${money(j.materials)}',
      if (j.paid > 0) 'Paid ${money(j.paid)}',
      if (j.received > 0) 'Received ${money(j.received)}',
    ].join(' · ');

class _JobForm extends ConsumerStatefulWidget {
  const _JobForm(this.place);
  final Place place;
  @override
  ConsumerState<_JobForm> createState() => _JobFormState();
}

class _JobFormState extends ConsumerState<_JobForm> {
  final _title = TextEditingController();
  JobKind _kind = JobKind.job;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'New job',
        saveLabel: 'Create',
        onSave: () => ref.read(jobRepositoryProvider).add(widget.place, _title.text.trim(), _kind),
        children: [
          AppField('Title', _title, required: true, hint: 'Bathroom repair'),
          ChoiceField(
              label: 'Tracks', value: _kind, options: JobKind.values,
              text: (k) => switch (k) {
                    JobKind.job => 'Materials and payments',
                    JobKind.expense => 'Expenses, also saved as bills',
                    JobKind.income => 'Money received',
                  },
              onChanged: (v) => _kind = v),
        ],
      );
}
