class AppConfig {
  final String environment;
  final String openFoodFactsBaseUrl;
  final Duration connectTimeout;
  final Duration receiveTimeout;
  final String userAgent;
  final String dbPassword;

  const AppConfig({
    required this.environment,
    required this.openFoodFactsBaseUrl,
    required this.connectTimeout,
    required this.receiveTimeout,
    required this.userAgent,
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
    const dbKey = String.fromEnvironment(
      'DB_ENCRYPTION_KEY',
      defaultValue: 'SmartStoreLite_ASU_2026_Key',
    );

    return AppConfig(
      environment: env,
      openFoodFactsBaseUrl: baseUrl,
      connectTimeout: const Duration(milliseconds: timeoutMs),
      receiveTimeout: const Duration(milliseconds: timeoutMs),
      userAgent: 'SmartStoreLite-Android/1.0 (ichep-asu@eng.asu.edu.eg)',
      dbPassword: dbKey,
    );
  }
}
