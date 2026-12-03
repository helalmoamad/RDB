import 'package:flutter/services.dart';
import 'package:trydos_wallet/trydos_wallet.dart';
import 'package:flutter/foundation.dart';
import 'package:rdb/features/authentication/data/models/reset_passcode_models.dart';

/// سبب فشل الكاشف الأصلي — مشتقّ من رموز `PlatformException` التي يرفعها
/// الجانبان (Kotlin/Swift). نُصنّفه هنا لتعرضه الشاشة برسالة مفهومة.
enum FaceLivenessErrorKind {
  /// إذن الكاميرا مرفوض أو محجوب.
  cameraBlocked,

  /// الكاميرا أبطأ من الحدّ الذي يتطلّبه البثّ.
  cameraTooSlow,

  /// الجهاز بالعرض — AWS يفشل في الوضع الأفقي (§7.3).
  landscape,

  /// ألغى المستخدم أو أغلق النظام الشاشة.
  cancelled,

  /// الجانب الأصلي غير موجود في هذه النسخة من التطبيق.
  unavailable,

  /// أي فشل تهيئة آخر.
  setupFailed,
}

class FaceLivenessException implements Exception {
  FaceLivenessException(this.kind, {this.code, this.message});

  final FaceLivenessErrorKind kind;
  final String? code;
  final String? message;

  @override
  String toString() => 'FaceLivenessException($kind, code: $code, $message)';
}

/// يُرجع اعتمادات AWS المؤقّتة عند طلب الجانب الأصلي لها.
typedef FaceLivenessCredentialsProvider = Future<ReverifyCredentials>
    Function();

