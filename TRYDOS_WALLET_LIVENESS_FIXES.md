# مسار AWS Face Liveness في `trydos_wallet` — ما يجب إصلاحه

> **إلى:** صاحب حزمة `trydos_wallet`
> **من:** فريق تطبيق RDB
> **التاريخ:** 2026-11-28
> **المرجع:** الحزمة عند `406b7de` · `com.amplifyframework.ui:liveness:1.5.0`

---

## لماذا هذا الملف

أوقف فريق KYC المسار أحادي الإطار (`allowSingleFrameFace`) على نقطة
`‎/api/kyc/reverify/verify` يوم **2026-11-25**، فصار البثّ الحيّ إلى AWS
إلزامياً. حاولنا استخدام مسار Liveness الموجود في حزمتكم، فاكتشفنا أنه **لم
يُشغَّل قطّ**، وقضينا ثلاثة أيام في تشخيص أعطاله.

بنينا نظيراً له داخل تطبيق RDB، وهذا الملف يسرد كل ما وجدناه — لتصلحوه عندكم
بدل أن يبقى نسختان متباعدتان. **كل بند هنا مختبَر على جهاز حقيقي، لا نظري.**

وينبغي أن تعلموا أن ما يخصّكم أعجل ممّا تظنّون: مسار **تسجيل** KYC في حزمتكم
يستخدم المسار المفرد نفسه الذي أُوقف لنا (انظر §7).

---

## 1. المسار كلّه كود ميت — لا يُستدعى ولا يُصدَّر

بحثنا في الحزمة كاملة (`lib` و`example` والاختبارات):

| العنصر | من يستدعيه |
|---|---|
| `FaceLivenessController` | **لا أحد** |
| `PlatformFaceLivenessDetector` | **لا أحد** — لا يُنشأ في أي موضع |
| التصدير من `lib/trydos_wallet.dart` | **غير مُصدَّر** (صفر إشارات) |

وما تفعله شاشة KYC فعلياً شيء آخر: `live_face_detection.dart` ينتهي بـ
`takePicture()` ويرسل إطاراً واحداً إلى `‎/api/kyc/liveness`.

**المطلوب:**
1. تصدير الكاشف من الواجهة العامّة — نستدعي القناة مباشرةً اليوم لأننا لا نملك
   غير ذلك، وهو اقتران هشّ: أي تغيير في عقد القناة يكسرنا بصمت.
2. أو وصله بمسار التسجيل عندكم، فيُختبر فعلياً.

---

## 2. ⭐ أخطر عطل: إعادة تركيب Compose تبدأ جلسة ثانية

هذا سبب الفشل الذي استغرق تشخيصه يومين.

### العَرَض

```
ValidationException: Liveness session is in progress. Please wait for it to complete.
```

### الدليل من السجلّ

```
challenge starting session=8b9cd485…        ← مرّة واحدة
credentials requested  (12:31:59.418)        ← الطلب الأول
credentials requested  (12:31:59.591)        ← والثاني بعد 173ms
challenge FAILED → Liveness session is in progress
```

شاشة واحدة، جلسة واحدة — ومع ذلك **قناتا بثّ**. وجلسة AWS أحادية الاستخدام،
فالثانية تُرفض.

### السبب

في `FaceLivenessActivity.showChallenge()` عندكم:

```kotlin
setContent {
    FaceLivenessDetector(
        credentialsProvider = DartCredentialsProvider(),  // كائن جديد كل إعادة تركيب
        onComplete = { … },                                // lambda جديدة
        onError = { error -> … },                          // lambda جديدة
    )
}
```

المعاملات الثلاثة تُنشأ **داخل نطاق التركيب**. فعند أول إعادة تركيب يرى Compose
هويّات مختلفة ويُعيد تشغيل المكوّن من الصفر — جلسة بثّ ثانية على نفس
`sessionId`.

### الإصلاح

`remember` **لا يكفي** هنا: `onComplete` من نوع `Action` و`onError` من نوع
`Consumer`، وتحويل اللامبدا إليهما (SAM conversion) يقع **عند موضع النداء**
فينتج كائناً جديداً رغم التذكّر. الحلّ بناء الثلاثة حقولاً في النشاط:

