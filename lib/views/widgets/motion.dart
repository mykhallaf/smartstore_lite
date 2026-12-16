import 'package:flutter/material.dart';

/// Small, purely visual animations used across the screens. None of them
/// changes what a widget shows once it has settled, and all of them are
/// skipped when the system setting that turns animations off is on.

/// Fades its [child] in while sliding it up a little. [index] staggers a
/// list of them so they arrive one after another.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({
    super.key,
    required this.child,
    this.index = 0,
    this.duration = const Duration(milliseconds: 350),
    this.stagger = const Duration(milliseconds: 50),
  });

  final Widget child;
  final int index;
  final Duration duration;
  final Duration stagger;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  // Each item waits its turn inside its own controller, so no timer is left
  // running when the screen closes early.
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration + widget.stagger * widget.index,
  );

  late final Animation<double> _fade = CurvedAnimation(
    parent: _controller,
    curve: Interval(
      _startFraction,
      1,
      curve: Curves.easeOutCubic,
    ),
  );

  late final Animation<Offset> _slide = Tween(
    begin: const Offset(0, 0.15),
    end: Offset.zero,
  ).animate(_fade);

  double get _startFraction {
    final total = _controller.duration!.inMicroseconds;
    if (total == 0) return 0;
    return (widget.stagger * widget.index).inMicroseconds / total;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller.isAnimating || _controller.isCompleted) return;
    if (MediaQuery.of(context).disableAnimations) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}

/// Shrinks its [child] slightly while a finger is on it, for a pressed feel.
/// Taps still reach the child unchanged.
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.pressedScale = 0.96,
  });

  final Widget child;
  final double pressedScale;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _pressed = false;

  void _set(bool pressed) {
    if (_pressed != pressed) setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final animate = !MediaQuery.of(context).disableAnimations;
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _pressed && animate ? widget.pressedScale : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Counts up to [value] instead of jumping to it, and from the old number to
/// the new one when it changes. Shows [placeholder] while [value] is null.
/// The settled text is exactly `value.toStringAsFixed(fractionDigits)`.
class AnimatedCount extends StatelessWidget {
  const AnimatedCount({
    super.key,
    required this.value,
    this.fractionDigits = 0,
    this.style,
    this.placeholder = '–',
    this.duration = const Duration(milliseconds: 900),
  });

  final num? value;
  final int fractionDigits;
  final TextStyle? style;
  final String placeholder;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final target = value;
    if (target == null) return Text(placeholder, style: style);
    final animate = !MediaQuery.of(context).disableAnimations;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: target.toDouble()),
      duration: animate ? duration : Duration.zero,
      curve: Curves.easeOutCubic,
      builder: (context, current, _) => Text(
        current.toStringAsFixed(fractionDigits),
        style: style,
      ),
    );
  }
}
