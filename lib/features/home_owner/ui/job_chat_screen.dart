import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format.dart';
import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../../core/uploads.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../../chats/chat_widgets.dart';
import '../../home/data/job_stories.dart';
import '../data/bills.dart';
import '../data/jobs.dart';
import '../data/property.dart';
import '../data/property_repository.dart';
import '../data/rent.dart' show rentPaymentModes;
import 'jobs_view.dart';

class JobChatScreen extends ConsumerStatefulWidget {
  const JobChatScreen({super.key, required this.id});
  final String id;
  @override
  ConsumerState<JobChatScreen> createState() => _JobChatScreenState();
}

class _JobChatScreenState extends ConsumerState<JobChatScreen> {
  final _text = TextEditingController();
  int _limit = jobPageSize;
  bool _sending = false;
  List<JobEntry> _shown = const [];

  @override
  void initState() {
    super.initState();
    // Its story on Home turns grey, now and for whatever arrives while this is open.
    ref.listenManual(jobProvider(widget.id), fireImmediately: true, (_, next) {
      if (next.value case final job?) Future.microtask(() => mounted ? ref.read(seenJobsProvider.notifier).see(job) : null);
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    final author = ref.read(appUserProvider).value!;
    _text.clear();
    final sent = await guard(context, () => ref.read(jobRepositoryProvider).addEntry(author, widget.id, {'type': 'text', 'text': text}));
    if (!sent && mounted && _text.text.isEmpty) _text.text = text;
  }

  Future<void> _attach(Future<List<PickedMedia>> Function(Uploader) pick) async {
    final uploader = ref.read(uploaderProvider), author = ref.read(appUserProvider).value!;
    await guard(context, () async {
      final files = await pick(uploader);
      if (files.isEmpty) return;
      setState(() => _sending = true);
      for (final (i, f) in files.indexed) {
        final type = f.isImage ? 'photo' : f.isVideo ? 'video' : 'file';
        final stored = await uploader.upload('job-${type}s/${author.uid}/${widget.id}', f, index: i);
        await ref.read(jobRepositoryProvider).addEntry(author, widget.id, {'type': type, 'attachment': stored.toAttachment()});
      }
    });
    if (mounted) setState(() => _sending = false);
  }

  void _addMenu(Job job) => showModalBottomSheet<void>(
        useRootNavigator: true, context: context,
        useSafeArea: true,
        builder: (sheet) {
          Widget item(IconData icon, String label, VoidCallback onTap) => ListTile(
              leading: Icon(icon),
              title: Text(label),
              onTap: () {
                Navigator.pop(sheet);
                onTap();
              });
          void form(String type) => FormSheet.show<void>(context, EntryForm(job, type));
          return ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 12), children: [
            if (job.kind == JobKind.job) ...[
              item(Icons.inventory_2_outlined, 'Material', () => form('material')),
              item(Icons.payments_outlined, 'Payment made', () => form('payment')),
            ],
            if (job.kind != JobKind.income) item(Icons.receipt_long_outlined, 'Expense, also saved as a bill', () => form('expense')),
            item(Icons.south_west, 'Money received', () => form('income')),
            item(Icons.photo_camera_outlined, 'Take photo', () => _attach((u) => u.takePhoto())),
            item(Icons.photo_library_outlined, 'Photos', () => _attach((u) => u.pickPhotos())),
            item(Icons.attach_file, 'File', () => _attach((u) => u.pickFiles())),
          ]);
        },
      );

