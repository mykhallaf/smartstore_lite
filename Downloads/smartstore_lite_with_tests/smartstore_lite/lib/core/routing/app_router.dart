import 'package:go_router/go_router.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../views/screens/auth_screen.dart';
import '../../views/screens/dashboard_screen.dart';
import '../../views/screens/placeholder_screens.dart';
import '../../views/screens/product_form_screen.dart';
import '../../views/screens/products_screen.dart';
import '../../views/screens/reports_screen.dart';
import '../../views/screens/settings_screen.dart';
import '../../views/screens/splash_screen.dart';
import '../../views/screens/stock_movements_screen.dart';

class AppRouter {
  static const splashRoute = '/splash';
  static const authRoute = '/auth';
  static const homeRoute = '/dashboard';
  static const accessDeniedRoute = '/access-denied';

  /// Single source of truth for routes Staff may not open. Sub-routes
  /// (e.g. /reports/daily) are covered too.
  static const managerOnlyRoutes = <String>['/reports'];

  static GoRouter? _router;

  /// The app-wide router. [init] must run first (done in main.dart).
  static GoRouter get router {
    final router = _router;
    if (router == null) {
      throw StateError('AppRouter.init() must be called before use.');
    }
    return router;
  }

  static GoRouter init(AuthViewModel auth) => _router = createRouter(auth);

  static bool isManagerOnly(String location) => managerOnlyRoutes.any(
        (route) => location == route || location.startsWith('$route/'),
      );

  static String? redirectFor({
    required String location,
    required bool isRestoring,
    required bool isAuthenticated,
    required bool isManager,
  }) {
    // Wait on the splash screen until restoreSession() finishes.
    if (isRestoring) return location == splashRoute ? null : splashRoute;

    if (!isAuthenticated) return location == authRoute ? null : authRoute;

    if (location == authRoute || location == splashRoute) return homeRoute;

    if (!isManager && isManagerOnly(location)) return accessDeniedRoute;

    return null;
  }

  static GoRouter createRouter(AuthViewModel auth) {
    return GoRouter(
      initialLocation: splashRoute,
      refreshListenable: auth,
      redirect: (context, state) => redirectFor(
        location: state.matchedLocation,
        isRestoring: auth.isRestoring,
        isAuthenticated: auth.isAuthenticated,
        isManager: auth.isManager,
      ),
      routes: [
        GoRoute(
          path: splashRoute,
          builder: (context, state) => const SplashScreen(),
        ),
        GoRoute(
          path: authRoute,
          builder: (context, state) => const AuthScreen(),
        ),
        GoRoute(
          path: accessDeniedRoute,
          builder: (context, state) => const AccessDeniedScreen(),
        ),
        GoRoute(
          path: homeRoute,
          builder: (context, state) => const DashboardScreen(),
        ),
        GoRoute(
          path: '/products',
          builder: (context, state) => const ProductsScreen(),
          routes: [
            // Must stay above ':barcode', which would otherwise match "new".
            GoRoute(
              path: 'new',
              builder: (context, state) => const ProductFormScreen(),
            ),
            GoRoute(
              path: ':barcode',
              builder: (context, state) => ProductFormScreen(
                barcode: state.pathParameters['barcode'],
              ),
            ),
          ],
        ),
        GoRoute(
          path: '/movements',
          // `/movements?barcode=...` opens with that product selected.
          builder: (context, state) => StockMovementsScreen(
            userId: auth.currentUser?.uid ?? '',
            barcode: state.uri.queryParameters['barcode'],
            userDefaultLocationId: auth.currentUser?.defaultLocationId,
          ),
        ),
        GoRoute(
          path: '/reports',
          builder: (context, state) => const ReportsScreen(),
        ),
        GoRoute(
          path: '/settings',
          builder: (context, state) => const SettingsScreen(),
        ),
      ],
    );
  }
}
