class AppConfig {
  final String environment;
  final String openFoodFactsBaseUrl;
  final Duration connectTimeout;
  final Duration receiveTimeout;
  final String userAgent;
  final Map<String, String> defaultHeaders;
  final String dbPassword;

  const AppConfig({
    required this.environment,
    required this.openFoodFactsBaseUrl,
    required this.connectTimeout,
    required this.receiveTimeout,
    required this.userAgent,
    this.defaultHeaders = const {'Accept': 'application/json'},
    required this.dbPassword,
  });

  bool get isDev => environment == 'dev';

  /// Settings for one environment ("dev" or "prod"). Anything left null takes
  /// that environment's default: dev waits longer for the API (debugging,
  /// slow emulator networks), prod fails fast so the offline fallback starts
  /// sooner. Unknown names behave like prod.
  factory AppConfig.forEnvironment(
    String env, {
    String? baseUrl,
    int? timeoutMs,
    String? userAgent,
    String? accept,
    String? acceptLanguage,
    String? dbKey,
  }) {
    final dev = env == 'dev';
    final timeout = Duration(milliseconds: timeoutMs ?? (dev ? 20000 : 10000));
    final language = acceptLanguage ?? 'en';
    return AppConfig(
      environment: dev ? 'dev' : 'prod',
      openFoodFactsBaseUrl: baseUrl ?? 'https://world.openfoodfacts.org',
      connectTimeout: timeout,
      receiveTimeout: timeout,
      userAgent: userAgent ??
          'SmartStoreLite-Android/1.0 (ichep-asu@eng.asu.edu.eg)',
      defaultHeaders: {
        'Accept': accept ?? 'application/json',
        if (language.isNotEmpty) 'Accept-Language': language,
      },
      dbPassword: dbKey ?? 'SmartStoreLite_ASU_2026_Key',
    );
  }

  /// Reads the `--dart-define` values, e.g.
  /// `flutter run --dart-define=ENV=prod --dart-define=API_TIMEOUT_MS=8000`.
  /// An empty (or 0) define means "not set", so the environment default
  /// applies.
  factory AppConfig.fromEnvironment() {
    const env = String.fromEnvironment('ENV', defaultValue: 'dev');
    const baseUrl = String.fromEnvironment('OFF_BASE_URL');
    const timeoutMs = int.fromEnvironment('API_TIMEOUT_MS');
    const userAgent = String.fromEnvironment('OFF_USER_AGENT');
    const accept = String.fromEnvironment('API_ACCEPT');
    const acceptLanguage = String.fromEnvironment(
      'API_ACCEPT_LANGUAGE',
      defaultValue: 'en',
    );
    const dbKey = String.fromEnvironment('DB_ENCRYPTION_KEY');

    return AppConfig.forEnvironment(
      env,
      baseUrl: baseUrl.isEmpty ? null : baseUrl,
      timeoutMs: timeoutMs <= 0 ? null : timeoutMs,
      userAgent: userAgent.isEmpty ? null : userAgent,
      accept: accept.isEmpty ? null : accept,
      acceptLanguage: acceptLanguage,
      dbKey: dbKey.isEmpty ? null : dbKey,
    );
  }
}