  @override
  Widget build(BuildContext context) {
    final jobValue = ref.watch(jobProvider(widget.id));
    final job = jobValue.value;
    if (job == null) {
      return Scaffold(
        appBar: AppBar(),
        body: AsyncView(
            value: jobValue,
            builder: (_) => const EmptyState(icon: Icons.handyman_outlined, title: 'Job not found', body: 'It may have been deleted.')),
      );
    }
    final uid = ref.watch(uidProvider);
    final access = job.ownerUid == uid ? Access.owner : ref.watch(propertyProvider(job.propertyId)).value?.access ?? const Access();
    final canEdit = access.canEdit(PropertyModule.jobs);
    final entries = ref.watch(jobEntriesProvider((jobId: job.id, limit: _limit)));
    // Growing the page opens a new listener; keep showing the old one until it answers.
    if (entries.value case final fresh?) _shown = fresh;
    final repo = ref.read(jobRepositoryProvider);
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(job.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleMedium),
          Text([?job.propertyTitle, job.status].join(' · '), style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
        ]),
        actions: [
          if (canEdit)
            PopupMenuButton<String>(
              tooltip: 'Job options',
              onSelected: (v) => guard(context, () => repo.update(job.id, switch (v) {
                    'archive' => {'isArchived': !job.isArchived, if (!job.isArchived) 'archivedAt': nowMs()},
                    _ => {'status': v},
                  })),
              itemBuilder: (_) => [
                for (final s in jobStatuses) CheckedPopupMenuItem(value: s, checked: job.status == s, child: Text(s)),
                const PopupMenuDivider(),
                PopupMenuItem(value: 'archive', child: Text(job.isArchived ? 'Restore' : 'Archive')),
              ],
            ),
        ],
      ),
      body: Column(children: [
        if (jobTotals(job).isNotEmpty)
          Container(
              width: double.infinity,
              color: context.colors.primary.withValues(alpha: .1),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(jobTotals(job), style: context.text.titleSmall)),
        Expanded(
          child: _shown.isEmpty
              ? AsyncView(
                  value: entries,
                  builder: (_) => EmptyState(
                      icon: Icons.chat_bubble_outline, title: 'Nothing logged yet',
                      body: canEdit ? 'Write a note, or add a material, payment or photo.' : 'Entries from the owner appear here.'))
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.all(16),
                  itemCount: _shown.length + (_shown.length >= _limit ? 1 : 0),
                  itemBuilder: (_, i) => i == _shown.length
                      ? TextButton(onPressed: () => setState(() => _limit += jobPageSize), child: const Text('Show older'))
                      : _EntryBubble(_shown[i], mine: _shown[i].authorUid == uid,
                          onDelete: canEdit || _shown[i].authorUid == uid ? () => _delete(repo, _shown[i]) : null),
                ),
        ),
        if (_sending) const LinearProgressIndicator(),
        if (canEdit)
          MessageBar(
              controller: _text,
              onSend: _send,
              hint: 'Write a note',
              leading: IconButton(
                  tooltip: 'Add to job',
                  icon: Icon(Icons.add_circle, size: 30, color: context.colors.primary),
                  onPressed: _sending ? null : () => _addMenu(job))),
      ]),
    );
  }

  Future<void> _delete(JobRepository repo, JobEntry entry) async {
    final linked = entry.details['billId'] != null;
    final sure = await confirm(context,
        title: 'Delete this entry?',
        body: linked ? 'The totals are updated. The bill it created stays in Bills.' : 'The totals are updated.',
        action: 'Delete');
    if (sure && mounted) await guard(context, () => repo.deleteEntry(widget.id, entry));
  }
}

class _EntryBubble extends StatelessWidget {
  const _EntryBubble(this.entry, {required this.mine, this.onDelete});
  final JobEntry entry;
  final bool mine;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final d = entry.details;
    final amount = (d['cost'] ?? d['amount']) as num?;
    final heading = switch (entry.type) {
      'material' => '${d['name']}',
      'payment' => d['direction'] == 'received' ? 'Payment received' : 'Payment${d['paidTo'] == null ? '' : ' to ${d['paidTo']}'}',
      'expense' => '${d['title']}',
      'income' => 'Received${d['source'] == null ? '' : ' from ${d['source']}'}',
      _ => null,
    };
    final sub = [d['quantity'], d['category'], d['method'], if (d['date'] != null) dayFromIso(d['date'] as String), d['note'], d['notes']]
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .join(' · ');
    return ChatBubble(
      mine: mine,
      time: clock(entry.createdAt),
      sentAt: entry.createdAt,
      onLongPress: onDelete,
      children: [
        if (!mine && entry.authorName.isNotEmpty)
          Text(entry.authorName, style: context.text.labelMedium?.copyWith(color: context.colors.primary)),
        if (heading != null)
          Builder(
            builder: (context) => Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(child: Text(heading, style: context.text.titleSmall)),
              if (amount != null) ...[const SizedBox(width: 12), Text(money(amount), style: context.text.titleSmall)],
            ]),
          ),
        if (sub.isNotEmpty) Builder(builder: (context) => Text(sub, style: context.text.bodySmall)),
        if (entry.text.isNotEmpty) Text(entry.text),
        for (final a in entry.attachments) _Attachment(a),
      ],
    );
  }
}

class _Attachment extends StatelessWidget {
  const _Attachment(this.file);
  final Map<String, dynamic> file;

