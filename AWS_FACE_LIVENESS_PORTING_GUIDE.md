# دليل نقل التحقّق بالوجه (AWS Face Liveness) إلى تطبيق Flutter آخر

> **الغرض:** نقل مسار «نسيت رمز المرور ← التحقّق بالوجه» العامل في تطبيق RDB
> إلى تطبيق Flutter آخر، بلا تكرار الأعطال التي كلّفتنا أياماً.
>
> **سلّم هذا الملف إلى Claude في المشروع الهدف.**
>
> **المصدر:** تطبيق RDB — `android/app/src/main/kotlin/com/rdb/www/` و
> `lib/features/authentication/`. كل بند هنا **مختبَر على جهاز**، والأعطال
> المذكورة وقعت فعلاً وشُخِّصت من سجلّ الجهاز.
>
> **التاريخ:** 2026-11-29

---

## ⚠️ اقرأ هذا أولاً — أعراض شائعة وأسبابها

إن كنت تواجه عطلاً الآن، ابدأ من هنا:

| العَرَض | السبب الأرجح | القسم |
|---|---|---|
| **الكاميرا تُفتح ولا يحدث شيء** | جلسة بثّ مزدوجة بسبب إعادة تركيب Compose | **§5.2** ⭐ |
| تُفتح الشاشة ثانية ثم تعود بخطأ | حماية الخلفية/قفل التطبيق تسرق التركيز | **§8** ⭐ |
| `Liveness session is in progress` | نفس §5.2 أو إعادة إنشاء النشاط | §5.2 · §5.3 |
| رسالة خطأ بلا معنى `...@2dd94a7` | `toString()` على نوع لا يَعرِضه | §5.5 |
| `422 LIVENESS_SESSION_REQUIRED` | أُرسلت صورة بدل `sessionId` | §3.4 |
| شاشة AWS بالإنجليزية رغم تغيير اللغة | موارد Android تتبع لغة النظام | **§7.3** ⭐ |
| 401 على نداءات KYC في mid-login | ترويسة خاطئة (`Bearer` بدل `X-Step-Token`) | §3.2 |
| كل أخطاء POST تصل كـ 400 برسالة عامة | `.catchError` يبتلع `DioException` | §9.1 |

---

## 1. ما الذي نبنيه بالضبط

```
المستخدم يضغط «نسيت رمز المرور»
        ↓
1. POST  auth/reset-passcode/{step/}init     → challengeId
        ↓
2. شاشة فحص الإضاءة (لنا)                     ← اختيارية لكن موصى بها
        ↓
3. POST  api/kyc/reverify/start   {challengeId}      → sessionId + region
4. GET   api/kyc/reverify/credentials?challengeId=   → مفاتيح AWS مؤقّتة
5. شاشة AWS الأصلية (بثّ حيّ)                  ← المكوّن الجاهز، لا نكتبه
6. POST  api/kyc/reverify/verify  {challengeId, sessionId} → stepToken
        ↓
7. POST  auth/reset-passcode/{step/}complete  → رمز مرور جديد
```

**قاعدة لا تُكسَر:** لا تُرسَل **صورة** إطلاقاً. المسار أحادي الإطار
(`liveFaceImageData`) أُوقف ويردّ `422 LIVENESS_SESSION_REQUIRED`. الحكم يأتي من
بثّ حيّ وحده.

---

## 2. المتطلّبات

| | القيمة | لماذا |
|---|---|---|
| `minSdk` | **24** | يفرضه Amplify Liveness |
| `compileSdk` | **36** | مكتبات AndroidX التي يجرّها ترفض أقلّ |
| Java | **17** | |
| Kotlin | 2.x (مثلاً 2.3.20) | مُصرِّف Compose يشحن داخل Kotlin من 2.0 |

---

## 3. عقد الـ API

### 3.1 الأساس

```
KYC Worker : https://ramaaz-kyc.yazan-adnof.workers.dev
NestJS     : https://rdb-develop.ramaaz.dev
```

### 3.2 ⭐ الترويسات — أكثر موضع يُخطأ فيه

| الطلب | الوجهة | توكن الدخول | برهان الوجه |
|---|---|---|---|
| `api/kyc/reverify/start` · `credentials` · `verify` | KYC | **`X-Step-Token`** (mid-login) أو `Authorization: Bearer <access token>` (مسجَّل) | — |
| `auth/reset-passcode/step/complete` | NestJS | **`Authorization: Bearer`** | `X-Face-Step-Token` |

