package com.rdb.www

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import android.view.ViewGroup
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.widget.FrameLayout
import androidx.browser.customtabs.CustomTabsIntent
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val CHANNEL = "com.rdb.www/security"
        private const val LIVENESS_CHANNEL = "com.rdb.www/face_liveness"
        private const val LIVENESS_REQUEST = 0x11FE
        private const val TAG = "SecurityService"

        const val ERROR_SETUP = "SETUP_FAILED"
        const val ERROR_CANCELLED = "CANCELLED"
        const val ERROR_CAMERA = "CAMERA_PERMISSION"
        const val ERROR_LANDSCAPE = "LANDSCAPE"
        const val ERROR_FRAMERATE = "CAMERA_TOO_SLOW"

        /// النشاط المرتبط بمحرّك Flutter، لتصل إليه [FaceLivenessActivity]
        /// وتطلب الاعتمادات عبر القناة. يُقرأ ويُكتب على الخيط الرئيسي وحده.
        @JvmStatic
        var instance: MainActivity? = null
            private set

        /// مسار تسليم الكاميرا في توثيق الويب — الصفحة الوحيدة على مضيفنا التي
        /// **يجب ألّا** يفتحها التطبيق. بقيّة الروابط (الدفع خصوصاً) تفتحه عمداً.
        private const val HANDOFF_PATH_PREFIX = "/handoff/"
    }

    private var overlayView: FrameLayout? = null

    /// قناة كاشف الوجه ونتيجته المعلّقة بين فتح الشاشة وعودتها.
    private var livenessChannel: MethodChannel? = null
    private var livenessResult: MethodChannel.Result? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    // يصبح true عند رسم Flutter أوّل إطار؛ نُبقي سبلاش النظام ظاهراً حتى ذلك.
    private var flutterUiDisplayed = false

    override fun onCreate(savedInstanceState: Bundle?) {
        // اعتراض صفحة تسليم الكاميرا **قبل أي رسم**.
        //
        // الفحص موجود أيضاً في Dart (`app_deep_link_service.dart`) لكنه يعمل بعد
        // إقلاع Flutter كاملاً — سبلاش + DI + تهيئة الإشعارات — فيرى المستخدم
        // التطبيق يُفتح ويبقى ثوانٍ قبل أن يُقذف الرابط للمتصفّح. هنا نقطعه في
        // بضعة أجزاء من الثانية: لا سبلاش ولا محرّك Flutter.
        //
        // لا يُغني عن الفحص في Dart: ذاك يغطّي iOS وأي مسار وصول آخر.
        if (isHandoffLink(intent)) {
            super.onCreate(savedInstanceState)
            intent.data?.let(::openInBrowser)
            finish()
            return
        }

        // يُستدعى قبل super.onCreate() ليتولّى AndroidX SplashScreen سبلاش النظام.
        val splashScreen = installSplashScreen()
        // أبقِ سبلاش النظام (الأبيض) ظاهراً حتى يرسم Flutter أوّل إطار فعلياً،
        // لمنع الوميض الأسود من الـ SurfaceView في الفجوة بين انتهاء السبلاش وأوّل
        // إطار (ظهر على بعض أجهزة Android 12/13 مثل HiOS/TECNO).
        splashScreen.setKeepOnScreenCondition { !flutterUiDisplayed }
        super.onCreate(savedInstanceState)
        ensureOverlayViewCreated()
    }

    /**
     * رابط وصل والتطبيق يعمل بالفعل (`launchMode="singleTop"`).
     *
     * هنا **لا نُنهي النشاط** — ذلك يُغلق تطبيقاً مفتوحاً على المستخدم. نكتفي
     * بفتح المتصفّح وعدم تمرير الـ intent إلى Flutter، فلا يراه `app_links`.
     */
    override fun onNewIntent(intent: Intent) {
        if (isHandoffLink(intent)) {
            intent.data?.let(::openInBrowser)
            return
        }
        super.onNewIntent(intent)
    }

    private fun isHandoffLink(candidate: Intent?): Boolean {
        val data = candidate?.data ?: return false
        if (candidate.action != Intent.ACTION_VIEW) return false
        if (!data.scheme.equals("https", ignoreCase = true)) return false
        return (data.path ?: "").startsWith(HANDOFF_PATH_PREFIX)
    }

    /**
     * يفتح الرابط في المتصفّح.
     *
     * ⚠️ **الحزمة تُحدَّد صراحةً، وهذا جوهر الدالة لا تفصيل فيها.**
     * `CustomTabsIntent.launchUrl` وحده يبني `ACTION_VIEW` بلا حزمة، والنظام
     * يرى تطبيقنا مالكًا مُتحقَّقًا لهذا الرابط فيعيده إلينا — فتُفتح الشاشة
     * وتُغلق وتُفتح بلا نهاية. تسمية المتصفّح تقطع الحلقة.
     *
     * وإن لم نجد متصفّحًا **لا نطلق شيئًا**: الإطلاق الأعمى يعيد الحلقة، وهي
     * أسوأ من رابط لا يُفتح.
     */
    private fun openInBrowser(uri: Uri) {
        val browser = resolveBrowserPackage()
        if (browser == null) {
            Log.e(TAG, "لا متصفّح خارجي: تُرك رابط تسليم الكاميرا بلا فتح")
            return
        }
        try {
            val tab = CustomTabsIntent.Builder().build()
            tab.intent.setPackage(browser)
            tab.launchUrl(this, uri)
        } catch (e: Exception) {
            Log.e(TAG, "تعذّر فتح رابط تسليم الكاميرا في المتصفّح", e)
        }
    }

    /**
     * اسم حزمة متصفّح ليس تطبيقنا.
     *
     * نستعلم بمضيف غريب (`example.com`) لا يطابق أي `intent-filter` عندنا،
     * فيكون كل ما يردّه النظام متصفّحًا حقيقيًا. ونستبعد حزمتنا احتياطًا.
     * يتطلّب `<queries>` لـ ACTION_VIEW/https في الـ manifest (موجود).
     */
    private fun resolveBrowserPackage(): String? {
        val probe = Intent(Intent.ACTION_VIEW, Uri.parse("https://example.com"))
        return try {
            packageManager
                .queryIntentActivities(probe, 0)
                .map { it.activityInfo.packageName }
                .firstOrNull { it != packageName }
        } catch (e: Exception) {
            Log.e(TAG, "تعذّر إيجاد متصفّح", e)
            null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // علّم جهوز أوّل إطار من Flutter ليُغلَق سبلاش النظام عندها تحديداً (لا قبلها).
        flutterEngine.renderer.addIsDisplayingFlutterUiListener(
            object : FlutterUiDisplayListener {
                override fun onFlutterUiDisplayed() {
                    flutterUiDisplayed = true
                }

                override fun onFlutterUiNoLongerDisplayed() {}
            },
        )

        instance = this
        livenessChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LIVENESS_CHANNEL).apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "isAvailable" -> result.success(true)
                        "present" -> presentLiveness(call, result)
                        else -> result.notImplemented()
                    }
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hideContent" -> {
                        hideContent()
                        result.success(null)
                    }
                    "showContent" -> {
                        showContent()
                        result.success(null)
                    }
                    "isThirdPartyKeyboard" -> {
                        result.success(isThirdPartyKeyboard())
                    }
                    "openKeyboardPicker" -> {
                        openKeyboardPicker()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // ── كاشف AWS Face Liveness ────────────────────────────────────────────

    private fun presentLiveness(call: MethodCall, result: MethodChannel.Result) {
        if (livenessResult != null) {
            result.error(ERROR_SETUP, "A liveness challenge is already running.", null)
            return
        }
        val sessionId = call.argument<String>("sessionId").orEmpty()
        val region = call.argument<String>("region").orEmpty()
        if (sessionId.isEmpty() || region.isEmpty()) {
            result.error(ERROR_SETUP, "sessionId and region are required.", null)
            return
        }
        // لغة الواجهة لشاشة AWS: تنتقل عبر حقل ثابت لأن `attachBaseContext`
        // في تلك الشاشة يسبق توفّر الـ Intent.
        FaceLivenessActivity.pendingLanguageTag =
            call.argument<String>("languageCode").orEmpty()
        livenessResult = result
        startActivityForResult(
            Intent(this, FaceLivenessActivity::class.java).apply {
                putExtra(FaceLivenessActivity.EXTRA_SESSION_ID, sessionId)
                putExtra(FaceLivenessActivity.EXTRA_REGION, region)
            },
            LIVENESS_REQUEST,
        )
    }

    /**
     * يسأل Dart عن اعتمادات STS طازجة.
     *
     * `main.post` مقصود: الـ SDK قد يستدعي مزوّد الاعتمادات من خيط خلفي،
     * و`invokeMethod` لا يجوز إلا على الخيط الرئيسي.
     */
    internal fun fetchLivenessCredentials(onResult: (Map<*, *>?, String?) -> Unit) {
        mainHandler.post {
            val channel = livenessChannel
            if (channel == null) {
                onResult(null, "The liveness channel is not attached.")
                return@post
            }
            channel.invokeMethod(
                "getCredentials",
                null,
                object : MethodChannel.Result {
                    override fun success(result: Any?) = onResult(result as? Map<*, *>, null)
                    override fun error(code: String, message: String?, details: Any?) =
                        onResult(null, message ?: code)
                    override fun notImplemented() =
                        onResult(null, "Credentials provider is not implemented.")
                },
            )
        }
    }

    @Deprecated("Flutter's embedding still routes results through this callback.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == LIVENESS_REQUEST) {
            val pending = livenessResult
            livenessResult = null
            if (pending != null) {
                if (resultCode == Activity.RESULT_OK) {
                    pending.success(null)
                } else {
                    val code = data?.getStringExtra(FaceLivenessActivity.EXTRA_ERROR_CODE)
                        ?: ERROR_CANCELLED
                    val message = data?.getStringExtra(FaceLivenessActivity.EXTRA_ERROR_MESSAGE)
                        ?: "The liveness challenge was dismissed."
                    pending.error(code, message, null)
                }
            }
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun hideContent() {
        Log.d(TAG, "[DEBUG] تم استدعاء hideContent من Flutter");
        try {
            // تفعيل FLAG_SECURE لمنع التقاط الشاشة والـ screenshots
            window.setFlags(
                WindowManager.LayoutParams.FLAG_SECURE,
                WindowManager.LayoutParams.FLAG_SECURE
            )
            Log.d(TAG, "تم تفعيل FLAG_SECURE")

            // إضافة overlay أسود داخل محتوى الـ Activity نفسه
            runOnUiThread {
                Log.d(TAG, "[DEBUG] runOnUiThread: إضافة overlayView");
                ensureOverlayViewCreated()
                val root = findViewById<ViewGroup>(android.R.id.content)
                val overlay = overlayView
                if (overlay != null && overlay.parent == null) {
                    val params = FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT,
                    )
                    root.addView(overlay, params)
                    overlay.bringToFront()
                }
                overlay?.visibility = android.view.View.VISIBLE
                Log.d(TAG, "تم إخفاء المحتوى بإضافة Overlay (runOnUiThread)")
            }
        } catch (e: Exception) {
            Log.e(TAG, "خطأ أثناء إخفاء المحتوى", e)
        }
    }

    private fun showContent() {
        Log.d(TAG, "[DEBUG] تم استدعاء showContent من Flutter");
        try {
            // إزالة FLAG_SECURE للسماح بعرض المحتوى طبيعياً
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            Log.d(TAG, "تم إزالة FLAG_SECURE")

            runOnUiThread {
                Log.d(TAG, "[DEBUG] runOnUiThread: إزالة overlayView");
                overlayView?.visibility = android.view.View.GONE
                Log.d(TAG, "تم إظهار المحتوى وإخفاء Overlay (runOnUiThread)")
            }
        } catch (e: Exception) {
            Log.e(TAG, "خطأ أثناء إظهار المحتوى", e)
        }
    }

    /**
     * يفحص لوحة المفاتيح الافتراضية الحالية: يعيد true إن كانت لوحة طرف ثالث
     * (ليست تطبيق نظام). لوحات النظام (Samsung/Gboard المثبّتة مسبقاً) تُعتبر آمنة،
     * أمّا اللوحات المُنزّلة من المتجر فقد ترفع ما يُكتب إلى السحابة → تحذير.
     */
    private fun isThirdPartyKeyboard(): Boolean {
        return try {
            val imeId = Settings.Secure.getString(
                contentResolver,
                Settings.Secure.DEFAULT_INPUT_METHOD,
            ) ?: return false
            if (imeId.isEmpty()) return false

            val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
            // getInputMethodList يوفّرها النظام ولا تخضع لقيود رؤية الحزم
            // (Package Visibility) في Android 11+، بخلاف packageManager
            // .getApplicationInfo الذي يرمي NameNotFoundException على الأجهزة الحديثة.
            val info = imm.inputMethodList.firstOrNull { it.id == imeId }
            val appInfo = info?.serviceInfo?.applicationInfo
            if (appInfo == null) {
                // تعذّر إيجاد معلومات اللوحة → نعتبرها طرف ثالث احتياطاً (الأكثر أماناً).
                Log.w(TAG, "تعذّر إيجاد معلومات لوحة المفاتيح: $imeId")
                return true
            }
            val systemFlags =
                ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP
            val isSystem = (appInfo.flags and systemFlags) != 0
            Log.d(TAG, "لوحة المفاتيح الحالية: ${info.packageName} (نظام=$isSystem)")
            !isSystem
        } catch (e: Exception) {
            Log.e(TAG, "خطأ أثناء فحص لوحة المفاتيح", e)
            false
        }
    }

    /** يفتح نافذة اختيار لوحة المفاتيح ليتمكّن المستخدم من التبديل للوحة آمنة. */
    private fun openKeyboardPicker() {
        try {
            val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
            imm.showInputMethodPicker()
        } catch (e: Exception) {
            Log.e(TAG, "خطأ أثناء فتح مُحدّد لوحة المفاتيح", e)
        }
    }

    private fun ensureOverlayViewCreated() {
        if (overlayView == null) {
            overlayView = FrameLayout(this).apply {
                setBackgroundColor(android.graphics.Color.TRANSPARENT)
                layoutParams = FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                )
                isClickable = false
                isFocusable = false
                visibility = android.view.View.GONE
            }
        }
    }
}