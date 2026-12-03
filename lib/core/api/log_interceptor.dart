import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:get_it/get_it.dart';
import 'package:rdb/common/constant/configuration/wallet_url_routes.dart';
import 'package:rdb/common/helper/show_message.dart';
import 'package:rdb/features/authentication/presentation/manager/auth_bloc.dart';
import '../../enums/status_code_type.dart';
import '../domin/repositories/prefs_repository.dart';
import 'api.dart';

enum _StatusType { succeed, failed }

class LoggerInterceptor extends Interceptor with HandlingExceptionRequest {
  final PrefsRepository _prefsRepository = GetIt.I<PrefsRepository>();

  /// مفاتيح لا تُطبع قيمتها أبدًا — لا في سجلّ التطوير.
  ///
  /// السجلّ محصور بـ `kDebugMode` فلا يصل الإصدار، لكنه يُقرأ عبر `adb` ويُلصق
  /// في المحادثات وتقارير الأعطال. وقد طُبعت بالفعل اعتمادات AWS كاملة من
  /// `reverify/credentials` (`secretAccessKey` و`sessionToken`) وتوكنات
  /// المصادقة من الترويسات. الإخفاء هنا يقطع ذلك من جذره.
  static const Set<String> _secretKeys = {
    'authorization',
    'x-step-token',
    'x-face-step-token',
    'accesskeyid',
    'secretaccesskey',
    'sessiontoken',
    'steptoken',
    'resettoken',
    'token',
    'accesstoken',
    'refreshtoken',
    'wallettoken',
    'passcode',
    'livefaceimagedata',
  };

