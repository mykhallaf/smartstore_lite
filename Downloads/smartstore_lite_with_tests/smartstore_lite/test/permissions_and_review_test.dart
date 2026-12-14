import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smartstore_lite/core/errors/app_exceptions.dart';
import 'package:smartstore_lite/core/l10n/app_strings.dart';
import 'package:smartstore_lite/data/datasources/local/database_helper.dart';
import 'package:smartstore_lite/data/models/location_model.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/models/stock_movement_model.dart';
import 'package:smartstore_lite/data/models/user_model.dart';
import 'package:smartstore_lite/data/repositories/movement_repository.dart';
import 'package:smartstore_lite/services/notification_service.dart';
import 'package:smartstore_lite/viewmodels/auth_viewmodel.dart';
import 'package:smartstore_lite/viewmodels/settings_viewmodel.dart';
import 'package:smartstore_lite/viewmodels/stock_movement_viewmodel.dart';
import 'package:smartstore_lite/views/widgets/movement_tile.dart';

/// Applies the same rule as [AuthViewModel.requireManager] without Firebase.
class _FakeAuth extends Fake implements AuthViewModel {
  _FakeAuth({required this.manager});

  final bool manager;

  @override
  bool get isManager => manager;

  @override
  AppUser? get currentUser => null;

  @override
  void requireManager() {
    if (!manager) throw const PermissionDeniedException();
  }
}

/// Records what the view-models ask the database to do, and keeps a small
/// ledger so a transfer changes the stock that is read back.
class _FakeDb implements DatabaseHelper {
  var locations = <StoreLocation>[
    const StoreLocation(id: 'shop', name: 'Shop', type: 'store'),
    const StoreLocation(id: 'wh', name: 'Warehouse', type: 'warehouse'),
  ];
  final upserted = <StoreLocation>[];
  final deleted = <String>[];
  final resolved = <String>[];
  final ledger = <StockMovement>[];

  @override
  Future<List<StoreLocation>> getAllLocations() async => locations;

  @override
  Future<void> upsertLocationOffline(StoreLocation location) async {
    upserted.add(location);
    locations = [...locations, location];
  }

  @override
  Future<void> deleteLocationOffline(String locationId) async {
    deleted.add(locationId);
    locations = locations.where((l) => l.id != locationId).toList();
  }

  @override
  Future<void> resolveMovementReview(String movementId) async {
    resolved.add(movementId);
  }

  @override
  Future<List<Product>> getAllProducts() async => [
        const Product(
          barcode: '1',
          name: 'Milk',
          brand: '',
          category: 'Dairy',
          imageUrl: '',
          price: 10,
          updatedAt: 1,
        ),
      ];

  @override
  Future<int> getStockForProductAtLocation(
    String barcode,
    String locationId, {
    dynamic executor,
  }) async {
    var total = 0;
    for (final m in ledger.where((m) => m.productBarcode == barcode)) {
      if (m.toLocationId == locationId) total += m.quantity;
      if (m.fromLocationId == locationId) total -= m.quantity;
    }
    return total;
  }

  @override
  Future<List<StockMovement>> getMovementHistory(
    String barcode, {
    int limit = 100,
  }) async =>
      ledger.reversed.where((m) => m.productBarcode == barcode).toList();

  @override
  Future<void> recordMovement(StockMovement movement) async {
    ledger.add(movement);
  }

