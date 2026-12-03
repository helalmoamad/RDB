package com.rdb.www

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Bundle
import android.util.Log
import java.util.Locale
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.graphics.Color
import androidx.core.content.ContextCompat
import aws.smithy.kotlin.runtime.time.Instant as SmithyInstant
import com.amplifyframework.auth.AWSCredentials
import com.amplifyframework.auth.AWSCredentialsProvider
import com.amplifyframework.auth.AWSTemporaryCredentials
import com.amplifyframework.auth.AuthException
import com.amplifyframework.core.Action
import com.amplifyframework.ui.liveness.model.FaceLivenessDetectionException
import com.amplifyframework.ui.liveness.ui.FaceLivenessDetector
import com.amplifyframework.core.Consumer

/**
 * تحدّي AWS Face Liveness ملء الشاشة.
 *
 * تُفتح من [MainActivity] بـ `sessionId` و`region` من `reverify/start`، وتنتهي
 * فور انتهاء التحدّي. **لا تحكم** بنجاح المستخدم من فشله — الحكم يقرأه Dart من
 * `reverify/verify`؛ هذه الشاشة تبلّغ فقط بأن البثّ اكتمل أو سقط.
 *
 * الاعتمادات تأتي من Dart عبر القناة: التوكن وعنوان الـ Worker لا يعرفهما
 * الجانب الأصلي ولا يجب أن يعرفهما.
 */
class FaceLivenessActivity : ComponentActivity() {

    private lateinit var sessionId: String
    private lateinit var region: String

