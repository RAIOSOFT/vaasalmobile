import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/format.dart';
import '../../../core/motion.dart';
import '../../../core/theme.dart';
import '../../../core/uploads.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../data/documents.dart';
import '../data/property.dart';

class DocumentsView extends StatelessWidget {
  const DocumentsView(this.place, {super.key});
  final Place place;
  @override
  Widget build(BuildContext context) => _DocumentList(place, warranties: false);
}

class WarrantiesView extends StatelessWidget {
  const WarrantiesView(this.place, {super.key});
  final Place place;
  @override
  Widget build(BuildContext context) => _DocumentList(place, warranties: true);
}

class _DocumentList extends ConsumerWidget {
  const _DocumentList(this.place, {required this.warranties});
  final Place place;
  final bool warranties;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = place.property;
    // Files are encrypted into the owner's private folder, so only the owner can add them.
    final canAdd = p.access.isOwner;
    void add() => FormSheet.show<void>(context, _DocumentForm(place, warranty: warranties));
    return Scaffold(
      floatingActionButton: canAdd
          ? FloatingActionButton.extended(heroTag: null, onPressed: add, icon: const Icon(Icons.add), label: Text(warranties ? 'Warranty' : 'Document'))
          : null,
      body: AsyncView(
        value: ref.watch(propertyDocumentsProvider((ownerUid: p.ownerUid, propertyId: p.id))),
        builder: (all) {
          final list = all.where((d) => d.isWarranty == warranties && place.holds(d.unitId)).toList();
          if (warranties) list.sort((a, b) => (a.expiryDate ?? '9').compareTo(b.expiryDate ?? '9'));
          if (list.isEmpty) {
            return EmptyState(
                icon: warranties ? Icons.verified_user_outlined : Icons.folder_outlined,
                title: warranties ? 'No warranties yet' : 'No documents yet',
                body: warranties
                    ? 'Save warranty cards and AMC dates for appliances and fittings.'
                    : 'Deeds, agreements and receipts are encrypted before they leave your phone.',
                action: canAdd ? (warranties ? 'Add warranty' : 'Add document') : null,
                onAction: add);
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            itemCount: list.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, i) => Appear(key: ValueKey(list[i].id), index: i, child: _DocumentTile(list[i], canDelete: canAdd)),
          );
        },
      ),
    );
  }
}

class _DocumentTile extends ConsumerWidget {
  const _DocumentTile(this.document, {required this.canDelete});
  final UserDocument document;
  final bool canDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = document;
    final end = parseIsoDate(d.expiryDate);
    final expired = end != null && end.isBefore(today());
    final soon = end != null && !expired && end.difference(today()).inDays <= 30;
    final info = d.isWarranty
        ? [[d.brand, d.modelNumber].whereType<String>().join(' '), if (d.amcEnd != null) 'AMC until ${dayFromIso(d.amcEnd)}']
        : [d.documentType, if (d.size > 0) fileSize(d.size), day(DateTime.fromMillisecondsSinceEpoch(d.uploadedAt))];
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
      onTap: d.files.isEmpty ? null : () => _open(context, ref),
      child: Row(children: [
        IconTile(d.isWarranty ? Icons.verified_user_outlined : Icons.description_outlined),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.title, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(info.where((s) => s.isNotEmpty).join(' · '), style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
            if (end != null) ...[
              const SizedBox(height: 6),
              Pill(expired ? 'Expired ${day(end)}' : 'Valid until ${day(end)}',
                  color: expired ? context.tones.danger : soon ? context.tones.warning : context.tones.success),
            ],
          ]),
        ),
        if (canDelete)
          IconButton(
            tooltip: 'Delete ${d.title}',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final sure = await confirm(context, title: 'Delete ${d.title}?', body: 'You will no longer see it here.', action: 'Delete');
              if (sure && context.mounted) await guard(context, () => ref.read(documentRepositoryProvider).delete(d), done: 'Deleted');
            },
          ),
      ]),
    );
  }

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    final files = document.files;
    final file = files.length == 1
        ? files.first
        : await showModalBottomSheet<Map<String, dynamic>>(
            useRootNavigator: true, context: context,
            useSafeArea: true,
            builder: (context) => ListView(shrinkWrap: true, children: [
              for (final f in files) ListTile(title: Text(f['name'] as String? ?? 'File'), onTap: () => Navigator.pop(context, f)),
            ]),
          );
    if (file == null || !context.mounted) return;
    toast(context, 'Opening ${file['name']}');
    await guard(context, () async {
      final bytes = await ref.read(documentRepositoryProvider).open(document, file);
      if (context.mounted) await _show(context, file['name'] as String? ?? 'document', bytes);
    });
  }

  Future<void> _show(BuildContext context, String name, Uint8List bytes) async {
    if (mimeOf(name).startsWith('image/')) {
      await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => Scaffold(
            appBar: AppBar(title: Text(name)),
            body: InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(bytes, semanticLabel: name)))),
      ));
      return;
    }
    // Other apps need a real file. It is decrypted into the app's private cache and removed afterwards.
    final folder = await (await getTemporaryDirectory()).createTemp('open-');
    final file = File('${folder.path}/${name.replaceAll(RegExp(r'[/\\]'), '_')}');
    try {
      await file.writeAsBytes(bytes, flush: true);
      final result = await OpenFilex.open(file.path);
      if (result.type != ResultType.done) throw const AppError('No app on this phone can open this file.');
      await Future<void>.delayed(const Duration(minutes: 2));
    } finally {
      folder.delete(recursive: true).ignore();
    }
  }
}

