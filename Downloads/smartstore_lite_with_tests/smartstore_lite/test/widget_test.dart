import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/core/routing/app_router.dart';
import 'package:smartstore_lite/core/theme/app_theme.dart';
import 'package:smartstore_lite/core/utils/validators.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/models/stock_movement_model.dart';
import 'package:smartstore_lite/data/models/user_model.dart';
import 'package:smartstore_lite/services/offline_credential_store.dart';
import 'package:smartstore_lite/services/voice_service.dart';
import 'package:smartstore_lite/views/screens/splash_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Validators', () {
    test('EAN-13 checksum', () {
      expect(Validators.isValidEan13('6223001361022'), isTrue);
      expect(Validators.isValidEan13('6223001361029'), isFalse);
      expect(Validators.isValidEan13('12345'), isFalse);
    });

    test('stock out and transfer rules', () {
      expect(Validators.validateStockOut(3, 5), isNull);
      expect(Validators.validateStockOut(6, 5), isNotNull);
      expect(Validators.validateStockOut(0, 5), isNotNull);
      expect(Validators.validateTransferLocations('a', 'a'), isNotNull);
      expect(Validators.validateTransferLocations('a', 'b'), isNull);
    });
  });

  group('Models', () {
    test('StockMovement map round-trip', () {
      const m = StockMovement(
        id: '1',
        productBarcode: '6223001361029',
        type: MovementType.transfer,
        fromLocationId: 'a',
        quantity: 4,
        userId: 'u',
        timestamp: 100,
        needsReview: true,
      );
      final back = StockMovement.fromMap(m.toMap());
      expect(back.type, MovementType.transfer);
      expect(back.needsReview, isTrue);
      expect(back.syncStatus, SyncStatus.pending);
    });

    test('user serialization preserves the default location', () {
      const user = AppUser(
        uid: 'u1',
        email: 'staff@example.test',
        name: 'Staff User',
        role: UserRole.staff,
        defaultLocationId: 'loc_store_main',
      );

      expect(
        AppUser.fromMap(user.toMap()).defaultLocationId,
        'loc_store_main',
      );
      expect(
        AppUser.fromFirestore(user.uid, user.toFirestoreMap())
            .defaultLocationId,
        'loc_store_main',
      );
      expect(
        user.copyWith(role: UserRole.manager).defaultLocationId,
        'loc_store_main',
      );
      expect(
        user.copyWith(clearDefaultLocationId: true).defaultLocationId,
        isNull,
      );
    });

    test('Product from Open Food Facts json', () {
      final p = Product.fromOpenFoodFactsJson('123', {
        'product': {
          'product_name': ' Milk ',
          'brands': 'Juhayna, Other',
          'categories': 'Dairy, Milk',
        },
      });
      expect(p.name, 'Milk');
      expect(p.brand, 'Juhayna');
      expect(p.category, 'Dairy');
    });
  });

  group('Voice command parsing', () {
    final voice = VoiceService();

    test('find / how many', () {
      expect(voice.parseCommand('Find milk').query, 'milk');
      final count = voice.parseCommand('How many rice in stock');
      expect(count.action, 'count');
      expect(count.query, 'rice');
    });
  });

  group('Auth validators', () {
    test('email, password, confirm', () {
      expect(Validators.validateEmail('a@b.co'), isNull);
      expect(Validators.validateEmail('not-an-email'), isNotNull);
      expect(Validators.validatePassword('12345'), isNotNull);
      expect(Validators.validatePassword('123456'), isNull);
      expect(Validators.validatePasswordMatch('abc123', 'abc124'), isNotNull);
      expect(Validators.validatePasswordMatch('abc123', 'abc123'), isNull);
    });
  });

  group('Offline credential hashing', () {
    String hex(List<int> bytes) =>
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

    test('PBKDF2-HMAC-SHA256 matches RFC 7914 vectors', () {
      final salt = 'salt'.codeUnits;
      expect(
        hex(pbkdf2Sha256(('password', salt, 1))),
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      );
      expect(
        hex(pbkdf2Sha256(('password', salt, 2))),
        'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
      );
    });
  });

  group('Router redirect guard', () {
    String? go(
      String location, {
      bool restoring = false,
      bool signedIn = true,
      bool manager = false,
    }) =>
        AppRouter.redirectFor(
          location: location,
          isRestoring: restoring,
          isAuthenticated: signedIn,
          isManager: manager,
        );

    test('waits on splash while restoring', () {
      expect(go('/dashboard', restoring: true), '/splash');
      expect(go('/splash', restoring: true), isNull);
    });

    test('unauthenticated users go to auth', () {
      expect(go('/dashboard', signedIn: false), '/auth');
      expect(go('/auth', signedIn: false), isNull);
    });

    test('authenticated users leave auth and splash', () {
      expect(go('/auth'), '/dashboard');
      expect(go('/splash'), '/dashboard');
    });

    test('staff blocked from manager-only routes', () {
      expect(go('/reports'), '/access-denied');
      expect(go('/reports/daily'), '/access-denied');
      expect(go('/reports', manager: true), isNull);
      expect(go('/settings'), isNull);
    });
  });

  testWidgets('Splash shows loading state', (tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const SplashScreen()),
    );
    expect(find.text('SmartStore Lite'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });
}