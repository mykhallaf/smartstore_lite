import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/core/theme/app_theme.dart';
import 'package:smartstore_lite/views/screens/splash_screen.dart';

/// Opacity of the FadeTransition directly above [text].
double opacityOf(WidgetTester tester, String text) {
  final fade = tester.widget<FadeTransition>(find
      .ancestor(of: find.text(text), matching: find.byType(FadeTransition))
      .first);
  return fade.opacity.value;
}

Future<void> pumpSplash(WidgetTester tester, {bool reduceMotion = false}) {
  return tester.pumpWidget(MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: MaterialApp(theme: AppTheme.light, home: const SplashScreen()),
  ));
}

void main() {
  testWidgets('name fades in during the entrance animation', (tester) async {
    await pumpSplash(tester);
    expect(opacityOf(tester, 'SmartStore Lite'), 0);

    await tester.pump(SplashScreen.introDuration);
    await tester.pump();
    expect(opacityOf(tester, 'SmartStore Lite'), 1);
    expect(opacityOf(tester, 'Offline-first inventory'), 1);
  });

  testWidgets('logo keeps pulsing after the entrance', (tester) async {
    await pumpSplash(tester);
    await tester.pump(SplashScreen.introDuration);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.hasRunningAnimations, isTrue);
  });

  testWidgets('with animations turned off, everything shows at once',
      (tester) async {
    await pumpSplash(tester, reduceMotion: true);
    await tester.pump();
    expect(opacityOf(tester, 'SmartStore Lite'), 1);
  });
}
