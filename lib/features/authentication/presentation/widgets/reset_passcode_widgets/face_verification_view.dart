import 'dart:async';
import 'dart:io' show Platform;

import 'package:camera/camera.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:rdb/features/authentication/presentation/manager/auth_bloc.dart';
import 'package:rdb/features/authentication/presentation/widgets/reset_passcode_widgets/face/face_light_gate.dart';
import 'package:rdb/generated/locale_keys.g.dart';

/// الأقواس الصفراء في زوايا إطار الكاميرا — عنصر التصميم الذي يدلّ المستخدم
/// على حدود المنطقة التي يجب أن يقع وجهه داخلها.
class _CornersPainter extends CustomPainter {
  const _CornersPainter();

  static const Color _amber = Color(0xffF5C542);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = _amber
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    // طول ذراع القوس نسبة من أقصر ضلع، فلا يتضخّم على الشاشات الكبيرة.
    final arm = size.shortestSide * 0.12;
    const pad = 6.0;

    void corner(Offset origin, double dx, double dy) {
      canvas
        ..drawLine(origin, origin.translate(arm * dx, 0), paint)
        ..drawLine(origin, origin.translate(0, arm * dy), paint);
    }

    corner(const Offset(pad, pad), 1, 1);
    corner(Offset(size.width - pad, pad), -1, 1);
    corner(Offset(pad, size.height - pad), 1, -1);
    corner(Offset(size.width - pad, size.height - pad), -1, -1);
  }

  @override
  bool shouldRepaint(covariant _CornersPainter oldDelegate) => false;
}

/// مرحلة التحضير قبل تسليم التحدّي إلى كاشف AWS.
enum _Stage {
  /// «نتحقّق من الإضاءة» — قياس لمعة الإطار قبل إهدار جلسة مدفوعة.
  checkingLight,

  /// سُلّم التحدّي للكاشف الأصلي؛ هذه الشاشة لم تعد تملك الكاميرا.
  handedOff,
}

/// شاشة التحقّق بالوجه (step-up) في تدفّق إعادة تعيين رمز المرور.
///
/// مرحلتان:
///
/// 1. **الإضاءة** — `FaceLightGate` على مستوى اللمعة من مجرى الكاميرا. §7.3 من
///    دليل التكامل يوصي بها صراحةً «لخفض معدّل الفشل»: جلسة AWS مدفوعة، وفتحها
///    في غرفة مظلمة يحرقها بلا فائدة.
/// 2. **تحدّي AWS** — يُسلَّم عبر [ReverifyFaceEvent] الذي يشغّل
///    `reverify/start` ← الكاشف الأصلي ← `reverify/verify`. الكاشف يفتح
///    الكاميرا بنفسه ويرسم بيضاويه، ولا نملك تغيير شكله.
///
/// مرحلة «شبكة الوجه» أُزيلت: كانت تكرّر التأطير الذي يفعله كاشف AWS نفسه،
/// فيؤطّر المستخدم وجهه مرّتين لسببين مختلفين.
///
/// الشاشة **لا ترسل صورة**: المستأجر يرفض المسار أحادي الإطار بـ
/// `422 LIVENESS_SESSION_REQUIRED`. النجاح يعالجه `ForgetPasscodeFlow`.
class FaceVerificationView extends StatefulWidget {
  const FaceVerificationView({
    required this.challengeId,
    required this.midLogin,
    super.key,
  });

  final String challengeId;

  /// نقطة الدخول — تحدّد التوكن المرسَل لخادم الـ KYC (mid-login = stepToken).
  final bool midLogin;

  @override
  State<FaceVerificationView> createState() => _FaceVerificationViewState();
}

