import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format.dart';
import '../../../core/motion.dart';
import '../../../core/picture.dart';
import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../../core/uploads.dart';
import '../../../core/widgets.dart';
import '../data/memories.dart';
import '../data/property.dart';

class MemoriesView extends ConsumerWidget {
  const MemoriesView(this.place, {super.key});
  final Place place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = place.property, canEdit = p.access.canEdit(PropertyModule.memories);
    void add() => FormSheet.show<void>(context, _MemoryForm(place));
    return Scaffold(
      floatingActionButton: canEdit ? FloatingActionButton.extended(heroTag: null, onPressed: add, icon: const Icon(Icons.add), label: const Text('Memory')) : null,
      body: AsyncView(
        value: ref.watch(memoriesProvider((ownerUid: p.ownerUid, propertyId: p.id))),
        builder: (all) {
          final list = all.where((m) => place.holds(m.unitId)).toList();
          if (list.isEmpty) {
            return EmptyState(
                icon: Icons.photo_album_outlined, title: 'No memories yet',
                body: 'Keep photos of the build, the housewarming and family days.',
                action: canEdit ? 'Add photos' : null, onAction: add);
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            itemCount: list.length,
            separatorBuilder: (_, _) => const SizedBox(height: 14),
            itemBuilder: (_, i) => Appear(key: ValueKey(list[i].id), index: i, child: _MemoryCard(list[i], canEdit: canEdit)),
          );
        },
      ),
    );
  }
}

class _MemoryCard extends ConsumerWidget {
  const _MemoryCard(this.memory, {required this.canEdit});
  final Memory memory;
  final bool canEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppCard(
        padding: EdgeInsets.zero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (memory.images.isNotEmpty)
            PictureCarousel(memory.images,
                label: memory.caption.isEmpty ? 'Memory' : memory.caption,
                aspect: 4 / 3,
                onTap: (i) => openPictures(context, memory.images, label: memory.caption.isEmpty ? 'Memory' : memory.caption, start: i)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (memory.caption.isNotEmpty) Text(memory.caption),
                  const SizedBox(height: 4),
                  Text(
                      [
                        day(DateTime.fromMillisecondsSinceEpoch(memory.at)),
                        if (memory.images.length > 1) '${memory.images.length} photos',
                        memory.category,
                        memory.location,
                      ].where((s) => s.isNotEmpty).join(' · '),
                      style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
                ]),
              ),
              if (canEdit)
                IconButton(
                  tooltip: 'Delete memory',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final sure = await confirm(context, title: 'Delete this memory?', body: 'Its photos are removed from this property.', action: 'Delete');
                    if (sure && context.mounted) await guard(context, () => ref.read(memoryRepositoryProvider).delete(memory.id), done: 'Deleted');
                  },
                ),
            ]),
          ),
        ]),
      );
}

class _MemoryForm extends ConsumerStatefulWidget {
  const _MemoryForm(this.place);
  final Place place;
  @override
  ConsumerState<_MemoryForm> createState() => _MemoryFormState();
}

class _MemoryFormState extends ConsumerState<_MemoryForm> {
  final _caption = TextEditingController(), _location = TextEditingController();
  String? _category;
  DateTime _date = today();
  List<PickedMedia> _photos = const [];

  @override
  void dispose() {
    _caption.dispose();
    _location.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_photos.isEmpty) throw const AppError('Add at least one photo.');
    await ref.read(memoryRepositoryProvider).add(ref.read(uidProvider)!, widget.place, _photos,
        caption: _caption.text.trim(), date: _date, category: _category,
        location: _location.text.trim().isEmpty ? null : _location.text.trim());
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Add memory',
        onSave: _save,
        children: [
          AttachmentField(files: _photos, photosOnly: true, onChanged: (v) => setState(() => _photos = v)),
          AppField('Caption', _caption, lines: 4),
          ChoiceField<String?>(
              label: 'Category', value: _category, options: const [null, ...memoryCategories],
              text: (c) => c ?? 'None', onChanged: (v) => _category = v),
          DateField(label: 'Date', value: _date, last: today(), onChanged: (v) => setState(() => _date = v!)),
          AppField('Place', _location),
        ],
      );
}
