// ignore_for_file: overridden_fields, camel_case_types

import 'dart:async';
import 'dart:developer';
import 'package:dio/dio.dart';

import '../../../enums/status_code_type.dart';
import '../api.dart';
import '../client_config.dart';
import 'detect_server.dart';

typedef whenComplete = FutureOr<void> Function();

class PostClient<T> extends BaseApi<T> {
  final void Function(bool isUploadingSuccess)? onUploadingFinished;

  PostClient({
    required this.requestPrams,
    required this.serverName,
    this.onUploadingFinished,
    this.onSendProgress,
    this.onReceiveProgress,
  }) : _fromJson = requestPrams.response.fromJson,
       _valueOnSuccess = requestPrams.response.returnValueOnSuccess,
       _queryParameters = requestPrams.queryParameters,
       _data = requestPrams.data,
       _extraHeaders = requestPrams.extraHeaders,
       _endpoint = requestPrams.endpoint,
       _receiveTimeout = requestPrams.receiveTimeout,
       _sendTimeout = requestPrams.sendTimeout,
       super(serverName);
  final Stopwatch stopWatch = Stopwatch();
  final RequestConfig<T> requestPrams;

  final ProgressCallback? onSendProgress;
  final ProgressCallback? onReceiveProgress;
  final Duration? _receiveTimeout;
  final Duration? _sendTimeout;
  final Map<String, dynamic>? _extraHeaders;
  final FromJson<T>? _fromJson;
  final T? _valueOnSuccess;
  final dynamic _queryParameters;
  final dynamic _data;
  final String _endpoint;
  // ignore: annotate_overrides
  final ServerName serverName;

  @override
  Future<T> call() async {
    try {
      final baseUri = getBaseUriForSpecificServer(serverName);
      //todo just in case the server is Cloudinary i want to clear the header
      if (serverName == ServerName.cloudinary) {
        options = Options();
        client.options.headers = {};
        // Fluttertoast.showToast(msg: client.options.headers.toString());
      }
      stopWatch.start();
      // ⚠️ لا تُعِد هنا `.catchError` التي كانت تُرجع كائن الخطأ نفسه: الدالة
      // تَعِد بـ `Response`، وإرجاع `DioException` منها يجعل الـ runtime يرمي
      // `ArgumentError: The error handler of Future.catchError must return a
      // value of the future's type` — فيُبتلَع الخطأ الأصلي ويحلّ محلّه خطأ
      // آخر. فيصل كل رد غير 2xx إلى `handlingExceptionRequest` كخطأ
      // مجهول لا كـ DioException، فيسقط في الـ catch العام ويخرج بـ
      // `statusCode: 400` ورسالة عامة — أي أن **كل** رموز الحالة الحقيقية
      // (401 · 410 · 422 · 409 …) ورسائل الخادم كانت تضيع في طلبات POST وحدها
      // (باقي العملاء get/put/patch/delete سليمة لأنها تترك الاستثناء يمرّ).
      //
      // هنا نترك DioException يصعد كما هو، ونكتفي بإشعار رفع الملف بالفشل.
      late final Response response;
      try {
        response = await client.postUri(
          Uri(
            host: baseUri.host,
            scheme: baseUri.scheme,
            path: _endpoint,
            queryParameters: _queryParameters,
          ),
          options: options.copyWith(
            receiveTimeout: _receiveTimeout ?? options.receiveTimeout,
            sendTimeout: _sendTimeout ?? options.sendTimeout,
            // خريطة جديدة لهذا الطلب وحده: `addAll` كانت تكتب داخل خريطة
            // ترويسات Dio المفرد، فتبقى الترويسة على كل الطلبات اللاحقة —
            // وهذا يسرّب أسرارًا لجهات لا تحتاجها (برهان الوجه أحادي
            // الاستخدام، مفتاح التاجر) وقد يُبطلها الخادم.
            headers: _extraHeaders != null
                ? {...?options.headers, ..._extraHeaders}
                : options.headers,
          ),
          data: _data,
          onSendProgress: onSendProgress,
          onReceiveProgress: onReceiveProgress,
        );
        stopWatch.stop();
        log('request time: ${stopWatch.elapsed.toString()}');
        onUploadingFinished?.call(true);
      } catch (_) {
        stopWatch.stop();
        onUploadingFinished?.call(false);
        rethrow;
      }

      if (response.statusCode == StatusCode.operationSucceeded.code ||
          response.statusCode == StatusCode.createdSucceeded.code ||
          response.statusCode == 204) {
        if (_fromJson == null) {
          return await Future.value(_valueOnSuccess);
        }

        return _fromJson(response.data);
      } else {
        throw getException(
          statusCode: response.statusCode!,
          message: response.data['message'] ?? response.data['status'],
        );
      }
    } catch (exception) {
      rethrow;
    }
  }
}
