import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format.dart';
import '../../../core/motion.dart';
import '../../../core/picture.dart';
import '../../../core/recurrence.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../data/property.dart';
import '../data/property_repository.dart';
import '../data/rent.dart';

/// Rent across every property: what to collect as a landlord, what to pay as a tenant.
class RentScreen extends ConsumerStatefulWidget {
  const RentScreen({super.key});
  @override
  ConsumerState<RentScreen> createState() => _RentScreenState();
}

class _RentScreenState extends ConsumerState<RentScreen> {
  bool? _choice;

  @override
  Widget build(BuildContext context) {
    final owes = ref.watch(rentToPayProvider).value?.isNotEmpty ?? false;
    final collects = ref.watch(rentToCollectProvider).value?.isNotEmpty ?? false;
    final asTenant = _choice ?? (owes && !collects);
    return Scaffold(
      appBar: AppBar(title: const Text('Rent')),
      body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: SegmentedButton(
            segments: const [ButtonSegment(value: false, label: Text('To collect')), ButtonSegment(value: true, label: Text('To pay'))],
            selected: {asTenant},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _choice = v.first),
          ),
        ),
        Expanded(child: RentList(scope: (asTenant: asTenant, propertyId: null, unitId: null))),
      ]),
      floatingActionButton: asTenant ? null : _AskButton(onPressed: () => _pickPlace(context, ref)),
    );
  }
}

/// Lists every let-out property and unit, then opens the rent form for the one picked.
Future<void> _pickPlace(BuildContext context, WidgetRef ref) async {
  final place = await showModalBottomSheet<Place>(
    useRootNavigator: true, context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => Consumer(builder: (context, ref, _) {
      final mine = (ref.watch(propertiesProvider).value ?? const <Property>[]).where((p) => p.access.isOwner && !p.isArchived);
      final places = [
        for (final p in mine) ...[
          if (p.isRentedOut) Place(p),
          for (final u in ref.watch(unitsProvider(p.id)).value ?? const <PropertyUnit>[])
            if (u.isRentedOut) Place(p, u),
        ],
      ];
      return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 0, 8, 16), children: [
        Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: Text('Which rental?', style: context.text.titleLarge)),
        if (places.isEmpty)
          const Padding(
              padding: EdgeInsets.all(12), child: Text('Nothing is rented out yet. Open a property and add its tenant first.')),
        for (final p in places)
          ListTile(title: Text(p.label), subtitle: Text(p.tenant?.name ?? 'No tenant added'), onTap: () => Navigator.pop(context, p)),
      ]);
    }),
  );
  if (place != null && context.mounted) await FormSheet.show<void>(context, RentForm(place));
}

class _AskButton extends StatelessWidget {
  const _AskButton({required this.onPressed});
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) =>
      FloatingActionButton.extended(heroTag: null, onPressed: onPressed, icon: const Icon(Icons.add), label: const Text('Rent'));
}

class PlaceRentView extends StatelessWidget {
  const PlaceRentView(this.place, {super.key});
  final Place place;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: RentList(scope: (asTenant: false, propertyId: place.property.id, unitId: place.unitId)),
        floatingActionButton: _AskButton(onPressed: () => FormSheet.show<void>(context, RentForm(place))),
      );
}

class RentList extends ConsumerWidget {
  const RentList({super.key, required this.scope});
  final RentScope scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = rentHistoryProvider(scope);
    return AsyncView(
      value: ref.watch(provider),
      onRetry: () => ref.invalidate(provider),
      builder: (page) => page.items.isEmpty
          ? EmptyState(
              icon: Icons.payments_outlined,
              title: scope.asTenant ? 'No rent to pay' : 'No rent recorded',
              body: scope.asTenant
                  ? 'When your landlord asks for rent on Vaasal, it appears here.'
                  : 'Ask a tenant for rent, or record rent you have already received.')
          : RefreshIndicator(
              onRefresh: () => ref.refresh(provider.future),
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                itemCount: page.items.length + (page.hasMore ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) => i == page.items.length
                    ? OutlinedButton(
                        onPressed: () => guard(context, ref.read(provider.notifier).loadMore), child: const Text('Show older'))
                    : Appear(
                        key: ValueKey(page.items[i].id), index: i, child: RentTile(page.items[i], asTenant: scope.asTenant)),
              ),
            ),
    );
  }
}

