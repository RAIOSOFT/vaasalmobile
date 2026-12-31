import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'format.dart';
import 'motion.dart';
import 'theme.dart';
import 'uploads.dart';

/// Words a person can act on, for any failure the app shows.
String errorText(Object error) => switch (error) {
      FirebaseException(code: 'permission-denied') => "You don't have access to do this.",
      FirebaseException(code: 'unavailable' || 'network-request-failed') =>
        "You're offline. Check your connection and try again.",
      FirebaseException(code: 'failed-precondition') => 'This list is still being set up. Try again in a few minutes.',
      AppError(:final message) => message,
      _ => 'Something went wrong. Please try again.',
    };

class AppError implements Exception {
  const AppError(this.message);
  final String message;
  @override
  String toString() => message;
}

void toast(BuildContext context, String message) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(message)));

/// Runs an action and reports a failure. Returns whether it worked.
Future<bool> guard(BuildContext context, Future<void> Function() action, {String? done}) async {
  try {
    await action();
    if (done != null && context.mounted) toast(context, done);
    return true;
  } catch (e, st) {
    debugPrint('Action failed: $e\n$st');
    if (context.mounted) toast(context, errorText(e));
    return false;
  }
}

Future<bool> confirm(BuildContext context, {required String title, required String body, required String action, String cancel = 'Keep'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(cancel)),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action, style: TextStyle(color: context.colors.error))),
        ],
      ),
    ) ??
    false;

class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final card = Material(
      color: context.colors.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20), side: BorderSide(color: context.colors.outlineVariant.withValues(alpha: .7))),
      clipBehavior: Clip.antiAlias,
      child: Semantics(button: onTap != null, child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child))),
    );
    return onTap == null ? card : Pressable(child: card);
  }
}

/// An icon on a soft tile of its own colour.
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.color, this.size = 44});
  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? context.colors.primary;
    return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: tint.withValues(alpha: .13), borderRadius: BorderRadius.circular(size * .32)),
        child: Icon(icon, color: tint, size: size * .52));
  }
}

class Pill extends StatelessWidget {
  const Pill(this.label, {super.key, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(20)),
        child: Text(label, style: context.text.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w700)),
      );
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.body, this.action, this.onAction});
  final IconData icon;
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Appear(
              child: StoryRing(
                child: Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: context.colors.primary.withValues(alpha: .1)),
                    child: Icon(icon, size: 38, color: context.colors.primary)),
              ),
            ),
            const SizedBox(height: 18),
            Text(title, style: context.text.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(body,
                style: context.text.bodyMedium?.copyWith(color: context.tones.muted), textAlign: TextAlign.center),
            if (action != null) ...[
              const SizedBox(height: 18),
              FilledButton(onPressed: onAction, child: Text(action!)),
            ],
          ]),
        ),
      );
}

class LoadingList extends StatelessWidget {
  const LoadingList({super.key});
  @override
  Widget build(BuildContext context) => Shimmer(
        child: ListView.separated(
          primary: false,
          padding: const EdgeInsets.all(16),
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 7,
          separatorBuilder: (_, _) => const SizedBox(height: 22),
          itemBuilder: (_, i) => Row(spacing: 14, children: [
            const Bone.circle(52),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 9, children: [
                FractionallySizedBox(widthFactor: i.isEven ? .6 : .45, child: const Bone(height: 13)),
                FractionallySizedBox(widthFactor: i.isEven ? .85 : .7, child: const Bone(height: 11)),
              ]),
            ),
          ]),
        ),
      );
}

/// Loading, failure and data for one provider, fading from one to the next.
class AsyncView<T> extends StatelessWidget {
  const AsyncView({super.key, required this.value, required this.builder, this.onRetry, this.loading = const LoadingList()});
  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback? onRetry;
  final Widget loading;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: Motion.off(context) ? Duration.zero : Motion.normal,
        layoutBuilder: (current, earlier) => Stack(fit: StackFit.passthrough, children: [...earlier, ?current]),
        child: switch (value) {
          AsyncValue(hasValue: true, :final value) => KeyedSubtree(key: const ValueKey('data'), child: builder(value as T)),
          AsyncValue(:final error?) => EmptyState(
              key: const ValueKey('error'),
              icon: Icons.cloud_off_rounded,
              title: "Couldn't load this",
              body: errorText(error),
              action: onRetry == null ? null : 'Try again',
              onAction: onRetry),
          _ => KeyedSubtree(key: const ValueKey('loading'), child: loading),
        },
      );
}

/// A bottom-sheet form: scrolls above the keyboard, and its save button shows progress.
class FormSheet extends StatefulWidget {
  const FormSheet({super.key, required this.title, required this.children, required this.onSave, this.saveLabel = 'Save'});
  final String title;
  final List<Widget> children;

  /// Throws an [AppError] to keep the sheet open with a message.
  final Future<void> Function() onSave;
  final String saveLabel;

  static Future<T?> show<T>(BuildContext context, Widget sheet) => showModalBottomSheet<T>(
      useRootNavigator: true, context: context, isScrollControlled: true, useSafeArea: true, builder: (_) => sheet);

