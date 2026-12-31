import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/motion.dart';
import '../../../core/picture.dart';
import '../../../core/theme.dart';
import '../../../core/uploads.dart';
import '../../../core/widgets.dart';
import '../data/plan_repository.dart';
import '../data/prompts.dart';
import '../data/specs.dart';
import '../data/studio.dart';
import 'plan_widgets.dart';

class PlanAiScreen extends StatefulWidget {
  const PlanAiScreen({super.key});
  @override
  State<PlanAiScreen> createState() => _PlanAiScreenState();
}

class _PlanAiScreenState extends State<PlanAiScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Plan AI'), actions: [
          const TokenBalance(),
          IconButton(tooltip: 'Saved plans', icon: const Icon(Icons.bookmark_border), onPressed: () => context.push('/saved-plans')),
          IconButton(tooltip: 'History', icon: const Icon(Icons.history), onPressed: () => context.push('/plan-history')),
        ]),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 0, label: Text('Floor plan')),
                  ButtonSegment(value: 1, label: Text('Room design')),
                ],
                selected: {_tab},
                onSelectionChanged: (s) => setState(() => _tab = s.single),
              ),
            ),
          ),
          Expanded(child: FadeThrough(index: _tab, child: IndexedStack(index: _tab, children: const [FloorPlanForm(), RoomForm()]))),
        ]),
      );
}

/// A way back to what was made earlier in this session, or is being made now.
class _Resume extends StatelessWidget {
  const _Resume({required this.studio, required this.title, required this.busyTitle, required this.path});
  final Studio<Object> studio;
  final String title;
  final String busyTitle;
  final String path;

  @override
  Widget build(BuildContext context) {
    if (!studio.busy && studio.current == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: AppCard(
        onTap: () => context.push(path),
        child: Row(children: [
          if (studio.busy)
            const Padding(
                padding: EdgeInsets.only(right: 14), child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4))),
          Expanded(child: Text(studio.busy ? busyTitle : title, style: context.text.titleSmall)),
          const Icon(Icons.chevron_right),
        ]),
      ),
    );
  }
}

String? _between(String text, int least, int most) {
  final n = int.tryParse(text.replaceAll(',', ''));
  return n == null || n < least || n > most ? 'Enter a number from $least to $most' : null;
}

class _Choices extends StatelessWidget {
  const _Choices({required this.label, required this.options, required this.value, required this.onChanged});
  final String label;
  final List<String> options;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: context.text.titleSmall),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final o in options) ChoiceChip(label: Text(o), selected: o == value, onSelected: (_) => onChanged(o)),
        ]),
      ]);
}

class FloorPlanForm extends ConsumerStatefulWidget {
  const FloorPlanForm({super.key});
  @override
  ConsumerState<FloorPlanForm> createState() => _FloorPlanFormState();
}

class _FloorPlanFormState extends ConsumerState<FloorPlanForm> {
  final _form = GlobalKey<FormState>();
  final _area = TextEditingController(text: '1500');
  PlanSpec _spec = const PlanSpec();

  @override
  void dispose() {
    _area.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (!_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    if (!await canSpend(context, ref, AiJob.newPlan) || !mounted) return;
    ref.read(floorStudioProvider.notifier).create(_spec.copyWith(area: int.parse(_area.text.replaceAll(',', ''))));
    await context.push('/floor-plan');
  }

  @override
  Widget build(BuildContext context) {
    final studio = ref.watch(floorStudioProvider);
    return Form(
      key: _form,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        _Resume(
            studio: studio,
            title: 'Back to your ${studio.current?.spec.title ?? ''} plan',
            busyTitle: 'Drawing your floor plan',
            path: '/floor-plan'),
        AppField('Built-up area (sqft)', _area,
            required: true, keyboard: TextInputType.number, validator: (v) => _between(v, 200, 50000)),
        const SizedBox(height: 18),
        _Choices(
            label: 'Bedrooms', options: planBedrooms, value: _spec.bhk, onChanged: (v) => setState(() => _spec = _spec.copyWith(bhk: v))),
        const SizedBox(height: 18),
        _Choices(
            label: 'Floors',
            options: const ['Ground only', 'Ground + 1', 'Ground + 2'],
            value: const ['Ground only', 'Ground + 1', 'Ground + 2'][_spec.floors - 1],
            onChanged: (v) => setState(() => _spec = _spec.copyWith(floors: v == 'Ground only' ? 1 : int.parse(v.substring(9)) + 1))),
        const SizedBox(height: 18),
        _Choices(
            label: 'House faces',
            options: [for (final f in planFacings) facingName(f)],
            value: _spec.facingLabel,
            onChanged: (v) => setState(() => _spec = _spec.copyWith(facing: v.toUpperCase()))),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Follow Vastu'),
          subtitle: const Text('Places the entrance, kitchen, pooja room and bedrooms by Vastu'),
          value: _spec.vastu,
          onChanged: (v) => setState(() => _spec = _spec.copyWith(vastu: v)),
        ),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: studio.working ? null : _start,
            child: Text('Draw plan · ${priceOf(ref, AiJob.newPlan)} tokens')),
        const SizedBox(height: 10),
        Text('Plans are ideas to discuss. Have an architect or engineer check one before you build.',
            style: context.text.bodySmall?.copyWith(color: context.tones.muted), textAlign: TextAlign.center),
      ]),
    );
  }
}