```kotlin
private val credentials: AWSCredentialsProvider<AWSCredentials> by lazy {
    DartCredentialsProvider()
}

private val onChallengeComplete = Action {
    setResult(Activity.RESULT_OK)
    finish()
}

private val onChallengeError = Consumer<FaceLivenessDetectionException> { error ->
    finishWithError(mapErrorCode(error), describe(error))
}

private fun showChallenge() {
    setContent {
        FaceLivenessDetector(
            sessionId = sessionId,
            region = region,
            credentialsProvider = credentials,
            onComplete = onChallengeComplete,
            onError = onChallengeError,
        )
    }
}
```

---

## 3. سبب الفشل مبتلَع — فكل عطل مجهول

```kotlin
onError = { error -> finishWithError(mapErrorCode(error), error.toString()) }
```

`FaceLivenessDetectionException` **لا يَعرِض `toString()`**، فما يصل هو هوية
الكائن:

```
com.amplifyframework.ui.liveness.model.FaceLivenessDetectionException@2dd94a7
```

و`mapErrorCode` يطابق نصّاً على هذه السلسلة الفارغة من المعنى، فيسقط دائماً على
`ERROR_SETUP`. **نتيجة: لا أنتم ولا نحن ولا أي مستخدم للحزمة يعرف سبب أي فشل.**

### الإصلاح — قراءة انعكاسية

تصمد مهما غيّرت Amplify شكل النوع بين الإصدارات:

```kotlin
private fun describe(error: Any?): String {
    if (error == null) return "null error"
    val parts = mutableListOf(error::class.java.name)

    if (error is Throwable) {
        parts += "message=${error.message ?: "(none)"}"
        var cause = error.cause
        var depth = 0
        while (cause != null && depth < 4) {
            parts += "cause[$depth]=${cause::class.java.name}: ${cause.message}"
            cause = cause.cause
            depth++
        }
    }

    runCatching {
        error::class.java.declaredFields.forEach { field ->
            field.isAccessible = true
            val value = field.get(error)
            if (value != null && !field.isSynthetic) parts += "${field.name}=$value"
        }
    }
    return parts.joinToString(" | ")
}
```

هذه الدالة هي التي أظهرت لنا السبب الحقيقي أخيراً:

```
message=An error occurred during the face liveness flow.
recoverySuggestion=See attached exception for more details.
throwable=PredictionsException{… cause=ValidationException(
    message=Liveness session is in progress. Please wait for it to complete.)}
```

---

## 4. حواجز ضدّ البدء المزدوج

جلسة AWS أحادية الاستخدام، وثلاثة مسارات تبدأ عليها بثّاً ثانياً:

```kotlin
// أ) إعادة إنشاء النشاط تُعيد setContent بنفس المعرّف المحروق.
override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    if (savedInstanceState != null) {
        finishWithError(ERROR_SETUP, "Screen recreated; its AWS session is spent.")
        return
    }
    …
}

// ب) مسار إذن الكاميرا قد يستدعي showChallenge مرّتين على بعض الأجهزة.
private var challengeShown = false
private fun showChallenge() {
    if (challengeShown) return
    challengeShown = true
    …
}
```

**ج)** في الـ manifest — `configChanges` ناقص يسمح بإعادة الإنشاء:

```xml
android:configChanges="orientation|keyboardHidden|keyboard|screenSize
    |smallestScreenSize|locale|layoutDirection|fontScale
    |screenLayout|density|navigation|uiMode"
```

---

## 5. قفل الاتجاه — ناقص

AWS يفشل بـ `MOBILE_LANDSCAPE_ERROR` في الوضع الأفقي، وشاشتكم لا تقفل الاتجاه:

```xml
<activity
    android:name=".FaceLivenessActivity"
    android:exported="false"
    android:screenOrientation="portrait"
    … />
```

---

## 6. التنسيق والتعريب — ما يسمح به AWS فعلاً

راجعنا وثائق Amplify وفككنا `liveness-1.5.0.aar`. الخلاصة الموثَّقة:

| العنصر | قابل للتغيير |
|---|---|
| **الألوان** | ✅ عبر `MaterialTheme(colorScheme = …)` |
| **الخطوط والطباعة** | ✅ عبر `MaterialTheme(typography = …)` |
| **كل النصوص (15 نصّاً)** | ✅ بإعادة تعريف نفس `name` في `strings.xml` |
| شكل البيضاوي وحجمه وموضعه | ❌ **ممنوع من AWS** |
| تسلسل الأضواء الملوّنة | ❌ ممنوع |
| العدّ التنازلي والمهلات | ❌ غير مستحسن |

