import 'package:flutter/widgets.dart';

/// Text for the two languages offered in Settings. The language chosen in
/// Settings becomes the app's locale, so [of] only needs the current locale.
///
/// Covers the Dashboard and the Settings appearance section. Other screens
/// still show English; add a getter here and use it in the widget to
/// translate more.
class AppStrings {
  final String languageCode;

  const AppStrings(this.languageCode);

  /// Strings for the locale the widget tree is currently using.
  factory AppStrings.of(BuildContext context) => AppStrings(
        Localizations.maybeLocaleOf(context)?.languageCode ?? 'en',
      );

  bool get isArabic => languageCode == 'ar';

  String _t(String en, String ar) => isArabic ? ar : en;

  // Dashboard
  String get dashboard => _t('Dashboard', 'لوحة التحكم');
  String get signOut => _t('Sign out', 'تسجيل الخروج');
  String hello(String name) => _t('Hello, $name', 'مرحباً، $name');
  String get overview => _t('Overview', 'نظرة عامة');
  String get readLowStock =>
      _t('Read low-stock list', 'قراءة قائمة المخزون المنخفض');
  String get menu => _t('Menu', 'القائمة');
  String get syncStatus => _t('Sync status', 'حالة المزامنة');
  String get totalStockValue =>
      _t('Total stock value', 'إجمالي قيمة المخزون');
  String get lowStockProducts =>
      _t('Low-stock products', 'منتجات منخفضة المخزون');
  String get todaysMovements => _t("Today's movements", 'حركات اليوم');

  // Menu and screen names
  String get products => _t('Products', 'المنتجات');
  String get stockMovements => _t('Stock Movements', 'حركات المخزون');
  String get reports => _t('Reports', 'التقارير');
  String get settings => _t('Settings', 'الإعدادات');

  // Settings: appearance and language
  String get settingsTitle =>
      _t('Settings & Accessibility', 'الإعدادات وإمكانية الوصول');
  String get appearanceAndLanguage =>
      _t('Appearance & Language', 'المظهر واللغة');
  String get themeMode => _t('Theme Mode', 'وضع المظهر');
  String get themeSystem => _t('System', 'النظام');
  String get themeLight => _t('Light', 'فاتح');
  String get themeDark => _t('Dark', 'داكن');
  String get appLanguage => _t('App Language', 'لغة التطبيق');
}
