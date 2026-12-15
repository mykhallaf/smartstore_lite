import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/core/errors/app_exceptions.dart';
import 'package:smartstore_lite/core/utils/validators.dart';
import 'package:smartstore_lite/services/sync_service.dart';

void main() {
  group('Last-Write-Wins for product uploads', () {
    bool apply(num? current, num incoming) =>
        FirestoreSyncGateway.shouldApplyProductUpdate(
          currentUpdatedAt: current,
          incomingUpdatedAt: incoming,
        );

    test('a product not yet in the cloud is always written', () {
      expect(apply(null, 1), isTrue);
    });

    test('a newer edit replaces an older one', () {
      expect(apply(100, 200), isTrue);
    });

    test('an older edit that uploads late is rejected', () {
      expect(apply(200, 100), isFalse);
    });

    test('an equal timestamp keeps the stored version (stable tie)', () {
      expect(apply(100, 100), isFalse);
    });
  });

  group('EAN-13', () {
    test('accepts real barcodes with a correct check digit', () {
      for (final code in [
        '3017620422003',
        '5449000000996',
        '7622210449283',
        '4006381333931',
        '0000000000000',
      ]) {
        expect(Validators.isValidEan13(code), isTrue, reason: code);
      }
    });

    test('rejects a wrong check digit', () {
      expect(Validators.isValidEan13('3017620422004'), isFalse);
      expect(Validators.isValidEan13('4006381333932'), isFalse);
    });

    test('rejects wrong length and non-digits', () {
      expect(Validators.isValidEan13(''), isFalse);
      expect(Validators.isValidEan13('301762042200'), isFalse);
      expect(Validators.isValidEan13('30176204220033'), isFalse);
      expect(Validators.isValidEan13('30176204220A3'), isFalse);
      expect(Validators.isValidEan13('3017 620422003'), isFalse);
    });

    test('ignores surrounding spaces', () {
      expect(Validators.isValidEan13(' 3017620422003 '), isTrue);
    });

    test('validateBarcode explains what is wrong', () {
      expect(Validators.validateBarcode(null), 'Barcode is required');
      expect(Validators.validateBarcode('  '), 'Barcode is required');
      expect(Validators.validateBarcode('123'), contains('EAN-13'));
      expect(Validators.validateBarcode('3017620422003'), isNull);
    });
  });

  group('Quantity, price and transfer rules', () {
    test('quantity must be a positive whole number', () {
      expect(Validators.validatePositiveQuantity('5'), isNull);
      expect(Validators.validatePositiveQuantity(' 12 '), isNull);
      for (final bad in ['0', '-3', '2.5', 'abc', '', null]) {
        expect(Validators.validatePositiveQuantity(bad), isNotNull,
            reason: '$bad');
      }
    });

    test('price must be above zero', () {
      expect(Validators.validatePrice('0.01'), isNull);
      for (final bad in ['0', '-1', 'free', '', null]) {
        expect(Validators.validatePrice(bad), isNotNull, reason: '$bad');
      }
    });

    test('transfer source and destination must differ', () {
      expect(Validators.validateTransferLocations('a', 'b'), isNull);
      expect(Validators.validateTransferLocations('a', 'a'), isNotNull);
      expect(Validators.validateTransferLocations(null, 'b'), isNotNull);
      expect(Validators.validateTransferLocations('a', ''), isNotNull);
    });

    test('stock out cannot exceed the available quantity', () {
      expect(Validators.validateStockOut(5, 5), isNull);
      expect(Validators.validateStockOut(1, 0), contains('available: 0'));
      expect(Validators.validateStockOut(6, 5), isNotNull);
      expect(Validators.validateStockOut(0, 5), isNotNull);
    });
  });

  group('Exceptions carry friendly messages', () {
    test('product not found names the barcode and offers manual entry', () {
      const e = ProductNotFoundException('123');
      expect(e.barcode, '123');
      expect(e.message, contains('manually'));
      expect(e.code, 'PRODUCT_NOT_FOUND');
    });

    test('rate limit and network messages are not technical', () {
      expect(const RateLimitException().message, isNot(contains('429')));
      expect(const NetworkException().message, contains('offline'));
    });
  });
}
