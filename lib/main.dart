import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'core/config/app_config.dart';
import 'core/routing/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_provider.dart';
import 'data/datasources/local/database_helper.dart';
import 'data/datasources/remote/dio_client.dart';
import 'data/datasources/remote/open_food_facts_service.dart';
import 'services/notification_service.dart';
import 'services/voice_service.dart';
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

  runApp(
    MultiProvider(
      providers: [
        Provider<AppConfig>.value(value: config),
        Provider<DatabaseHelper>.value(value: dbHelper),
        Provider<OpenFoodFactsService>.value(value: apiService),
        Provider<NotificationService>.value(value: notificationService),
        ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
        ChangeNotifierProvider<VoiceService>.value(value: voiceService),
        ChangeNotifierProvider<SettingsViewModel>(
          create: (_) => SettingsViewModel(dbHelper),
        ),
      ],
      child: SmartStoreApp(dbHelper: dbHelper),
    ),
  );
}

class SmartStoreApp extends StatefulWidget {
  final DatabaseHelper dbHelper;

  const SmartStoreApp({super.key, required this.dbHelper});

  @override
  State<SmartStoreApp> createState() => _SmartStoreAppState();
}

class _SmartStoreAppState extends State<SmartStoreApp> {
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onInactive: () => widget.dbHelper.lockDatabase(),
      onPause: () => widget.dbHelper.lockDatabase(),
      onResume: () => widget.dbHelper.unlockDatabase(),
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = context.watch<ThemeProvider>().themeMode;

    return MaterialApp.router(
      title: 'SmartStore Lite',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      routerConfig: AppRouter.router,
    );
  }
}