  /// يستبدل قيم المفاتيح الحسّاسة بطولها فقط — يكفي للتشخيص («وصلت؟ كم طولها؟»)
  /// ولا يكشف السرّ.
  static Object? _redact(Object? value) {
    if (value is Map) {
      return value.map((key, item) {
        final isSecret = _secretKeys.contains(key.toString().toLowerCase());
        return MapEntry(
          key,
          isSecret ? '«محجوب:${item.toString().length} حرفًا»' : _redact(item),
        );
      });
    }
    if (value is List) return value.map(_redact).toList();
    return value;
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (kDebugMode) {
      prettyPrinterI(
        "***|| INFO Request ${options.path} ||***"
        "\n HTTP Method: ${options.method}"
        "\n token : ${_redact({HttpHeaders.authorizationHeader: options.headers[HttpHeaders.authorizationHeader]})}"
        "\n param : ${_redact(options.data)}"
        "\n url: ${options.path}"
        "\n Header: ${_redact(options.headers)}"
        "\n timeout: ${options.connectTimeout! ~/ 1000}s",
      );
    }

    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    if (kDebugMode) {
      log(_redact(response.data).toString());
      _StatusType statusType;
      if (response.statusCode == StatusCode.operationSucceeded.code ||
          response.statusCode == StatusCode.createdSucceeded.code ||
          response.statusCode == 204) {
        statusType = _StatusType.succeed;
      } else {
        statusType = _StatusType.failed;
      }
      final requestRoute = response.requestOptions.path;

      if (statusType == _StatusType.failed) {
        prettyPrinterError(
          '***|| ${statusType.name.toUpperCase()} Response into -> $requestRoute ||***',
        );
      } else {
        prettyPrinterV(
          '***|| ${statusType.name.toUpperCase()} Response into -> $requestRoute ||***',
        );
      }
      prettyPrinterWtf(
        "***|| INFO Response Request $requestRoute ${statusType == _StatusType.succeed ? '✊' : ''} ||***"
        "\n Status code: ${response.statusCode}"
        "\n Status message: ${response.statusMessage}"
        "\n Data: ${_redact(response.data)}",
      );
    }
    //////////////////// For analytics /////////////////////////////

    // FirebaseAnalyticsService.logEventForSession(
    //   eventName: AnalyticsEventsConst.programmingEvent,
    //   executedEventName: AnalyticsButtonsEventNameConst.apiResponseEvent,
    //   isForApi: true,
    //   extraParams: {
    //     'api_url':
    //         apiPath.length > 100 ? '${apiPath.substring(0, 96)}...' : apiPath,
    //     'api_status': apiStatus,
    //   },
    // );
    /////////////////////////////////////////////////////
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    try {
      // إضافة كود الخطأ للـresponse حتى يصل للـBloc

      // if (err.response?.statusCode == 400) {
      //   showMessage(jsonDecode(err.response.toString())["message"].toString(),
      //       foreGroundColor: Colors.white,
      //       backGroundColor: Colors.black,
      //       showInRelease: true,
      //       timeShowing: Toast.LENGTH_LONG);
      // }
      if ((err.response?.statusCode == 400) &&
          (err.requestOptions.path.contains("phone/verify"))) {
        GetIt.I<AuthBloc>().add(
          SaveErrorSigneInVerify(
            error:
                jsonDecode(err.response.toString())["message"] ??
                "ServerException",
          ),
        );
      }
      if ((err.response?.statusCode == 400 ||
              err.response?.statusCode == 422) &&
          (!(err.requestOptions.path.contains("phone/verify"))) &&
          (!(err.requestOptions.path.contains("send-otp")))) {
        showMessage(
          jsonDecode(err.response.toString())["message"] is List
              ? jsonDecode(err.response.toString())["message"][0]
              : jsonDecode(err.response.toString())["message"],
          foreGroundColor: Colors.white,
          backGroundColor: Colors.black,
          hasError: true,
          showInRelease: true,
        );
      }

      if ((jsonDecode(
                err.response.toString(),
              )["message"].toString().contains("Unauth") ||
              jsonDecode(err.response.toString())["code"].toString() == "401" ||
              jsonDecode(err.response.toString())["statusCode"].toString() ==
                  "401") &&
          (err.requestOptions.path.contains(dotenv.env['WALLET_URL']!))) {
        // _prefsRepository.setWalletToken("");
        if (!(err.requestOptions.path.contains(
          WalletEndPoints.switchToAppEP,
        ))) {
          GetIt.I<AuthBloc>().add(RefreshTokenEvent());
        }
      }

      if ((jsonDecode(
                err.response.toString(),
              )["message"].toString().contains("Unauth") ||
              jsonDecode(err.response.toString())["code"].toString() == "401" ||
              jsonDecode(err.response.toString())["statusCode"].toString() ==
                  "401") &&
          !(_prefsRepository.isTokenExpired ?? false)) {
        _prefsRepository.setVerifiedPhonePeforeExpiredToken(
          _prefsRepository.isVerifiedPhone ?? false,
        );

        _prefsRepository.setTokenExpired(true);

        _prefsRepository.setVerifiedPhone(false);
      }
      // ignore: empty_catches
    } catch (e) {}
    // ignore: empty_catches
    try {} catch (e) {}

    if (kDebugMode) {
      prettyPrinterError(
        "***|| SOMETHING ERROR 💔 ||***"
        "\n url: ${err.requestOptions.path}"
        "\n error: ${err.error}"
        "\n response: ${err.response}"
        "\n message: ${err.message}"
        "\n type: ${err.type}"
        "\n stackTrace: ${err.stackTrace}",
      );
    }
    // GetIt.I<Dio>().post('${ChatUrls.baseUrl}/${ChatEndPoints.createBugEP}', data: {
    //   "user_id": _prefsRepository.myChatId,
    //   "title": "request error",
    //   "description": err.toString()
    // });

    //String apiPath = err.requestOptions.path;
    // FirebaseAnalyticsService.logEventForSession(
    //   eventName: AnalyticsEventsConst.programmingEvent,
    //   executedEventName: AnalyticsButtonsEventNameConst.apiResponseEvent,
    //   isForApi: true,
    //   extraParams: {
    //     'api_url':
    //         apiPath.length > 100 ? '${apiPath.substring(0, 96)}...' : apiPath,
    //     'api_status': 'Failed',
    //   },
    // );

    //  handler.next(err);

    // إضافة كود الخطأ للـdata

    Map<String, dynamic> errorData = {
      'error_code': err.response?.statusCode ?? 0,
      'error_message': err.message ?? "",
      'error_type': err.type.toString(),
      'original_data': err.response?.data is FormData
          ? {'data': 'FormData'}
          : err.response?.data ?? {},
    };

    // إنشاء response جديد مع معلومات الخطأ
    Response errorResponse = Response(
      requestOptions: err.requestOptions,
      statusCode: err.response?.statusCode ?? 0,
      statusMessage: err.response?.statusMessage ?? "",
      data: errorData,
      headers: err.response?.headers,
    );

    // إرسال الـresponse بدلاً من الـerror
    handler.resolve(errorResponse);
  }
}
