import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'core/config/app_config.dart';
import 'core/routing/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_provider.dart';
import 'data/datasources/local/database_helper.dart';
import 'data/datasources/local/report_dao.dart';
import 'data/datasources/remote/dio_client.dart';
import 'data/datasources/remote/open_food_facts_service.dart';
import 'data/repositories/dashboard_repository.dart';
import 'data/repositories/movement_repository.dart';
import 'data/repositories/product_repository.dart';
import 'data/repositories/report_repository.dart';
import 'firebase_options.dart';
import 'services/csv_export_service.dart';
import 'services/notification_service.dart';
import 'services/sync_service.dart';
import 'services/voice_service.dart';
import 'viewmodels/auth_viewmodel.dart';
import 'viewmodels/settings_viewmodel.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final config = AppConfig.fromEnvironment();
  final dbHelper = DatabaseHelper(config.dbPassword);
  await dbHelper.database;

  final dioClient = DioClient(config);
  final apiService = OpenFoodFactsService(dioClient.dio);

  final themeProvider = ThemeProvider();
  await themeProvider.loadTheme();

  final notificationService = NotificationService();
  await notificationService.initialize();

  final voiceService = VoiceService();

  final firebaseReady = await _initFirebase();
  final authViewModel = AuthViewModel(
    dbHelper,
    firebaseReady: firebaseReady,
  );
  SyncService? syncService;
  if (firebaseReady) {
    syncService = SyncService(
      dbHelper,
      FirestoreSyncGateway(),
      notifications: notificationService,
      currentUserProvider: () => authViewModel.currentUser,
      // Start the Firestore listeners only once a Firebase user exists, and
      // start them again after every sign-in.
      signedInChanges: FirebaseAuth.instance
          .authStateChanges()
          .map((user) => user != null),
    )..start();
  }

  AppRouter.init(authViewModel);
  // Not awaited: the router shows the splash screen until this completes.
  authViewModel.restoreSession();

  runApp(
    MultiProvider(
      providers: [
        Provider<AppConfig>.value(value: config),
        Provider<DatabaseHelper>.value(value: dbHelper),
        Provider<OpenFoodFactsService>.value(value: apiService),
        Provider<ProductRepository>(
          create: (_) => ProductRepository(dbHelper, apiService),
        ),
        Provider<MovementRepository>(
          create: (_) => MovementRepository(dbHelper),
        ),
        Provider<ReportRepository>(
          create: (_) => ReportRepository(ReportDao(dbHelper), dbHelper),
        ),
        Provider<CsvExportService>(create: (_) => CsvExportService()),
        Provider<DashboardRepository>(
          create: (_) => DashboardRepository(dbHelper),
        ),
        Provider<NotificationService>.value(value: notificationService),
        if (syncService != null)
          ChangeNotifierProvider<SyncService>.value(value: syncService),
        ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
        ChangeNotifierProvider<VoiceService>.value(value: voiceService),
        ChangeNotifierProvider<AuthViewModel>.value(value: authViewModel),
        ChangeNotifierProvider<SettingsViewModel>(
          create: (_) =>
              SettingsViewModel(dbHelper, authViewModel)..loadLanguage(),
        ),
      ],
      child: SmartStoreApp(dbHelper: dbHelper),
    ),
  );
}

/// Returns false instead of crashing if Firebase can't start (e.g. on a
/// platform not yet added via `flutterfire configure`), so the rest of the
/// app and offline sign-in keep working.
Future<bool> _initFirebase() async {
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    return true;
  } catch (e) {
    debugPrint('Firebase not initialized (${e.runtimeType}). '
        'Add google-services.json or run `flutterfire configure`.');
    return false;
  }
}

class SmartStoreApp extends StatefulWidget {
  final DatabaseHelper dbHelper;

  const SmartStoreApp({super.key, required this.dbHelper});

  @override
  State<SmartStoreApp> createState() => _SmartStoreAppState();
}

class _SmartStoreAppState extends State<SmartStoreApp> {
  late final AppLifecycleListener _lifecycleListener;
  late final AuthViewModel _authViewModel;

  @override
  void initState() {
    super.initState();
    _authViewModel = context.read<AuthViewModel>();
    _authViewModel.addListener(_handleNotificationLaunchWhenReady);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handleNotificationLaunchWhenReady();
    });
    _lifecycleListener = AppLifecycleListener(
      onInactive: () => widget.dbHelper.lockDatabase(),
      onPause: () => widget.dbHelper.lockDatabase(),
      onResume: () => widget.dbHelper.unlockDatabase(),
    );
  }

  void _handleNotificationLaunchWhenReady() {
    if (!_authViewModel.isRestoring) {
      _authViewModel.removeListener(_handleNotificationLaunchWhenReady);
      NotificationService().handlePendingLaunch();
    }
  }

  @override
  void dispose() {
    _authViewModel.removeListener(_handleNotificationLaunchWhenReady);
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = context.watch<ThemeProvider>().themeMode;
    final languageCode =
        context.select<SettingsViewModel, String>((s) => s.languageCode);

    return MaterialApp.router(
      title: 'SmartStore Lite',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      // The Material delegates give Arabic its right-to-left layout and the
      // framework's own Arabic text.
      locale: Locale(languageCode),
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: AppRouter.router,
    );
  }
}