class RoomForm extends ConsumerStatefulWidget {
  const RoomForm({super.key});
  @override
  ConsumerState<RoomForm> createState() => _RoomFormState();
}

class _RoomFormState extends ConsumerState<RoomForm> {
  final _form = GlobalKey<FormState>();
  final _fields = RoomFields();
  PickedMedia? _photo;
  SampleRoom? _sample;
  final _scroll = ScrollController();
  bool _missingPhoto = false;

  @override
  void dispose() {
    _fields.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _pick(Future<List<PickedMedia>> Function() pick) => guard(context, () async {
        final photo = (await pick()).firstOrNull;
        if (photo == null) return;
        await checkRoomPhoto(photo);
        if (mounted) {
          setState(() {
            _photo = photo;
            _sample = null;
          });
        }
      });

  Future<void> _start() async {
    if (_photo == null && _sample == null) {
      setState(() => _missingPhoto = true);
      await _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      return;
    }
    if (!_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    if (!await canSpend(context, ref, AiJob.newRoom) || !mounted) return;
    ref.read(roomStudioProvider.notifier).create(_fields.spec, photo: _photo, photoUrl: _sample?.image);
    await context.push('/room-design');
  }

  @override
  Widget build(BuildContext context) {
    final studio = ref.watch(roomStudioProvider);
    return AsyncView(
      value: ref.watch(promptsProvider),
      builder: (prompts) => Form(
        key: _form,
        child: ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          _Resume(
              studio: studio,
              title: 'Back to your ${studio.current?.spec.title ?? ''}',
              busyTitle: 'Designing your room',
              path: '/room-design'),
          if (_photo != null || _sample != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AspectRatio(
                  aspectRatio: 4 / 3,
                  child: _photo != null
                      ? Image.memory(_photo!.bytes, fit: BoxFit.cover, cacheWidth: 1200, semanticLabel: 'Your room')
                      : AppPicture(_sample!.image, label: _sample!.title, fit: BoxFit.cover),
                ),
              ),
            )
          else ...[
            Text('Start with a photo of the room', style: context.text.titleSmall),
            const SizedBox(height: 4),
            Text('Stand in a corner and include the floor, walls and windows.',
                style: context.text.bodyMedium?.copyWith(color: context.tones.muted)),
            if (_missingPhoto)
              Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Semantics(
                      liveRegion: true, child: Text('Add a photo or choose a sample', style: TextStyle(color: context.colors.error)))),
            const SizedBox(height: 8),
          ],
          Wrap(spacing: 8, children: [
            ActionChip(
                avatar: const Icon(Icons.photo_camera_outlined, size: 18), label: const Text('Camera'), onPressed: () => _pick(() => ref.read(uploaderProvider).takePhoto())),
            ActionChip(
                avatar: const Icon(Icons.photo_library_outlined, size: 18),
                label: const Text('Gallery'),
                onPressed: () => _pick(() => ref.read(uploaderProvider).pickPhotos(limit: 1))),
            MenuAnchor(
              menuChildren: [
                for (final s in prompts.samples)
                  MenuItemButton(
                      onPressed: () => setState(() {
                            _sample = s;
                            _photo = null;
                            _fields.spec = _fields.spec.copyWith(room: s.room);
                          }),
                      child: Text(s.title)),
              ],
              builder: (_, menu, _) => ActionChip(
                  avatar: const Icon(Icons.weekend_outlined, size: 18),
                  label: const Text('Sample'),
                  tooltip: 'Try a sample room',
                  onPressed: () => menu.isOpen ? menu.close() : menu.open()),
            ),
          ]),
          const SizedBox(height: 16),
          RoomFieldsView(_fields, prompts: prompts),
          const SizedBox(height: 20),
          FilledButton(
              onPressed: studio.working ? null : _start, child: Text('Design room · ${priceOf(ref, AiJob.newRoom)} tokens')),
        ]),
      ),
    );
  }
}