  @override
  Future<void> recordTransfer({
    required String productBarcode,
    required String fromLocationId,
    required String toLocationId,
    required int quantity,
    required String userId,
  }) async {
    ledger.add(StockMovement(
      id: 't-${ledger.length}',
      productBarcode: productBarcode,
      type: MovementType.transfer,
      fromLocationId: fromLocationId,
      toLocationId: toLocationId,
      quantity: quantity,
      userId: userId,
      timestamp: ledger.length,
    ));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNotifications implements NotificationService {
  final incomingTransfers = <String>[];

  @override
  Future<void> showIncomingTransferAlert({
    required String productName,
    required int quantity,
    required String destinationName,
  }) async {
    incomingTransfers.add(destinationName);
  }

  @override
  Future<void> showLowStockAlert({
    required String barcode,
    required String productName,
    required int currentStock,
    required int threshold,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Settings permissions are enforced in the view-model', () {
    test('Staff cannot add a location', () async {
      final db = _FakeDb();
      final vm = SettingsViewModel(db, _FakeAuth(manager: false));

      await expectLater(
        vm.addLocation(name: 'Cold room', type: 'warehouse'),
        throwsA(isA<PermissionDeniedException>()),
      );
      expect(db.upserted, isEmpty);
    });

    test('Staff cannot remove a location', () async {
      final db = _FakeDb();
      final vm = SettingsViewModel(db, _FakeAuth(manager: false));

      await expectLater(
        vm.removeLocation('wh'),
        throwsA(isA<PermissionDeniedException>()),
      );
      expect(db.deleted, isEmpty);
    });

    test('Staff cannot change the low-stock threshold', () async {
      final vm = SettingsViewModel(_FakeDb(), _FakeAuth(manager: false));

      await expectLater(
        vm.setDefaultLowStockThreshold(9),
        throwsA(isA<PermissionDeniedException>()),
      );
      expect(vm.defaultLowStockThreshold, 5);
    });

    test('a manager adds a location with a trimmed name', () async {
      final db = _FakeDb();
      final vm = SettingsViewModel(db, _FakeAuth(manager: true));

      await vm.addLocation(name: '  Cold room ', type: 'warehouse');

      expect(db.upserted.single.name, 'Cold room');
      expect(db.upserted.single.type, 'warehouse');
      expect(vm.locations.any((l) => l.name == 'Cold room'), isTrue);
    });

    test('a manager removes a location and the list refreshes', () async {
      final db = _FakeDb();
      final vm = SettingsViewModel(db, _FakeAuth(manager: true));

      await vm.removeLocation('wh');

      expect(db.deleted, ['wh']);
      expect(vm.locations.map((l) => l.id), ['shop']);
    });

    test('a manager changes the threshold, and values below 1 are ignored',
        () async {
      final vm = SettingsViewModel(_FakeDb(), _FakeAuth(manager: true));

      await vm.setDefaultLowStockThreshold(9);
      expect(vm.defaultLowStockThreshold, 9);

      await vm.setDefaultLowStockThreshold(0);
      expect(vm.defaultLowStockThreshold, 9);
    });

    test('the saved language is read at start and saved when changed',
        () async {
      SharedPreferences.setMockInitialValues({'app_language_code': 'ar'});
      final vm = SettingsViewModel(_FakeDb(), _FakeAuth(manager: false));

      await vm.loadLanguage();
      expect(vm.languageCode, 'ar');

      await vm.setLanguageCode('en');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_language_code'), 'en');
    });
  });

  group('Manager review of flagged movements', () {
    StockMovementViewModel build(_FakeDb db, {bool? manager}) =>
        StockMovementViewModel(
          MovementRepository(db),
          userId: 'u1',
          isManager: manager == null ? null : () => manager,
        );

    test('Staff cannot mark a movement as reviewed', () async {
      final db = _FakeDb();
      final vm = build(db, manager: false);

      expect(vm.canReview, isFalse);
      expect(await vm.resolveReview('m1'), isFalse);
      expect(db.resolved, isEmpty);
      expect(vm.messageIsError, isTrue);
      expect(vm.message, const PermissionDeniedException().message);
    });

    test('nobody can review when no role check is supplied', () async {
      final db = _FakeDb();
      final vm = build(db);

      expect(vm.canReview, isFalse);
      expect(await vm.resolveReview('m1'), isFalse);
      expect(db.resolved, isEmpty);
    });

    test('a manager marks a movement as reviewed', () async {
      final db = _FakeDb();
      final vm = build(db, manager: true);

      expect(vm.canReview, isTrue);
      expect(await vm.resolveReview('m1'), isTrue);
      expect(db.resolved, ['m1']);
      expect(vm.messageIsError, isFalse);
      expect(vm.message, 'Movement marked as reviewed.');
    });
  });

  group('Incoming-transfer alerts use the signed-in user\'s location', () {
    Future<StockMovementViewModel> ready(
      _FakeDb db,
      _FakeNotifications notifications,
    ) async {
      final vm = StockMovementViewModel(
        MovementRepository(db),
        userId: 'u1',
        userDefaultLocationId: 'wh',
        notifications: notifications,
      );
      await vm.load();
      await vm.selectProduct('1');
      vm.setType(MovementType.stockIn);
      expect(await vm.submit('20'), isTrue);
      vm.setType(MovementType.transfer);
      return vm;
    }

    test('a transfer into my location raises the alert', () async {
      final notifications = _FakeNotifications();
      final vm = await ready(_FakeDb(), notifications);

      vm.setLocation('shop');
      vm.setDestination('wh');
      expect(await vm.submit('5'), isTrue);

      expect(notifications.incomingTransfers, ['Warehouse']);
    });

    test('a transfer into another location does not', () async {
      final notifications = _FakeNotifications();
      final vm = await ready(_FakeDb(), notifications);

      // Move some stock to the warehouse first, then send it back to the shop.
      vm.setLocation('shop');
      vm.setDestination('wh');
      expect(await vm.submit('5'), isTrue);
      notifications.incomingTransfers.clear();

      vm.setLocation('wh');
      vm.setDestination('shop');
      expect(await vm.submit('2'), isTrue);

      expect(notifications.incomingTransfers, isEmpty);
    });
  });

  group('MovementTile review button', () {
    const flagged = StockMovement(
      id: 'm1',
      productBarcode: '1',
      type: MovementType.stockOut,
      fromLocationId: 'shop',
      quantity: 8,
      userId: 'u2',
      timestamp: 1000,
      needsReview: true,
    );

    Widget host(StockMovement movement, {VoidCallback? onResolveReview}) =>
        MaterialApp(
          home: Scaffold(
            body: MovementTile(
              movement: movement,
              locationName: (_) => 'Shop',
              onResolveReview: onResolveReview,
            ),
          ),
        );

    testWidgets('shows the button and calls back when tapped', (tester) async {
      var taps = 0;
      await tester.pumpWidget(host(flagged, onResolveReview: () => taps++));

      expect(find.byTooltip('Needs manager review'), findsOneWidget);
      await tester.tap(find.byTooltip('Mark as reviewed'));
      expect(taps, 1);
    });

    testWidgets('without a callback only the warning is shown', (tester) async {
      await tester.pumpWidget(host(flagged));

      expect(find.byTooltip('Needs manager review'), findsOneWidget);
      expect(find.byTooltip('Mark as reviewed'), findsNothing);
    });

    testWidgets('a movement that needs no review has no button',
        (tester) async {
      const fine = StockMovement(
        id: 'm2',
        productBarcode: '1',
        type: MovementType.stockIn,
        toLocationId: 'shop',
        quantity: 3,
        userId: 'u1',
        timestamp: 1000,
        syncStatus: SyncStatus.synced,
      );
      await tester.pumpWidget(host(fine, onResolveReview: () {}));

      expect(find.byTooltip('Mark as reviewed'), findsNothing);
    });
  });

  group('Language', () {
    test('English is the default and Arabic is translated', () {
      const en = AppStrings('en');
      const ar = AppStrings('ar');

      expect(en.dashboard, 'Dashboard');
      expect(en.hello('Sara'), 'Hello, Sara');
      expect(ar.dashboard, isNot(en.dashboard));
      expect(ar.hello('Sara'), contains('Sara'));
      expect(const AppStrings('fr').dashboard, 'Dashboard');
    });

    testWidgets('the Arabic locale gives right-to-left text and Arabic strings',
        (tester) async {
      TextDirection? direction;
      String? title;

      await tester.pumpWidget(MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Builder(builder: (context) {
          direction = Directionality.of(context);
          title = AppStrings.of(context).dashboard;
          return const SizedBox();
        }),
      ));

      expect(direction, TextDirection.rtl);
      expect(title, const AppStrings('ar').dashboard);
    });

    testWidgets('the default locale stays English and left-to-right',
        (tester) async {
      TextDirection? direction;
      String? title;

      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          direction = Directionality.of(context);
          title = AppStrings.of(context).dashboard;
          return const SizedBox();
        }),
      ));

      expect(direction, TextDirection.ltr);
      expect(title, 'Dashboard');
    });
  });
}
