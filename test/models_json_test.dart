import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/data/models/location_model.dart';
import 'package:smartstore_lite/data/models/pending_change_model.dart';
import 'package:smartstore_lite/data/models/product_model.dart';
import 'package:smartstore_lite/data/models/stock_movement_model.dart';
import 'package:smartstore_lite/data/models/user_model.dart';

/// JSON / map parsing of every model. Pure Dart: no device, no internet.
void main() {
  group('Product.fromOpenFoodFactsJson', () {
    test('reads name, first brand, first category and the front image', () {
      final product = Product.fromOpenFoodFactsJson('3017620422003', {
        'status': 1,
        'product': {
          'product_name': '  Nutella  ',
          'brands': 'Ferrero, Other',
          'categories': 'Spreads, Sweet spreads',
          'image_front_url': 'https://img.test/front.jpg',
          'image_url': 'https://img.test/other.jpg',
        },
      });
      expect(product.barcode, '3017620422003');
      expect(product.name, 'Nutella');
      expect(product.brand, 'Ferrero');
      expect(product.category, 'Spreads');
      expect(product.imageUrl, 'https://img.test/front.jpg');
      expect(product.price, 0.0, reason: 'the API has no price');
    });

    test('falls back to image_url when there is no front image', () {
      final product = Product.fromOpenFoodFactsJson('1', {
        'product': {'product_name': 'A', 'image_url': 'https://img.test/o.jpg'},
      });
      expect(product.imageUrl, 'https://img.test/o.jpg');
    });

    test('missing or blank fields get readable defaults', () {
      final product = Product.fromOpenFoodFactsJson('1', {
        'product': {'product_name': '   ', 'brands': '', 'categories': ''},
      });
      expect(product.name, 'Unknown Product');
      expect(product.brand, 'Generic');
      expect(product.category, 'Uncategorized');
      expect(product.imageUrl, '');
    });

    test('a body without a product object does not crash', () {
      final product = Product.fromOpenFoodFactsJson('1', {'status': 1});
      expect(product.name, 'Unknown Product');
    });
  });

  group('Product map', () {
    test('round trip keeps every field', () {
      const product = Product(
        barcode: '6223001361022',
        name: 'Milk',
        brand: 'Juhayna',
        category: 'Dairy',
        imageUrl: 'u',
        price: 35.5,
        lowStockThreshold: 8,
        updatedAt: 1234,
      );
      final copy = Product.fromMap(product.toMap());
      expect(copy.toMap(), product.toMap());
    });

    test('fromMap accepts an integer price and applies defaults', () {
      final product = Product.fromMap({
        'barcode': '1',
        'name': 'A',
        'price': 10,
      });
      expect(product.price, 10.0);
      expect(product.brand, '');
      expect(product.category, 'Uncategorized');
      expect(product.lowStockThreshold, 5);
      expect(product.updatedAt, 0);
    });

    test('copyWith changes only what is given and never the barcode', () {
      const product = Product(
        barcode: '1',
        name: 'A',
        brand: 'B',
        category: 'C',
        imageUrl: '',
        price: 1,
        updatedAt: 1,
      );
      final changed = product.copyWith(price: 2, updatedAt: 9);
      expect(changed.barcode, '1');
      expect(changed.name, 'A');
      expect(changed.price, 2);
      expect(changed.updatedAt, 9);
    });
  });

  group('StockMovement map', () {
    final map = {
      'id': 'm1',
      'product_barcode': '1',
      'type': 'transfer',
      'from_location_id': 'a',
      'to_location_id': null,
      'quantity': 4,
      'user_id': 'u',
      'timestamp': 100,
      'sync_status': 'conflict',
      'transfer_group_id': 'g',
      'needs_review': 1,
    };

    test('parses every column', () {
      final m = StockMovement.fromMap(map);
      expect(m.type, MovementType.transfer);
      expect(m.fromLocationId, 'a');
      expect(m.toLocationId, isNull);
      expect(m.syncStatus, SyncStatus.conflict);
      expect(m.transferGroupId, 'g');
      expect(m.needsReview, isTrue);
    });

    test('toMap is the inverse of fromMap', () {
      expect(StockMovement.fromMap(map).toMap(), map);
    });

    test('missing sync_status and needs_review default to pending / false', () {
      final m = StockMovement.fromMap({
        ...map,
        'sync_status': null,
        'needs_review': null,
      });
      expect(m.syncStatus, SyncStatus.pending);
      expect(m.needsReview, isFalse);
    });

    test('an unknown movement type is rejected', () {
      expect(
        () => StockMovement.fromMap({...map, 'type': 'teleport'}),
        throwsArgumentError,
      );
    });
  });

  group('StoreLocation and PendingChange', () {
    test('location round trip and defaults', () {
      const location = StoreLocation(
        id: 'l1',
        name: 'Shop',
        type: 'store',
        address: 'Cairo',
      );
      expect(StoreLocation.fromMap(location.toMap()).toMap(), location.toMap());
      final bare = StoreLocation.fromMap({'id': 'l2', 'name': 'W'});
      expect(bare.type, 'store');
      expect(bare.address, '');
    });

    test('pending change round trip', () {
      const change = PendingChange(
        id: 'c',
        entityType: 'product',
        entityId: '1',
        operation: 'upsert',
        payloadJson: '{"a":1}',
        createdAt: 5,
        retryCount: 2,
      );
      expect(PendingChange.fromMap(change.toMap()).toMap(), change.toMap());
      final fresh = PendingChange.fromMap({
        'id': 'c',
        'entity_type': 'x',
        'entity_id': 'y',
        'operation': 'create',
        'payload_json': '{}',
        'created_at': 1,
      });
      expect(fresh.retryCount, 0);
    });
  });

  group('AppUser', () {
    test('only the exact word "manager" gives the manager role', () {
      expect(UserRole.fromName('manager'), UserRole.manager);
      expect(UserRole.fromName('staff'), UserRole.staff);
      expect(UserRole.fromName('MANAGER'), UserRole.staff);
      expect(UserRole.fromName(null), UserRole.staff);
      expect(UserRole.fromName('admin'), UserRole.staff);
    });

    test('fromFirestore defaults to the least privileged role', () {
      final user = AppUser.fromFirestore('u1', {'email': 'a@b.co'});
      expect(user.uid, 'u1');
      expect(user.role, UserRole.staff);
      expect(user.isManager, isFalse);
      expect(user.name, '');
    });

    test('fromMap / toMap round trip keeps role and default location', () {
      const user = AppUser(
        uid: 'u',
        email: 'm@x.co',
        name: 'Mona',
        role: UserRole.manager,
        lastLoginAt: 7,
        defaultLocationId: 'loc',
      );
      final copy = AppUser.fromMap(user.toMap());
      expect(copy.isManager, isTrue);
      expect(copy.defaultLocationId, 'loc');
      expect(copy.lastLoginAt, 7);
    });
  });
}
