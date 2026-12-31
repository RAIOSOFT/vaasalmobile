import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/format.dart';
import '../../../core/picture.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../data/plan_api.dart';
import '../data/plan.dart';
import '../data/plan_repository.dart';
import '../data/sharing.dart';
import 'sharing_widgets.dart';

int priceOf(WidgetRef ref, AiJob job) => (ref.watch(pricesProvider).value ?? const {})[job] ?? job.fallback;

/// Whether [job] may go ahead: there are enough tokens and, with [ask], the person agrees to spend them.
/// Work on a shared plan is paid from its [group].
Future<bool> canSpend(BuildContext context, WidgetRef ref, AiJob job, {String? ask, PlanGroup? group}) async {
  final price = (ref.read(pricesProvider).value ?? const {})[job] ?? job.fallback;
  num balance = ref.read(appUserProvider).value?.tokens ?? 0;
  if (group != null) {
    if (!await guard(context, () async => balance = await ref.read(sharingRepositoryProvider).balance(group))) return false;
    if (!context.mounted) return false;
  }
  if (balance >= price) {
    return ask == null ||
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(ask),
                content: Text(group == null
                    ? 'This uses $price tokens. You have ${grouped(balance)}.'
                    : 'This uses $price group tokens. The group has ${grouped(balance)}.'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                  TextButton(onPressed: () => Navigator.pop(context, true), child: Text('Use $price tokens')),
                ],
              ),
            ) ==
            true;
  }
  if (group != null) {
    await groupNeedsTokens(context, ref, group, price: price, balance: balance);
    return false;
  }
  final look = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Not enough tokens'),
      content: Text('This needs $price tokens. You have ${grouped(balance)}.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('See my tokens')),
      ],
    ),
  );
  if (look == true && context.mounted) await context.push('/wallet');
  return false;
}

class TokenBalance extends ConsumerWidget {
  const TokenBalance({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = ref.watch(appUserProvider.select((u) => u.value?.tokens)) ?? 0;
    return TextButton.icon(
      onPressed: () => context.push('/wallet'),
      icon: const Icon(Icons.toll_outlined, size: 20),
      label: Text(grouped(tokens), semanticsLabel: '${grouped(tokens)} tokens'),
    );
  }
}

class WorkingPanel extends StatelessWidget {
  const WorkingPanel(this.title, {super.key});
  final String title;
  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 56),
          child: Column(children: [
            const SizedBox.square(dimension: 32, child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(height: 20),
            Text(title, style: context.text.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text("This can take a couple of minutes. You can use the rest of the app; it will be here when it's ready.",
                style: context.text.bodyMedium?.copyWith(color: context.tones.muted), textAlign: TextAlign.center),
          ]),
        ),
      );
}

class ErrorPanel extends StatelessWidget {
  const ErrorPanel(this.message, {super.key, required this.onRetry, required this.onClose});
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onClose;
  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: AppCard(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(right: 8), child: Text(message)),
            Wrap(children: [
              TextButton(onPressed: onRetry, child: const Text('Try again')),
              TextButton(onPressed: onClose, child: const Text('Close')),
            ]),
          ]),
        ),
      );
}

/// Name and value lines, stacking when the text is large.
class DetailTable extends StatelessWidget {
  const DetailTable(this.rows, {super.key});
  final List<(String, String)> rows;
  @override
  Widget build(BuildContext context) => AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Column(children: [
          for (final (name, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Text(name, style: TextStyle(color: context.tones.muted))),
                const SizedBox(width: 12),
                Expanded(child: Text(value)),
              ]),
            ),
        ]),
      );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
      child: Semantics(header: true, child: Text(text, style: context.text.titleMedium)));
}

/// A result screen's list. Goes back to the top when what it shows changes.
class ResultList extends StatefulWidget {
  const ResultList({super.key, required this.showing, required this.children});
  final Object showing;
  final List<Widget> children;
  @override
  State<ResultList> createState() => _ResultListState();
}

class _ResultListState extends State<ResultList> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(ResultList old) {
    super.didUpdateWidget(old);
    if (old.showing != widget.showing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: widget.children);
}

