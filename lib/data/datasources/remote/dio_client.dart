import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../../core/config/app_config.dart';
import '../../../core/errors/app_exceptions.dart';

/// The one configured Dio client of the app.
///
/// Base URL, timeouts and default headers come from [AppConfig], which is
/// filled from `--dart-define` values. Interceptor order matters:
///
/// 1. [LogInterceptor]        - dev builds only, so it sees every attempt.
/// 2. [HeaderInterceptor]     - adds the custom User-Agent.
/// 3. [RetryInterceptor]      - retries timeouts and 5xx with backoff.
/// 4. [ErrorMappingInterceptor] - turns whatever is left into [AppException]s.
class DioClient {
  late final Dio dio;
  final AppConfig config;

  /// [retryDelay] decides how long to wait before retry number `attempt`
  /// (1, 2, ...). Tests pass a zero delay so they do not sleep.
  DioClient(this.config, {Duration Function(int attempt)? retryDelay}) {
    dio = Dio(
      BaseOptions(
        baseUrl: config.openFoodFactsBaseUrl,
        connectTimeout: config.connectTimeout,
        receiveTimeout: config.receiveTimeout,
        headers: config.defaultHeaders,
      ),
    );

    dio.interceptors.addAll([
      if (config.isDev)
        LogInterceptor(
          requestBody: true,
          responseBody: true,
          logPrint: (obj) => debugPrint(obj.toString()),
        ),
      HeaderInterceptor(config.userAgent),
      RetryInterceptor(dio, retryDelay: retryDelay),
      ErrorMappingInterceptor(),
    ]);
  }
}

/// Adds the User-Agent that Open Food Facts asks every application to send.
class HeaderInterceptor extends Interceptor {
  final String userAgent;

  HeaderInterceptor(this.userAgent);

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.headers['User-Agent'] = userAgent;
    handler.next(options);
  }
}

/// Retries a failed GET after a timeout or a 5xx answer, waiting longer each
/// time (exponential backoff: 500 ms, 1 s, ...). 4xx answers are never
/// retried: asking again cannot fix them.
class RetryInterceptor extends Interceptor {
  final Dio dio;
  final Duration Function(int attempt) _delayFor;

  static const int maxRetries = 2;

  RetryInterceptor(this.dio, {Duration Function(int attempt)? retryDelay})
      : _delayFor = retryDelay ?? defaultDelay;

  /// 500 ms for the first retry, 1 s for the second.
  static Duration defaultDelay(int attempt) =>
      Duration(milliseconds: 500 * (1 << (attempt - 1)));

  /// True for the failures a second try can fix.
  static bool isRetryable(DioException err) {
    final status = err.response?.statusCode;
    return err.type == DioExceptionType.connectionTimeout ||
        err.type == DioExceptionType.sendTimeout ||
        err.type == DioExceptionType.receiveTimeout ||
        (status != null && status >= 500);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final attempt = (err.requestOptions.extra['retry_attempt'] as int?) ?? 0;

    if (err.requestOptions.method == 'GET' &&
        isRetryable(err) &&
        attempt < maxRetries) {
      final nextAttempt = attempt + 1;
      err.requestOptions.extra['retry_attempt'] = nextAttempt;
      await Future<void>.delayed(_delayFor(nextAttempt));

      try {
        final response = await dio.fetch<dynamic>(err.requestOptions);
        return handler.resolve(response);
      } on DioException catch (retryError) {
        return handler.next(retryError);
      }
    }

    handler.next(err);
  }
}

/// Converts Dio errors and Open Food Facts' own "status: 0" answer into the
/// app's [AppException] types, each with a message the user can read.
class ErrorMappingInterceptor extends Interceptor {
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
        err.type == DioExceptionType.sendTimeout ||
        err.type == DioExceptionType.receiveTimeout) {
      mapped = const NetworkException();
    } else if (statusCode == 404) {
      final pathSegments = err.requestOptions.path.split('/');
      final barcode = pathSegments.isNotEmpty
          ? pathSegments.last.replaceAll('.json', '')
          : '';
      mapped = ProductNotFoundException(barcode);
    } else if (statusCode == 429) {
      mapped = const RateLimitException();
    } else if (statusCode != null && statusCode >= 500) {
      mapped = const ApiServerException();
    } else if (statusCode != null && statusCode >= 400) {
      mapped = AppException(
        'The product service could not handle this request (error $statusCode).',
        code: 'HTTP_$statusCode',
      );
    } else {
      mapped = const AppException(
        'Something went wrong while contacting the product service.',
        code: 'UNKNOWN_NETWORK_ERROR',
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
