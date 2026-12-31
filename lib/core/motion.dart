import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// How long things take to move. Nothing moves for people who turned motion off on their phone.
abstract final class Motion {
  static const quick = Duration(milliseconds: 140);
  static const normal = Duration(milliseconds: 280);
  static const curve = Curves.easeOutCubic;
  static bool off(BuildContext context) => MediaQuery.disableAnimationsOf(context);
}

/// Shrinks a little under the finger. The child still handles the tap.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.scale = .97});
  final Widget child;
  final double scale;
  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  Offset? _down;
  void _set(Offset? at) {
    if ((_down == null) != (at == null)) setState(() => _down = at);
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (e) => _set(e.position),
        onPointerUp: (_) => _set(null),
        onPointerCancel: (_) => _set(null),
        // Scrolling, not pressing.
        onPointerMove: (e) {
          if (_down case final at? when (e.position - at).distance > 8) _set(null);
        },
        child: AnimatedScale(
            scale: _down == null || Motion.off(context) ? 1 : widget.scale,
            duration: Motion.quick,
            curve: Curves.easeOut,
            child: widget.child),
      );
}

/// Fades in and rises when a page opens, one after another by [index]. Things reached by scrolling
/// are simply there.
class Appear extends StatefulWidget {
  const Appear({super.key, this.index = 0, required this.child});
  final int index;
  final Widget child;
  @override
  State<Appear> createState() => _AppearState();
}

class _AppearState extends State<Appear> with SingleTickerProviderStateMixin {
  AnimationController? _move;
  late Animation<double> _shown;
  bool _decided = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_decided) return;
    _decided = true;
    final position = Scrollable.maybeOf(context)?.position;
    final scrolled = position != null && position.hasPixels && position.pixels > 0;
    if (Motion.off(context) || widget.index > 5 || scrolled) return;
    final wait = widget.index * 30, total = 240 + wait;
    final move = _move = AnimationController(vsync: this, duration: Duration(milliseconds: total))..forward();
    _shown = CurvedAnimation(parent: move, curve: Interval(wait / total, 1, curve: Motion.curve));
  }

  @override
  void dispose() {
    _move?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _move == null
      ? widget.child
      : FadeTransition(
          opacity: _shown,
          child: AnimatedBuilder(
              animation: _shown,
              builder: (_, child) => Transform.translate(offset: Offset(0, 14 * (1 - _shown.value)), child: child),
              child: widget.child),
        );
}

/// A soft light passing over grey shapes while something loads.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});
  final Widget child;
  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.off(context)) {
      _sweep.stop();
    } else if (!_sweep.isAnimating) {
      _sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = context.colors.outlineVariant.withValues(alpha: .7), light = context.colors.surfaceContainerLowest;
    return Semantics(
      label: 'Loading',
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _sweep,
            builder: (_, child) => ShaderMask(
              blendMode: BlendMode.srcATop,
              shaderCallback: (box) => LinearGradient(
                      colors: [base, Color.lerp(base, light, .6)!, base],
                      stops: const [.35, .5, .65],
                      begin: Alignment(-3 + 4 * _sweep.value, -.3),
                      end: Alignment(-1 + 4 * _sweep.value, .3))
                  .createShader(box),
              child: child,
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// One grey shape inside a [Shimmer].
class Bone extends StatelessWidget {
  const Bone({super.key, this.width, this.height, this.radius = 8});
  const Bone.circle(double size, {super.key})
      : width = size,
        height = size,
        radius = size;
  final double? width, height;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
      width: width, height: height, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(radius)));
}

/// The ring around a story: brand colours when there is something new, grey once seen.
class StoryRing extends StatelessWidget {
  const StoryRing({super.key, required this.child, this.fresh = true, this.width = 2.5});
  final Widget child;
  final bool fresh;
  final double width;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.all(width),
        decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: fresh ? null : context.colors.outlineVariant,
            gradient: fresh
                ? const SweepGradient(
                    transform: GradientRotation(-pi / 2), colors: [Brand.teal, Brand.tealDeep, Brand.orange, Color(0xFFF0996F), Brand.teal])
                : null),
        child: Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(shape: BoxShape.circle, color: context.colors.surfaceContainerLowest),
            child: child),
      );
}

/// Double tap likes, with a heart that pops over the picture.
class DoubleTapLike extends StatefulWidget {
  const DoubleTapLike({super.key, required this.onLike, required this.child});
  final VoidCallback? onLike;
  final Widget child;
  @override
  State<DoubleTapLike> createState() => _DoubleTapLikeState();
}