ثلاث قواعد:
1. **لا تُرسَل الترويستان معاً** إلى KYC. `X-Step-Token` يفوز إن وُجد.
2. **لا تُرسَل `X-Ramaaz-Tenant`** — غيابها يعني «المستأجر rdb».
3. على `step/complete`: برهان الوجه في **ترويسة** `X-Face-Step-Token` — لا في
   الجسم (`stepUpToken` يُتجاهَل → 403) ولا كـ `resetToken` (توكن فرع الأسئلة
   → 403). الجسم `{passcode}` فقط.

### 3.3 الردود

```jsonc
// start
{ "sessionId": "8f1c…", "region": "us-east-1" }

// credentials  (صلاحية ~15 دقيقة)
{ "accessKeyId": "ASIA…", "secretAccessKey": "…",
  "sessionToken": "…", "expiration": "2026-11-28T10:15:00Z" }

// verify
{ "status": "passed", "stepToken": "…", "faceMatchScore": 97.1, "livenessConfidence": 92.4 }
{ "status": "failed", "reason": "…" }
{ "status": "error", "code": "LIVENESS_FAILED" | "FACE_NOT_DETECTED" | "NO_ENROLLED_SELFIE" }
```

| الرمز | التصرّف |
|---|---|
| `passed` | احمل `stepToken` إلى `complete` |
| `failed` · `LIVENESS_FAILED` · `FACE_NOT_DETECTED` · 500 · 502 | إعادة محاولة — **بجلسة جديدة من `start`** |
| `NO_ENROLLED_SELFIE` | **لا إعادة** — اخرج بسبب |
| 401 | التحدّي منتهٍ/مستهلَك — تحدٍّ جديد من `init` |
| 422 `LIVENESS_SESSION_REQUIRED` | عطل برمجي: أُرسلت صورة |

### 3.4 قواعد ثابتة

- **الجلسة أحادية الاستخدام.** كل محاولة — وكل إعادة — تنادي `start` من جديد.
- **لا تُخزَّن المفاتيح ولا الصور على الجهاز.** `sessionId` و`stepToken` في
  الذاكرة فقط.
- **مزوّد الاعتمادات يُنادي الخادم في كل مرّة.** لا تخزين مؤقّت.
- **عدّاد المحاولات شأن الخادم.** لا تعدّها في التطبيق.

---

## 4. إعداد Gradle

**`android/settings.gradle.kts`** — أضف إضافة Compose بنفس إصدار Kotlin:

```kotlin
id("org.jetbrains.kotlin.plugin.compose") version "2.3.20" apply false
```

**`android/app/build.gradle.kts`**:

```kotlin
plugins {
    id("com.android.application")
    id("kotlin-android")
    id("org.jetbrains.kotlin.plugin.compose")   // ← أضف
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    // … إعدادك القائم …

    // ⚠️ بلا كتلة composeOptions: من Kotlin 2.0 إصدار المُصرِّف هو إصدار
    // Kotlin ويضبطه الـ plugin أعلاه. تثبيت kotlinCompilerExtensionVersion
    // هنا يربط مُصرِّف 1.x بـ Kotlin 2.x.
    buildFeatures { compose = true }
}

dependencies {
    implementation("androidx.activity:activity-compose:1.8.2")
    implementation("androidx.compose.ui:ui:1.6.1")
    implementation("androidx.compose.material3:material3:1.2.0")
    implementation("com.amplifyframework.ui:liveness:1.5.0")
}
```

---

## 5. الجانب الأصلي (Android)

### 5.1 `AndroidManifest.xml`

```xml
<activity
    android:name=".FaceLivenessActivity"
    android:exported="false"
    android:screenOrientation="portrait"
    android:theme="@style/Theme.AppCompat.Light.NoActionBar"
    android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|locale|layoutDirection|fontScale|screenLayout|density|navigation|uiMode" />
```

- **`portrait` إلزامي:** AWS يفشل بـ `MOBILE_LANDSCAPE_ERROR` أفقياً.
- **`configChanges` كامل:** أي نقص يسمح بإعادة إنشاء النشاط → جلسة محروقة.