Color rentColor(BuildContext context, RentStatus s) => switch (s) {
      RentStatus.received => context.tones.success,
      RentStatus.paid => context.colors.primary,
      RentStatus.requested => context.tones.warning,
      RentStatus.notReceived || RentStatus.declined => context.tones.danger,
      RentStatus.cancelled => context.tones.muted,
    };

class RentTile extends ConsumerWidget {
  const RentTile(this.request, {super.key, required this.asTenant});
  final RentRequest request;
  final bool asTenant;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = request, repo = ref.read(rentRepositoryProvider);
    Future<void> pay(String title, Future<void> Function(PaymentDetails) save) =>
        FormSheet.show<void>(context, PaymentForm(title: title, onSave: save));
    Future<void> ask(String title, String body, String action, Future<void> Function() run) async {
      if (await confirm(context, title: title, body: body, action: action) && context.mounted) await guard(context, run);
    }

    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(spacing: 12, children: [
          Avatar('', asTenant ? r.requesterName : r.payerName, radius: 21),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              Text(r.title, style: context.text.titleSmall),
              Text('${asTenant ? r.requesterName : r.payerName} · ${r.place}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
            ]),
          ),
          Text(money(r.amount), style: context.text.titleMedium),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Pill(r.status.label, color: rentColor(context, r.status)),
          if (r.unpaid) Text(dueLabel(r.dueDate), style: context.text.bodySmall),
          if (r.repeats) Text(r.recurrence!.label, style: context.text.bodySmall),
          if (r.data['paymentMode'] case final String mode)
            Text('$mode, ${dayFromIso(r.data['paidDate'] as String?)}', style: context.text.bodySmall),
        ]),
        Wrap(children: [
          if (asTenant && r.unpaid) ...[
            TextButton(onPressed: () => pay('I have paid', (p) => repo.markPaid(r, p)), child: const Text('I have paid')),
            TextButton(
                onPressed: () => ask('Decline this request?', '${r.requesterName} will see that you declined it.', 'Decline',
                    () => repo.decline(r, null)),
                child: const Text('Decline')),
          ],
          if (!asTenant && r.status == RentStatus.paid) ...[
            TextButton(
                onPressed: () => guard(context, () => repo.confirmReceived(r), done: 'Rent confirmed'), child: const Text('Received')),
            TextButton(
                onPressed: () => ask('Not received?', '${r.payerName} will be asked to check the payment.', 'Not received',
                    () => repo.markNotReceived(r, null)),
                child: const Text('Not received')),
          ],
          if (!asTenant && r.unpaid) ...[
            TextButton(
                onPressed: () => pay('Record rent received', (p) => repo.recordReceived(r, p)), child: const Text('Mark received')),
            TextButton(
                onPressed: () => ask('Cancel this request?', r.repeats ? 'It also stops repeating.' : r.title, 'Cancel request',
                    () => repo.cancel(r)),
                child: const Text('Cancel')),
          ],
          if (!asTenant && r.repeats)
            TextButton(
                onPressed: () => guard(context, () => repo.stopRepeating(r), done: 'It will not repeat again'),
                child: const Text('Stop repeating')),
          if (r.history.isNotEmpty) TextButton(onPressed: () => _history(context), child: const Text('History')),
        ]),
      ]),
    );
  }

  void _history(BuildContext context) => showModalBottomSheet<void>(
        useRootNavigator: true, context: context,
        useSafeArea: true,
        builder: (context) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
          Text(request.title, style: context.text.titleLarge),
          const SizedBox(height: 8),
          for (final h in request.history)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${h['byName'] ?? ''}: ${RentStatus.parse(h['action']).label}'),
              subtitle: Text([
                day(DateTime.fromMillisecondsSinceEpoch((h['at'] as num? ?? 0).toInt())),
                ?h['paymentMode'] as String?,
                ?h['paymentRef'] as String?,
                ?h['note'] as String?,
              ].join(' · ')),
            ),
        ]),
      );
}