class _DocumentForm extends ConsumerStatefulWidget {
  const _DocumentForm(this.place, {required this.warranty});
  final Place place;
  final bool warranty;
  @override
  ConsumerState<_DocumentForm> createState() => _DocumentFormState();
}

class _DocumentFormState extends ConsumerState<_DocumentForm> {
  final _title = TextEditingController(), _brand = TextEditingController(), _model = TextEditingController();
  final _provider = TextEditingController(), _contact = TextEditingController(), _notes = TextEditingController();
  String _type = documentTypes.first;
  DateTime? _issued, _expires, _amcEnd;
  List<PickedMedia> _files = const [];

  @override
  void dispose() {
    for (final c in [_title, _brand, _model, _provider, _contact, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!widget.warranty && _files.isEmpty) throw const AppError('Add a photo or file.');
    String? text(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    String? date(DateTime? d) => d == null ? null : isoDate(d);
    await ref.read(documentRepositoryProvider).add(
          ref.read(appUserProvider).value!,
          _files,
          title: _title.text.trim(),
          type: widget.warranty ? 'warranty' : _type,
          place: widget.place,
          extra: {
            'issueDate': date(_issued), 'expiryDate': date(_expires), 'renewalDate': date(_amcEnd), 'description': text(_notes),
            'brand': text(_brand), 'modelNumber': text(_model), 'amcProvider': text(_provider), 'pocname': text(_contact),
          },
        );
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: widget.warranty ? 'Add warranty' : 'Add document',
        onSave: _save,
        children: [
          AppField(widget.warranty ? 'Item' : 'Title', _title, required: true, hint: widget.warranty ? 'Water heater' : 'Sale deed'),
          if (widget.warranty) ...[
            AppField('Brand', _brand),
            AppField('Model', _model, keyboard: TextInputType.text),
          ] else
            ChoiceField(label: 'Type', value: _type, options: documentTypes, onChanged: (v) => _type = v),
          DateField(label: widget.warranty ? 'Bought on' : 'Issued on', value: _issued, clearable: true, onChanged: (v) => setState(() => _issued = v)),
          DateField(label: widget.warranty ? 'Warranty ends' : 'Expires on', value: _expires, clearable: true, onChanged: (v) => setState(() => _expires = v)),
          if (widget.warranty) ...[
            DateField(label: 'AMC ends', value: _amcEnd, clearable: true, onChanged: (v) => setState(() => _amcEnd = v)),
            AppField('AMC provider', _provider),
            AppField('Service contact', _contact),
          ],
          AppField('Notes', _notes, lines: 3),
          AttachmentField(files: _files, onChanged: (v) => setState(() => _files = v)),
        ],
      );
}