  @override
  Widget build(BuildContext context) {
    final url = file['url'] as String? ?? '', name = file['name'] as String? ?? 'File';
    final image = '${file['type']}'.startsWith('image');
    void open() => guard(context, () => launchUrl(Uri.parse(url), mode: LaunchMode.inAppBrowserView));
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: image
          ? Semantics(
              button: true,
              label: 'Open photo $name',
              child: InkWell(
                onTap: open,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: CachedNetworkImage(
                      imageUrl: url, height: 180, width: 240, fit: BoxFit.cover, memCacheWidth: 720,
                      placeholder: (_, _) => const SizedBox(height: 180, width: 240),
                      errorWidget: (_, _, _) => const SizedBox(height: 60, width: 240, child: Center(child: Text("Photo couldn't load")))),
                ),
              ),
            )
          : TextButton.icon(onPressed: open, icon: const Icon(Icons.description_outlined), label: Text(name, overflow: TextOverflow.ellipsis)),
    );
  }
}

class EntryForm extends ConsumerStatefulWidget {
  const EntryForm(this.job, this.type, {super.key});
  final Job job;

  /// material, payment, expense or income.
  final String type;
  @override
  ConsumerState<EntryForm> createState() => _EntryFormState();
}

class _EntryFormState extends ConsumerState<EntryForm> {
  final _name = TextEditingController(), _amount = TextEditingController(), _quantity = TextEditingController(), _note = TextEditingController();
  late String _category = widget.type == 'income' ? incomeCategories.first : 'Maintenance';
  String _method = rentPaymentModes.first;
  DateTime _date = today();
  bool _paid = true;
  List<PickedMedia> _files = const [];

  @override
  void dispose() {
    for (final c in [_name, _amount, _quantity, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final author = ref.read(appUserProvider).value!, repo = ref.read(jobRepositoryProvider), job = widget.job;
    final stored = await ref.read(uploaderProvider).uploadAll('job-${widget.type}-attachments/${author.uid}/${job.id}', _files);
    final files = [for (final f in stored) f.toAttachment()];
    final name = _name.text.trim(), note = _note.text.trim().isEmpty ? null : _note.text.trim();
    final amount = AmountField.parse(_amount.text), date = isoDate(_date);
    if (widget.type == 'expense') {
      return repo.addExpense(author, job,
          title: name, category: _category, amount: amount!, date: _date, paid: _paid, notes: note, attachments: files);
    }
    await repo.addEntry(author, job.id, {
      'type': widget.type,
      widget.type: switch (widget.type) {
        'material' => {'name': name, 'quantity': _quantity.text.trim().isEmpty ? null : _quantity.text.trim(), 'cost': amount, 'date': date},
        'payment' => {'amount': amount, 'paidTo': name.isEmpty ? null : name, 'method': _method, 'note': note, 'date': date},
        _ => {'amount': amount, 'source': name.isEmpty ? null : name, 'category': _category, 'method': _method, 'note': note, 'date': date},
      },
      if (files.isNotEmpty) ...{'attachment': files.first, 'attachments': files},
    });
  }

  @override
  Widget build(BuildContext context) {
    final type = widget.type;
    return FormSheet(
      title: switch (type) { 'material' => 'Add material', 'payment' => 'Add payment', 'expense' => 'Add expense', _ => 'Add money received' },
      onSave: _save,
      children: [
        AppField(switch (type) { 'material' => 'Material', 'payment' => 'Paid to', 'expense' => 'Expense', _ => 'Received from' }, _name,
            required: type == 'material' || type == 'expense'),
        AmountField(_amount, label: type == 'material' ? 'Cost' : 'Amount', required: type != 'material'),
        if (type == 'material') AppField('Quantity', _quantity, hint: '10 bags'),
        if (type == 'expense' || type == 'income')
          ChoiceField(label: 'Category', value: _category, options: type == 'income' ? incomeCategories : billCategories, onChanged: (v) => _category = v),
        if (type == 'payment' || type == 'income')
          ChoiceField(label: 'Paid by', value: _method, options: rentPaymentModes, onChanged: (v) => _method = v),
        DateField(label: 'Date', value: _date, onChanged: (v) => setState(() => _date = v!)),
        if (type == 'expense')
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Paid'), value: _paid, onChanged: (v) => setState(() => _paid = v)),
        if (type != 'material') AppField('Note', _note, lines: 2),
        AttachmentField(files: _files, onChanged: (v) => setState(() => _files = v)),
      ],
    );
  }
}