### 5.2 ⭐⭐ أخطر عطل: إعادة تركيب Compose تبدأ جلسة ثانية

**هذا سبب «الكاميرا تُفتح ولا يحدث شيء».**

❌ **خطأ** — المعاملات تُنشأ داخل نطاق التركيب:

```kotlin
setContent {
    FaceLivenessDetector(
        credentialsProvider = DartCredentialsProvider(),  // كائن جديد كل مرّة
        onComplete = { … },                                // lambda جديدة
        onError = { … },                                   // lambda جديدة
    )
}
```

عند أول إعادة تركيب يرى Compose هويّات مختلفة ويُعيد تشغيل المكوّن من الصفر —
**بثّ ثانٍ على نفس `sessionId`** — فيردّ AWS:

```
ValidationException: Liveness session is in progress. Please wait for it to complete.
```

**الدليل في السجلّ:** `credentials requested` مرّتين خلال ~170ms بينما
`challenge starting` مرّة واحدة.

> ⚠️ **`remember` لا يكفي.** `onComplete` من نوع `Action` و`onError` من نوع
> `Consumer`؛ تحويل اللامبدا إليهما (SAM) يقع **عند موضع النداء** فينتج كائناً
> جديداً رغم التذكّر.

✅ **صواب** — حقول في النشاط، خارج التركيب تماماً:

```kotlin
private val credentials: AWSCredentialsProvider<AWSCredentials> by lazy {
    DartCredentialsProvider()
}

private val onChallengeComplete = Action {
    setResult(Activity.RESULT_OK)
    finish()
}

private val onChallengeError = Consumer<FaceLivenessDetectionException> { error ->
    val detail = describe(error)
    Log.e(TAG, "challenge FAILED → $detail")
    finishWithError(mapErrorCode(detail), detail)
}

private fun showChallenge() {
    if (challengeShown) return
    challengeShown = true
    setContent {
        MaterialTheme(colorScheme = brandColors, typography = brandTypography) {
            FaceLivenessDetector(
                sessionId = sessionId,
                region = region,
                credentialsProvider = credentials,
                disableStartView = true,      // يلغي شاشة «Get ready» وزرّها
                onComplete = onChallengeComplete,
                onError = onChallengeError,
            )
        }
    }
}
```

### 5.3 حارسان ضدّ البدء المزدوج

```kotlin
override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)

    // إعادة إنشاء النشاط تُعيد setContent بنفس المعرّف المحروق.
    if (savedInstanceState != null) {
        finishWithError(ERROR_SETUP, "Screen recreated; its AWS session is spent.")
        return
    }
    …
}

// مسار إذن الكاميرا قد يستدعي showChallenge مرّتين على بعض الأجهزة.
private var challengeShown = false
```

### 5.4 مزوّد الاعتمادات

```kotlin
private inner class DartCredentialsProvider : AWSCredentialsProvider<AWSCredentials> {
    override fun fetchAWSCredentials(
        onSuccess: Consumer<AWSCredentials>,
        onError: Consumer<AuthException>,
    ) {
        val host = MainActivity.instance ?: run {
            onError.accept(AuthException("Not attached to the Flutter engine.", "…"))
            return
        }
        host.fetchLivenessCredentials { map, failure ->
            if (map == null) { onError.accept(AuthException(failure ?: "…", "…")); return@fetchLivenessCredentials }
            val id = map["accessKeyId"] as? String
            val secret = map["secretAccessKey"] as? String
            val token = map["sessionToken"] as? String
            if (id.isNullOrEmpty() || secret.isNullOrEmpty() || token.isNullOrEmpty()) {
                onError.accept(AuthException("Incomplete STS credentials.", "…"))
                return@fetchLivenessCredentials
            }
            // انتهاء غير مقروء يُعامَل كـ«مضى» فيجدّد الـ SDK.
            val exp = (map["expiration"] as? String)
                ?.let { runCatching { SmithyInstant.fromIso8601(it) }.getOrNull() }
                ?: SmithyInstant.now()
            onSuccess.accept(AWSTemporaryCredentials(id, secret, token, exp))
        }
    }
}
```

وفي `MainActivity` — **`main.post` إلزامي**: الـ SDK قد ينادي من خيط خلفي،
و`invokeMethod` لا يجوز إلا على الخيط الرئيسي:

```kotlin
internal fun fetchLivenessCredentials(onResult: (Map<*, *>?, String?) -> Unit) {
    mainHandler.post {
        livenessChannel?.invokeMethod("getCredentials", null, object : MethodChannel.Result {
            override fun success(result: Any?) = onResult(result as? Map<*, *>, null)
            override fun error(code: String, message: String?, details: Any?) =
                onResult(null, message ?: code)
            override fun notImplemented() = onResult(null, "not implemented")
        }) ?: onResult(null, "The liveness channel is not attached.")
    }
}
```

### 5.5 ⭐ استخراج سبب الفشل — بدونه كل عطل مجهول

`FaceLivenessDetectionException` **لا يَعرِض `toString()`**، فتحصل على
`...@2dd94a7` بلا معنى. اقرأ الحقول انعكاسياً — يصمد مهما غيّرت Amplify النوع:

```kotlin
private fun describe(error: Any?): String {
    if (error == null) return "null error"
    val parts = mutableListOf(error::class.java.name)
    if (error is Throwable) {
        parts += "message=${error.message ?: "(none)"}"
        var cause = error.cause; var depth = 0
        while (cause != null && depth < 4) {
            parts += "cause[$depth]=${cause::class.java.name}: ${cause.message}"
            cause = cause.cause; depth++
        }
    }
    runCatching {
        error::class.java.declaredFields.forEach { f ->
            f.isAccessible = true
            val v = f.get(error)
            if (v != null && !f.isSynthetic) parts += "${f.name}=$v"
        }
    }
    return parts.joinToString(" | ")
}
```

### 5.6 القناة في `MainActivity`

```kotlin
companion object {
    private const val LIVENESS_CHANNEL = "<package>/face_liveness"
    private const val LIVENESS_REQUEST = 0x11FE
    const val ERROR_SETUP = "SETUP_FAILED"
    const val ERROR_CANCELLED = "CANCELLED"
    const val ERROR_CAMERA = "CAMERA_PERMISSION"
    const val ERROR_LANDSCAPE = "LANDSCAPE"
    const val ERROR_FRAMERATE = "CAMERA_TOO_SLOW"
    @JvmStatic var instance: MainActivity? = null; private set
}

// في configureFlutterEngine:
instance = this
livenessChannel = MethodChannel(binaryMessenger, LIVENESS_CHANNEL).apply {
    setMethodCallHandler { call, result ->
        when (call.method) {
            "isAvailable" -> result.success(true)
            "present" -> presentLiveness(call, result)
            else -> result.notImplemented()
        }
    }
}

// النتيجة تعود عبر onActivityResult → result.success(null) أو result.error(code, message, null)
// وفي onDestroy: if (instance === this) instance = null
```

---

## 6. الجانب الـ Dart

### 6.1 غلاف القناة

```dart
class FaceLivenessChannel {
  static const String channelName = '<package>/face_liveness';

  /// لازمة: الكاشف نشاط أصلي منفصل، ففتحه يجعل Flutter يرى inactive/hidden.
  /// من يراقب دورة الحياة يفحص هذه الراية ويتجاهل الحدث — انظر §8.
  static bool get isPresenting => _presenting;
  static bool _presenting = false;

  Future<void> present({
    required String sessionId,
    required String region,
    required String languageCode,
    required Future<Credentials> Function() credentialsProvider,
  }) async {
    _installHandler();
    _activeProvider = credentialsProvider;
    _presenting = true;
    try {
      await _channel.invokeMethod<void>('present', {
        'sessionId': sessionId, 'region': region, 'languageCode': languageCode,
      });
    } on MissingPluginException catch (e) {
      throw FaceLivenessException(FaceLivenessErrorKind.unavailable, message: e.message);
    } on PlatformException catch (e) {
      throw FaceLivenessException(_kindFromCode(e.code), code: e.code, message: e.message);
    } finally {
      _activeProvider = null;
      // تُرفع متأخّرة: حدث resumed يصل بعد انتهاء present، ورفعها فوراً
      // يُعيد المشكلة على آخر حدث.
      Future<void>.delayed(const Duration(milliseconds: 800), () => _presenting = false);
    }
  }
}
```

ويخدم `getCredentials` القادمة من الأصلي بإرجاع خريطة:
`{accessKeyId, secretAccessKey, sessionToken, expiration}` (ISO-8601 UTC).