/// واجهة Dart لكاشف AWS Face Liveness الأصلي **الخاصّ بنا**.
///
/// الجانب الأصلي في `android/app/src/main/kotlin/com/rdb/www/`:
/// `FaceLivenessActivity.kt` (Compose) و`MainActivity.kt` (القناة).
///
/// لماذا بنيناه بدل استخدام ما في حزمة `trydos_wallet`: مسارها الأصلي **غير
/// مستدعى داخلها ولا مُصدَّر** — أي أنه لم يُشغَّل قط — وتصنيفها للأخطاء يقرأ
/// `toString()` من كائن لا يَعرِضه، فيصل سبب كل فشل كهوية كائن بلا معنى
/// (`...FaceLivenessDetectionException@2dd94a7`). نسختنا تقرأ الحقول المعلَنة
/// وسلسلة `cause` وتطبعها، فأي فشل يقول سببه.
class FaceLivenessChannel {
  FaceLivenessChannel({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  /// يجب أن يطابق `LIVENESS_CHANNEL` في `MainActivity.kt`.
  static const String channelName = 'com.rdb.www/face_liveness';

  /// هل شاشة الكاشف الأصلية في المقدّمة الآن؟
  ///
  /// **لازمة لا زينة.** الكاشف نشاط أصلي منفصل، ففتحه يجعل Flutter يرى
  /// `inactive/hidden` فيظنّ التطبيق ذهب إلى الخلفية. عندها كان
  /// `AppLifecycleManager` يضبط `shouldShowPin` ويستدعي `router.go(...)`،
  /// فتعود `MainActivity` إلى المقدّمة وتسحب التركيز من شاشة AWS، فتُغلق
  /// الكاميرا ويسقط البثّ بـ `SETUP_FAILED` قبل ترميز إطار واحد.
  ///
  /// من يراقب دورة الحياة يفحص هذه الراية ويتجاهل الانتقال بينما هي `true`.
  static bool get isPresenting => _presenting;
  static bool _presenting = false;

  /// **المصدر الوحيد لقرار «شاشة أصلية في المقدّمة»** — يستخدمه كل مراقب
  /// لدورة الحياة ولمؤقّت الخمول.
  ///
  /// يجمع رايتين: رايتنا لمسار `reverify`، وراية حزمة المحفظة لمسار تسجيل
  /// KYC (تفتح الكاشف عبر قناتها لا قناتنا).
  ///
  /// ⚠️ **وله سقف زمني، وهذا جوهره لا احتياط فيه.** الراية تعطّل قفل
  /// التطبيق و`FLAG_SECURE` معاً، فإن عَلِقت `true` بقي التطبيق بلا حماية إلى
  /// إعادة التشغيل. وقد حدث فعلاً: نتيجة النشاط الأصلي لم تصل Dart في حزمة
  /// المحفظة، فبقيت رايتها مرفوعة، ورُصد في السجلّ انتقال المستخدم إلى تطبيق
  /// آخر بلا قفل ولا إخفاء محتوى.
  ///
  /// تحدٍّ كامل (إضاءة + بثّ) لا يتجاوز نصف دقيقة، فدقيقتان سخاء. وبعدهما
  /// تُستأنف الحماية مهما قالت الراية: **لا نُعلّق أمن التطبيق على راية
  /// يملكها طرف آخر.**
  static bool get nativeScreenInForeground {
    final raised = _presenting || TrydosWallet.isPresentingNativeScreen;
    if (!raised) {
      _raisedSince = null;
      return false;
    }
    final since = _raisedSince ??= DateTime.now();
    if (DateTime.now().difference(since) <= _foregroundCap) return true;

    debugPrint(
      '⚠️ راية الشاشة الأصلية عالقة منذ ${_foregroundCap.inMinutes} دقيقتين — '
      'تُستأنف حماية الخلفية رغمها',
    );
    return false;
  }

  static DateTime? _raisedSince;
  static const Duration _foregroundCap = Duration(minutes: 2);

  final MethodChannel _channel;

  /// مضبوط طوال نداء [present] الواحد فقط. الجانب الأصلي قد يطلب الاعتمادات
  /// أكثر من مرّة: نافذة STS تنتهي بعد ~900 ثانية وقد تُغلق أثناء التحدّي.
  FaceLivenessCredentialsProvider? _activeProvider;
  bool _handlerInstalled = false;

  /// هل الجانب الأصلي مبنيّ في هذه النسخة؟
  Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// يعرض التحدّي ملء الشاشة ويكتمل حين تنتهي الجلسة.
  ///
  /// اكتماله **لا يعني النجاح** — الحكم لـ AWS ويُقرأ عبر
  /// `POST reverify/verify {challengeId, sessionId}` بعده. يرمي
  /// [FaceLivenessException] عند الإلغاء أو فشل التهيئة.
  /// [languageCode] لغة واجهة شاشة AWS (`ar` · `en` · `ku` · `tr`).
  ///
  /// تُمرَّر صراحةً لأن نصوص المكوّن موارد Android، وAndroid يختارها بـ**لغة
  /// النظام** لا بلغة التطبيق التي نغيّرها داخليًا. بدونها تظهر الشاشة
  /// بالإنجليزية مهما اختار المستخدم.
  Future<void> present({
    required String sessionId,
    required String region,
    required String languageCode,
    required FaceLivenessCredentialsProvider credentialsProvider,
  }) async {
    _installHandler();
    _activeProvider = credentialsProvider;
    _presenting = true;
    try {
      await _channel.invokeMethod<void>('present', <String, dynamic>{
        'sessionId': sessionId,
        'region': region,
        'languageCode': languageCode,
      });
    } on MissingPluginException catch (e) {
      throw FaceLivenessException(
        FaceLivenessErrorKind.unavailable,
        message: e.message,
      );
    } on PlatformException catch (e) {
      throw FaceLivenessException(
        _kindFromCode(e.code),
        code: e.code,
        message: e.message,
      );
    } finally {
      _activeProvider = null;
      // تُرفع بعد عودة الكاشف بقليل: دورة حياة Flutter تصل `resumed` بعد
      // انتهاء `present`، ورفعها فورًا يُعيد المشكلة على آخر حدث.
      Future<void>.delayed(const Duration(milliseconds: 800), () {
        _presenting = false;
      });
    }
  }

  void _installHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler(_onNativeCall);
  }

  /// يخدم `AWSCredentialsProvider` في الجانب الأصلي.
  Future<Object?> _onNativeCall(MethodCall call) async {
    if (call.method != 'getCredentials') {
      throw MissingPluginException('Unknown method ${call.method}');
    }

    final provider = _activeProvider;
    if (provider == null) {
      // طُلبت بعد انتهاء الجلسة — لا شيء مشروع نقدّمه.
      throw PlatformException(
        code: 'NO_PROVIDER',
        message: 'No liveness run is active.',
      );
    }

    final ReverifyCredentials credentials;
    try {
      credentials = await provider();
    } catch (e) {
      // تصل إلى الـ SDK كفشل اعتمادات فينهي الجلسة ويعود إلى present كخطأ،
      // بدل أن تتجمّد الكاميرا بانتظار ردّ لا يأتي.
      throw PlatformException(
        code: 'CREDENTIALS_FAILED',
        message: e.toString(),
      );
    }

    if (!credentials.isComplete) {
      throw PlatformException(
        code: 'CREDENTIALS_FAILED',
        message: 'Incomplete STS credentials.',
      );
    }
    return credentials.toChannelMap();
  }

  static FaceLivenessErrorKind _kindFromCode(String code) {
    switch (code) {
      case 'CAMERA_PERMISSION':
      case 'CAMERA_BLOCKED':
        return FaceLivenessErrorKind.cameraBlocked;
      case 'CAMERA_TOO_SLOW':
      case 'FRAMERATE':
        return FaceLivenessErrorKind.cameraTooSlow;
      case 'LANDSCAPE':
      case 'MOBILE_LANDSCAPE_ERROR':
        return FaceLivenessErrorKind.landscape;
      case 'CANCELLED':
        return FaceLivenessErrorKind.cancelled;
      default:
        return FaceLivenessErrorKind.setupFailed;
    }
  }
}
