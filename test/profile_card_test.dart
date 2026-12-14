import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/core/theme/app_theme.dart';
import 'package:smartstore_lite/data/models/user_model.dart';
import 'package:smartstore_lite/views/widgets/profile_card.dart';

const manager = AppUser(
  uid: 'u1',
  email: 'sara@shop.com',
  name: 'Sara Ali Hassan',
  role: UserRole.manager,
);

void main() {
  test('initials use the first two words, or the email when no name', () {
    expect(ProfileCard.initials(manager), 'SA');
    expect(
      ProfileCard.initials(manager.copyWith(name: '  omar  ')),
      'O',
    );
    expect(
      ProfileCard.initials(const AppUser(
        uid: 'u2',
        email: 'kareem@shop.com',
        name: '',
        role: UserRole.staff,
      )),
      'K',
    );
  });

  Future<List<int>> pumpCard(
    WidgetTester tester, {
    AppUser user = manager,
    bool offline = false,
  }) async {
    final signOuts = <int>[];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: ProfileCard(
          user: user,
          isOfflineSession: offline,
          onSignOut: () => signOuts.add(1),
        ),
      ),
    ));
    return signOuts;
  }

  testWidgets('shows name, email, role and session type', (tester) async {
    await pumpCard(tester, offline: true);
    expect(find.text('Sara Ali Hassan'), findsOneWidget);
    expect(find.text('sara@shop.com'), findsOneWidget);
    expect(find.text('Manager'), findsOneWidget);
    expect(find.text('Offline session'), findsOneWidget);
  });

  testWidgets('shows the last sign-in when known', (tester) async {
    await pumpCard(
      tester,
      user: manager.copyWith(
        lastLoginAt: DateTime(2026, 12, 4, 9, 5).millisecondsSinceEpoch,
      ),
    );
    expect(find.text('Last sign-in: 4 Dec 2026, 09:05'), findsOneWidget);
  });

  testWidgets('sign out only happens after confirming', (tester) async {
    final signOuts = await pumpCard(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(signOuts, isEmpty);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
    await tester.pumpAndSettle();
    expect(signOuts, hasLength(1));
  });
}