class _FaceVerificationViewState extends State<FaceVerificationView>
    with WidgetsBindingObserver {
  CameraController? _controller;
  bool _initializing = true;
  bool _permissionDenied = false;
  bool _streaming = false;

  _Stage _stage = _Stage.checkingLight;

  final FaceLightGate _lightGate = FaceLightGate();
  /// المجرى يعمل بسرعة الكاميرا؛ قياس الإضاءة لا يحتاج ذلك فنخنقه.
  DateTime _lastLightSample = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _lightSampleInterval = Duration(milliseconds: 150);

  /// تُحتجز مرحلة الإضاءة قليلاً حتى لو نجحت فوراً، وإلّا ومضت ولم يقرأها أحد.
  DateTime? _lightStageSince;
  static const Duration _minLightStage = Duration(milliseconds: 1200);

  static const Color _dark = Color(0xff1D1D1D);
  static const Color _muted = Color(0xff5D5C5D);
  static const Color _blue = Color(0xff2E4C8E);

  // أبعاد إطار الكاميرا حسب التصميم المعتمد: مستطيل أطول قليلاً من عرضه،
  // حافّة سوداء سميكة، وزوايا دائرية.
  static const double _frameAspect = 0.88;
  static const double _frameRadius = 28;
  static const double _frameInset = 10;
  static const double _innerRadius = 20;

  /// انعكاس المعاينة أفقياً (مرآة السيلفي). بصري بحت — لا يؤثّر على التحقّق،
  /// لأن الكاشف الأصلي يفتح الكاميرا بنفسه ولا يأخذ شيئاً من هنا.
  static const bool _mirrorPreview = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _setupCamera();
    // `reverify/start` لا يُستدعى هنا بل داخل [ReverifyFaceEvent]: جلسة Liveness
    // قصيرة العمر، وفتحها عند دخول الشاشة يعني انتهاءها قبل أن يجهز المستخدم.
    // ويجب أن تكون جلسة جديدة لكل محاولة (§7.5)، والبلوك يضمن ذلك بتشغيل
    // المراحل الثلاث في نداء واحد. و`challengeId` يأتي من `step/init`.
  }

  /// الحالات النهائية (`locked_out` / 410): التحدّي الحالي ميت وإعادة المحاولة
  /// عليه تُرجع الخطأ نفسه. نطلب تحدّيًا **جديدًا** من `init`.
  void _restartWithNewChallenge() {
    context.read<AuthBloc>().add(ResetInitEvent(midLogin: widget.midLogin));
  }

  // ── الكاميرا ───────────────────────────────────────────────────────────────

  Future<void> _setupCamera() async {
    if (mounted) {
      setState(() {
        _initializing = true;
        _permissionDenied = false;
      });
    }
    try {
      final status = await Permission.camera.request();
      if (!status.isGranted) {
        if (mounted) {
          setState(() {
            _initializing = false;
            _permissionDenied = true;
          });
        }
        return;
      }
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) setState(() => _initializing = false);
        return;
      }
      final front = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        front,
        ResolutionPreset.medium,
        enableAudio: false,
        // ⚠️ ليست تفضيلاً: ML Kit يقبل NV21 على أندرويد و BGRA على iOS فقط.
        // كانت `jpeg` هنا وهي تعمل مع takePicture لكنها تُفشل مجرى الإطارات.
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      _lightGate.reset();
      _lightStageSince = DateTime.now();
      setState(() {
        _controller = controller;
        _initializing = false;
        _stage = _Stage.checkingLight;
      });
      await _startStream();
    } catch (_) {
      if (mounted) setState(() => _initializing = false);
    }
  }

  Future<void> _startStream() async {
    final controller = _controller;
    if (controller == null || _streaming) return;
    _streaming = true;
    try {
      await controller.startImageStream(_onFrame);
    } catch (_) {
      _streaming = false;
    }
  }

  Future<void> _releaseCamera() async {
    final controller = _controller;
    if (controller == null) return;

    // ⚠️ **أزِل `CameraPreview` من الشجرة قبل `dispose()`.**
    //
    // `CameraPreview` يستمع إلى `CameraValue` عبر `ValueListenableBuilder`،
    // و`dispose()` يُشعر مستمعيه — فيُعاد بناؤه ويستدعي `buildPreview()` على
    // متحكّم مُتخلَّص منه فيُلقي:
    //   CameraException(Disposed CameraController, buildPreview() was called…)
    //
    // تصفير المرجع وحده لا يكفي: بلا `setState` وانتظار إطار تبقى الودجة في
    // الشجرة حين يصل الإشعار.
    if (mounted) {
      setState(() => _controller = null);
      await WidgetsBinding.instance.endOfFrame;
    } else {
      _controller = null;
    }

    try {
      if (_streaming) {
        _streaming = false;
        await controller.stopImageStream();
      }
    } catch (_) {
      // المجرى متوقّف أصلاً.
    }
    await controller.dispose();
  }

  // ── مجرى واحد، مرحلتان ─────────────────────────────────────────────────────

  Future<void> _onFrame(CameraImage image) async {
    if (!mounted) return;
    switch (_stage) {
      case _Stage.checkingLight:
        _readLight(image);
        return;
      case _Stage.handedOff:
        return;
    }
  }

  /// المرحلة الأولى: هل الغرفة مضاءة بما يكفي لتستحقّ جلسة مدفوعة؟
  void _readLight(CameraImage image) {
    final now = DateTime.now();
    if (now.difference(_lastLightSample) < _lightSampleInterval) return;
    _lastLightSample = now;

    final sample = measureLumaPlane(
      luma: image.planes.first.bytes,
      width: image.width,
      height: image.height,
      bytesPerRow: image.planes.first.bytesPerRow,
    );

    // إطار لا يعطي قراءة **يتنازل** عن البوّابة بدل أن يحبس مستخدماً كاميرته
    // لا تعطي قراءة أصلاً.
    final passed = sample == null ? true : _lightGate.accept(sample, now: now);
    final since = _lightStageSince ?? now;
    final heldLongEnough = now.difference(since) >= _minLightStage;

    if (!mounted) return;
    setState(() {});
    if (!passed || !heldLongEnough) return;

    // ⚠️ **لا نُسلّم من داخل معالج المجرى.**
    //
    // التسليم يستدعي `stopImageStream()`، ونداؤها من داخل دالة استقبال
    // الإطارات يترك الكاميرا **نصف محرَّرة**: المستهلك التالي (CameraX في شاشة
    // AWS) يربط معاينةً تعمل بينما مجرى التحليل عنده مجوَّع — فتظهر صورة حيّة
    // ولا يُكتشف وجه. (شخّصه فريق حزمة trydos_wallet في مسارهم.)
    //
    // نقلب المرحلة **تزامنياً** فلا يدخل إطار آخر، ونؤجّل التسليم إلى ما بعد
    // عودة هذه الدالة.
    _stage = _Stage.handedOff;
    Timer.run(_handOffToDetector);
  }


  /// المرحلة الثانية: تسليم التحدّي إلى كاشف AWS الأصلي.
  ///
  /// يُطلق تلقائياً فور اجتياز الإضاءة — بلا زرّ.
  Future<void> _handOffToDetector() async {
    if (!mounted) return;
    // المرحلة قُلبت تزامنياً في `_readLight` قبل تأجيل هذا النداء.
    setState(() {});

    // **تحرير الكاميرا قبل فتح الكاشف** (§7.3): مستهلكان لنفس الكاميرا
    // الأمامية يُفشلان الجلسة — الكاشف يفتحها بنفسه.
    await _releaseCamera();
    if (!mounted) return;
    setState(() {});

    context.read<AuthBloc>().add(
      ReverifyFaceEvent(
        challengeId: widget.challengeId,
        midLogin: widget.midLogin,
      ),
    );
  }

  /// إعادة المحاولة بعد فشل قابل لإعادة المحاولة: نعود للمرحلة الأولى ونفتح
  /// الكاميرا من جديد على **نفس** التحدّي.
  Future<void> _retryFromLightStage() async {
    await _releaseCamera();
    if (!mounted) return;
    await _setupCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _releaseCamera();
    } else if (state == AppLifecycleState.resumed &&
        _controller == null &&
        _stage != _Stage.handedOff) {
      _setupCamera();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _releaseCamera();
    super.dispose();
  }

  // ── الواجهة ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<AuthBloc, AuthState>(
      listenWhen: (p, c) => p.reverifyFaceStatus != c.reverifyFaceStatus,
      listener: (context, s) {
        // فشل قابل لإعادة المحاولة بعد تسليم التحدّي: أعِد المراحل من أوّلها
        // ليحصل المستخدم على نفس التوجيه (إضاءة ثم تأطير) لا على زرّ أعمى.
        if (_stage == _Stage.handedOff &&
            (s.reverifyFaceStatus == ReverifyFaceStatus.failed ||
                s.reverifyFaceStatus == ReverifyFaceStatus.error)) {
          _retryFromLightStage();
        }
      },
      buildWhen: (p, c) => p.reverifyFaceStatus != c.reverifyFaceStatus,
      builder: (context, s) {
        final verifying = s.reverifyFaceStatus == ReverifyFaceStatus.loading;
        // نهائي: نفدت المحاولات (locked_out) أو انتهى التحدّي (410/401).
        // المخرج الوحيد تحدٍّ جديد من init.
        final terminal =
            s.reverifyFaceStatus == ReverifyFaceStatus.lockedOut ||
            s.reverifyFaceStatus == ReverifyFaceStatus.expired;
        final verifyFailed =
            s.reverifyFaceStatus == ReverifyFaceStatus.failed ||
            s.reverifyFaceStatus == ReverifyFaceStatus.error;
        return SingleChildScrollView(
          padding: EdgeInsets.symmetric(horizontal: 30.w),
          child: Column(
            children: [
              Text(
                LocaleKeys.face_verify_title.tr(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _dark,
                  fontSize: 24.sp,
                  fontWeight: FontWeight.bold,
                ),
              ),
              SizedBox(height: 10.h),
              Text(
                LocaleKeys.face_verify_subtitle.tr(),
                textAlign: TextAlign.center,
                style: TextStyle(color: _muted, fontSize: 13.sp, height: 1.4),
              ),
              SizedBox(height: 24.h),
              _cameraBox(verifying),
              if (verifyFailed || terminal) ...[
                SizedBox(height: 10.h),
                Text(
                  _errorText(s),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: const Color(0xffFF5F61),
                    fontSize: 12.sp,
                  ),
                ),
              ],
              SizedBox(height: 24.h),
              if (terminal) _restartButton(),
            ],
          ),
        );
      },
    );
  }

  /// توجيه المرحلة الحالية. في مرحلة الإضاءة يأتي النصّ من حكم البوّابة نفسها
  /// لأن العلاج يختلف: «استدر» عند الإضاءة الخلفية، لا «ابحث عن ضوء».
  String _stageHint() {
    if (_stage == _Stage.handedOff) return LocaleKeys.face_verify_checking.tr();
    switch (_lightGate.verdict) {
      case FaceLightVerdict.tooDark:
        return LocaleKeys.face_verify_light_too_dark.tr();
      case FaceLightVerdict.tooBright:
        return LocaleKeys.face_verify_light_too_bright.tr();
      case FaceLightVerdict.backlit:
        return LocaleKeys.face_verify_light_backlit.tr();
      case FaceLightVerdict.tooBlurry:
        return LocaleKeys.face_verify_light_too_blurry.tr();
      case FaceLightVerdict.ok:
        return LocaleKeys.face_verify_light_checking.tr();
    }
  }

  String _errorText(AuthState s) {
    switch (s.reverifyFaceStatus) {
      case ReverifyFaceStatus.lockedOut:
        return LocaleKeys.face_verify_locked_out.tr();
      case ReverifyFaceStatus.expired:
        return LocaleKeys.face_verify_expired.tr();
      default:
        return s.resetError?.isNotEmpty == true
            ? s.resetError!
            : LocaleKeys.face_verify_failed.tr();
    }
  }

  /// إطار الكاميرا: مستطيل بزوايا دائرية داخل حافّة سوداء، بأربعة أقواس صفراء
  /// في الزوايا، وشريط توجيه داكن أسفله — مطابق لتصميم الشاشة المعتمد.
  Widget _cameraBox(bool verifying) {
    return AspectRatio(
      aspectRatio: _frameAspect,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(_frameRadius.r),
        ),
        padding: EdgeInsets.all(_frameInset.w),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(_innerRadius.r),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _preview(),
                ],
              ),
            ),
            // الأقواس الصفراء فوق المعاينة لا تحتها، وإلّا قصّها الـ ClipRRect.
            const Positioned.fill(
              child: IgnorePointer(child: CustomPaint(painter: _CornersPainter())),
            ),
            if (!verifying)
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.only(bottom: 14.h),
                  child: _hintPill(),
                ),
              ),
            if (verifying)
              Container(
                color: Colors.black.withValues(alpha: 0.45),
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(color: Colors.white),
                    SizedBox(height: 12.h),
                    Text(
                      LocaleKeys.face_verify_checking.tr(),
                      style: TextStyle(color: Colors.white, fontSize: 13.sp),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// شريط التوجيه داخل الإطار — نصّه هو نصّ المرحلة نفسه، فلا يُعرض مرّتين.
  Widget _hintPill() {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 8.h),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10.r),
      ),
      child: Text(
        _stageHint(),
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.white, fontSize: 12.sp),
      ),
    );
  }

  Widget _preview() {
    if (_initializing) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_permissionDenied) {
      return Padding(
        padding: EdgeInsets.all(20.w),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.no_photography_outlined, color: _muted, size: 36.sp),
              SizedBox(height: 10.h),
              Text(
                LocaleKeys.face_verify_camera_permission.tr(),
                textAlign: TextAlign.center,
                style: TextStyle(color: _muted, fontSize: 12.sp),
              ),
              SizedBox(height: 8.h),
              TextButton(
                onPressed: openAppSettings,
                child: Text(LocaleKeys.face_verify_open_settings.tr()),
              ),
            ],
          ),
        ),
      );
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const Center(child: Icon(Icons.camera_alt_outlined));
    }
    Widget preview = ClipOval(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: controller.value.previewSize?.height ?? 280.w,
          height: controller.value.previewSize?.width ?? 280.w,
          child: CameraPreview(controller),
        ),
      ),
    );
    if (_mirrorPreview) {
      preview = Transform.flip(flipX: true, child: preview);
    }
    return preview;
  }

  /// الزرّ الوحيد الباقي: الحالات النهائية فقط. المسار العادي تلقائي بالكامل —
  /// إضاءة ثم تأطير ثم تسليم — فلا زرّ «التقاط» بعد الآن.
  Widget _restartButton() {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: _restartWithNewChallenge,
        style: ElevatedButton.styleFrom(
          backgroundColor: _blue,
          foregroundColor: Colors.white,
          minimumSize: Size(double.infinity, 56.h),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18.r),
          ),
        ),
        child: Text(
          LocaleKeys.face_verify_restart.tr(),
          style: TextStyle(fontSize: 16.sp, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