/// Chips for moving between results of this session.
class ResultPicker extends StatelessWidget {
  const ResultPicker({super.key, required this.labels, required this.index, required this.onSelect});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onSelect;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          for (final (i, label) in labels.indexed)
            Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(label: Text(label), selected: i == index, onSelected: (_) => onSelect(i))),
        ]),
      );
}

class SaveNameSheet extends StatefulWidget {
  const SaveNameSheet({super.key, required this.name, required this.onSave});
  final String name;
  final Future<void> Function(String name) onSave;
  @override
  State<SaveNameSheet> createState() => _SaveNameSheetState();
}

class _SaveNameSheetState extends State<SaveNameSheet> {
  late final _name = TextEditingController(text: widget.name);
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
      title: 'Save to your plans',
      onSave: () => widget.onSave(_name.text.trim()),
      children: [AppField('Name', _name, required: true)]);
}

/// Hands the picture to the phone's share sheet, where it can also be saved to Photos.
Future<void> sharePicture(BuildContext context, WidgetRef ref, String url, String title) => guard(context, () async {
      final box = context.findRenderObject() as RenderBox?;
      final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
      final bytes = await ref.read(planApiProvider).picture(url);
      final png = bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50;
      final name = title.replaceAll(RegExp(r'[^\w]+'), '-');
      final file = File('${(await getTemporaryDirectory()).path}/$name.${png ? 'png' : 'jpg'}');
      await file.writeAsBytes(bytes);
      await SharePlus.instance.share(
          ShareParams(files: [XFile(file.path, mimeType: png ? 'image/png' : 'image/jpeg')], title: title, sharePositionOrigin: origin));
    });

/// How much of the web's pin frame a picture covers. The frame is 3 wide by 2 high, with the picture centred inside it.
Size _shareOfFrame(Size picture) {
  if (picture.isEmpty) return const Size(1, 1);
  final wide = picture.aspectRatio / 1.5;
  return wide < 1 ? Size(wide, 1) : Size(1, 1 / wide);
}

/// Turns a place on the picture into a place in the web's pin frame, so a pin shows in the same spot in both apps.
Offset pinToFrame(Offset place, Size picture) {
  final share = _shareOfFrame(picture);
  return Offset(.5 + (place.dx - .5) * share.width, .5 + (place.dy - .5) * share.height);
}

/// The other way round. A pin the web let someone drop beside the picture moves to its nearest edge.
Offset pinFromFrame(Offset pin, Size picture) {
  final share = _shareOfFrame(picture);
  return Offset((.5 + (pin.dx - .5) / share.width).clamp(0.0, 1.0), (.5 + (pin.dy - .5) / share.height).clamp(0.0, 1.0));
}

/// A plan that reports where it is tapped, with numbered dots on it.
class MarkedPlan extends StatelessWidget {
  const MarkedPlan(this.url, {super.key, required this.marks, this.onTap, this.framed = false});
  final String url;

  /// Whether [marks] are places in the web's pin frame instead of on the picture.
  final bool framed;
  final List<Offset> marks;
  final void Function(TapUpDetails tap, Size size)? onTap;

  @override
  Widget build(BuildContext context) => Builder(
        // The stack is exactly as big as the picture, so a tap is a share of the picture's width and height.
        builder: (_) => Stack(fit: StackFit.passthrough, children: [
          Builder(
              builder: (picture) => GestureDetector(
                  onTapUp: onTap == null ? null : (tap) => onTap!(tap, (picture.findRenderObject()! as RenderBox).size),
                  child: AppPicture(url, label: onTap == null ? 'The plan' : 'The plan. Tap a room to mark it.'))),
          for (final (i, m) in marks.indexed)
            Positioned.fill(
              child: IgnorePointer(
                child: LayoutBuilder(builder: (_, box) {
                  final at = framed ? pinFromFrame(m, box.biggest) : m;
                  return Align(
                      alignment: Alignment(at.dx * 2 - 1, at.dy * 2 - 1),
                      child: SizedBox.shrink(child: OverflowBox(maxWidth: 26, maxHeight: 26, child: MarkDot(i + 1))));
                }),
              ),
            ),
        ]),
      );
}

class MarkDot extends StatelessWidget {
  const MarkDot(this.number, {super.key});
  final int number;
  @override
  Widget build(BuildContext context) => Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: Brand.error, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
        child: Text('$number',
            textScaler: TextScaler.noScaling, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700, height: 1)),
      );
}
