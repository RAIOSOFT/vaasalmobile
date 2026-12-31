import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format.dart';
import '../../../core/motion.dart';
import '../../../core/recurrence.dart';
import '../../../core/theme.dart';
import '../../../core/uploads.dart';
import '../../../core/widgets.dart';
import '../data/bills.dart';
import '../data/property.dart';
import '../data/property_repository.dart';

const _icons = {
  'Electricity': Icons.bolt_outlined,
  'Water': Icons.water_drop_outlined,
  'Maintenance': Icons.build_outlined,
  'Property Tax': Icons.account_balance_outlined,
  'Gas': Icons.local_fire_department_outlined,
  'Internet': Icons.wifi,
};

class BillsView extends ConsumerStatefulWidget {
  const BillsView(this.place, {super.key});
  final Place place;
  @override
  ConsumerState<BillsView> createState() => _BillsViewState();
}

class _BillsViewState extends ConsumerState<BillsView> {
  bool _paid = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.place.property;
    final canEdit = p.access.canEdit(PropertyModule.bills);
    void add() => FormSheet.show<void>(context, BillForm(widget.place));
    return Scaffold(
      floatingActionButton: canEdit ? FloatingActionButton.extended(heroTag: null, onPressed: add, icon: const Icon(Icons.add), label: const Text('Bill')) : null,
      body: AsyncView(
        value: ref.watch(propertyBillsProvider((ownerUid: p.ownerUid, propertyId: p.id))),
        builder: (all) {
          final here = all.where((b) => widget.place.holds(b.unitId)).toList();
          if (here.isEmpty) {
            return EmptyState(
                icon: Icons.receipt_long_outlined, title: 'No bills yet',
                body: 'Add electricity, water, tax or maintenance bills, and repeat the regular ones.',
                action: canEdit ? 'Add bill' : null, onAction: add);
          }
          final list = here.where((b) => b.isPaid == _paid).toList();
          if (_paid) list.sort((a, b) => (b.paidDate ?? b.dueDate).compareTo(a.paidDate ?? a.dueDate));
          final total = list.fold<num>(0, (s, b) => s + b.amount);
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            itemCount: list.length + 1,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, i) {
              if (i > 0) {
                return Appear(
                    key: ValueKey(list[i - 1].id), index: i, child: BillTile(list[i - 1], canEdit: canEdit, place: widget.place));
              }
              return Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                for (final (label, value) in const [('To pay', false), ('Paid', true)])
                  ChoiceChip(label: Text(label), selected: _paid == value, onSelected: (_) => setState(() => _paid = value)),
                Text('${money(total)} in all', style: context.text.titleSmall),
              ]);
            },
          );
        },
      ),
    );
  }
}

class BillTile extends ConsumerWidget {
  const BillTile(this.bill, {super.key, this.canEdit = true, this.showProperty = false, this.place});
  final Bill bill;
  final bool canEdit;
  final bool showProperty;
  final Place? place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = bill.isPaid ? context.tones.success : bill.isOverdue ? context.tones.danger : context.tones.muted;
    return AppCard(
      padding: const EdgeInsets.all(14),
      onTap: () => showModalBottomSheet<void>(
          useRootNavigator: true, context: context, useSafeArea: true, isScrollControlled: true, builder: (_) => _BillDetails(bill, canEdit: canEdit, place: place)),
      child: Row(children: [
        IconTile(_icons[bill.category] ?? Icons.receipt_outlined, color: bill.isOverdue && !bill.isPaid ? context.tones.danger : null),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(bill.title, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text(
                [
                  bill.isPaid ? 'Paid ${dayFromIso(bill.paidDate)}' : dueLabel(bill.dueDate),
                  if (showProperty) ?bill.propertyTitle,
                  if (!showProperty) ?bill.recurrence?.label,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.bodySmall?.copyWith(color: color)),
          ]),
        ),
        const SizedBox(width: 10),
        Text(money(bill.amount), style: context.text.titleSmall),
      ]),
    );
  }
}