### 6.2 التنسيق في البلوك — المراحل الثلاث في نداء واحد

```dart
// 1) جلسة جديدة لكل محاولة
final start = await startUseCase(challengeId, midLogin);
// 401/410 → "منتهٍ" (تحدٍّ جديد من init) · غير ذلك → خطأ قابل للإعادة

// 2) الكاشف — اكتماله لا يعني النجاح
try {
  await _faceLiveness.present(
    sessionId: start.sessionId, region: start.region,
    languageCode: currentLanguageTag,
    credentialsProvider: () async => (await credentialsUseCase(challengeId, midLogin)).value,
  );
} on FaceLivenessException catch (e) {
  // unavailable وحده نهائي (الجانب الأصلي غير مبنيّ).
  // الباقي (كاميرا/أفقي/إلغاء) قابل للإعادة على **نفس** التحدّي.
}

// 3) حكم الخادم
final res = await verifyUseCase(challengeId, start.sessionId, midLogin);
```

**لا تنادِ `start` عند دخول الشاشة** — الجلسة قصيرة العمر وتنتهي قبل أن يجهز
المستخدم. المراحل الثلاث في نداء واحد تضمن جلسة طازجة لكل محاولة.

### 6.3 شاشة فحص الإضاءة (اختيارية وموصى بها)

جلسة AWS **مدفوعة**، وفتحها في غرفة مظلمة يحرقها. قِس لمعة الإطار من مجرى
الكاميرا (كل 150ms، بحدّ أدنى 1200ms) قبل التسليم.

⚠️ **تنسيق الكاميرا:** `ImageFormatGroup.nv21` على أندرويد و`bgra8888` على iOS.
`jpeg` تعمل مع `takePicture` لكنها **تُفشل مجرى الإطارات**.

⚠️ **حرّر الكاميرا قبل فتح الكاشف** — مستهلكان لنفس الكاميرا يُفشلان الجلسة:

```dart
final controller = _controller;
_controller = null;
await controller?.dispose();
// ثم أرسل الحدث
```

---

## 7. التعريب والتنسيق

### 7.1 ما يسمح به AWS

| | |
|---|---|
| الألوان · الخطوط · **كل النصوص (15)** | ✅ مسموح وموثَّق |
| شكل البيضاوي · تسلسل الأضواء · المهلات | ❌ **ممنوع** |

> «The oval location and colored lights are features that **enable higher
> accuracy** and therefore cannot be customized.»

البيضاوي **أداة قياس** لا عنصر تصميم. لا توجد ولن توجد مكتبة تسمح بتغييره.

### 7.2 النصوص الخمسة عشر

أنشئ `res/values/liveness_strings.xml` ونسخة لكل لغة (`values-ar` …).
الأسماء جزء من عقد المكتبة — القيمة وحدها تتغيّر:

```
amplify_ui_liveness_challenge_connecting
amplify_ui_liveness_challenge_instruction_hold_face_during_freshness
amplify_ui_liveness_challenge_instruction_move_face
amplify_ui_liveness_challenge_instruction_move_face_closer
amplify_ui_liveness_challenge_instruction_move_face_further
amplify_ui_liveness_challenge_instruction_multiple_faces_detected
amplify_ui_liveness_challenge_recording_indicator_label
amplify_ui_liveness_challenge_verifying
amplify_ui_liveness_get_ready_begin_check
amplify_ui_liveness_get_ready_center_face_label
amplify_ui_liveness_get_ready_photosensitivity_description
amplify_ui_liveness_get_ready_photosensitivity_dialog_description
amplify_ui_liveness_get_ready_photosensitivity_dialog_dismiss
amplify_ui_liveness_get_ready_photosensitivity_dialog_title
amplify_ui_liveness_get_ready_photosensitivity_title
```

### 7.3 ⭐⭐ اللغة لا تتبع التطبيق تلقائياً

**أدقّ نقطة في الملف.** موارد Android تُختار بـ**لغة النظام**، وتطبيق Flutter
يغيّر لغته داخلياً (easy_localization) بلا مساس بلغة النظام. فلو ترجمت النصوص
وتوقّفت، **تبقى الشاشة إنجليزية** ولن تعرف لماذا.

