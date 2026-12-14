import 'package:dio/dio.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../models/product_model.dart';

class OpenFoodFactsService {
  final Dio _dio;

  OpenFoodFactsService(this._dio);

  Future<Product> fetchProductByBarcode(String barcode) async =>
      Product.fromOpenFoodFactsJson(barcode, await fetchProductJson(barcode));

  /// The raw response body, so callers can cache it for offline use.
  Future<Map<String, dynamic>> fetchProductJson(String barcode) async {
    try {
      final response = await _dio.get(
        '/api/v2/product/$barcode.json',
        queryParameters: {
          'fields': 'product_name,brands,categories,image_front_url,image_url',
        },
      );

      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      if (e.error is AppException) {
        throw e.error as AppException;
      }
      throw const NetworkException();
    }
  }
}
