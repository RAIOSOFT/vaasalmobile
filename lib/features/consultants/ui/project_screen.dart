import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/motion.dart';
import '../../../core/picture.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../data/consultant.dart';
import '../data/consultant_repository.dart';

class ProjectScreen extends ConsumerWidget {
  const ProjectScreen({super.key, required this.consultantId, required this.id});
  final String consultantId, id;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: AppBar(title: const Text('Project')),
        body: AsyncView(
          value: ref.watch(projectsProvider(consultantId)),
          onRetry: () => ref.invalidate(projectsProvider(consultantId)),
          builder: (list) {
            final p = list.where((p) => p.id == id).firstOrNull;
            return p == null
                ? const EmptyState(icon: Icons.apartment_outlined, title: 'Project not found', body: 'It may have been removed or made private.')
                : _Body(p);
          },
        ),
      );
}

class _Body extends StatelessWidget {
  const _Body(this.p);
  final Project p;

  @override
  Widget build(BuildContext context) {
    final photos = {if (p.cover.isNotEmpty) p.cover, ...p.gallery}.toList();
    final muted = TextStyle(color: context.tones.muted);
    Widget heading(String text) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 10),
        child: Semantics(header: true, child: Text(text, style: context.text.titleMedium)));
    Widget photo(String url, String label, VoidCallback onTap) => Semantics(
        button: true,
        hint: 'Opens full screen',
        child: GestureDetector(
            onTap: onTap,
            child: ClipRRect(borderRadius: BorderRadius.circular(18), child: AppPicture(url, label: label, fit: BoxFit.cover, width: 1000))));
    void open(String url) => guard(context, () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication));

    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
      if (photos.isNotEmpty)
        PictureHero(
            tag: 'project-${p.id}',
            child: AspectRatio(aspectRatio: 4 / 3, child: photo(photos.first, p.name, () => openPictures(context, photos, label: p.name)))),
      const SizedBox(height: 16),
      Text(p.name, style: context.text.headlineSmall),
      const SizedBox(height: 4),
      Text([p.category, p.role].where((s) => s.isNotEmpty).join(' · ')),
      Text([p.place, p.status, p.year].where((s) => s.isNotEmpty).join(' · '), style: muted),
      if (p.description.isNotEmpty) ...[const SizedBox(height: 14), Text(p.description)],
      if (p.facts.isNotEmpty) ...[
        heading('Details'),
        for (final (label, value) in p.facts)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(label, style: muted)),
              Expanded(flex: 2, child: Text(value, style: context.text.titleSmall)),
            ]),
          ),
      ],
      if (photos.length > 1) ...[
        heading('Photos'),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 4 / 3),
          itemCount: photos.length - 1,
          itemBuilder: (_, i) => photo(photos[i + 1], 'Photo ${i + 2}', () => openPictures(context, photos, label: p.name, start: i + 1)),
        ),
      ],
      if (p.beforeAfter.isNotEmpty) ...[
        heading('Before and after'),
        for (final pair in p.beforeAfter)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
              for (final (label, url) in [('Before', pair.before), ('After', pair.after)])
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
                    AspectRatio(aspectRatio: 1, child: photo(url, label, () => openPictures(context, [url], label: label))),
                    Text(label, style: muted),
                  ]),
                ),
            ]),
          ),
      ],
      if (p.video.startsWith('http') || p.files.isNotEmpty) heading('Files'),
      if (p.video.startsWith('http'))
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.play_circle_outline),
            title: const Text('Watch the video'),
            onTap: () => open(p.video)),
      for (final f in p.files)
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: Text(f.name.isEmpty ? 'File' : f.name),
            onTap: () => open(f.url)),
    ]);
  }
}
