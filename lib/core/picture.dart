import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'theme.dart';

/// A picture address as an image. The web saves some small pictures inside the document itself, as
/// `data:` text. Null when there is nothing to show.
ImageProvider? pictureProvider(String url) {
  if (url.startsWith('http')) return CachedNetworkImageProvider(url);
  return url.startsWith('data:image') ? _DataPicture(url) : null;
}

/// A picture saved as text. Known by that text, so it is unpacked once and then comes from memory, and
/// unpacked in the background, so scrolling never waits for it.
class _DataPicture extends ImageProvider<_DataPicture> {
  const _DataPicture(this.url);
  final String url;

  @override
  Future<_DataPicture> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_DataPicture key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final text = url.substring(url.indexOf(',') + 1).trim();
    final bytes = text.length < 20000 ? base64Decode(text) : await compute(base64Decode, text);
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is _DataPicture && other.url == url;
  @override
  int get hashCode => url.hashCode;
}

/// A picture that says so when it can't load. With [zoom], tap to look closer.
class AppPicture extends StatefulWidget {
  const AppPicture(this.url, {super.key, required this.label, this.fit = BoxFit.contain, this.zoom = false, this.width = 1600, this.preview});
  final String url;
  final String label;
  final BoxFit fit;
  final bool zoom;

  /// Decoded no wider than this, in pixels. Null keeps the full size.
  final int? width;

  /// The [width] a smaller copy was just shown at. It stands in until this one is ready.
  final int? preview;

  @override
  State<AppPicture> createState() => _AppPictureState();
}

class _AppPictureState extends State<AppPicture> {
  late ImageProvider? _image = pictureProvider(widget.url);

  @override
  void didUpdateWidget(AppPicture old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _image = pictureProvider(widget.url);
  }

  @override
  Widget build(BuildContext context) {
    final blank = context.colors.outlineVariant.withValues(alpha: .4);
    final failed = ColoredBox(
        color: blank,
        child: const Center(
            child: Padding(padding: EdgeInsets.all(8), child: Text("Picture couldn't load", textAlign: TextAlign.center))));
    final image = _image;
    final picture = Semantics(
      image: true,
      label: widget.label,
      child: image == null
          ? failed
          : Image(
              image: ResizeImage.resizeIfNeeded(widget.width, null, image),
              fit: widget.fit,
              frameBuilder: (context, child, frame, now) => now
                  ? child
                  : ColoredBox(
                      color: frame == null ? blank : Colors.transparent,
                      child: Stack(fit: StackFit.passthrough, children: [
                        if (widget.preview case final preview?)
                          Positioned.fill(
                              child: Image(
                                  image: ResizeImage.resizeIfNeeded(preview, null, image),
                                  fit: widget.fit,
                                  excludeFromSemantics: true,
                                  errorBuilder: (_, _, _) => const SizedBox.shrink())),
                        AnimatedOpacity(
                            opacity: frame == null ? 0 : 1, duration: Motion.off(context) ? Duration.zero : Motion.normal, child: child),
                      ])),
              errorBuilder: (_, _, _) => failed,
            ),
    );
    if (!widget.zoom || image == null) return picture;
    return Semantics(
      button: true,
      hint: 'Opens full screen',
      child: GestureDetector(onTap: () => openPictures(context, [widget.url], label: widget.label), child: picture),
    );
  }
}

/// Full-screen pictures, swiped sideways.
Future<void> openPictures(BuildContext context, List<String> urls, {required String label, int start = 0}) =>
    Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => _Viewer(urls, label: label, start: start)));

class _Viewer extends StatefulWidget {
  const _Viewer(this.urls, {required this.label, required this.start});
  final List<String> urls;
  final String label;
  final int start;
  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  late final _pages = PageController(initialPage: widget.start);
  final _zoom = TransformationController();
  bool _zoomed = false;