class _BillDetails extends ConsumerWidget {
  const _BillDetails(this.bill, {required this.canEdit, this.place});
  final Bill bill;
  final bool canEdit;
  final Place? place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(billRepositoryProvider);
    Future<void> act(Future<void> Function() action, String done) async {
      if (await guard(context, action, done: done) && context.mounted) Navigator.pop(context);
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: IconTile(_icons[bill.category] ?? Icons.receipt_outlined, size: 60)),
        const SizedBox(height: 12),
        Text(bill.title, style: context.text.titleMedium, textAlign: TextAlign.center),
        Text(money(bill.amount), style: context.text.displaySmall, textAlign: TextAlign.center),
        const SizedBox(height: 10),
        for (final line in [
          bill.category,
          bill.isPaid ? 'Paid ${dayFromIso(bill.paidDate)}' : '${dueLabel(bill.dueDate)} (${dayFromIso(bill.dueDate)})',
          if (bill.recurrence != null) 'Repeats ${bill.recurrence!.label.toLowerCase()}',
          if (bill.consumerNumber != null) 'Consumer no. ${bill.consumerNumber}',
          ?bill.notes,
        ])
          Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(line)),
        if (bill.attachmentUrl != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
                icon: const Icon(Icons.attach_file),
                label: Text(bill.attachmentName ?? 'Open attachment'),
                onPressed: () => guard(context, () => launchUrl(Uri.parse(bill.attachmentUrl!), mode: LaunchMode.inAppBrowserView))),
          ),
        if (canEdit) ...[
          const SizedBox(height: 14),
          bill.isPaid
              ? OutlinedButton(onPressed: () => act(() => repo.markUnpaid(bill), 'Moved back to unpaid'), child: const Text('Mark as unpaid'))
              : FilledButton(onPressed: () => act(() => repo.markPaid(bill), 'Marked as paid'), child: const Text('Mark as paid')),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            TextButton(
                onPressed: () {
                  final navigator = Navigator.of(context);
                  final property = place?.property ?? ref.read(propertyProvider(bill.propertyId ?? '')).value;
                  navigator.pop();
                  FormSheet.show<void>(navigator.context, BillForm(property == null ? null : place ?? Place(property), bill: bill));
                },
                child: const Text('Edit')),
            TextButton(
                onPressed: () async {
                  final sure = await confirm(context,
                      title: 'Delete this bill?',
                      body: bill.data['isSeriesHead'] == true ? 'It also stops repeating.' : '${bill.title}, ${money(bill.amount)}',
                      action: 'Delete');
                  if (sure) await act(() => repo.delete(bill), 'Bill deleted');
                },
                child: Text('Delete', style: TextStyle(color: context.colors.error))),
          ]),
        ],
      ]),
    );
  }
}

class BillForm extends ConsumerStatefulWidget {
  const BillForm(this.place, {super.key, this.bill});
  final Place? place;
  final Bill? bill;
  @override
  ConsumerState<BillForm> createState() => _BillFormState();
}

class _BillFormState extends ConsumerState<BillForm> {
  late final _title = TextEditingController(text: widget.bill?.title);
  late final _amount = TextEditingController(text: widget.bill?.amount.toString());
  late final _consumer = TextEditingController(text: widget.bill?.consumerNumber ?? _savedNumber());
  late final _notes = TextEditingController(text: widget.bill?.notes);
  late String _category = widget.bill?.category ?? 'Electricity';
  late DateTime _due = parseIsoDate(widget.bill?.dueDate) ?? today();
  late Frequency? _repeat = widget.bill?.recurrence?.frequency;
  late DateTime? _until = parseIsoDate(widget.bill?.recurrence?.endDate);
  late bool _paid = widget.bill?.isPaid ?? false;
  List<PickedMedia> _files = const [];

