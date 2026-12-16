import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/views/widgets/motion.dart';

Widget _app(Widget child, {bool disableAnimations = false}) => MaterialApp(
      builder: (context, page) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(disableAnimations: disableAnimations),
        child: page!,
      ),
      home: Scaffold(body: Center(child: child)),
    );

/// The opacity of the FadeSlideIn around [finder].
double _opacityOf(WidgetTester tester, Finder finder) => tester
    .widget<FadeTransition>(find
        .descendant(
          of: find.ancestor(of: finder, matching: find.byType(FadeSlideIn)),
          matching: find.byType(FadeTransition),
        )
        .first)
    .opacity
    .value;

void main() {
  group('AnimatedCount', () {
    testWidgets('counts up and settles on the exact value', (tester) async {
      await tester.pumpWidget(
          _app(const AnimatedCount(value: 190, fractionDigits: 2)));
      expect(find.text('0.00'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('190.00'), findsNothing);

      await tester.pumpAndSettle();
      expect(find.text('190.00'), findsOneWidget);
    });

    testWidgets('moves from the old value to a new one', (tester) async {
      await tester.pumpWidget(_app(const AnimatedCount(value: 5)));
      await tester.pumpAndSettle();
      expect(find.text('5'), findsOneWidget);

      await tester.pumpWidget(_app(const AnimatedCount(value: 9)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('0'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('9'), findsOneWidget);
    });

    testWidgets('shows the placeholder until there is a value',
        (tester) async {
      await tester.pumpWidget(_app(const AnimatedCount(value: null)));
      expect(find.text('–'), findsOneWidget);
    });

    testWidgets('jumps straight to the value when animations are off',
        (tester) async {
      await tester.pumpWidget(_app(const AnimatedCount(value: 42),
          disableAnimations: true));
      await tester.pump();
      expect(find.text('42'), findsOneWidget);
    });
  });

  group('FadeSlideIn', () {
    testWidgets('fades in, later items after earlier ones', (tester) async {
      await tester.pumpWidget(_app(const Column(
        children: [
          FadeSlideIn(child: Text('first')),
          FadeSlideIn(index: 5, child: Text('later')),
        ],
      )));
      expect(_opacityOf(tester, find.text('first')), 0);

      await tester.pump(const Duration(milliseconds: 200));
      expect(_opacityOf(tester, find.text('first')),
          greaterThan(_opacityOf(tester, find.text('later'))));

      await tester.pumpAndSettle();
      expect(_opacityOf(tester, find.text('first')), 1);
      expect(_opacityOf(tester, find.text('later')), 1);
    });

    testWidgets('is fully shown at once when animations are off',
        (tester) async {
      await tester.pumpWidget(_app(
        const FadeSlideIn(index: 3, child: Text('now')),
        disableAnimations: true,
      ));
      expect(_opacityOf(tester, find.text('now')), 1);
    });

    testWidgets('leaves nothing running when removed early', (tester) async {
      await tester.pumpWidget(
          _app(const FadeSlideIn(index: 10, child: Text('gone'))));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpWidget(_app(const SizedBox()));
      await tester.pumpAndSettle();
      expect(find.text('gone'), findsNothing);
    });
  });

  group('PressableScale', () {
    double scaleOf(WidgetTester tester) =>
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;

    testWidgets('shrinks while pressed and still passes the tap on',
        (tester) async {
      var taps = 0;
      await tester.pumpWidget(_app(PressableScale(
        child: ElevatedButton(
          onPressed: () => taps++,
          child: const Text('Tap'),
        ),
      )));
      expect(scaleOf(tester), 1);

      final gesture =
          await tester.startGesture(tester.getCenter(find.text('Tap')));
      await tester.pump();
      expect(scaleOf(tester), lessThan(1));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(scaleOf(tester), 1);
      expect(taps, 1);
    });

    testWidgets('does not shrink when animations are off', (tester) async {
      await tester.pumpWidget(_app(
        const PressableScale(child: Text('Still')),
        disableAnimations: true,
      ));
      final gesture =
          await tester.startGesture(tester.getCenter(find.text('Still')));
      await tester.pump();
      expect(scaleOf(tester), 1);
      await gesture.up();
    });
  });
}