  @override
  State<FormSheet> createState() => _FormSheetState();
}

class _FormSheetState extends State<FormSheet> {
  final _form = GlobalKey<FormState>();
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave();
      if (mounted) Navigator.pop(context, true);
    } catch (e, st) {
      debugPrint('Save failed: $e\n$st');
      if (mounted) {
        setState(() {
          _saving = false;
          _error = errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: Form(
            key: _form,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Text(widget.title, style: context.text.titleLarge)),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (final child in widget.children) Padding(padding: const EdgeInsets.only(bottom: 14), child: child),
                  ]),
                ),
              ),
              if (_error != null)
                Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                    child: Text(_error!, style: TextStyle(color: context.colors.error))),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                child: BusyButton(label: widget.saveLabel, busy: _saving, onPressed: _save),
              ),
            ]),
          ),
        ),
      );
}

class BusyButton extends StatelessWidget {
  const BusyButton({super.key, required this.label, required this.busy, required this.onPressed});
  final String label;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: busy ? null : onPressed,
        child: busy
            ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4))
            : Text(label),
      );
}

class AppField extends StatelessWidget {
  const AppField(this.label, this.controller,
      {super.key, this.required = false, this.keyboard, this.lines = 1, this.hint, this.validator, this.prefix});
  final String label;
  final TextEditingController controller;
  final bool required;
  final TextInputType? keyboard;
  final int lines;
  final String? hint;
  final String? prefix;
  final String? Function(String value)? validator;

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: controller,
        keyboardType: keyboard ?? (lines > 1 ? TextInputType.multiline : null),
        maxLines: lines,
        minLines: 1,
        textCapitalization: keyboard == null ? TextCapitalization.sentences : TextCapitalization.none,
        decoration: InputDecoration(labelText: required ? '$label *' : label, hintText: hint, prefixText: prefix),
        validator: (raw) {
          final value = raw?.trim() ?? '';
          if (required && value.isEmpty) return 'Enter ${label.toLowerCase()}';
          return validator?.call(value);
        },
      );
}

/// Amount in rupees. Accepts "1,25,000".
class AmountField extends StatelessWidget {
  const AmountField(this.controller, {super.key, this.label = 'Amount', this.required = true});
  final TextEditingController controller;
  final String label;
  final bool required;

  static num? parse(String text) {
    final value = num.tryParse(text.replaceAll(',', '').trim());
    return value != null && value.isFinite && value > 0 ? value : null;
  }

  @override
  Widget build(BuildContext context) => AppField(label, controller,
      required: required,
      prefix: '₹ ',
      keyboard: const TextInputType.numberWithOptions(decimal: true),
      validator: (v) => v.isNotEmpty && parse(v) == null ? 'Enter an amount above 0' : null);
}

class ChoiceField<T> extends StatelessWidget {
  const ChoiceField({super.key, required this.label, required this.value, required this.options, required this.onChanged, this.text});
  final String label;
  final T value;
  final List<T> options;
  final String Function(T)? text;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<T>(
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final o in options)
            DropdownMenuItem(value: o, child: Text(text?.call(o) ?? '$o', overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (v) => v is T ? onChanged(v) : null,
      );
}

class DateField extends StatelessWidget {
  const DateField({super.key, required this.label, required this.value, required this.onChanged, this.clearable = false, this.last});
  final String label;
  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  final bool clearable;
  final DateTime? last;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () async {
          final end = last ?? DateTime(2100);
          final start = value ?? today();
          final picked = await showDatePicker(
              context: context, initialDate: start.isAfter(end) ? end : start, firstDate: DateTime(1950), lastDate: end);
          if (picked != null) onChanged(picked);
        },
        child: InputDecorator(
          isEmpty: value == null,
          decoration: InputDecoration(
            labelText: label,
            suffixIcon: clearable && value != null
                ? IconButton(tooltip: 'Clear $label', icon: const Icon(Icons.close), onPressed: () => onChanged(null))
                : const Icon(Icons.calendar_today_outlined, size: 20),
          ),
          child: value == null ? null : Text(day(value!)),
        ),
      );
}

