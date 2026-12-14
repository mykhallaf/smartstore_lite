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

  factory AppConfig.fromEnvironment() {
    const env = String.fromEnvironment('ENV', defaultValue: 'dev');
    const baseUrl = String.fromEnvironment(
      'OFF_BASE_URL',
      defaultValue: 'https://world.openfoodfacts.org',
    );
    const timeoutMs = int.fromEnvironment('API_TIMEOUT_MS', defaultValue: 10000);
    const userAgent = String.fromEnvironment(
      'OFF_USER_AGENT',
      defaultValue: 'SmartStoreLite-Android/1.0 (ichep-asu@eng.asu.edu.eg)',
    );
    const accept = String.fromEnvironment(
      'API_ACCEPT',
      defaultValue: 'application/json',
    );
    const acceptLanguage = String.fromEnvironment(
      'API_ACCEPT_LANGUAGE',
      defaultValue: 'en',
    );
    const dbKey = String.fromEnvironment(
      'DB_ENCRYPTION_KEY',
      defaultValue: 'SmartStoreLite_ASU_2026_Key',
    );

    return AppConfig(
      environment: env,
      openFoodFactsBaseUrl: baseUrl,
      connectTimeout: const Duration(milliseconds: timeoutMs),
      receiveTimeout: const Duration(milliseconds: timeoutMs),
      userAgent: userAgent,
      defaultHeaders: {
        'Accept': accept,
        if (acceptLanguage.isNotEmpty) 'Accept-Language': acceptLanguage,
      },
      dbPassword: dbKey,
    );
  }
}