class RentForm extends ConsumerStatefulWidget {
  const RentForm(this.place, {super.key});
  final Place place;
  @override
  ConsumerState<RentForm> createState() => _RentFormState();
}

class _RentFormState extends ConsumerState<RentForm> {
  late final _amount = TextEditingController(text: widget.place.tenant?.rentAmount?.toString());
  final _note = TextEditingController();
  DateTime _due = today();
  Frequency? _repeat = Frequency.monthly;
  late DateTime? _until = parseIsoDate(widget.place.tenant?.leaseEnd);
  bool _received = false;
  String _mode = rentPaymentModes.first;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final me = ref.read(appUserProvider).value!, repo = ref.read(rentRepositoryProvider);
    if (widget.place.tenant == null) throw const AppError('Add the tenant to this property first.');
    if (!_received && _repeat != null && _until != null && _until!.isBefore(_due)) {
      throw const AppError('The repeat end date must be after the due date.');
    }
    final note = _note.text.trim().isEmpty ? null : _note.text.trim();
    final request = await repo.create(me, widget.place,
        amount: AmountField.parse(_amount.text)!, due: _due, repeat: _received ? null : _repeat, until: _until, note: note);
    if (_received) {
      await repo.recordReceived(request, PaymentDetails(date: today(), mode: _mode, note: note));
    } else if (_repeat != null) {
      await repo.ensureUpcoming(me.uid);
    }
    ref.invalidate(rentHistoryProvider);
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: _received ? 'Record rent received' : 'Ask for rent',
        saveLabel: _received ? 'Record rent' : 'Send request',
        onSave: _save,
        children: [
          Text('${widget.place.tenant?.name ?? 'No tenant'} · ${widget.place.label}'),
          AmountField(_amount),
          DateField(label: _received ? 'Rent month' : 'Due date', value: _due, onChanged: (v) => setState(() => _due = v!)),
          SwitchListTile(
              contentPadding: EdgeInsets.zero, title: const Text('Already received'), value: _received,
              onChanged: (v) => setState(() => _received = v)),
          if (_received)
            ChoiceField(label: 'Paid by', value: _mode, options: rentPaymentModes, onChanged: (v) => _mode = v)
          else ...[
            ChoiceField<Frequency?>(
                label: 'Repeat',
                value: _repeat,
                options: const [null, Frequency.weekly, Frequency.monthly],
                text: (f) => switch (f) { null => 'Does not repeat', Frequency.weekly => 'Every week', Frequency.monthly => 'Every month' },
                onChanged: (v) => setState(() => _repeat = v)),
            if (_repeat != null)
              DateField(label: 'Repeat until (optional)', value: _until, clearable: true, onChanged: (v) => setState(() => _until = v)),
          ],
          AppField('Note', _note, lines: 2),
        ],
      );
}

class PaymentForm extends StatefulWidget {
  const PaymentForm({super.key, required this.title, required this.onSave});
  final String title;
  final Future<void> Function(PaymentDetails) onSave;
  @override
  State<PaymentForm> createState() => _PaymentFormState();
}

class _PaymentFormState extends State<PaymentForm> {
  final _reference = TextEditingController(), _note = TextEditingController();
  DateTime _date = today();
  String _mode = rentPaymentModes.first;

  @override
  void dispose() {
    _reference.dispose();
    _note.dispose();
    super.dispose();
  }

  static String? _text(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  @override
  Widget build(BuildContext context) => FormSheet(
        title: widget.title,
        onSave: () => widget.onSave(PaymentDetails(date: _date, mode: _mode, reference: _text(_reference), note: _text(_note))),
        children: [
          DateField(label: 'Paid on', value: _date, last: today(), onChanged: (v) => setState(() => _date = v!)),
          ChoiceField(label: 'Paid by', value: _mode, options: rentPaymentModes, onChanged: (v) => _mode = v),
          AppField('Reference', _reference, keyboard: TextInputType.text, hint: 'UPI or bank reference'),
          AppField('Note', _note, lines: 2),
        ],
      );
}