  /// The consumer number kept on the unit or property for this utility.
  String _savedNumber() {
    final key = {'Electricity': 'electricityConsumerNumber', 'Water': 'waterConsumerNumber', 'Gas': 'gasConsumerNumber'}[_category];
    final saved = widget.place?.unit?.data[key] ?? widget.place?.property.data[key];
    return saved is String ? saved : '';
  }

  @override
  void dispose() {
    for (final c in [_title, _amount, _consumer, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_repeat != null && _until != null && _until!.isBefore(_due)) {
      throw const AppError('The repeat end date must be after the due date.');
    }
    final bill = widget.bill, property = widget.place?.property;
    final ownerUid = bill?.ownerUid ?? property!.ownerUid;
    final file = _files.firstOrNull == null
        ? null
        : await ref.read(uploaderProvider).upload('bill-attachments/$ownerUid', _files.first);
    final consumer = _consumer.text.trim(), notes = _notes.text.trim(), title = _title.text.trim();
    final data = <String, dynamic>{
      'title': title.isEmpty ? '$_category bill' : title,
      'category': _category,
      'amount': AmountField.parse(_amount.text),
      'dueDate': isoDate(_due),
      'status': _paid ? 'Paid' : 'Pending',
      'paidDate': _paid ? bill?.paidDate ?? isoDate(today()) : null,
      'consumerNumber': consumerNumberCategories.contains(_category) && consumer.isNotEmpty ? consumer : null,
      'notes': notes.isEmpty ? null : notes,
      'recurrence': _repeat == null ? null : Recurrence.from(_repeat!, _due, until: _until).toMap(),
      if (file != null) ...{'attachmentUrl': file.url, 'attachmentName': file.name, 'attachmentStoragePath': file.path},
    };
    final repo = ref.read(billRepositoryProvider);
    if (bill != null) return repo.update(bill, data);
    await repo.add({
      ...data,
      'userId': ownerUid,
      'propertyId': property!.id,
      'propertyTitle': property.title,
      'unitId': widget.place!.unitId,
    });
    // A bill that is already due may have further ones waiting. Only the owner can query the series.
    if (_repeat != null && property.access.isOwner) await repo.ensureUpcoming(ownerUid);
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: widget.bill == null ? 'Add bill' : 'Edit bill',
        onSave: _save,
        children: [
          ChoiceField(
              label: 'Category',
              value: _category,
              options: {...billCategories, _category}.toList(),
              onChanged: (v) => setState(() {
                    _category = v;
                    if (widget.bill == null) _consumer.text = _savedNumber();
                  })),
          AmountField(_amount),
          AppField('Name', _title, hint: '$_category bill'),
          DateField(label: 'Due date', value: _due, onChanged: (v) => setState(() => _due = v!)),
          if (consumerNumberCategories.contains(_category)) AppField('Consumer number', _consumer, keyboard: TextInputType.text),
          ChoiceField<Frequency?>(
              label: 'Repeat',
              value: _repeat,
              options: const [null, Frequency.weekly, Frequency.monthly],
              text: (f) => switch (f) { null => 'Does not repeat', Frequency.weekly => 'Every week', Frequency.monthly => 'Every month' },
              onChanged: (v) => setState(() => _repeat = v)),
          if (_repeat != null)
            DateField(label: 'Repeat until (optional)', value: _until, clearable: true, onChanged: (v) => setState(() => _until = v)),
          SwitchListTile(
              contentPadding: EdgeInsets.zero, title: const Text('Already paid'), value: _paid, onChanged: (v) => setState(() => _paid = v)),
          AppField('Notes', _notes, lines: 3),
          // Storage rules let only the owner add files to their bills folder.
          if (widget.place?.property.access.isOwner ?? false)
            AttachmentField(files: _files, limit: 1, onChanged: (v) => setState(() => _files = v)),
        ],
      );
}