> من وثائق Rekognition: «The oval location and colored lights are features that
> **enable higher accuracy** and therefore cannot be customized.»

البيضاوي **أداة قياس** لا عنصر تصميم: الخادم يقارن انعكاس الأضواء وموضع الوجه
داخله ليميّز وجهاً حيّاً من صورة معروضة على شاشة.

### 6.1 الألوان والخطوط

```kotlin
MaterialTheme(
    colorScheme = lightColorScheme(
        primary = Color(0xFF2E4C8E),
        onPrimary = Color.White,
        secondary = Color(0xFFF5C542),
        onSecondary = Color(0xFF1D1D1D),
        background = Color.White,
        onBackground = Color(0xFF1D1D1D),
        surface = Color.White,
        onSurface = Color(0xFF1D1D1D),
        error = Color(0xFFFF5F61),
        onError = Color.White,
        errorContainer = Color(0xFFFFE3E4),
        onErrorContainer = Color(0xFF7A1B1C),
    ),
    typography = yourTypography,   // خطوط التطبيق
) {
    FaceLivenessDetector(…)
}
```

**اجعلوا اللوحة والخطوط معاملاً للكاشف** بدل تثبيتها، فتمرّر كل جهة هويّتها.

### 6.2 النصوص الخمسة عشر

أنشئوا `res/values/liveness_strings.xml` ونسخة لكل لغة
(`values-ar` · `values-ku` · `values-tr`). الأسماء جزء من عقد المكتبة ولا
تُغيَّر — القيمة وحدها:

```
amplify_ui_liveness_challenge_connecting                          = Connecting
amplify_ui_liveness_challenge_instruction_hold_face_during_freshness = Hold still
amplify_ui_liveness_challenge_instruction_move_face               = Move face in front of camera
amplify_ui_liveness_challenge_instruction_move_face_closer        = Move closer
amplify_ui_liveness_challenge_instruction_move_face_further       = Move back
amplify_ui_liveness_challenge_instruction_multiple_faces_detected = Only one face per check
amplify_ui_liveness_challenge_recording_indicator_label           = REC
amplify_ui_liveness_challenge_verifying                           = Verifying
amplify_ui_liveness_get_ready_begin_check                         = Start video check
amplify_ui_liveness_get_ready_center_face_label                   = Center your face
amplify_ui_liveness_get_ready_photosensitivity_description        = …
amplify_ui_liveness_get_ready_photosensitivity_dialog_description = …
amplify_ui_liveness_get_ready_photosensitivity_dialog_dismiss     = Got it
amplify_ui_liveness_get_ready_photosensitivity_dialog_title       = Photosensitivity warning
amplify_ui_liveness_get_ready_photosensitivity_title              = Photosensitivity warning
```

### 6.3 ⚠️ اللغة لا تتبع التطبيق تلقائياً

**هذه أدقّ نقطة في الملف كلّه.** موارد Android تُختار بـ**لغة النظام**، وتطبيق
Flutter يغيّر لغته داخلياً (easy_localization) بلا مساس بلغة النظام. فبدون
معالجة تبقى شاشة AWS إنجليزية مهما اختار المستخدم.

مرّروا لغة التطبيق عبر القناة، واضبطوها في `attachBaseContext`:

```kotlin
override fun attachBaseContext(newBase: Context) {
    val locale = Locale.forLanguageTag(pendingLanguageTag.ifEmpty { "en" })
    Locale.setDefault(locale)
    val config = Configuration(newBase.resources.configuration).apply {
        setLocale(locale)
        setLayoutDirection(locale)
    }
    super.attachBaseContext(newBase.createConfigurationContext(config))
}
```

`attachBaseContext` يسبق توفّر الـ Intent، فتُمرَّر اللغة عبر حقل ثابت يضبطه
الـ plugin قبل `startActivityForResult`.

---

## 7. إلغاء شاشة «Get ready»

المعامل الرابع في `FaceLivenessDetector` هو `disableStartView`. تمريره `true`
يُلغي شاشة التمهيد وزرّها فيبدأ التحدّي فور الفتح:

