import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/core/theme/app_theme.dart';

/// Requirement #1: colours, text styles and spacing come only from the
/// theme. Each pattern is something a view must not contain.
final _forbidden = <String, RegExp>{
  'a hard-coded colour': RegExp(r'Colors\.|Color\(0x'),
  'a hand-made TextStyle (use theme.textTheme)': RegExp(r'TextStyle\('),
  'a spacing number (use context.spacing)': RegExp(
    r'EdgeInsets\.\w+\([^)]*\d|SizedBox\((height|width): [\d.]+\)'
    r'|(spacing|runSpacing|mainAxisSpacing|crossAxisSpacing): \d',
  ),
};

void main() {
  test('views take colours, text styles and spacing from the theme', () {
    final problems = <String>[];
    final views = Directory('lib/views')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    for (final file in views) {
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        for (final rule in _forbidden.entries) {
          if (rule.value.hasMatch(lines[i])) {
            problems.add('${file.path}:${i + 1} has ${rule.key}');
          }
        }
      }
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  testWidgets('context.spacing reads the scale from the theme', (tester) async {
    late AppSpacing spacing;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Builder(builder: (context) {
        spacing = context.spacing;
        return const SizedBox();
      }),
    ));
    expect(spacing.md, 16);
  });
}
