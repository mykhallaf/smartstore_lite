class AppException implements Exception {
  final String message;
  final String? code;

  const AppException(this.message, {this.code});

  @override
  String toString() => message;
}

class NetworkException extends AppException {
  const NetworkException([
    super.message = 'No internet connection. Working in offline mode.',
  ]) : super(code: 'NETWORK_ERROR');
}

class ProductNotFoundException extends AppException {
  final String barcode;

  const ProductNotFoundException(this.barcode)
      : super(
          'Product with barcode $barcode was not found. You can enter its details manually.',
          code: 'PRODUCT_NOT_FOUND',
        );
}

class ApiServerException extends AppException {
  const ApiServerException([
    super.message = 'Product service is temporarily unavailable. Please try again.',
  ]) : super(code: 'SERVER_ERROR');
}

class ValidationException extends AppException {
  const ValidationException(super.message) : super(code: 'VALIDATION_ERROR');
}

class PermissionDeniedException extends AppException {
  const PermissionDeniedException([
    super.message = 'Only a manager can perform this action.',
  ]) : super(code: 'PERMISSION_DENIED');
}

class InsufficientStockException extends AppException {
  const InsufficientStockException([
    super.message = 'Stock out quantity cannot exceed available stock.',
  ]) : super(code: 'INSUFFICIENT_STOCK');
}

/// The API answered HTTP 429: too many requests. Waiting a moment helps.
class RateLimitException extends AppException {
  const RateLimitException([
    super.message =
        'The product service is busy. Please wait a moment and try again.',
  ]) : super(code: 'RATE_LIMITED');
}
