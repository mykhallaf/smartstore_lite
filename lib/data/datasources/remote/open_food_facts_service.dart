import 'package:dio/dio.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../models/product_model.dart';

class OpenFoodFactsService {
  final Dio _dio;

  OpenFoodFactsService(this._dio);

  Future<Product> fetchProductByBarcode(String barcode) async {
    try {
      final response = await _dio.get(
        '/api/v2/product/$barcode.json',
        queryParameters: {
          'fields': 'product_name,brands,categories,image_front_url,image_url',
        },
      );

      final data = response.data as Map<String, dynamic>;
      return Product.fromOpenFoodFactsJson(barcode, data);
    } on DioException catch (e) {
      if (e.error is AppException) {
        throw e.error as AppException;
      }
      throw const NetworkException();
    }
  }
}
