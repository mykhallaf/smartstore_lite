import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// Shown while the saved session is restored. The logo scales in, the name
/// and tagline follow, then the logo pulses until the router moves on.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  /// Length of the entrance animation.
  static const introDuration = Duration(milliseconds: 1200);

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  static const _logoSize = 96.0;

  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: SplashScreen.introDuration,
  );

  /// Runs after the entrance, forward and back, until the screen closes.
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  late final Animation<double> _logoScale =
      Tween(begin: 0.5, end: 1.0).animate(CurvedAnimation(
    parent: _intro,
    curve: const Interval(0, 0.6, curve: Curves.easeOutBack),
  ));
  late final Animation<double> _logoFade = CurvedAnimation(
    parent: _intro,
    curve: const Interval(0, 0.4, curve: Curves.easeOut),
  );
  late final Animation<double> _titleFade = CurvedAnimation(
    parent: _intro,
    curve: const Interval(0.35, 0.8, curve: Curves.easeOut),
  );
  late final Animation<Offset> _titleSlide = Tween(
    begin: const Offset(0, 0.5),
    end: Offset.zero,
  ).animate(_titleFade);
  late final Animation<double> _taglineFade = CurvedAnimation(
    parent: _intro,
    curve: const Interval(0.6, 1, curve: Curves.easeOut),
  );
  late final Animation<double> _pulseScale = Tween(begin: 1.0, end: 1.08)
      .animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_intro.isAnimating || _intro.isCompleted) return;
    // Respect the system setting that turns animations off.
    if (MediaQuery.of(context).disableAnimations) {
      _intro.value = 1;
      return;
    }
    _intro.forward().whenComplete(() {
      if (mounted) _pulse.repeat(reverse: true);
    });
  }

  @override
  void dispose() {
    _intro.dispose();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final spacing = theme.extension<AppSpacing>()!;

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(spacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FadeTransition(
                opacity: _logoFade,
                child: ScaleTransition(
                  scale: _logoScale,
                  child: ScaleTransition(
                    scale: _pulseScale,
                    child: Container(
                      width: _logoSize,
                      height: _logoSize,
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.inventory_2_outlined,
                        size: _logoSize / 2,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(height: spacing.lg),
              FadeTransition(
                opacity: _titleFade,
                child: SlideTransition(
                  position: _titleSlide,
                  child: Text(
                    'SmartStore Lite',
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
              ),
              SizedBox(height: spacing.xs),
              FadeTransition(
                opacity: _taglineFade,
                child: Text(
                  'Offline-first inventory',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
              SizedBox(height: spacing.xl),
              FadeTransition(
                opacity: _taglineFade,
                child: const SizedBox(
                  width: 160,
                  child: LinearProgressIndicator(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
