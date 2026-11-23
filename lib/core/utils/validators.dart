class Validators {
  static bool isValidEan13(String barcode) {
    final cleaned = barcode.trim();
    if (!RegExp(r'^\d{13}$').hasMatch(cleaned)) {
      return false;
    }

    int sum = 0;
    for (int i = 0; i < 12; i++) {
      final digit = int.parse(cleaned[i]);
      if (i % 2 == 0) {
        sum += digit;
      } else {
        sum += digit * 3;
      }
    }

    final checkDigit = (10 - (sum % 10)) % 10;
    return checkDigit == int.parse(cleaned[12]);
  }

  static String? validateBarcode(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Barcode is required';
    }
    if (!isValidEan13(value)) {
      return 'Enter a valid 13-digit EAN-13 barcode';
    }
    return null;
  }

  static String? validateRequiredText(String? value, String fieldName) {
    if (value == null || value.trim().isEmpty) {
      return '$fieldName is required';
    }
    return null;
  }

  static String? validatePositiveQuantity(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Quantity is required';
    }
    final parsed = int.tryParse(value.trim());
    if (parsed == null || parsed <= 0) {
      return 'Quantity must be a positive whole number';
    }
    return null;
  }

  static String? validatePrice(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Price is required';
    }
    final parsed = double.tryParse(value.trim());
    if (parsed == null || parsed <= 0) {
      return 'Price must be greater than zero';
    }
    return null;
  }

  static String? validateTransferLocations(
    String? fromLocationId,
    String? toLocationId,
  ) {
    if (fromLocationId == null || fromLocationId.isEmpty) {
      return 'Select source location';
    }
    if (toLocationId == null || toLocationId.isEmpty) {
      return 'Select destination location';
    }
    if (fromLocationId == toLocationId) {
      return 'Source and destination locations must differ';
    }
    return null;
  }

  static String? validateStockOut(int requestedQty, int availableQty) {
    if (requestedQty <= 0) {
      return 'Quantity must be greater than zero';
    }
    if (requestedQty > availableQty) {
      return 'Insufficient stock (available: $availableQty)';
    }
    return null;
  }
}