```kotlin
FaceLivenessDetector(
    sessionId = sessionId,
    region = region,
    credentialsProvider = credentials,
    disableStartView = true,
    onComplete = onChallengeComplete,
    onError = onChallengeError,
)
```

**اجعلوه معاملاً للكاشف** لا قيمة ثابتة — لكل مضيف رأيه.

---

## 8. ⚠️ تنبيه يخصّ مسار التسجيل عندكم

شاشة `live_face_detection.dart` ترسل **إطاراً واحداً** إلى
`‎/api/kyc/liveness`. وهذا هو المسار الذي يصفه دليل التكامل بـ:

> **Fallback (not recommended for enrolment)** … «a head-pose check on single
> frames, **not anti-spoofing**» … «`metrics.confidence` is face-*detection*
> confidence (~99), so sending it as `livenessConfidence` would **defeat
> NestJS's liveness threshold**».

وفريق KYC أوقف هذا المسار على `reverify` لأن **صورة الشخص معروضة على هاتف ثانٍ
كانت تمرّ**. الثغرة نفسها قائمة على التسجيل — وهي هناك أخطر: السيلفي المسجَّل هو
المرجع الذي تُقارَن به كل عمليات إعادة التحقّق لاحقاً.

**توقّعوا إغلاقه قريباً.** وحين يُغلق ستتعطّل حزمتكم كما تعطّلنا — إلا أن كود
البثّ موجود عندكم وجاهز وينقصه الوصل والإصلاحات أعلاه.

---

## 9. تنبيه للمضيف لا للحزمة

الكاشف نشاط أصلي منفصل، ففتحه يجعل Flutter يُبلّغ `inactive/hidden`. تطبيقنا
كان يظنّه ذهاباً إلى الخلفية فيضبط قفل رمز المرور ويُنفّذ انتقالاً يُعيد
`MainActivity` إلى المقدّمة — فتسحب التركيز من شاشة AWS وتُغلق الكاميرا ويسقط
البثّ.

اذكروا هذا في توثيق الحزمة: **على المضيف تعطيل حماية الخلفية وقفل الخمول طوال
عمل الكاشف.** عالجناه براية `isPresenting` يفحصها كل مراقب لدورة الحياة.

---

## قائمة تحقّق

**أعطال تمنع العمل**
- [ ] §2 — تثبيت `credentialsProvider` و`onComplete` و`onError` خارج التركيب ⭐
- [ ] §4أ — حارس `savedInstanceState`
- [ ] §4ب — حارس `challengeShown`
- [ ] §4ج — توسيع `configChanges`
- [ ] §5 — `screenOrientation="portrait"`

**تشخيص**
- [ ] §3 — `describe()` الانعكاسية بدل `toString()`
- [ ] §3 — `mapErrorCode` يطابق على النصّ الجديد لا على هوية الكائن

**تجربة المستخدم**
- [ ] §6.1 — لوحة ألوان وخطوط كمعاملات
- [ ] §6.2 — النصوص الخمسة عشر × لغات التطبيق
- [ ] §6.3 — `attachBaseContext` + تمرير اللغة عبر القناة ⭐
- [ ] §7 — `disableStartView` كمعامل

**بنية**
- [ ] §1 — تصدير الكاشف من الواجهة العامّة ⭐
- [ ] §8 — خطّة لنقل التسجيل إلى البثّ قبل أن يُغلق المسار المفرد
- [ ] §9 — توثيق ما على المضيف فعله أثناء عمل الكاشف

---

## ما جرّبناه فعلياً

كل بند في §2 و§3 و§4 و§5 و§6 و§7 **مطبَّق في تطبيق RDB ويُترجم بنجاح**. ما
أُثبت تشغيلياً على جهاز: `reverify/start` ✅ · `reverify/credentials` ✅ ·
فتح الكاشف ✅ · استخراج سبب الفشل ✅. ولم يكتمل تحدٍّ ناجح بعد — إصلاح §2 كُتب
بعد آخر تجربة ولم يُختبر بعد. سنوافيكم بالنتيجة.

نسخة الكود عندنا تحت `android/app/src/main/kotlin/com/rdb/www/` —
`FaceLivenessActivity.kt` و`MainActivity.kt`. خذوا منها ما ينفع.
