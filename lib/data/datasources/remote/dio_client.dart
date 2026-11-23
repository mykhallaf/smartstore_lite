import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../../core/config/app_config.dart';
import '../../../core/errors/app_exceptions.dart';

class DioClient {
  late final Dio dio;
  final AppConfig config;

  DioClient(this.config) {
    dio = Dio(
      BaseOptions(
        baseUrl: config.openFoodFactsBaseUrl,
        connectTimeout: config.connectTimeout,
        receiveTimeout: config.receiveTimeout,
        headers: {
          'Accept': 'application/json',
        },
      ),
    );

    dio.interceptors.addAll([
      _HeaderInterceptor(config.userAgent),
      _RetryInterceptor(dio),
      _ErrorMappingInterceptor(),
      if (config.isDev)
        LogInterceptor(
          requestBody: true,
          responseBody: true,
          logPrint: (obj) => debugPrint(obj.toString()),
        ),
    ]);
  }
}

class _HeaderInterceptor extends Interceptor {
  final String userAgent;

  _HeaderInterceptor(this.userAgent);

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.headers['User-Agent'] = userAgent;
    handler.next(options);
  }
}

class _RetryInterceptor extends Interceptor {
  final Dio dio;
  final int maxRetries;

  _RetryInterceptor(this.dio, {this.maxRetries = 2});

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final attempt = (err.requestOptions.extra['retry_attempt'] as int?) ?? 0;
    final shouldRetry = err.type == DioExceptionType.connectionTimeout ||
        err.type == DioExceptionType.receiveTimeout ||
        (err.response?.statusCode != null && err.response!.statusCode! >= 500);

    if (shouldRetry && attempt < maxRetries) {
      final nextAttempt = attempt + 1;
      err.requestOptions.extra['retry_attempt'] = nextAttempt;
      await Future<void>.delayed(Duration(milliseconds: 500 * nextAttempt));

      try {
        final response = await dio.fetch(err.requestOptions);
        return handler.resolve(response);
      } on DioException catch (retryError) {
        return handler.next(retryError);
      }
    }

    handler.next(err);
  }
}

class _ErrorMappingInterceptor extends Interceptor {
  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    final data = response.data;
    if (data is Map<String, dynamic> && data['status'] == 0) {
      final code = data['code']?.toString() ?? '';
      return handler.reject(
        DioException(
          requestOptions: response.requestOptions,
          response: response,
          type: DioExceptionType.badResponse,
          error: ProductNotFoundException(code),
        ),
      );
    }
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    if (err.error is AppException) {
      return handler.next(err);
    }

    final statusCode = err.response?.statusCode;
    final AppException mapped;

    if (err.type == DioExceptionType.connectionError ||
        err.type == DioExceptionType.connectionTimeout ||
        err.type == DioExceptionType.receiveTimeout) {
      mapped = const NetworkException();
    } else if (statusCode == 404) {
      final pathSegments = err.requestOptions.path.split('/');
      final barcode = pathSegments.isNotEmpty
          ? pathSegments.last.replaceAll('.json', '')
          : '';
      mapped = ProductNotFoundException(barcode);
    } else if (statusCode != null && statusCode >= 500) {
      mapped = const ApiServerException();
    } else {
      mapped = AppException(
        err.message ?? 'Unexpected network error occurred.',
      );
    }

    handler.next(
      DioException(
        requestOptions: err.requestOptions,
        response: err.response,
        type: err.type,
        error: mapped,
      ),
    );
  }
}
