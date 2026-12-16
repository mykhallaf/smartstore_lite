import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:smartstore_lite/core/config/app_config.dart';
import 'package:smartstore_lite/core/routing/app_router.dart';
import 'package:smartstore_lite/core/theme/app_theme.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/models/user_model.dart';
import 'package:smartstore_lite/data/repositories/dashboard_repository.dart';
import 'package:smartstore_lite/services/offline_credential_store.dart';
import 'package:smartstore_lite/services/voice_service.dart';
import 'package:smartstore_lite/viewmodels/auth_viewmodel.dart';
import 'package:sqflite_sqlcipher/sqflite.dart'
    show deleteDatabase, getDatabasesPath;

/// Workflow 1: sign in and reach the Dashboard, driven through the real
/// screens, router guard, AuthViewModel, SQLCipher database and the encrypted
/// offline credential store. Firebase is switched off (`firebaseReady:
/// false`), so sign-in takes the app's offline path with accounts that
/// signed in on this device before. Registration and the online path need a
/// real Firebase project and are not covered here.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const managerEmail = 'it.manager@example.test';
  const staffEmail = 'it.staff@example.test';
  const password = 'secret-12';

  late String dbName;
  late DatabaseHelper db;
  late OfflineCredentialStore store;
  late AuthViewModel auth;

  setUp(() async {
    dbName = 'it_auth_${DateTime.now().microsecondsSinceEpoch}.db';
    db = DatabaseHelper(AppConfig.fromEnvironment().dbPassword, dbName: dbName);
    store = OfflineCredentialStore();
    await store.clearActiveUid();

    await db.upsertUser(const AppUser(
      uid: 'it-manager',
      email: managerEmail,
      name: 'Mona Manager',
      role: UserRole.manager,
    ));
    await db.upsertUser(const AppUser(
      uid: 'it-staff',
      email: staffEmail,
      name: 'Sami Staff',
      role: UserRole.staff,
    ));
    await store.save(email: managerEmail, uid: 'it-manager', password: password);
    await store.save(email: staffEmail, uid: 'it-staff', password: password);

    auth = AuthViewModel(db, firebaseReady: false, credentialStore: store);
    AppRouter.init(auth);
  });

  tearDown(() async {
    await store.clearActiveUid();
    await store.remove(managerEmail);
    await store.remove(staffEmail);
    auth.dispose();
    await db.lockDatabase();
    await deleteDatabase(p.join(await getDatabasesPath(), dbName));
  });

  /// The splash screen animates forever, so pumpAndSettle would never end.
  Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
    final end = DateTime.now().add(const Duration(seconds: 30));
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 200));
      if (finder.evaluate().isNotEmpty) return;
    }
    fail('Timed out waiting for $finder');
  }

  Future<void> startApp(WidgetTester tester) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>.value(value: auth),
        ChangeNotifierProvider<VoiceService>(create: (_) => VoiceService()),
        Provider<DashboardRepository>(create: (_) => DashboardRepository(db)),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light,
        routerConfig: AppRouter.router,
      ),
    ));
    await auth.restoreSession();
    await pumpUntil(tester, find.widgetWithText(FilledButton, 'Sign In'));
  }

  Future<void> signInThroughForm(
    WidgetTester tester,
    String email,
    String pass,
  ) async {
    await tester.enterText(find.widgetWithText(TextFormField, 'Email'), email);
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), pass);
    await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
  }

  testWidgets('a wrong password is refused and stays on the sign-in screen',
      (tester) async {
    await startApp(tester);
    await signInThroughForm(tester, managerEmail, 'not-the-password');
    await pumpUntil(tester, find.text('Incorrect email or password.'));
    expect(find.text('Dashboard'), findsNothing);
    expect(auth.isAuthenticated, isFalse);
  });

  testWidgets('invalid input is stopped by form validation', (tester) async {
    await startApp(tester);
    await signInThroughForm(tester, 'not-an-email', '123');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Enter a valid email address'), findsOneWidget);
    expect(find.text('Password must be at least 6 characters'), findsOneWidget);
    expect(auth.isAuthenticated, isFalse);
  });

  testWidgets('a manager signs in and sees the dashboard with Reports',
      (tester) async {
    await startApp(tester);
    await signInThroughForm(tester, managerEmail, password);
    await pumpUntil(tester, find.text('Dashboard'));

    expect(auth.currentUser?.role, UserRole.manager);
    expect(find.textContaining('Mona Manager'), findsOneWidget);
    expect(find.text('Reports'), findsOneWidget);
    expect(find.text('Products'), findsOneWidget);
    expect(find.text('Stock Movements'), findsOneWidget);
  });

  testWidgets('staff sign in, have no Reports tile and are guarded from it',
      (tester) async {
    await startApp(tester);
    await signInThroughForm(tester, staffEmail, password);
    await pumpUntil(tester, find.text('Dashboard'));

    expect(auth.currentUser?.role, UserRole.staff);
    expect(find.text('Reports'), findsNothing);

    AppRouter.router.go('/reports');
    await pumpUntil(
        tester, find.text('This area is available to managers only.'));
  });

  testWidgets('the role survives an app restart (session restore)',
      (tester) async {
    await startApp(tester);
    await signInThroughForm(tester, managerEmail, password);
    await pumpUntil(tester, find.text('Dashboard'));

    // A new view-model stands for a fresh app start on the same device.
    final restarted =
        AuthViewModel(db, firebaseReady: false, credentialStore: store);
    await restarted.restoreSession();
    expect(restarted.isAuthenticated, isTrue);
    expect(restarted.isManager, isTrue);
    expect(restarted.isOfflineSession, isTrue);
    restarted.dispose();
  });

  testWidgets('signing out returns to the sign-in screen', (tester) async {
    await startApp(tester);
    await signInThroughForm(tester, managerEmail, password);
    await pumpUntil(tester, find.text('Dashboard'));

    await tester.tap(find.byTooltip('Sign out'));
    await pumpUntil(tester, find.widgetWithText(FilledButton, 'Sign In'));
    expect(auth.isAuthenticated, isFalse);
  });
}