class _DoubleTapLikeState extends State<DoubleTapLike> with SingleTickerProviderStateMixin {
  late final _pop = AnimationController(vsync: this, duration: const Duration(milliseconds: 800));
  late final _size = TweenSequence([
    TweenSequenceItem(tween: Tween(begin: .3, end: 1.15).chain(CurveTween(curve: Curves.easeOut)), weight: 25),
    TweenSequenceItem(tween: Tween(begin: 1.15, end: 1.0), weight: 15),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 60),
  ]).animate(_pop);
  late final _fade = TweenSequence([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 15),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 55),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 30),
  ]).animate(_pop);

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onDoubleTap: widget.onLike == null
            ? null
            : () {
                HapticFeedback.lightImpact();
                if (!Motion.off(context)) _pop.forward(from: 0);
                widget.onLike!();
              },
        child: Stack(alignment: Alignment.center, children: [
          widget.child,
          IgnorePointer(
            child: FadeTransition(
              opacity: _fade,
              child: ScaleTransition(
                scale: _size,
                child: const Icon(Icons.favorite, size: 104, color: Colors.white, shadows: [Shadow(blurRadius: 24, color: Colors.black38)]),
              ),
            ),
          ),
        ]),
      );
}

/// The like button: the heart springs when it changes.
class HeartButton extends StatelessWidget {
  const HeartButton({super.key, required this.liked, required this.onPressed});
  final bool liked;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: liked ? 'Remove like' : 'Like',
        onPressed: onPressed == null
            ? null
            : () {
                HapticFeedback.lightImpact();
                onPressed!();
              },
        icon: AnimatedSwitcher(
          duration: Motion.off(context) ? Duration.zero : Motion.normal,
          switchInCurve: Curves.easeOutBack,
          transitionBuilder: (child, t) => ScaleTransition(scale: Tween(begin: .5, end: 1.0).animate(t), child: child),
          layoutBuilder: (current, _) => current ?? const SizedBox.shrink(),
          child: Icon(liked ? Icons.favorite : Icons.favorite_border,
              key: ValueKey(liked), size: 27, color: liked ? context.colors.error : null),
        ),
      );
}

/// Shows [child] fresh each time [index] changes: a short fade while it settles upwards. It starts once the
/// new page is built, so a page that takes a moment never skips the start.
class FadeThrough extends StatefulWidget {
  const FadeThrough({super.key, required this.index, required this.child});
  final int index;
  final Widget child;
  @override
  State<FadeThrough> createState() => _FadeThroughState();
}

class _FadeThroughState extends State<FadeThrough> with SingleTickerProviderStateMixin {
  late final _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 220), value: 1);
  late final _curve = CurvedAnimation(parent: _in, curve: Motion.curve);
  late final _fade = Tween(begin: .2, end: 1.0).animate(_curve);

  @override
  void didUpdateWidget(FadeThrough old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index || Motion.off(context)) return;
    _in.value = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _in.forward();
    });
  }

  @override
  void dispose() {
    _curve.dispose();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
      opacity: _fade,
      child: AnimatedBuilder(
          animation: _curve,
          builder: (_, child) => Transform.translate(offset: Offset(0, 10 * (1 - _curve.value)), child: child),
          child: RepaintBoundary(child: widget.child)));
}

/// A picture that grows into the next page, and shrinks back as the finger swipes back. The copy already on
/// screen is the one that flies, so it is never blank on the way.
class PictureHero extends StatelessWidget {
  const PictureHero({super.key, required this.tag, this.radius = 0, required this.child});
  final String tag;
  final double radius;
  final Widget child;

  static PictureHero? _of(BuildContext context) => context.findAncestorWidgetOfExactType<PictureHero>();

  @override
  Widget build(BuildContext context) => Hero(
        tag: tag,
        transitionOnUserGestures: true,
        flightShuttleBuilder: (_, animation, direction, from, to) {
          final start = _of(from), end = _of(to), push = direction == HeroFlightDirection.push;
          // The animation runs backwards on the way back.
          final small = (push ? start : end)?.radius ?? 0, large = (push ? end : start)?.radius ?? 0;
          return AnimatedBuilder(
              animation: animation,
              builder: (_, child) =>
                  ClipRRect(borderRadius: BorderRadius.circular(small + (large - small) * animation.value), child: child),
              child: start?.child ?? child);
        },
        child: radius == 0 ? child : ClipRRect(borderRadius: BorderRadius.circular(radius), child: child),
      );
}