```kotlin
override fun attachBaseContext(newBase: Context) {
    val locale = Locale.forLanguageTag(pendingLanguageTag.ifEmpty { "en" })
    Locale.setDefault(locale)
    val config = Configuration(newBase.resources.configuration).apply {
        setLocale(locale); setLayoutDirection(locale)
    }
    super.attachBaseContext(newBase.createConfigurationContext(config))
}
```

`attachBaseContext` يسبق توفّر الـ Intent، فمرّر اللغة عبر **حقل ثابت** يضبطه
`MainActivity` قبل `startActivityForResult`.

⚠️ وإن كان تطبيقك يُطبّع رموز اللغة (مثل طيّ `ku` إلى `ar`)، **مرّر الرمز
الحقيقي** وإلا ظهرت الشاشة بالعربية لمستخدم كردي.

---

## 8. ⭐⭐ حماية الخلفية تقتل الجلسة

الكاشف **نشاط أصلي منفصل**، ففتحه يجعل Flutter يُبلّغ `inactive/hidden`. وأي
منطق يعتبر ذلك «ذهاباً إلى الخلفية» سيُفسد الجلسة:

```
FaceLivenessActivity تُفتح
Flutter: resumed → inactive
AppLifecycleManager: setShouldShowPin(true)
… router.go(lockRoute)          ← MainActivity تعود للمقدّمة
hasWindowFocus false            ← تسحب التركيز من شاشة AWS
Camera 1 has become unavailable
SETUP_FAILED · input num 0 output num 0   ← لم يُرمَّز إطار واحد
```

**العلاج:** راية `isPresenting` يفحصها **كل** مراقب لدورة الحياة:

```dart
if (FaceLivenessChannel.isPresenting) return;   // ليست خلفية
```

راجع كل هؤلاء — وجدنا مراقبَين مستقلّين في تطبيقنا وغفلنا عن الثاني يوماً:
- مدير دورة الحياة (قفل رمز المرور)
- خدمة الحماية (FLAG_SECURE والطبقة السوداء)
- مؤقّت القفل بالخمول

---

## 9. أعطال في البنية التحتية تظهر هنا

### 9.1 `.catchError` يبتلع أخطاء POST

إن كان عميل الـ POST عندك يفعل هذا:

```dart
.catchError((error, stack) { …; return error; })   // ← على Future<Response>
```

فإرجاع الخطأ من دالة تَعِد بـ `Response` يرمي:

```
ArgumentError: The error handler of Future.catchError must return a value
               of the future's type
```

فيُبتلع `DioException` ويصل كل رد غير 2xx كخطأ مجهول → `statusCode: 400`
ورسالة عامة. **النتيجة: كل رموز الحالة (401 · 409 · 410 · 422) تضيع.** احذف
الـ `catchError` ودع الاستثناء يصعد.

### 9.2 مفتاح الرسالة يختلف بين الخوادم

NestJS يرسل `message`، وWorker الـ KYC يرسل `error`:

```dart
final m = body['message'] ?? body['error'];
```

واستخرج `body['code']` أيضاً — `statusCode` وحده لا يكفي للتفريق
(422 «حمولة ناقصة» مقابل 422 `LIVENESS_SESSION_REQUIRED`).

### 9.3 دعم `extraHeaders` في عميل GET

نداء `credentials` هو **GET** ويحتاج `X-Step-Token` في mid-login. إن كان عميل
الـ GET عندك لا يدعم ترويسات إضافية، أضفه — وإلا 401 دائماً.

### 9.4 سباق كتابة التوكن

إن كان مستودع التفضيلات يكتب في Keystore **ثم** يحدّث الكاش في آخر سطر،
و`getter` يقرأ الكاش وحده — فأي كتابة بلا `await` تجعل الطلب التالي يجد الكاش
فارغاً:

```dart
await prefs.setToken(t);   // ✅
prefs.setToken(t);
await Future.delayed(const Duration(seconds: 1));   // ❌ رهان زمني
```

### 9.5 أسرار في السجلّ

اعتمادات AWS وتوكنات المصادقة تُطبع كاملة في سجلّ التطوير. أخفِها:

```dart
'sessionToken': '«محجوب:${v.length} حرفًا»'
```

المفاتيح الحسّاسة: `authorization` · `x-step-token` · `x-face-step-token` ·
`accesskeyid` · `secretaccesskey` · `sessiontoken` · `steptoken` · `resettoken` ·
`passcode` · `livefaceimagedata`.