/// The choices for a room, shared by a new design and a restyle.
class RoomFields {
  RoomFields([this._spec = const RoomSpec()])
      : area = TextEditingController(text: '${_spec.area}'),
        budget = TextEditingController(text: '${_spec.budget}'),
        request = TextEditingController();
  RoomSpec _spec;
  final TextEditingController area;
  final TextEditingController budget;
  final TextEditingController request;

  set spec(RoomSpec value) => _spec = value;
  RoomSpec get spec => _spec.copyWith(
      area: int.tryParse(area.text.replaceAll(',', '')),
      budget: AmountField.parse(budget.text)?.round(),
      request: request.text.trim());

  void dispose() {
    area.dispose();
    budget.dispose();
    request.dispose();
  }
}

class RoomFieldsView extends StatefulWidget {
  const RoomFieldsView(this.fields, {super.key, required this.prompts, this.changing = false});
  final RoomFields fields;
  final PlanPrompts prompts;

  /// Restyling an existing design, where quick ideas help.
  final bool changing;

  @override
  State<RoomFieldsView> createState() => _RoomFieldsViewState();
}

class _RoomFieldsViewState extends State<RoomFieldsView> {
  RoomFields get _f => widget.fields;
  void _set(RoomSpec spec) => setState(() => _f.spec = spec);

  @override
  Widget build(BuildContext context) {
    final spec = _f.spec, prompts = widget.prompts;
    final request = AppField(widget.changing ? 'What should change?' : 'Anything specific?', _f.request,
        lines: 4, hint: 'A teak bookshelf and a reading corner');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.changing) ...[
        request,
        const SizedBox(height: 10),
        Wrap(spacing: 8, children: [
          for (final idea in prompts.ideas)
            ActionChip(
                label: Text(idea),
                onPressed: () => _f.request.text = [_f.request.text.trim(), idea].where((s) => s.isNotEmpty).join(', ')),
        ]),
        const SizedBox(height: 16),
      ],
      ChoiceField<String>(
          key: ValueKey(spec.room),
          label: 'Room',
          value: spec.room,
          options: prompts.rooms,
          onChanged: (v) => _set(spec.copyWith(room: v))),
      const SizedBox(height: 16),
      Text('Style', style: context.text.titleSmall),
      const SizedBox(height: 8),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final s in prompts.styles) _StyleCard(s, selected: s.name == spec.style, onTap: () => _set(spec.copyWith(style: s.name))),
        ]),
      ),
      const SizedBox(height: 16),
      Text('Colours', style: context.text.titleSmall),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final p in prompts.palettes)
          ChoiceChip(
            showCheckmark: false,
            avatar: ClipOval(child: Row(children: [for (final c in p.colors.take(3)) Expanded(child: ColoredBox(color: c, child: const SizedBox.expand()))])),
            label: Text(p.name),
            selected: p.name == spec.palette,
            onSelected: (_) => _set(spec.copyWith(palette: p.name)),
          ),
      ]),
      const SizedBox(height: 16),
      ChoiceField<String>(
          label: 'Lighting', value: spec.lighting, options: prompts.lighting, onChanged: (v) => _set(spec.copyWith(lighting: v))),
      const SizedBox(height: 16),
      AppField('Room area (sqft)', _f.area, required: true, keyboard: TextInputType.number, validator: (v) => _between(v, 20, 20000)),
      const SizedBox(height: 16),
      AmountField(_f.budget, label: 'Budget'),
      if (!widget.changing) ...[const SizedBox(height: 16), request],
    ]);
  }
}

class _StyleCard extends StatelessWidget {
  const _StyleCard(this.style, {required this.selected, required this.onTap});
  final RoomStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            width: 124,
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.all(4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                height: 84,
                width: double.infinity,
                clipBehavior: Clip.antiAlias,
                foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: selected ? context.colors.primary : context.colors.outlineVariant, width: selected ? 3 : 1)),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), color: context.colors.outlineVariant),
                child: ExcludeSemantics(
                  child: CachedNetworkImage(
                      imageUrl: style.image, fit: BoxFit.cover, memCacheWidth: 360, errorWidget: (_, _, _) => const SizedBox.shrink()),
                ),
              ),
              const SizedBox(height: 6),
              Text(style.name,
                  style: context.text.labelMedium?.copyWith(color: selected ? context.colors.primary : null)),
            ]),
          ),
        ),
      );
}