/// Camera / Gallery / File buttons with the picked files listed underneath.
class AttachmentField extends ConsumerWidget {
  const AttachmentField({super.key, required this.files, required this.onChanged, this.limit = maxFilesPerUpload, this.photosOnly = false});
  final List<PickedMedia> files;
  final ValueChanged<List<PickedMedia>> onChanged;
  final int limit;
  final bool photosOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uploader = ref.read(uploaderProvider);
    Future<void> add(Future<List<PickedMedia>> Function() pick) => guard(context, () async {
          final picked = await pick();
          if (picked.isNotEmpty) onChanged([...files, ...picked].take(limit).toList());
        });
    final room = limit - files.length;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final f in files)
        Row(children: [
          Icon(f.isImage ? Icons.image_outlined : Icons.description_outlined, size: 20, color: context.tones.muted),
          const SizedBox(width: 8),
          Expanded(child: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
          Text(fileSize(f.bytes.length), style: context.text.bodySmall),
          IconButton(
              tooltip: 'Remove ${f.name}',
              icon: const Icon(Icons.close, size: 20),
              onPressed: () => onChanged([...files]..remove(f))),
        ]),
      if (room > 0)
        Wrap(spacing: 8, children: [
          ActionChip(
              avatar: const Icon(Icons.photo_camera_outlined, size: 18),
              label: const Text('Camera'),
              onPressed: () => add(uploader.takePhoto)),
          ActionChip(
              avatar: const Icon(Icons.photo_library_outlined, size: 18),
              label: const Text('Gallery'),
              onPressed: () => add(() => uploader.pickPhotos(limit: room))),
          if (!photosOnly)
            ActionChip(
                avatar: const Icon(Icons.attach_file, size: 18),
                label: const Text('File'),
                onPressed: () => add(() => uploader.pickFiles(limit: room))),
        ]),
    ]);
  }
}

/// The rounded box for writing messages and comments.
InputDecoration pillInput(BuildContext context, String hint) {
  final shape = OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none);
  return InputDecoration(
      hintText: hint,
      isDense: true,
      fillColor: context.colors.surface,
      border: shape,
      enabledBorder: shape,
      focusedBorder: shape,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13));
}

/// Numbers with a word under each, spread across a profile.
class StatRow extends StatelessWidget {
  const StatRow(this.stats, {super.key});
  final List<(String, String)> stats;

  @override
  Widget build(BuildContext context) => Row(children: [
        for (final (value, label) in stats)
          Expanded(
            child: MergeSemantics(
              child: Column(children: [
                FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: context.text.titleLarge)),
                FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: context.text.bodySmall?.copyWith(color: context.tones.muted))),
              ]),
            ),
          ),
      ]);
}

/// Sits at the end of a list that has more to load, and asks for it on coming into reach. [loading]
/// shows meanwhile; if the load fails, a way to try again.
class LoadMore extends StatefulWidget {
  const LoadMore({super.key, required this.onLoad, required this.loading});
  final Future<void> Function() onLoad;
  final Widget loading;
  @override
  State<LoadMore> createState() => _LoadMoreState();
}

class _LoadMoreState extends State<LoadMore> {
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void didUpdateWidget(LoadMore old) {
    super.didUpdateWidget(old);
    if (!_failed) _ask();
  }

  void _ask() => WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        try {
          await widget.onLoad();
        } catch (e) {
          debugPrint('Load more failed: $e');
          if (mounted) setState(() => _failed = true);
        }
      });

  @override
  Widget build(BuildContext context) => _failed
      ? Padding(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: OutlinedButton(
                onPressed: () {
                  setState(() => _failed = false);
                  _ask();
                },
                child: const Text("Couldn't load more. Try again")),
          ),
        )
      : widget.loading;
}

/// Vaasal's mark in a circle.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, required this.size, this.label});
  final double size;

  /// Read aloud, where nothing beside it says "Vaasal".
  final String? label;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * .24),
        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
        child: Image.asset('assets/images/vaasal.png', excludeFromSemantics: label == null, semanticLabel: label),
      );
}

/// A page whose [headers] scroll away while [pinned] stays on top, with lists in [body] below it.
class PinnedTabs extends StatelessWidget {
  const PinnedTabs({super.key, this.headers = const [], required this.pinned, required this.pinnedHeight, required this.body});
  final List<Widget> headers;

  /// A sliver that never gets shorter than [pinnedHeight].
  final Widget pinned;
  final double pinnedHeight;
  final Widget body;

  @override
  Widget build(BuildContext context) => NestedScrollView(
        headerSliverBuilder: (context, _) => [
          ...headers,
          SliverOverlapAbsorber(handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context), sliver: pinned),
        ],
        // The absorber lets the body reach under the pinned part; this keeps every list clear of it.
        body: Padding(padding: EdgeInsets.only(top: pinnedHeight), child: body),
      );
}

/// Tabs for [PinnedTabs], 48 high.
class PinnedTabBar extends StatelessWidget {
  const PinnedTabBar(this.labels, {super.key});
  final List<String> labels;
  static const height = 48.0;

  @override
  Widget build(BuildContext context) => SliverAppBar(
        pinned: true,
        primary: false,
        automaticallyImplyLeading: false,
        toolbarHeight: 0,
        bottom: PreferredSize(
            preferredSize: const Size.fromHeight(height), child: TabBar(tabs: [for (final l in labels) Tab(text: l)])),
      );
}

/// Keeps the phone's clock readable over a photo that reaches the top of the screen. Goes in a [Stack].
class ClockShade extends StatelessWidget {
  const ClockShade({super.key});

  @override
  Widget build(BuildContext context) {
    final color = context.colors.surfaceContainerLowest;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: MediaQuery.paddingOf(context).top * 1.5,
      child: IgnorePointer(
        child: DecoratedBox(
            decoration: BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: .75), color.withValues(alpha: 0)]))),
      ),
    );
  }
}