  @override
  void dispose() {
    _pages.dispose();
    _zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final many = widget.urls.length > 1;
    return Scaffold(
      appBar: AppBar(title: Text(widget.label, overflow: TextOverflow.ellipsis)),
      body: PageView.builder(
        controller: _pages,
        // While zoomed in, dragging moves the picture instead of turning the page.
        physics: many && !_zoomed ? null : const NeverScrollableScrollPhysics(),
        itemCount: widget.urls.length,
        onPageChanged: (_) => _zoom.value = Matrix4.identity(),
        itemBuilder: (_, i) => SizedBox.expand(
          child: InteractiveViewer(
            maxScale: 8,
            transformationController: _zoom,
            onInteractionEnd: (_) => setState(() => _zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01),
            // Full resolution here: the room sizes on a plan are small print.
            child: AppPicture(widget.urls[i], label: many ? '${widget.label}, ${i + 1} of ${widget.urls.length}' : widget.label, width: null),
          ),
        ),
      ),
    );
  }
}

/// Pictures swiped sideways inside a page, with a counter and dots when there are several.
class PictureCarousel extends StatefulWidget {
  const PictureCarousel(this.urls, {super.key, required this.label, this.aspect = 1, this.onTap, this.width = 1200});
  final List<String> urls;
  final String label;
  final double aspect;
  final void Function(int index)? onTap;
  final int width;
  @override
  State<PictureCarousel> createState() => _PictureCarouselState();
}

class _PictureCarouselState extends State<PictureCarousel> {
  int _at = 0;

  @override
  Widget build(BuildContext context) {
    final urls = widget.urls, many = urls.length > 1;
    Widget picture(int i) {
      final p = AppPicture(urls[i],
          label: many ? '${widget.label}, ${i + 1} of ${urls.length}' : widget.label, fit: BoxFit.cover, width: widget.width);
      final onTap = widget.onTap;
      return onTap == null
          ? p
          : Semantics(button: true, hint: 'Opens full screen', child: GestureDetector(onTap: () => onTap(i), child: p));
    }

    return AspectRatio(
      aspectRatio: widget.aspect,
      child: !many
          ? picture(0)
          : Stack(fit: StackFit.expand, children: [
              PageView.builder(
                  // The next picture is ready before the swipe.
                  allowImplicitScrolling: true,
                  itemCount: urls.length,
                  onPageChanged: (i) => setState(() => _at = i),
                  itemBuilder: (_, i) => picture(i)),
              Positioned(
                top: 12,
                right: 12,
                child: ExcludeSemantics(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                    child: Text('${_at + 1}/${urls.length}', style: context.text.labelSmall?.copyWith(color: Colors.white)),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 10,
                child: IgnorePointer(
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, spacing: 5, children: [
                    for (var i = 0; i < min(urls.length, 8); i++)
                      AnimatedContainer(
                        duration: Motion.quick,
                        width: i == min(_at, 7) ? 16 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                            color: i == min(_at, 7) ? Colors.white : Colors.white60,
                            borderRadius: BorderRadius.circular(6),
                            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)]),
                      ),
                  ]),
                ),
              ),
            ]),
    );
  }
}

/// A person's photo, or their first letter.
class Avatar extends StatefulWidget {
  const Avatar(this.url, this.name, {super.key, this.radius = 22});
  final String url;
  final String name;
  final double radius;

  @override
  State<Avatar> createState() => _AvatarState();
}

class _AvatarState extends State<Avatar> {
  late ImageProvider? _image = pictureProvider(widget.url);

  @override
  void didUpdateWidget(Avatar old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _image = pictureProvider(widget.url);
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CircleAvatar(
          radius: widget.radius,
          backgroundColor: context.colors.primary.withValues(alpha: .16),
          foregroundColor: context.colors.primary,
          foregroundImage: _image == null ? null : ResizeImage.resizeIfNeeded((widget.radius * 6).round(), null, _image!),
          onForegroundImageError: _image == null ? null : (_, _) {},
          child: Text(widget.name.isEmpty ? '?' : widget.name.characters.first.toUpperCase(),
              textScaler: TextScaler.noScaling, style: TextStyle(fontSize: widget.radius * .85, fontWeight: FontWeight.w700)),
        ),
      );
}