---

## 10. قائمة تحقّق

**Gradle**
- [ ] إضافة `org.jetbrains.kotlin.plugin.compose` بنفس إصدار Kotlin
- [ ] `buildFeatures { compose = true }` وبلا `composeOptions`
- [ ] `minSdk 24` · `compileSdk 36` · Java 17
- [ ] تبعيات Compose + `com.amplifyframework.ui:liveness:1.5.0`

**الجانب الأصلي**
- [ ] `FaceLivenessActivity` + تسجيلها في الـ manifest
- [ ] `screenOrientation="portrait"` · `configChanges` كامل
- [ ] ⭐ المعاملات الثلاثة **حقول في النشاط** لا داخل `setContent`
- [ ] حارس `savedInstanceState` · حارس `challengeShown`
- [ ] `describe()` الانعكاسية بدل `toString()`
- [ ] `main.post` حول `invokeMethod`
- [ ] `instance` تُصفَّر في `onDestroy`

**Dart**
- [ ] غلاف القناة + راية `isPresenting`
- [ ] المراحل الثلاث في نداء واحد (جلسة جديدة لكل محاولة)
- [ ] `verify` بـ `{challengeId, sessionId}` — **بلا صورة**
- [ ] تصنيف الأخطاء: `unavailable` نهائي، الباقي قابل للإعادة
- [ ] تحرير الكاميرا قبل التسليم · تنسيق `nv21`/`bgra8888`

**التعريب والتنسيق**
- [ ] 15 نصّاً × لغات التطبيق
- [ ] ⭐ `attachBaseContext` + تمرير اللغة عبر حقل ثابت
- [ ] `MaterialTheme` بألوان وخطوط التطبيق
- [ ] `disableStartView = true`

**البنية التحتية**
- [ ] فحص `.catchError` في عميل POST
- [ ] `message ?? error` + استخراج `code`
- [ ] `extraHeaders` في عميل GET
- [ ] `await` على كتابات التوكن
- [ ] إخفاء الأسرار في السجلّ

**⭐ حماية الخلفية**
- [ ] كل مراقب لدورة الحياة يفحص `isPresenting` — **ابحث عنهم جميعاً**

**iOS** (إن لزم)
- [ ] `amplify-ui-swift-liveness` + نظير بنفس عقد القناة
- [ ] `NSCameraUsageDescription`

---

## 11. التشخيص

سجّل تحت وسم واحد (`RdbLiveness` مثلاً) وتتبّع المراحل مرقّمة:

```
[reverify] 1/4 start OK sessionId="…" region="…"
[reverify] 2/4 credentials requested by the detector     ← مرّة واحدة فقط!
[reverify] 2/4 credentials OK complete=true
[reverify] 3/4 opening the native detector…
RdbLiveness: challenge starting session=… region=…
RdbLiveness: challenge completed
[reverify] 4/4 …
```

```bash
adb logcat -c && adb logcat -s RdbLiveness:V flutter:V
```

| ما تراه | التشخيص |
|---|---|
| `credentials requested` **مرّتين** | §5.2 — إعادة تركيب Compose ⭐ |
| `challenge starting` **مرّتين** | §5.3 — إعادة إنشاء النشاط |
| `hasWindowFocus false` ثم فشل | §8 — حماية الخلفية ⭐ |
| `input num 0 output num 0` | لم يُرمَّز إطار — الجلسة سقطت قبل البثّ |
| لا `2/4` إطلاقاً | الـ SDK سقط قبل طلب الاعتمادات |

---

## 12. ما لم نُثبته بعد

أمانةً: مسار RDB **لم يُكمل تحدّياً ناجحاً حتى تاريخ هذا الملف**. المُثبَت
تشغيلياً: `start` ✅ · `credentials` ✅ · فتح الكاشف ✅ · استخراج سبب الفشل ✅.
وإصلاح §5.2 كُتب بعد آخر تجربة ولم يُختبر بعد.

كل ما في هذا الملف مبنيّ على أعطال **وقعت فعلاً وشُخِّصت من سجلّ جهاز** — لا على
نظر. لكن لا تفترض أن اتّباعه يعني نجاحاً من أول مرّة؛ اتبع §11 عند أي فشل.
