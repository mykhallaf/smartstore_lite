import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/core/config/app_config.dart';
import 'package:smartstore_lite/core/errors/app_exceptions.dart';
import 'package:smartstore_lite/data/datasources/remote/dio_client.dart';
import 'package:smartstore_lite/data/datasources/remote/open_food_facts_service.dart';

/// Stands in for the network: nothing here needs internet.
class _Adapter implements HttpClientAdapter {
  int calls = 0;
  RequestOptions? last;
  Future<ResponseBody> Function(RequestOptions options, int call) handler =
      (_, __) async => _json({'status': 1, 'product': {'product_name': 'M'}});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    calls++;
    last = options;
    return handler(options, calls);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Map<String, dynamic> body, {int status = 200}) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

DioException _timeout(RequestOptions o, DioExceptionType type) =>
    DioException(requestOptions: o, type: type);

void main() {
  AppConfig config({String env = 'dev'}) => AppConfig.forEnvironment(
        env,
        baseUrl: 'https://example.test',
        userAgent: 'SmartStoreLite-Test/1.0',
      );

  late List<int> delaysAsked;
  late _Adapter adapter;
  late DioClient client;
  late OpenFoodFactsService service;

  setUp(() {
    delaysAsked = [];
    adapter = _Adapter();
    client = DioClient(config(), retryDelay: (attempt) {
      delaysAsked.add(attempt);
      return Duration.zero;
    });
    client.dio.httpClientAdapter = adapter;
    service = OpenFoodFactsService(client.dio);
  });

  group('Configuration', () {
    test('base URL, timeouts and default headers come from AppConfig', () {
      final c = AppConfig.forEnvironment(
        'prod',
        baseUrl: 'https://off.test',
        timeoutMs: 3000,
        acceptLanguage: 'ar',
      );
      final dio = DioClient(c).dio;
      expect(dio.options.baseUrl, 'https://off.test');
      expect(dio.options.connectTimeout, const Duration(seconds: 3));
      expect(dio.options.receiveTimeout, const Duration(seconds: 3));
      expect(dio.options.headers['Accept'], 'application/json');
      expect(dio.options.headers['Accept-Language'], 'ar');
    });

    test('dev and prod have different timeout defaults', () {
      expect(AppConfig.forEnvironment('dev').connectTimeout,
          const Duration(seconds: 20));
      expect(AppConfig.forEnvironment('prod').connectTimeout,
          const Duration(seconds: 10));
      final unknown = AppConfig.forEnvironment('staging');
      expect(unknown.isDev, isFalse);
      expect(unknown.environment, 'prod');
    });

    test('an empty Accept-Language removes the header', () {
      final c = AppConfig.forEnvironment('dev', acceptLanguage: '');
      expect(c.defaultHeaders.containsKey('Accept-Language'), isFalse);
    });
  });

  group('Interceptor 1: logging only in dev', () {
    test('present in dev, absent in prod', () {
      expect(DioClient(config()).dio.interceptors.whereType<LogInterceptor>(),
          hasLength(1));
      expect(
          DioClient(config(env: 'prod'))
              .dio
              .interceptors
              .whereType<LogInterceptor>(),
          isEmpty);
    });

    test('the client has all four interceptor kinds', () {
      final i = client.dio.interceptors;
      expect(i.whereType<HeaderInterceptor>(), hasLength(1));
      expect(i.whereType<RetryInterceptor>(), hasLength(1));
      expect(i.whereType<ErrorMappingInterceptor>(), hasLength(1));
      expect(i.whereType<LogInterceptor>(), hasLength(1));
    });
  });

  group('Interceptor 2: User-Agent header', () {
    test('every request carries the custom User-Agent', () async {
      await service.fetchProductByBarcode('3017620422003');
      expect(adapter.last!.headers['User-Agent'], 'SmartStoreLite-Test/1.0');
    });

    test('the request goes to the v2 product endpoint with a fields filter',
        () async {
      await service.fetchProductByBarcode('3017620422003');
      expect(adapter.last!.path, '/api/v2/product/3017620422003.json');
      expect(adapter.last!.queryParameters['fields'], contains('product_name'));
    });
  });

  group('Interceptor 3: error mapping', () {
    test('HTTP 404 becomes ProductNotFoundException with the barcode',
        () async {
      adapter.handler = (_, __) async => _json({'status': 0}, status: 404);
      await expectLater(
        service.fetchProductByBarcode('999'),
        throwsA(isA<ProductNotFoundException>()
            .having((e) => e.barcode, 'barcode', '999')),
      );
    });

    test('HTTP 200 with "status": 0 becomes ProductNotFoundException',
        () async {
      adapter.handler =
          (_, __) async => _json({'status': 0, 'code': '12345'});
      await expectLater(
        service.fetchProductByBarcode('12345'),
        throwsA(isA<ProductNotFoundException>()),
      );
    });

    test('HTTP 429 becomes RateLimitException and is not retried', () async {
      adapter.handler = (_, __) async => _json({}, status: 429);
      await expectLater(
        service.fetchProductByBarcode('1'),
        throwsA(isA<RateLimitException>()),
      );
      expect(adapter.calls, 1);
    });

    test('other 4xx answers get a readable message with the code', () async {
      adapter.handler = (_, __) async => _json({}, status: 403);
      await expectLater(
        service.fetchProductByBarcode('1'),
        throwsA(isA<AppException>().having((e) => e.message, 'message',
            contains('403'))),
      );
      expect(adapter.calls, 1, reason: '4xx is never retried');
    });

    test('a lost connection becomes NetworkException', () async {
      adapter.handler = (o, __) async => throw DioException(
            requestOptions: o,
            type: DioExceptionType.connectionError,
          );
      await expectLater(
        service.fetchProductByBarcode('1'),
        throwsA(isA<NetworkException>()),
      );
    });

    test('an unknown failure still gives an AppException message', () async {
      adapter.handler = (o, __) async => throw DioException(
            requestOptions: o,
            type: DioExceptionType.unknown,
          );
      await expectLater(
        service.fetchProductByBarcode('1'),
        throwsA(isA<AppException>()),
      );
    });
  });

  group('Interceptor 4: retry with backoff', () {
    test('a 503 is retried and the third answer succeeds', () async {
      adapter.handler = (_, call) async => call < 3
          ? _json({}, status: 503)
          : _json({
              'status': 1,
              'product': {'product_name': 'Recovered'},
            });
      final product = await service.fetchProductByBarcode('1');
      expect(product.name, 'Recovered');
      expect(adapter.calls, 3);
      expect(delaysAsked, [1, 2]);
    });

    test('gives up after two retries and reports a server error', () async {
      adapter.handler = (_, __) async => _json({}, status: 500);
      await expectLater(
        service.fetchProductByBarcode('1'),
        throwsA(isA<ApiServerException>()),
      );
      expect(adapter.calls, 3, reason: '1 try + 2 retries');
    });

    test('timeouts are retried', () async {
      adapter.handler = (o, call) async {
        if (call < 3) throw _timeout(o, DioExceptionType.receiveTimeout);
        return _json({
          'status': 1,
          'product': {'product_name': 'Late'},
        });
      };
      final product = await service.fetchProductByBarcode('1');
      expect(product.name, 'Late');
      expect(adapter.calls, 3);
    });

    test('a connection timeout that never ends gives NetworkException',
        () async {
      adapter.handler =
          (o, __) async => throw _timeout(o, DioExceptionType.connectionTimeout);
      await expectLater(
        service.fetchProductByBarcode('1'),
        throwsA(isA<NetworkException>()),
      );
      expect(adapter.calls, 3);
    });

    test('a 404 is not retried', () async {
      adapter.handler = (_, __) async => _json({}, status: 404);
      await expectLater(
        service.fetchProductByBarcode('1'),
        throwsA(isA<ProductNotFoundException>()),
      );
      expect(adapter.calls, 1);
    });

    test('only GET requests are retried', () async {
      adapter.handler = (_, __) async => _json({}, status: 503);
      await expectLater(
        client.dio.post<dynamic>('/x', data: {'a': 1}),
        throwsA(isA<DioException>()),
      );
      expect(adapter.calls, 1);
    });

    test('backoff doubles: 500 ms then 1 s', () {
      expect(RetryInterceptor.defaultDelay(1),
          const Duration(milliseconds: 500));
      expect(RetryInterceptor.defaultDelay(2), const Duration(seconds: 1));
    });

    test('isRetryable matches timeouts and 5xx only', () {
      final o = RequestOptions(path: '/');
      expect(
          RetryInterceptor.isRetryable(
              DioException(requestOptions: o, type: DioExceptionType.sendTimeout)),
          isTrue);
      expect(
          RetryInterceptor.isRetryable(DioException(
            requestOptions: o,
            type: DioExceptionType.badResponse,
            response: Response(requestOptions: o, statusCode: 502),
          )),
          isTrue);
      expect(
          RetryInterceptor.isRetryable(DioException(
            requestOptions: o,
            type: DioExceptionType.badResponse,
            response: Response(requestOptions: o, statusCode: 400),
          )),
          isFalse);
      expect(
          RetryInterceptor.isRetryable(DioException(
              requestOptions: o, type: DioExceptionType.cancel)),
          isFalse);
    });
  });
}