    private val cameraPermission =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            if (granted) {
                showChallenge()
            } else {
                finishWithError(
                    MainActivity.ERROR_CAMERA,
                    "Camera permission is required for the liveness check.",
                )
            }
        }

    /**
     * يفرض لغة التطبيق على موارد هذه الشاشة.
     *
     * ⚠️ **ضروري ولا بديل عنه:** نصوص المكوّن تُقرأ من موارد Android، وAndroid
     * يختار `values-ar` أو `values-tr` … بحسب **لغة النظام**. وتطبيقنا يغيّر
     * اللغة داخلياً عبر easy_localization ولا يمسّ لغة النظام — فبدون هذا
     * الفرض تظهر شاشة AWS بالإنجليزية مهما اختار المستخدم.
     */
    override fun attachBaseContext(newBase: Context) {
        // تُضبط من MainActivity قبل الإطلاق مباشرةً. لا نقرأ التفضيلات ولا لغة
        // النظام: مفتاح التخزين تفصيل داخلي في easy_localization قد يتغيّر،
        // ولغة النظام ليست لغة التطبيق.
        val locale = Locale.forLanguageTag(pendingLanguageTag.ifEmpty { "en" })
        Locale.setDefault(locale)
        val config = Configuration(newBase.resources.configuration).apply {
            setLocale(locale)
            setLayoutDirection(locale)
        }
        super.attachBaseContext(newBase.createConfigurationContext(config))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // ⚠️ جلسة AWS **أحادية الاستخدام**: بدء بثّ ثانٍ عليها يردّ
        // `ValidationException: Liveness session is in progress`. وإعادة إنشاء
        // الشاشة (دوران، ضغط ذاكرة، تغيير إعداد) تُعيد تشغيل `setContent`
        // بنفس المعرّف المستهلَك — وهو بالضبط ما كان يُسقط التحدّي.
        //
        // لا نحاول الاستئناف: المعرّف محروق. ننهي بخطأ واضح، وطبقة Dart تبدأ
        // محاولة جديدة بـ `reverify/start` جديد.
        if (savedInstanceState != null) {
            finishWithError(
                MainActivity.ERROR_SETUP,
                "The liveness screen was recreated; its AWS session is already spent.",
            )
            return
        }

        sessionId = intent.getStringExtra(EXTRA_SESSION_ID).orEmpty()
        region = intent.getStringExtra(EXTRA_REGION).orEmpty()
        if (sessionId.isEmpty() || region.isEmpty()) {
            finishWithError(MainActivity.ERROR_SETUP, "Missing liveness session details.")
            return
        }
        Log.i(TAG, "challenge starting session=$sessionId region=$region")

        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.CAMERA,
        ) == PackageManager.PERMISSION_GRANTED

        if (granted) showChallenge() else cameraPermission.launch(Manifest.permission.CAMERA)
    }

    /// حارس ثانٍ: `setContent` لا يُستدعى أكثر من مرّة في عمر هذه الشاشة.
    /// مسار الإذن قد يصل بعد فحص الإذن المتزامن على بعض الأجهزة، فيُستدعى
    /// `showChallenge` مرّتين — ومرّتان تعنيان بثّين على جلسة واحدة.
    private var challengeShown = false

    private fun showChallenge() {
        if (challengeShown) {
            Log.w(TAG, "showChallenge ignored — already running on this session")
            return
        }
        challengeShown = true
        setContent {
            // ⚠️ **لا يُنشأ أي معامل داخل نطاق التركيب.**
            //
            // كانت المعاملات تُبنى هنا (`DartCredentialsProvider()` ولامبدا
            // جديدتان كل مرّة)، فيرى Compose هويّات مختلفة عند أول إعادة تركيب
            // ويُعيد تشغيل المكوّن من الصفر — أي **جلسة بثّ ثانية على نفس
            // `sessionId`** فيردّ AWS:
            //   ValidationException: Liveness session is in progress.
            //
            // الدليل من سجلّ الجهاز: `credentials requested` مرّتين خلال 173
            // مللي ثانية بينما `challenge starting` مرّة واحدة.
            //
            // `remember` وحده لا يكفي هنا: `onComplete` من نوع `Action`
            // و`onError` من نوع `Consumer`، فتحويل اللامبدا إليهما (SAM) يقع
            // **عند موضع النداء** وينتج كائنًا جديدًا رغم التذكّر. لذلك نبنيها
            // حقولًا في النشاط — خارج التركيب تمامًا.
            // ألوان هويّة التطبيق. المكوّن يقرأ ColorScheme من MaterialTheme
            // المحيط — وهذا المنفذ الرسمي الوحيد لتنسيقه. الشكل (البيضاوي
            // وتسلسل الأضواء) **مغلق من AWS** لأنه جزء من قياس كشف الانتحال.
            MaterialTheme(colorScheme = rdbLivenessColors) {
                FaceLivenessDetector(
                    sessionId = sessionId,
                    region = region,
                    credentialsProvider = credentials,
                    // يلغي شاشة «Get ready» وزرّها فيبدأ التحدّي فور الفتح.
                    disableStartView = true,
                    onComplete = onChallengeComplete,
                    onError = onChallengeError,
                )
            }
        }
    }

    /// كائنات ثابتة الهوية تُبنى مرّة واحدة في عمر النشاط — انظر التعليق أعلاه.
    private val credentials: AWSCredentialsProvider<AWSCredentials> by lazy {
        DartCredentialsProvider()
    }

    private val onChallengeComplete = Action {
        Log.i(TAG, "challenge completed — verdict comes from the server")
        setResult(Activity.RESULT_OK)
        finish()
    }

    private val onChallengeError = Consumer<FaceLivenessDetectionException> { error ->
        val detail = describe(error)
        // السبب الحقيقي يُطبع كاملاً هنا: المسار السابق كان يمرّر toString()
        // لكائن لا يَعرِضه، فتصل هوية الكائن بلا معنى.
        Log.e(TAG, "challenge FAILED → $detail")
        finishWithError(mapErrorCode(detail), detail)
    }

    /**
     * يستخرج كل ما يمكن قوله عن كائن الخطأ.
     *
     * نوع الاستثناء الذي يرفعه المكوّن ليس بالضرورة `Throwable` ولا يَعرِض
     * `toString()`، فالاكتفاء به يعطي `...@2dd94a7` بلا أي معنى. لذلك نقرأ
     * الحقول المعلَنة انعكاسيًا — الحلّ الوحيد الذي يصمد مهما غيّرت Amplify
     * شكل النوع بين الإصدارات.
     */
    private fun describe(error: Any?): String {
        if (error == null) return "null error"
        val parts = mutableListOf(error::class.java.name)

        if (error is Throwable) {
            parts += "message=${error.message ?: "(none)"}"
            var cause = error.cause
            var depth = 0
            while (cause != null && depth < 4) {
                parts += "cause[$depth]=${cause::class.java.name}: ${cause.message ?: "(none)"}"
                cause = cause.cause
                depth++
            }
        }

        // الحقول المعلَنة — تلتقط `message` و`recoverySuggestion` وما شابه حتى
        // حين لا يكون النوع Throwable.
        runCatching {
            error::class.java.declaredFields.forEach { field ->
                field.isAccessible = true
                val value = field.get(error)
                if (value != null && !field.isSynthetic) {
                    parts += "${field.name}=$value"
                }
            }
        }
        return parts.joinToString(" | ")
    }

    /** يربط نصّ الفشل برموز يتفرّع عليها Dart. */
    private fun mapErrorCode(detail: String): String {
        val text = detail.lowercase()
        return when {
            "landscape" in text -> MainActivity.ERROR_LANDSCAPE
            "framerate" in text || "frame rate" in text -> MainActivity.ERROR_FRAMERATE
            "permission" in text || "camera" in text -> MainActivity.ERROR_CAMERA
            "cancel" in text -> MainActivity.ERROR_CANCELLED
            else -> MainActivity.ERROR_SETUP
        }
    }

    private fun finishWithError(code: String, message: String) {
        setResult(
            Activity.RESULT_CANCELED,
            Intent().apply {
                putExtra(EXTRA_ERROR_CODE, code)
                putExtra(EXTRA_ERROR_MESSAGE, message)
            },
        )
        finish()
    }

    /**
     * يخدم الـ SDK من Dart. قد يُستدعى أكثر من مرّة: نافذة STS تنتهي بعد
     * ~900 ثانية وقد تُغلق أثناء التحدّي.
     */
    private inner class DartCredentialsProvider : AWSCredentialsProvider<AWSCredentials> {
        override fun fetchAWSCredentials(
            onSuccess: Consumer<AWSCredentials>,
            onError: Consumer<AuthException>,
        ) {
            Log.i(TAG, "SDK asked for credentials")
            val host = MainActivity.instance
            if (host == null) {
                onError.accept(authError("The app is not attached to the Flutter engine."))
                return
            }

            host.fetchLivenessCredentials { map, failure ->
                if (map == null) {
                    Log.e(TAG, "credentials FAILED: $failure")
                    onError.accept(authError(failure ?: "Could not issue liveness credentials."))
                    return@fetchLivenessCredentials
                }

                val accessKeyId = map["accessKeyId"] as? String
                val secretAccessKey = map["secretAccessKey"] as? String
                val sessionToken = map["sessionToken"] as? String
                if (accessKeyId.isNullOrEmpty() ||
                    secretAccessKey.isNullOrEmpty() ||
                    sessionToken.isNullOrEmpty()
                ) {
                    onError.accept(authError("Incomplete STS credentials."))
                    return@fetchLivenessCredentials
                }

                // انتهاء غير مقروء أو غائب يُعامَل كـ«مضى»، فيجدّد الـ SDK بدل
                // الوثوق باعتمادات لا نعرف عمرها.
                val expiration = (map["expiration"] as? String)
                    ?.let { runCatching { SmithyInstant.fromIso8601(it) }.getOrNull() }
                    ?: SmithyInstant.now()

                Log.i(TAG, "credentials OK, expire=$expiration")
                onSuccess.accept(
                    AWSTemporaryCredentials(
                        accessKeyId,
                        secretAccessKey,
                        sessionToken,
                        expiration,
                    ),
                )
            }
        }

        private fun authError(message: String) =
            AuthException(message, "Check the liveness credentials endpoint.")
    }

    companion object {
        private const val TAG = "RdbLiveness"

        /// لغة التطبيق المختارة، تُمرَّر من Dart عبر القناة قبل فتح الشاشة.
        /// `attachBaseContext` يسبق توفّر الـ Intent، فلا سبيل لقراءتها منه.
        @JvmStatic
        var pendingLanguageTag: String = ""


        /// لوحة ألوان RDB — مطابقة لما تستخدمه شاشاتنا في Dart.
        private val rdbLivenessColors = lightColorScheme(
            primary = Color(0xFF2E4C8E),          // أزرق التطبيق
            onPrimary = Color.White,
            secondary = Color(0xFFF5C542),        // أصفر الأقواس
            onSecondary = Color(0xFF1D1D1D),
            background = Color.White,
            onBackground = Color(0xFF1D1D1D),
            surface = Color.White,
            onSurface = Color(0xFF1D1D1D),
            error = Color(0xFFFF5F61),
            onError = Color.White,
            errorContainer = Color(0xFFFFE3E4),
            onErrorContainer = Color(0xFF7A1B1C),
        )
        const val EXTRA_SESSION_ID = "sessionId"
        const val EXTRA_REGION = "region"
        const val EXTRA_ERROR_CODE = "errorCode"
        const val EXTRA_ERROR_MESSAGE = "errorMessage"
    }
}
