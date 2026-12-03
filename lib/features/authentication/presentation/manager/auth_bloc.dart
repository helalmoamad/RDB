import 'dart:async';
import 'dart:convert';

// ignore: depend_on_referenced_packages
import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:get_it/get_it.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:rdb/common/helper/helper_functions.dart';
import 'package:rdb/features/authentication/data/models/get_user_country_response_model.dart';
import 'package:rdb/features/authentication/domain/entities/verify_otp_session_status.dart';
import 'package:rdb/features/authentication/domain/use_cases/complete_session_usecase.dart';
import 'package:rdb/features/authentication/data/models/passkey_model.dart';
import 'package:rdb/features/authentication/domain/use_cases/get_passkey_list_usecase.dart';
import 'package:rdb/features/authentication/domain/use_cases/get_user_profile_usecase.dart';
import 'package:rdb/features/authentication/domain/use_cases/refresh_token_usecase.dart';
import 'package:rdb/features/authentication/domain/use_cases/remove_fcm_usecase.dart';
import 'package:rdb/features/authentication/domain/use_cases/send_fcm_usecase.dart';
import 'package:rdb/features/authentication/domain/use_cases/switch_to_app_usecase.dart';
import 'package:trydos_wallet/trydos_wallet.dart' show TrydosWallet;
import 'package:rdb/features/authentication/domain/use_cases/verify_session_passcode_usecase.dart';
import 'package:rdb/features/authentication/domain/use_cases/verify_step_passcode_usecase.dart';
import '../../domain/use_cases/set_passcode_usecase.dart';
import '../../domain/use_cases/change_passcode_usecase.dart';
// ignore: depend_on_referenced_packages
import 'package:stream_transform/stream_transform.dart';
import 'package:rdb/core/error/error_manager.dart';
import 'package:rdb/core/error/failures.dart';
import 'package:rdb/enums/status_code_type.dart';
import 'package:rdb/routes/router.dart';
import 'package:rdb/core/use_case/use_case.dart';
import 'package:rdb/features/authentication/domain/use_cases/get_user_country_usecase.dart';

import 'package:rdb/features/authentication/domain/use_cases/send_otp_usecase.dart';
import 'package:rdb/features/authentication/domain/use_cases/update_user_profile_usecase.dart';

import 'package:rdb/features/authentication/domain/use_cases/verify_otp_signin_usecase.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:rdb/features/authentication/data/data_sources/face_liveness_channel.dart';
import 'package:rdb/service/language_service.dart';
import 'package:rdb/features/authentication/data/models/reset_passcode_models.dart';
import 'package:rdb/features/authentication/domain/use_cases/reset_passcode_usecases.dart';
import '../../../../common/helper/show_message.dart';
import '../../../../core/domin/repositories/prefs_repository.dart';
import '../../data/models/verify_otp_sign_up_and_in_response_model.dart';

part 'auth_event.dart';

part 'auth_state.dart';

const throttleDuration = Duration(minutes: 2);

EventTransformer<E> throttleDroppable<E>(Duration duration) {
  return (events, mapper) {
    return droppable<E>().call(events.throttle(duration), mapper);
  };
}

@LazySingleton()
class AuthBloc extends Bloc<AuthEvent, AuthState> {
  AuthBloc(
    //this.createWalletUseCase,
    //this.loginToWalletUseCase,
    this.sendOtpUseCase,
    this.verifyOtpSignInUseCase,
    this.updateUserProfileUseCase,
    this.verifyStepPasscodeUseCase,
    this.verifySessionPasscodeUseCase,
    this.getUserCountryUseCase,
    this.getPasskeyListUseCase,
    this.getUserProfileUseCase,
    this.completeSessionUsecase,
    this.setPasscodeUseCase,
    this.removeFcmTokenUsecase,
    this.changePasscodeUseCase,
    this.refreshTokenUsecase,
    this.switchToAppUsecase,
    this.resetInitUseCase,
    this.resetSendOtpUseCase,
    this.resetVerifyOtpUseCase,
    this.resetQuestionsUseCase,
    this.resetAnswersUseCase,
    this.resetCompleteUseCase,
    this.reverifyFaceVerifyUseCase,
    this.reverifyFaceStartUseCase,
    this.reverifyFaceCredentialsUseCase,
    this.sendFcmUseCase,
    // this.verifyOtpSignUpUseCase,
  ) : super(const AuthState()) {
    on<AuthEvent>((event, emit) {});

    /* on<LoginToWalletEvent>(
      _onLoginToWalletEvent,
      transformer: throttleDroppable(const Duration(seconds: 10)),
    );*/

    on<SendOtpEvent>(
      _onSendOtpEvent,
      transformer: throttleDroppable(const Duration(seconds: 10)),
    );
    on<SaveErrorSigneInVerify>(_onSaveErrorSigneInVerify);
    on<ResetAllData>(_onResetAllData);
    on<VerifyOtpSignInEvent>(_onVerifyOtpSignInEvent);
    on<RemoveFcmTokenEvent>(_onRemoveFcmTokenEvent);

    on<UpdateUserProfileEvent>(_onUpdateUserProfileEvent);
    on<GetUserProfileEvent>(_onGetUserProfileEvent);
    on<VerifyStepPasscodeEvent>(_onVerifyStepPasscodeEvent);
    on<VerifySessionPasscodeEvent>(_onVerifySessionPasscodeEvent);
    on<SetPasscodeEvent>(_onSetPasscodeEvent);
    on<ChangePasscodeEvent>(_onChangePasscodeEvent);

    // on<VerifyOtpSignUpEvent>(_onVerifyOtpSignUpEvent);

    on<GetUserCountryEvent>(
      _onGetUserCountryEvent,
      //transformer: throttleDroppable(throttleDuration)
    );
    on<GetPasskeyListEvent>(_onGetPasskeyListEvent);
    on<RefreshTokenEvent>(_onRefreshTokenEvent);
    on<SendFcmTokenEvent>(_onSendFcmTokenEvent, transformer: droppable());
    on<EnsureWalletTokenValidEvent>(_onEnsureWalletTokenValidEvent);
    on<SwitchToAppEvent>(_onSwitchToAppEvent);
    on<ResetSwitchToAppEvent>(_onResetSwitchToAppEvent);
    // on<CreateWalletEvent>(_onCreateWalletEvent);

    // إعادة تعيين رمز المرور
    on<ResetInitEvent>(_onResetInitEvent);
    on<ResetSendOtpEvent>(_onResetSendOtpEvent);
    on<ResetVerifyOtpEvent>(_onResetVerifyOtpEvent);
    // droppable: يُسقِط أي طلب أسئلة جديد يصل أثناء وجود طلب جارٍ، فيمنع
    // تكرار /step/questions مهما تعدّدت مصادر الإطلاق (المستمع/الـ interceptor).
    on<ResetQuestionsEvent>(_onResetQuestionsEvent, transformer: droppable());
    on<ResetAnswersEvent>(_onResetAnswersEvent);
    on<ResetCompleteEvent>(_onResetCompleteEvent);
    on<ReverifyStartEvent>(_onReverifyStartEvent);
    on<ReverifyFaceEvent>(_onReverifyFaceEvent);
    on<ResetFlowClearEvent>(_onResetFlowClear);
  }

  FutureOr<void> _onResetFlowClear(
    ResetFlowClearEvent event,
    Emitter<AuthState> emit,
  ) {
    emit(
      state.copyWith(
        resetInitStatus: ResetInitStatus.init,
        resetSendOtpStatus: ResetSendOtpStatus.init,
        resetVerifyOtpStatus: ResetVerifyOtpStatus.init,
        resetQuestionsStatus: ResetQuestionsStatus.init,
        resetAnswersStatus: ResetAnswersStatus.init,
        resetCompleteStatus: ResetCompleteStatus.init,
        reverifyFaceStatus: ReverifyFaceStatus.init,
        reverifyStartStatus: ReverifyStartStatus.init,
        reverifySessionId: '',
        resetQuestions: const [],
        resetToken: '',
        faceStepToken: '',
        resetLockedUntil: '',
        resetLockoutHours: 0,
        resetAttemptsRemaining: 0,
        resetError: null,
      ),
    );
  }

  final ResetInitUseCase resetInitUseCase;
  final RemoveFcmUsecase removeFcmTokenUsecase;
  final ResetSendOtpUseCase resetSendOtpUseCase;
  final ResetVerifyOtpUseCase resetVerifyOtpUseCase;
  final ResetQuestionsUseCase resetQuestionsUseCase;
  final ResetAnswersUseCase resetAnswersUseCase;
  final ResetCompleteUseCase resetCompleteUseCase;
  final ReverifyFaceVerifyUseCase reverifyFaceVerifyUseCase;
  final ReverifyFaceStartUseCase reverifyFaceStartUseCase;
  final ReverifyFaceCredentialsUseCase reverifyFaceCredentialsUseCase;

  /// كاشف AWS Liveness الأصلي. بلا تبعيات ولا حالة، ويغلّف `MethodChannel`
  /// ثابتة — فيُنشأ هنا مباشرةً بدل تسجيله في الـ DI.
  final FaceLivenessChannel _faceLiveness = FaceLivenessChannel();
  final SendFcmUseCase sendFcmUseCase;

  final SendOtpUseCase sendOtpUseCase;
  final VerifyOtpSignInUseCase verifyOtpSignInUseCase;
  final CompleteSessionUsecase completeSessionUsecase;
  final VerifyStepasscodeUseCase verifyStepPasscodeUseCase;
  final GetUserProfileUseCase getUserProfileUseCase;
  final UpdateUserProfileUseCase updateUserProfileUseCase;
  //final VerifyOtpSignUpUseCase verifyOtpSignUpUseCase;
  //final CreateWalletUseCase createWalletUseCase;
  // final LoginToWalletUseCase loginToWalletUseCase;
  final GetUserCountryUseCase getUserCountryUseCase;
  final GetPasskeyListUseCase getPasskeyListUseCase;
  final VerifySessionPasscodeUseCase verifySessionPasscodeUseCase;
  final SetPasscodeUseCase setPasscodeUseCase;
  final ChangePasscodeUseCase changePasscodeUseCase;
  final RefreshTokenUsecase refreshTokenUsecase;
  final SwitchToAppUsecase switchToAppUsecase;
  final PrefsRepository _prefsRepository = GetIt.I<PrefsRepository>();

  /// طلب الـ refresh الجاري حاليًا (إن وُجد) — يمنع إطلاق طلب refresh آخر
  /// أثناء وجود واحد قيد التنفيذ.
  Future<bool>? _refreshInFlight;

  FutureOr<void> _onUpdateUserProfileEvent(
    UpdateUserProfileEvent event,
    Emitter<AuthState> emit,
  ) async {
    final nameParts = event.fullName
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    final firstName = nameParts.isEmpty ? '' : nameParts.first;
    final lastName = nameParts.length > 1 ? nameParts.sublist(1).join(' ') : '';

    emit(
      state.copyWith(
        updateUserProfileStatus: UpdateUserProfileStatus.loading,
        updateUserProfileError: '',
      ),
    );

    final response = await updateUserProfileUseCase(
      UpdateUserProfileParams(
        profilePictureUrl: _prefsRepository.photo ?? '',
        firstName: firstName,
        lastName: lastName,
      ),
    );

    response.fold(
      (failure) {
        emit(
          state.copyWith(
            updateUserProfileStatus: UpdateUserProfileStatus.failure,
            updateUserProfileError: failure.message.isEmpty
                ? 'Failed to update profile'
                : failure.message,
          ),
        );
      },
      (_) {
        _prefsRepository.setUserName(event.fullName);
        emit(
          state.copyWith(
            updateUserProfileStatus: UpdateUserProfileStatus.success,
            updateUserProfileError: '',
          ),
        );
      },
    );
  }

  FutureOr<void> _onRemoveFcmTokenEvent(
    RemoveFcmTokenEvent event,
    Emitter<AuthState> emit,
  ) async {
    final res = await removeFcmTokenUsecase(
      RemoveFcmParams(fcmToken: _prefsRepository.fcmTokenId),
    );
    res.fold(
      (_) {
        // فشل → لا نحدّث sentFcmToken (سيُعاد الإرسال لاحقاً).
      },
      (ok) {
        if (ok) _prefsRepository.setSentFcmToken("");
      },
    );
  }

  FutureOr<void> _onGetUserProfileEvent(
    GetUserProfileEvent event,
    Emitter<AuthState> emit,
  ) async {
    if (_prefsRepository.walletToken == null ||
        (_prefsRepository.shouldShowSwitch ?? false)) {
      return;
    }
    final response = await getUserProfileUseCase(NoParams());
    response.fold((failure) {}, (userProfile) {
      _prefsRepository.setUserName(
        "${userProfile.firstName} ${userProfile.lastName}",
      );
      _prefsRepository.setEmail(userProfile.email);
      _prefsRepository.setPhoneNumber(userProfile.phoneNumber);
      _prefsRepository.setPhoto(userProfile.profilePictureURL ?? '');
      _prefsRepository.setMemberSince(userProfile.createdAt);
      _prefsRepository.setVerifiedPhone(userProfile.isPhoneVerified);
      _prefsRepository.setIsAccountActive(!userProfile.isBlocked);
      _prefsRepository.setIsTwoFactorEnabled(userProfile.isTwoFactorEnabled);
      // تحديث حالة توثيق الهوية (KYC) كل مرة يُجلب فيها البروفايل.
      _prefsRepository.setIsKycVerification(
        userProfile.kycVerification.isVerified,
      );
    });
  }

  FutureOr<void> _onGetPasskeyListEvent(
    GetPasskeyListEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(
      state.copyWith(
        passkeyListStatus: GetPasskeyListStatus.loading,
        passkeyListError: '',
      ),
    );

    final response = await getPasskeyListUseCase(NoParams());
    response.fold(
      (failure) {
        emit(
          state.copyWith(
            passkeyListStatus: GetPasskeyListStatus.failure,
            passkeyListError: failure.message.isEmpty
                ? 'Failed to load passkeys'
                : failure.message,
          ),
        );
      },
      (passkeys) {
        if (passkeys.isEmpty) {
          _prefsRepository.setBiometricEnrolledKey(false);
        } else {
          _prefsRepository.setBiometricEnrolledKey(true);
        }
        emit(
          state.copyWith(
            passkeyListStatus: GetPasskeyListStatus.success,
            passkeys: passkeys,
            passkeyListError: '',
          ),
        );
      },
    );
  }

  FutureOr<void> _onSendOtpEvent(
    SendOtpEvent event,
    Emitter<AuthState> emit,
  ) async {
    _prefsRepository.clearVerificationId();
    emit(state.copyWith(sendOtpStatus: SendOtpStatus.loading));
    final response = await sendOtpUseCase(
      SendOtpParams(
        isViaWhatsApp: event.isViaWhatsApp,
        phone: event.phone,
        isResend: event.isResend,
        isSignUp: event.isSignUp,
      ),
    );
    response.fold(
      (l) {
        if (ErrorManager.shouldRetry('SendOtpEvent', l.statusCode)) {
          add(
            SendOtpEvent(
              isViaWhatsApp: event.isViaWhatsApp,
              phone: event.phone,
              isResend: event.isResend,
              isSignUp: event.isSignUp,
            ),
          );
          ErrorManager.incrementRetry('SendOtpEvent');
        }
        emit(
          state.copyWith(
            sendOtpStatus: SendOtpStatus.failure,
            sendOtpError: 'please wait some seconds and try again',
          ),
        );
      },
      (r) {
        ErrorManager.resetRetry('SendOtpEvent');
        _prefsRepository.setsessionInfo(r.sessionInfo!);
        emit(
          state.copyWith(
            sendOtpStatus: SendOtpStatus.success,
            verifyOtpFromGuestStatus: VerifyOtpFromGuestStatus.init,
            verifyOtpSignInStatus: VerifyOtpSignInStatus.init,
            otpMsegatId: r.msegatId,
            otpProvider: r.provider,
          ),
        );
      },
    );
  }

  FutureOr<void> _onVerifyStepPasscodeEvent(
    VerifyStepPasscodeEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(verifyPasscodeStatus: VerifyPasscodeStatus.loading));
    final response = await verifyStepPasscodeUseCase(
      VerifyPasscodeParams(passcode: event.passcode),
    );
    await response.fold(
      (failure) {
        emit(
          state.copyWith(verifyPasscodeStatus: VerifyPasscodeStatus.failure),
        );
      },
      (isVerified) async {
        _prefsRepository.setSessionToken(isVerified.sessionToken);
        final response = await completeSessionUsecase(
          CompleteSessionParams(sessionToken: isVerified.sessionToken),
        );
        await response.fold((l) async {}, (r) async {
          try {
            _prefsRepository.setUserId(r.user!.id.toString());

            _prefsRepository.setUserName(
              "${r.user?.firstName ?? ''} ${r.user?.lastName ?? ''}",
            );

            _prefsRepository.setEmail(r.user?.email ?? "");
            _prefsRepository.setPhoto(r.user?.profilePictureUrl ?? "");
            _prefsRepository.setMemberSince(
              (r.user?.createdAt ?? '').toString(),
            );
            // ⚠️ `await` إلزامي هنا: `setWalletToken` يكتب في الـ Keystore
            // ثم **يحدّث الكاش في آخر سطر**، و`walletToken` getter يقرأ الكاش
            // وحده. بلا انتظار، أي طلب لاحق يجد الكاش فارغًا فلا تُكتب ترويسة
            // `Authorization` ويردّ الخادم `{"reason":"missing_token"}` —
            // وهو ما كان يحدث مع `sessions/passkey/list` بعد الدخول.
            await _prefsRepository.setWalletToken(r.accessToken!.token!);
            await _prefsRepository.setWalletRefreshToken(
              r.refreshToken?.token ?? "",
            );
            _prefsRepository.setWalletTokenExpiresAt(r.accessToken?.expiresAt);
            _prefsRepository.setSessionToken(r.sessionToken ?? "");

            _prefsRepository.setTokenExpired(false);
            _prefsRepository.setUserId(r.user!.id.toString());

            // ignore: unrelated_type_equality_checks
            _prefsRepository.setVerifiedPhone(r.user?.isPhoneVerified ?? false);
            _prefsRepository.setPhoneNumber((r.user?.phoneNumber).toString());
            _prefsRepository.setIsAccountActive(!(r.user?.isBlocked ?? false));
            _prefsRepository.setIsTwoFactorEnabled(
              r.user?.isTwoFactorEnabled ?? false,
            );
            _prefsRepository.setIsKycVerification(
              (r.user?.kycVerification?.status ?? '').toLowerCase() ==
                  'verified',
            );
            _prefsRepository.setVerifiedPhonePeforeExpiredToken(false);

            ////////////////////////
          } catch (error) {
            showMessage(error.toString(), hasError: true);
          }

          emit(
            state.copyWith(
              verifyOtpSignInStatus: VerifyOtpSignInStatus.success,
              walletUser: r.user,
              signInErrorMessage: r.status,
              verifyPasscodeStatus: VerifyPasscodeStatus.success,
            ),
          );
          // كان هنا `Future.delayed(1s)` — رهانٌ على أن كتابة التوكن تنتهي
          // خلال ثانية. تفشل على جهاز بطيء أو عند أوّل كتابة في الـ Keystore.
          // التوكن صار منتظَرًا أعلاه، فالطلب يخرج الآن بترويسة مضمونة.
          add(GetPasskeyListEvent());
        });
      },
    );
  }

  FutureOr<void> _onVerifySessionPasscodeEvent(
    VerifySessionPasscodeEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(verifyPasscodeStatus: VerifyPasscodeStatus.loading));
    final response = await verifySessionPasscodeUseCase(event.passcode);
    response.fold(
      (failure) {
        emit(
          state.copyWith(verifyPasscodeStatus: VerifyPasscodeStatus.failure),
        );
      },
      (isVerified) async {
        emit(
          state.copyWith(verifyPasscodeStatus: VerifyPasscodeStatus.success),
        );
      },
    );
  }

  /*FutureOr<void> _onLoginToWalletEvent(
    LoginToWalletEvent event,
    Emitter<AuthState> emit,
  ) async {
    final response = await loginToWalletUseCase(
      LoginToWalletParams(
        otpIdToken: event.otpIdToken,
        phone: event.phone,
        name: event.name,
      ),
    );
    response.fold(
      (l) {
        if (ErrorManager.shouldRetry('LoginToWalletEvent', l.statusCode)) {
          add(
            LoginToWalletEvent(
              otpIdToken: event.otpIdToken,
              phone: event.phone,
              name: event.name,
            ),
          );
          ErrorManager.incrementRetry('LoginToWalletEvent');
        }
      },
      (r) {
        _prefsRepository.setWalletToken(r.accessToken?.token ?? "");
        add(CreateWalletEvent());

        ErrorManager.resetRetry('LoginToWalletEvent');
      },
    );
  }*/

  /*FutureOr<void> _onCreateWalletEvent(
    CreateWalletEvent event,
    Emitter<AuthState> emit,
  ) async {
    if (_prefsRepository.isCreateWallet ?? false) {
      //  GetIt.I<HomeBloc>().add(GetCurrenciesForWalletEvent());
      return;
    }
    final response = await createWalletUseCase(NoParams());
    response.fold(
      (l) {
        if (l.statusCode == 409) {
          _prefsRepository.setIsCearteWallet(true);
          //  GetIt.I<HomeBloc>().add(GetCurrenciesForWalletEvent());
          return;
        }
        if (ErrorManager.shouldRetry('CreateWalletEvent', l.statusCode)) {
          add(CreateWalletEvent());
          ErrorManager.incrementRetry('CreateWalletEvent');
          return;
        }
        //  GetIt.I<HomeBloc>().add(GetCurrenciesForWalletEvent());
      },
      (r) {
        _prefsRepository.setIsCearteWallet(true);
        ErrorManager.resetRetry('CreateWalletEvent');
        //   GetIt.I<HomeBloc>().add(GetCurrenciesForWalletEvent());
      },
    );
  }*/

  FutureOr<void> _onVerifyOtpSignInEvent(
    VerifyOtpSignInEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(verifyOtpSignInStatus: VerifyOtpSignInStatus.loading));

    final response = await verifyOtpSignInUseCase(
      VerifyOtpSignInParams(
        sessionInfo: event.sessionInfo,
        otp: event.otp,
        action: event.action,
        phone: event.phone,
        msegatId: event.msegatId,
        provider: event.provider,
        platform: event.platform,
        deviceId: event.deviceId,
        deviceInfo: event.deviceInfo,
      ),
    );
    await response.fold(
      (l) {
        if (ErrorManager.shouldRetry('VerifyOtpSignInEvent', l.statusCode)) {
          add(
            VerifyOtpSignInEvent(
              sessionInfo: event.sessionInfo,
              otp: event.otp,
              action: event.action,
              phone: event.phone,
            ),
          );
          ErrorManager.incrementRetry('VerifyOtpSignInEvent');
        }
        emit(
          state.copyWith(verifyOtpSignInStatus: VerifyOtpSignInStatus.failure),
        );
      },
      (r) async {
        if ((r.status ?? "") != VerifyOtpSessionStatus.requiresPasscode.value) {
          final response = await completeSessionUsecase(
            CompleteSessionParams(sessionToken: r.sessionToken ?? ""),
          );
          response.fold((l) {}, (r) {
            try {
              _prefsRepository.setUserId(r.user!.id.toString());

              _prefsRepository.setUserName(
                "${r.user?.firstName ?? ''} ${r.user?.lastName ?? ''}",
              );

              _prefsRepository.setEmail(r.user?.email ?? "");
              _prefsRepository.setPhoto(r.user?.profilePictureUrl ?? "");
              _prefsRepository.setMemberSince(
                (r.user?.createdAt ?? '').toString(),
              );
              _prefsRepository.setWalletToken(r.accessToken!.token!);
              _prefsRepository.setWalletTokenExpiresAt(
                r.accessToken?.expiresAt,
              );
              _prefsRepository.setWalletRefreshToken(
                r.refreshToken?.token ?? "",
              );
              _prefsRepository.setSessionToken(r.sessionToken ?? "");

              _prefsRepository.setTokenExpired(false);
              _prefsRepository.setUserId(r.user!.id.toString());

              // ignore: unrelated_type_equality_checks
              _prefsRepository.setVerifiedPhone(
                r.user?.isPhoneVerified ?? false,
              );
              _prefsRepository.setPhoneNumber((r.user?.phoneNumber).toString());
              _prefsRepository.setIsAccountActive(
                !(r.user?.isBlocked ?? false),
              );
              _prefsRepository.setIsTwoFactorEnabled(
                r.user?.isTwoFactorEnabled ?? false,
              );
              _prefsRepository.setIsKycVerification(
                (r.user?.kycVerification?.status ?? '').toLowerCase() ==
                    'verified',
              );
              _prefsRepository.setVerifiedPhonePeforeExpiredToken(false);

              ////////////////////////
              // ignore: empty_catches
            } catch (error) {}

            emit(
              state.copyWith(
                verifyOtpSignInStatus: VerifyOtpSignInStatus.success,
                walletUser: r.user,
                signInErrorMessage: r.status,
              ),
            );
          });
        } else {
          ErrorManager.resetRetry('VerifyOtpSignInEvent');
          try {
            _prefsRepository.setUserId(r.user!.id.toString());
            // ⚠️ **ثغرة أمنية إن لم تُنتظر.** هذه علامة «الحساب له رمز مرور»
            // يقرأها التوجيه كـ `isPinSet`. والكتابة تمرّ بالـ Keystore ثم
            // تحدّث الكاش في آخر سطر؛ فإن قرأها التوجيه قبل اكتمالها وجدها
            // فارغة فأرسل المستخدم إلى **تعيين رمز جديد** بدل التحقّق —
            // أي ضبط رمز مرور لحساب قائم باجتياز OTP وحده.
            await _prefsRepository.setPasscode('true');

            _prefsRepository.setUserName(
              "${r.user?.firstName ?? ''} ${r.user?.lastName ?? ''}",
            );

            _prefsRepository.setEmail(r.user?.email ?? "");
            _prefsRepository.setPhoto(r.user?.profilePictureUrl ?? "");
            _prefsRepository.setMemberSince(
              (r.user?.createdAt ?? '').toString(),
            );
            _prefsRepository.setWalletToken(r.accessToken?.token ?? "");
            _prefsRepository.setWalletTokenExpiresAt(r.accessToken?.expiresAt);
            _prefsRepository.setWalletRefreshToken(r.refreshToken?.token ?? "");
            _prefsRepository.setSessionToken(r.sessionToken ?? "");

            _prefsRepository.setTokenExpired(false);
            _prefsRepository.setUserId(r.user!.id.toString());

            // ignore: unrelated_type_equality_checks
            _prefsRepository.setVerifiedPhone(r.user?.isPhoneVerified ?? false);
            _prefsRepository.setPhoneNumber((r.user?.phoneNumber).toString());
            _prefsRepository.setIsAccountActive(!(r.user?.isBlocked ?? false));
            _prefsRepository.setIsTwoFactorEnabled(
              r.user?.isTwoFactorEnabled ?? false,
            );
            _prefsRepository.setIsKycVerification(
              (r.user?.kycVerification?.status ?? '').toLowerCase() ==
                  'verified',
            );
            _prefsRepository.setVerifiedPhonePeforeExpiredToken(false);

            ////////////////////////
            // ignore: empty_catches
          } catch (error) {}
          // `await` إلزامي: الكتابة تمرّ بالـ Keystore ثم **تحدّث الكاش في آخر
          // سطر**، و`stepToken` getter يقرأ الكاش وحده. بلا انتظار قد يقرأ أي
          // طلب لاحق توكنًا قديمًا أو فارغًا. (كان هنا `Future.delayed(1s)` —
          // رهان زمني لا تسلسل.)
          await _prefsRepository.setstepToken(r.stepToken ?? "");
          _logStepTokenExpiry(r.stepToken);
          emit(
            state.copyWith(
              verifyOtpSignInStatus: VerifyOtpSignInStatus.success,
              walletUser: r.user,
              signInErrorMessage: r.status,
            ),
          );
        }
      },
    );
  }

  /* FutureOr<void> _onVerifyOtpSignUpEvent(
    VerifyOtpSignUpEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(verifyOtpSignUpStatus: VerifyOtpSignUpStatus.loading));
    final response = await verifyOtpSignUpUseCase(
      VerifyOtpSignUpParams(
        sessionInfo: event.sessionInfo,
        otp: event.otp,
        phone: event.phone,
      ),
    );
    response.fold(
      (l) {
        if (ErrorManager.shouldRetry('VerifyOtpSignUpEvent', l.statusCode)) {
          add(
            VerifyOtpSignUpEvent(
              sessionInfo: event.sessionInfo,
              otp: event.otp,
              phone: event.phone,
            ),
          );
          ErrorManager.incrementRetry('VerifyOtpSignUpEvent');
        }
        emit(
          state.copyWith(
            signUpErrorMessage: 'faild',
            verifyOtpSignUpStatus: VerifyOtpSignUpStatus.failure,
          ),
        );
      },
      (r) {
        ErrorManager.resetRetry('VerifyOtpSignUpEvent');
        if ((r.user!.firstName?.replaceAll(' ', '') ?? '') != '') {
          _prefsRepository.setUserName(r.user!.firstName!);
        }

        _prefsRepository.setOtpCode(event.otp);
        _prefsRepository.setWalletToken(r.accessToken!.token!);
        _prefsRepository.setTokenExpired(false);

        //////////////////////////////////////

        _prefsRepository.setUserId(r.user!.id.toString());
        //    print(
        //    "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd${r.data!.user?.isPhoneVerified}");

        // ignore: unrelated_type_equality_checks
        _prefsRepository.setVerifiedPhone(r.user?.isPhoneVerified ?? false);
        _prefsRepository.setPhoneNumber((r.user?.phoneNumber).toString());
        _prefsRepository.setIsKycVerification(
          (r.user?.kycVerification?.status ?? '').toLowerCase() == 'verified',
        );

        emit(
          state.copyWith(
            verifyOtpSignUpStatus: VerifyOtpSignUpStatus.success,
            walletUser: r.user,
          ),
        );
      },
    );
  }*/

  FutureOr<void> _onSwitchToAppEvent(
    SwitchToAppEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(switchToAppStatus: SwitchToAppStatus.loading));
    final response = await switchToAppUsecase(NoParams());
    await response.fold((failure) async {
      if (failure.statusCode != StatusCode.unauth.code) {
        // فشل آخر (شبكة/خادم) — يمكن إعادة المحاولة
        emit(state.copyWith(switchToAppStatus: SwitchToAppStatus.failure));
        return;
      }
      // 401 أثناء التبديل: نبقى في صفحة التبديل، نجدّد التوكن ونحدّث المكتبة
      // ثم نعيد محاولة switch مرة واحدة.
      final refreshed = await _performTokenRefresh();
      if (!refreshed) {
        // تعذّر تجديد التوكن — نبقى في صفحة التبديل (يمكن إعادة المحاولة)
        emit(state.copyWith(switchToAppStatus: SwitchToAppStatus.failure));
        return;
      }
      // فاصل زمني قصير حتى يُطبَّق التوكن الجديد (التخزين المحلي + تحديث
      // المكتبة) قبل إرسال طلب switch بالتوكن الجديد
      await Future.delayed(const Duration(milliseconds: 1500));
      final retry = await switchToAppUsecase(NoParams());
      retry.fold(
        (_) =>
            emit(state.copyWith(switchToAppStatus: SwitchToAppStatus.failure)),
        (_) => _emitSwitchSuccess(emit),
      );
    }, (_) async => _emitSwitchSuccess(emit));
  }

  /// عاد المستخدم للتطبيق بنجاح — الجلسة مستمرة، أخفِ طبقة التبديل وصفّر العدّاد.
  void _emitSwitchSuccess(Emitter<AuthState> emit) {
    _prefsRepository.setShouldShowSwitch(false);
    _prefsRepository.setSwitchShownAtMs(null);
    emit(state.copyWith(switchToAppStatus: SwitchToAppStatus.success));
  }

  FutureOr<void> _onResetSwitchToAppEvent(
    ResetSwitchToAppEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(switchToAppStatus: SwitchToAppStatus.init));
  }

  FutureOr<void> _onEnsureWalletTokenValidEvent(
    EnsureWalletTokenValidEvent event,
    Emitter<AuthState> emit,
  ) async {
    final hasPasscode = (_prefsRepository.passcode ?? "").isNotEmpty;
    final hasRefreshToken =
        (_prefsRepository.walletRefreshToken ?? "").isNotEmpty;
    final expiresAt = _prefsRepository.walletTokenExpiresAt;
    if (!hasPasscode || !hasRefreshToken || expiresAt == null) {
      return;
    }
    // حدّث إذا انتهى التوكن أو سينتهي خلال الدقيقة القادمة
    final threshold = DateTime.now().add(const Duration(minutes: 1));
    if (threshold.isAfter(expiresAt)) {
      add(const RefreshTokenEvent());
    }
  }

  FutureOr<void> _onRefreshTokenEvent(
    RefreshTokenEvent event,
    Emitter<AuthState> emit,
  ) async {
    await _performTokenRefresh();
  }

  /// يطلب توكنًا جديدًا بالـ refresh token المخزّن، وعند النجاح يحدّث التوكنات
  /// المخزّنة ويُرسل الجديد للمكتبة. يُعيد true عند النجاح، false عند الفشل
  /// (لا refresh token، أو فشل الطلب / 401 = الجلسة انتهت).
  ///
  /// إذا كان هناك طلب refresh جارٍ، تنتظر الاستدعاءات الأخرى نتيجته نفسها
  /// بدل إطلاق طلب جديد.
  Future<bool> _performTokenRefresh() {
    return _refreshInFlight ??= _doTokenRefresh().whenComplete(() {
      _refreshInFlight = null;
    });
  }

  /// الجلسة انتهت (فشل الـ refresh بـ 401) — امسح التوكنات وتوجّه للصفحة الأولى
  /// على مستوى التطبيق كله.
  void _handleSessionExpired() {
    _prefsRepository.setWalletToken("");
    _prefsRepository.setWalletRefreshToken("");
    _prefsRepository.setWalletTokenExpiresAt(null);
    _prefsRepository.setShouldShowSwitch(false);
    _prefsRepository.setSwitchShownAtMs(null);
    GRouter.router.go(GRouter.config.kRootRoute);
  }

  Future<bool> _doTokenRefresh() async {
    final currentRefreshToken = _prefsRepository.walletRefreshToken ?? "";
    if (currentRefreshToken.isEmpty) {
      return false;
    }

    final response = await refreshTokenUsecase(currentRefreshToken);
    return response.fold(
      (failure) async {
        // انتهت صلاحية الـ refresh token (401) = الجلسة انتهت — على مستوى التطبيق
        // كله: امسح التوكنات وتوجّه للصفحة الأولى.
        if (failure.statusCode == StatusCode.unauth.code) {
          _handleSessionExpired();
        }
        return false;
      },
      (r) async {
        final newAccessToken = r.accessToken?.token ?? "";
        if (newAccessToken.isEmpty) {
          return false;
        }

        // تحديث التوكنات المخزّنة لدينا — ننتظر اكتمال الكتابة حتى لا تُقرأ
        // القيمة القديمة في الطلب التالي (مثل switch)
        await _prefsRepository.setWalletToken(newAccessToken);
        await _prefsRepository.setWalletRefreshToken(
          r.refreshToken?.token ?? currentRefreshToken,
        );
        await _prefsRepository.setWalletTokenExpiresAt(
          r.accessToken?.expiresAt,
        );
        await _prefsRepository.setTokenExpired(false);

        // إرسال التوكن الجديد للمكتبة لمتابعة العمل به
        TrydosWallet.updateToken(newAccessToken);
        Future.delayed(Duration(seconds: 1), () {
          add(GetUserProfileEvent());
          add(GetPasskeyListEvent());
        });
        return true;
      },
    );
  }

  /// إرسال توكن FCM للباك. عند النجاح نخزّن التوكن المُرسَل في prefs لمنع تكرار
  /// الإرسال (إلا عند تغيّره). عند الفشل لا نخزّن شيئاً → يُعاد الإرسال عند الفتح
  /// التالي (المنطق في AppNotificationService يقارن بـ sentFcmToken).
  FutureOr<void> _onSendFcmTokenEvent(
    SendFcmTokenEvent event,
    Emitter<AuthState> emit,
  ) async {
    await TrydosWallet.setFcmToken(event.token);
    final deviceId = await HelperFunctions.getDeviceId();
    final deviceVersion = await HelperFunctions.getDeviceVersion();
    final deviceName = await HelperFunctions.getDeviceName();
    final res = await sendFcmUseCase(
      SendFcmParams(
        deviceId: deviceId,
        deviceName: deviceName,
        fcmToken: event.token,
        osVersion: deviceVersion,
      ),
    );
    res.fold(
      (_) {
        // فشل → لا نحدّث sentFcmToken (سيُعاد الإرسال لاحقاً).
      },
      (ok) {
        if (ok) _prefsRepository.setSentFcmToken(event.token);
      },
    );
  }

  FutureOr<void> _onGetUserCountryEvent(
    GetUserCountryEvent event,
    Emitter<AuthState> emit,
  ) async {
    final response = await getUserCountryUseCase(NoParams());
    // initializeSmartLook();
    Logger(printer: PrettyPrinter(methodCount: 0)).i('SMARTLOOK STARTED!');
    response.fold(
      (l) {
        emit(
          state.copyWith(
            getCustomerCountryStatus: GetCustomerCountryStatus.failure,
          ),
        );
        if (ErrorManager.shouldRetry('GetUserCountryEvent', l.statusCode)) {
          add(GetUserCountryEvent());
          ErrorManager.incrementRetry('GetUserCountryEvent');
        }
      },
      (r) {
        ErrorManager.resetRetry('GetUserCountryEvent');
        _prefsRepository.setCountryIso(r.countryCode);

        emit(
          state.copyWith(
            getUserCountryResponseModel: r,
            countryName: r.country,
            getCustomerCountryStatus: GetCustomerCountryStatus.success,
          ),
        );
      },
    );
  }

  FutureOr<void> _onSaveErrorSigneInVerify(
    SaveErrorSigneInVerify event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(signInErrorMessage: event.error));
  }

  FutureOr<void> _onResetAllData(
    ResetAllData event,
    Emitter<AuthState> emit,
  ) async {
    emit(
      state.copyWith(
        signInErrorMessage: "",
        sendOtpStatus: SendOtpStatus.init,
        updateUserProfileStatus: UpdateUserProfileStatus.init,
        updateUserProfileError: '',
        walletUser: User(),
        verifyOtpFromGuestStatus: VerifyOtpFromGuestStatus.init,
        verifyOtpSignInStatus: VerifyOtpSignInStatus.init,
        // حالة تدفّق إعادة التعيين **تُصفَّر مع الخروج**. كانت تبقى، ومعها
        // `faceStepToken` — برهان وجه أحادي الاستخدام — حيًّا في ذاكرة البلوك
        // المفرد عبر تسجيل الخروج، فيرثه المستخدم التالي.
        resetInitStatus: ResetInitStatus.init,
        resetSendOtpStatus: ResetSendOtpStatus.init,
        resetVerifyOtpStatus: ResetVerifyOtpStatus.init,
        resetQuestionsStatus: ResetQuestionsStatus.init,
        resetAnswersStatus: ResetAnswersStatus.init,
        resetCompleteStatus: ResetCompleteStatus.init,
        reverifyFaceStatus: ReverifyFaceStatus.init,
        reverifyStartStatus: ReverifyStartStatus.init,
        reverifySessionId: '',
        resetQuestions: const [],
        resetToken: '',
        faceStepToken: '',
        resetLockedUntil: '',
        resetLockoutHours: 0,
        resetAttemptsRemaining: 0,
        resetError: null,
      ),
    );
    GetIt.I<PrefsRepository>().setVerifiedPhone(false);
    GetIt.I<PrefsRepository>().setVerifiedPhonePeforeExpiredToken(false);
    GetIt.I<PrefsRepository>().setIsAccountActive(false);
    GetIt.I<PrefsRepository>().setIsTwoFactorEnabled(false);
  }

  FutureOr<void> _onSetPasscodeEvent(
    SetPasscodeEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(setPasscodeStatus: SetPasscodeStatus.loading));
    final result = await setPasscodeUseCase(event.passcode);
    await result.fold(
      (failure) {
        emit(state.copyWith(setPasscodeStatus: SetPasscodeStatus.failure));
      },
      (isSet) async {
        _prefsRepository.setPasscode("true");
        emit(state.copyWith(setPasscodeStatus: SetPasscodeStatus.success));
      },
    );
    // يمكن إضافة معالجة الحالة هنا لاحقاً
  }

  FutureOr<void> _onChangePasscodeEvent(
    ChangePasscodeEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(changePasscodeStatus: ChangePasscodeStatus.loading));
    final result = await changePasscodeUseCase(
      event.currentPasscode,
      event.newPasscode,
    );
    result.fold(
      (failure) {
        emit(
          state.copyWith(changePasscodeStatus: ChangePasscodeStatus.failure),
        );
      },
      (isChanged) {
        emit(
          state.copyWith(changePasscodeStatus: ChangePasscodeStatus.success),
        );
      },
    );
    // يمكن إضافة معالجة الحالة هنا لاحقاً
  }

  // ───────────── معالجات إعادة تعيين رمز المرور ─────────────

  /// انتهاء الجلسة الجزئية في mid-login — مخرجه واحد: إعادة الدخول من
  /// الهاتف/OTP. حالتان تؤدّيان إليه:
  ///
  /// - **401** على أي نداء `step/*`: انتهى session stepToken (عمره 10 دقائق).
  /// - **409 «Phone verification required first»**: توثيق الهاتف لم يعد
  ///   ساريًا. يبدو فشلًا عاديًا لكنه ليس كذلك — عميل mid-login لا يملك خطوات
  ///   OTP أصلًا (لا `step/send-otp` ولا `step/verify-otp`)، فلا سبيل لاستيفاء
  ///   الشرط داخل التدفّق، وعرض الرسالة وحدها يترك المستخدم بلا مخرج.
  ///
  /// لا ينطبق على idle-lock: التوكن هناك walletToken ويتكفّل به مسار الـ
  /// refresh، وخطوات الهاتف/OTP موجودة داخل التدفّق نفسه.
  bool _isStepSessionExpired(Failure f, bool midLogin) {
    if (!midLogin) return false;
    if (f.statusCode == StatusCode.unauth.code) return true;
    return f.statusCode == 409 && f.message.toLowerCase().contains('phone');
  }

  /// رمز 409 على الأسئلة **مُحمَّل بأكثر من معنى**، والرمز وحده لا يكفي:
  ///
  /// - `"Face verification is required for this account"` → حساب موثّق، الوجه
  ///   إلزامي بلا احتياط (الحالة الموثّقة في دليل التكامل §4).
  /// - `"Phone verification required first"` → شرط سابق مختلف تمامًا؛ توجيه
  ///   صاحبه لشاشة الكاميرا خطأ صريح.
  ///
  /// لذلك نميّز بالرسالة لا بالرمز. وأي 409 آخر يُعامَل كفشل عادي فتظهر رسالة
  /// الخادم كما هي.
  bool _isFaceRequiredConflict(Failure f) =>
      f.statusCode == 409 && f.message.toLowerCase().contains('face');

  FutureOr<void> _onResetInitEvent(
    ResetInitEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(
      state.copyWith(
        resetInitStatus: ResetInitStatus.loading,
        // إعادة البدء بتحدٍّ جديد: نصفّر حالتَي الوجه وإلا بقيت الحالة النهائية
        // (locked_out/410) معروضة على التحدّي الجديد فيدور المستخدم في حلقة.
        reverifyFaceStatus: ReverifyFaceStatus.init,
        reverifyStartStatus: ReverifyStartStatus.init,
      ),
    );
    final res = await resetInitUseCase(
      ResetEntryParams(midLogin: event.midLogin),
    );
    res.fold(
      (f) => emit(
        state.copyWith(
          resetInitStatus: ResetInitStatus.failure,
          resetError: f.message,
          resetSessionExpired: _isStepSessionExpired(f, event.midLogin),
        ),
      ),
      (r) => emit(
        state.copyWith(
          resetInitStatus: ResetInitStatus.success,
          resetInitResult: r,
          // '' لمسح أي قفل قديم عالق (AuthBloc مفرد). التفرّع يعتمد على
          // resetInitResult.isLocked الطازج لا على هذا الحقل.
          resetLockedUntil: r.lockout?.lockedUntil ?? '',
          resetLockoutHours: r.lockout?.lockoutHours ?? 0,
        ),
      ),
    );
  }

  FutureOr<void> _onResetSendOtpEvent(
    ResetSendOtpEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(resetSendOtpStatus: ResetSendOtpStatus.loading));
    final res = await resetSendOtpUseCase(
      ResetSendOtpParams(
        phoneNumber: event.phoneNumber,
        channel: event.channel,
      ),
    );
    res.fold(
      (f) => emit(
        state.copyWith(
          resetSendOtpStatus: ResetSendOtpStatus.failure,
          resetError: f.message,
        ),
      ),
      (r) => emit(
        state.copyWith(
          resetSendOtpStatus: r.ok
              ? ResetSendOtpStatus.success
              : ResetSendOtpStatus.failure,
          resetError: r.ok ? null : (r.error ?? 'error'),
        ),
      ),
    );
  }

  FutureOr<void> _onResetVerifyOtpEvent(
    ResetVerifyOtpEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(resetVerifyOtpStatus: ResetVerifyOtpStatus.loading));
    final res = await resetVerifyOtpUseCase(
      ResetVerifyOtpParams(
        phoneNumber: event.phoneNumber,
        otpCode: event.otpCode,
      ),
    );
    res.fold(
      (f) => emit(
        state.copyWith(
          resetVerifyOtpStatus: ResetVerifyOtpStatus.failure,
          resetError: f.message,
        ),
      ),
      (r) => emit(
        state.copyWith(
          resetVerifyOtpStatus: r.ok
              ? ResetVerifyOtpStatus.success
              : ResetVerifyOtpStatus.failure,
          resetError: r.ok ? null : (r.error ?? 'Invalid code'),
        ),
      ),
    );
  }

  FutureOr<void> _onResetQuestionsEvent(
    ResetQuestionsEvent event,
    Emitter<AuthState> emit,
  ) async {
    // حارس إضافي: لا تُطلق طلباً جديداً أثناء وجود طلب جارٍ (يمنع تكرار
    // /step/questions). لا نحجب حالة success كي يعمل مسار "أعد المحاولة".
    if (state.resetQuestionsStatus == ResetQuestionsStatus.loading) {
      return;
    }
    emit(
      state.copyWith(
        resetQuestionsStatus: ResetQuestionsStatus.loading,
        // تصفير نتيجة الإجابات السابقة: `success` هنا تعني «نجح الطلب» لا
        // «صحّت الإجابات»، فتبقى عالقة بعد محاولة خاطئة. وعند العودة لصفحة
        // الأسئلة يتحقّق شرطا الفرع 2 في المستمع (نتيجة قديمة + الصفحة 4) فيُعاد
        // المستخدم فورًا لصفحة الفشل — أي أن زرّ "حاول مجدداً" لا يعمل.
        resetAnswersStatus: ResetAnswersStatus.init,
        resetToken: '',
        resetLockedUntil: '',
      ),
    );
    final res = await resetQuestionsUseCase(
      ResetEntryParams(midLogin: event.midLogin),
    );
    res.fold(
      (f) => emit(
        state.copyWith(
          // 409 + رسالة تذكر الوجه = حساب موثّق والوجه إلزامي؛ نحوّل لفرعه بدل
          // الخروج. أمّا 409 لسبب آخر (مثل "Phone verification required first")
          // فيبقى فشلًا عاديًا لتظهر رسالة الخادم كما هي.
          resetQuestionsStatus: _isFaceRequiredConflict(f)
              ? ResetQuestionsStatus.faceRequired
              : ResetQuestionsStatus.failure,
          resetError: f.message,
          resetSessionExpired: _isStepSessionExpired(f, event.midLogin),
        ),
      ),
      (r) => emit(
        state.copyWith(
          resetQuestionsStatus: ResetQuestionsStatus.success,
          resetQuestions: r.questions,
          resetAttemptsRemaining: r.attemptsRemaining,
        ),
      ),
    );
  }

  FutureOr<void> _onResetAnswersEvent(
    ResetAnswersEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(resetAnswersStatus: ResetAnswersStatus.loading));
    final res = await resetAnswersUseCase(
      ResetAnswersParams(answers: event.answers, midLogin: event.midLogin),
    );
    res.fold(
      (f) => emit(
        state.copyWith(
          resetAnswersStatus: ResetAnswersStatus.failure,
          // 409 هنا أيضًا: نميّز بالرسالة لا بالرمز (انظر _isFaceRequiredConflict).
          resetQuestionsStatus: _isFaceRequiredConflict(f)
              ? ResetQuestionsStatus.faceRequired
              : null,
          resetError: f.message,
          resetSessionExpired: _isStepSessionExpired(f, event.midLogin),
        ),
      ),
      (r) => emit(
        state.copyWith(
          resetAnswersStatus: ResetAnswersStatus.success,
          resetAttemptsRemaining: r.attemptsRemaining ?? 0,
          // '' للمسح: نفرّق في الواجهة بين نجاح (resetToken غير فارغ) / قفل
          // (resetLockedUntil غير فارغ) / خطأ (كلاهما فارغ مع بقاء محاولات).
          resetToken: r.resetToken ?? '',
          resetLockedUntil: r.lockedUntil ?? '',
          resetLockoutHours: r.lockoutHours ?? 0,
        ),
      ),
    );
  }

  FutureOr<void> _onResetCompleteEvent(
    ResetCompleteEvent event,
    Emitter<AuthState> emit,
  ) async {
    if (state.resetCompleteStatus == ResetCompleteStatus.loading) {
      return;
    }
    emit(state.copyWith(resetCompleteStatus: ResetCompleteStatus.loading));
    final res = await resetCompleteUseCase(
      ResetCompleteParams(
        passcode: event.passcode,
        // برهانان متنافيان: الأسئلة تنتج resetToken (جسم)، والوجه ينتج
        // faceStepToken (ترويسة). يُمرَّران معًا ويختار ResetCompleteParams.
        resetToken: state.resetToken,
        faceStepToken: state.faceStepToken,
        midLogin: event.midLogin,
      ),
    );
    res.fold(
      (f) => emit(
        state.copyWith(
          // 403 = برهان غير صالح / منتهٍ / مُستهلَك (أحادي الاستخدام) → إعادة
          // البدء من init بتحدٍّ جديد بدل الخروج من التدفّق.
          resetCompleteStatus: f.statusCode == 403
              ? ResetCompleteStatus.proofRejected
              : ResetCompleteStatus.failure,
          resetError: f.message,
          resetSessionExpired: _isStepSessionExpired(f, event.midLogin),
        ),
      ),
      (r) => emit(
        state.copyWith(
          resetCompleteStatus: r.success
              ? ResetCompleteStatus.success
              : ResetCompleteStatus.failure,
        ),
      ),
    );
  }

  /// يطبع **صلاحية** توكن الخطوة لا قيمته.
  ///
  /// 401 على `auth/reset-passcode/step/*` له سببان لا ثالث لهما عمليًا:
  /// توكن منتهٍ، أو توكن خاطئ. هذا السطر يفصل بينهما في ثانية بدل التخمين.
  /// آمن: `exp` و`iat` ليسا سرًّا، ولا نطبع التوقيع ولا الحمولة كاملة.
  void _logStepTokenExpiry(String? jwt) {
    if (!kDebugMode || jwt == null || jwt.isEmpty) return;
    try {
      final parts = jwt.split('.');
      if (parts.length < 2) return;
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final exp = payload['exp'];
      if (exp is! num) return;
      final expiresAt =
          DateTime.fromMillisecondsSinceEpoch((exp * 1000).toInt());
      final left = expiresAt.difference(DateTime.now());
      debugPrint(
        '[step-token] صالح حتى $expiresAt — يتبقّى ${left.inSeconds}s',
      );
    } catch (_) {
      // توكن غير قابل للفكّ: لا يضرّ، هذا سطر تشخيصي فقط.
    }
  }

  FutureOr<void> _onReverifyFaceEvent(
    ReverifyFaceEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(reverifyFaceStatus: ReverifyFaceStatus.loading));

    // ───── 1) جلسة Liveness جديدة ─────
    // جلسة لكل محاولة: §7.5 يمنع إعادة استخدام `sessionId` بعد فشل، وقراءة
    // النتيجة بجلسة قديمة تعود بـ CREATED/EXPIRED.
    final startRes = await reverifyFaceStartUseCase(
      ReverifyStartParams(
        challengeId: event.challengeId,
        midLogin: event.midLogin,
      ),
    );
    final ReverifyStartResponse? session = startRes.fold((f) {
      debugPrint(
        '[reverify] 1/4 start FAILED status=${f.statusCode} '
        'code=${f.code} msg=${f.message}',
      );
      emit(
        state.copyWith(
          // نفس تصنيف verify: 401 هنا «تحدٍّ غير صالح/منتهٍ» لا انتهاء جلسة.
          reverifyFaceStatus:
              (f.statusCode == 410 || f.statusCode == StatusCode.unauth.code)
              ? ReverifyFaceStatus.expired
              : ReverifyFaceStatus.error,
          resetError: f.message,
        ),
      );
      return null;
    }, (r) => r);
    if (session == null) return;

    final String sessionId = session.sessionId ?? '';
    final String region = session.region ?? '';
    debugPrint(
      '[reverify] 1/4 start OK sessionId="$sessionId" region="$region"',
    );
    if (sessionId.isEmpty || region.isEmpty) {
      // ردّ 200 لكن بلا الحقلين اللذين يحتاجهما الكاشف. الجانب الأصلي يرفضه
      // بـ "Missing liveness session details" على أي حال، فنوقفه هنا بوضوح.
      debugPrint(
        '[reverify] ABORT: start returned 200 without sessionId/region — '
        'لا يُفتح الكاشف ولا يُرسَل أي طلب لاحق',
      );
      emit(state.copyWith(reverifyFaceStatus: ReverifyFaceStatus.error));
      return;
    }

    // ───── 2) الكاشف الأصلي (شاشة AWS ملء الشاشة) ─────
    // اكتماله لا يعني النجاح — الحكم للخادم في المرحلة 3.
    try {
      debugPrint('[reverify] 3/4 opening the native detector…');
      await _faceLiveness.present(
        sessionId: sessionId,
        region: region,
        // الرمز الحقيقي لا المُطبَّع: `LanguageService.languageCode` يطوي
        // 'ku' إلى 'ar'، فتظهر شاشة AWS بالعربية لمستخدم كردي.
        languageCode: LanguageService.isKurdish
            ? 'ku'
            : LanguageService.languageCode,
        credentialsProvider: () async {
          debugPrint('[reverify] 2/4 credentials requested by the detector');
          final c = await reverifyFaceCredentialsUseCase(
            ReverifyCredentialsParams(
              challengeId: event.challengeId,
              midLogin: event.midLogin,
            ),
          );
          return c.fold(
            (f) {
              debugPrint(
                '[reverify] 2/4 credentials FAILED status=${f.statusCode} '
                'code=${f.code} msg=${f.message}',
              );
              throw FaceLivenessException(
                FaceLivenessErrorKind.setupFailed,
                message: f.message,
              );
            },
            (r) {
              debugPrint(
                '[reverify] 2/4 credentials OK complete=${r.isComplete} '
                'expires=${r.expiration}',
              );
              return r;
            },
          );
        },
      );
    } on FaceLivenessException catch (e) {
      // للمطوّر فقط: الجانب الأصلي في حزمة المحفظة يصنّف خطأ الـ SDK بمطابقة
      // نصّية على `toString()`، واستثناء Amplify لا يحمل نصًّا مفيدًا — فيسقط
      // على `setupFailed` ويضيع السبب. نسجّل ما أرسلناه للكاشف ليُقارَن بسجلّ
      // الجهاز عند التشخيص.
      debugPrint(
        'Liveness detector failed: kind=${e.kind} code=${e.code} '
        'sessionId=$sessionId region=$region raw=${e.message}',
      );
      emit(
        state.copyWith(
          // `unavailable` وحده نهائي: الجانب الأصلي غير مبنيّ في هذه النسخة،
          // فلا إعادة محاولة تنفع. الباقي (كاميرا محجوبة/بطيئة، وضع أفقي،
          // إلغاء المستخدم) قابل لإعادة المحاولة على **نفس** التحدّي.
          reverifyFaceStatus: e.kind == FaceLivenessErrorKind.unavailable
              ? ReverifyFaceStatus.unavailable
              : ReverifyFaceStatus.failed,
          // لا نعرض نصّ الاستثناء الخام: رسالة مثل
          // `com.amplifyframework...FaceLivenessDetectionException@2dd94a7`
          // لا تقول للمستخدم شيئًا. نتركها فارغة لتعرض الشاشة نصّها المترجَم.
          resetError: _humanReadable(e.message),
        ),
      );
      return;
    }

    // ───── 3) حكم الخادم ─────
    debugPrint('[reverify] 3/4 detector finished — asking the server');
    final res = await reverifyFaceVerifyUseCase(
      ReverifyFaceParams(
        challengeId: event.challengeId,
        sessionId: sessionId,
        midLogin: event.midLogin,
      ),
    );
    res.fold(
      (f) => emit(
        state.copyWith(
          // **401 هنا لا يعني انتهاء الجلسة**: دليل الـ Worker (§10.4) يعرّفه
          // بأنه "Invalid or expired re-verification challenge" — التحدّي خاطئ
          // أو منتهٍ أو لمستخدم آخر، والعلاج تحدٍّ جديد من init كما في 410.
          // (لذلك لا نرفع resetSessionExpired هنا؛ فهو يُخرج المستخدم للدخول.)
          //
          // **`LIVENESS_SESSION_REQUIRED` (422)** (§10.4): المستأجر لا يسمح
          // بالمسار أحادي الإطار، أي أن إعادة الالتقاط **لن تنجح أبدًا** — وهي
          // الحلقة اللانهائية نفسها التي عولجت في `NO_ENROLLED_SELFIE`. حالة
          // نهائية تُخرج من التدفّق بسبب، لا خطأ قابل لإعادة المحاولة.
          // علاجها تبديل المسار إلى streaming (§10.2) أو إعادة تفعيل
          // `allowSingleFrameFace` للمستأجر — كلاهما خارج التطبيق.
          //
          // نفرّق بالرمز لا بـ 422 وحده: الـ Worker يستخدم 422 أيضًا للحمولة
          // الناقصة، وهي خطأ برمجي عندنا يبقى قابلًا لإعادة المحاولة.
          //
          // 502 = الـ Worker لم يصل للخادم الخلفي: قابل لإعادة المحاولة أيضًا.
          reverifyFaceStatus:
              (f.statusCode == 410 || f.statusCode == StatusCode.unauth.code)
              ? ReverifyFaceStatus.expired
              : (f.code ?? '').toUpperCase() == 'LIVENESS_SESSION_REQUIRED'
              ? ReverifyFaceStatus.unavailable
              : ReverifyFaceStatus.error,
          resetError: f.message,
        ),
      ),
      (r) {
        if (r.isPassed) {
          // برهان الوجه أحادي الاستخدام — يُحفظ في حقله الخاص ويُرسَل لاحقًا في
          // ترويسة X-Face-Step-Token (لا في جسم complete مثل resetToken).
          emit(
            state.copyWith(
              reverifyFaceStatus: ReverifyFaceStatus.passed,
              faceStepToken: r.stepToken ?? '',
            ),
          );
        } else if (r.isNoEnrolledSelfie) {
          // لا صورة مسجّلة رغم أن init وجّه لفرع الوجه (تناقض في بيانات
          // الحساب). لا إعادة محاولة ولا تحدٍّ جديد يفيد — نُنهي التدفّق.
          emit(
            state.copyWith(
              reverifyFaceStatus: ReverifyFaceStatus.unavailable,
              resetError: r.message,
            ),
          );
        } else {
          // `locked_out` نهائي لهذا التحدّي (نفدت المحاولات، الافتراضي 3).
          // أمّا liveness/mismatch (reason) و LIVENESS_FAILED/FACE_NOT_DETECTED
          // (code، مع status: "error") فكلها **قابلة لإعادة الالتقاط** — الدليل
          // §2 يوصي فيها بـ "Retake". نعرض رسالة الخادم لتوجيه المستخدم.
          final lockedOut = (r.reason ?? '').toLowerCase() == 'locked_out';
          emit(
            state.copyWith(
              reverifyFaceStatus: lockedOut
                  ? ReverifyFaceStatus.lockedOut
                  : ReverifyFaceStatus.failed,
              resetError: r.message ?? r.reason,
            ),
          );
        }
      },
    );
  }

  /// يمنع تسرّب نصوص تقنية إلى واجهة المستخدم.
  ///
  /// رسائل الجانب الأصلي قد تكون `toString()` لكائن جافا — مثل
  /// `com.amplifyframework.ui.liveness.model.FaceLivenessDetectionException@2dd94a7`
  /// — وعرضها يربك المستخدم ولا يفيده. نُرجع `null` عندها لتستخدم الشاشة
  /// نصّها المترجَم.
  static String? _humanReadable(String? raw) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) return null;
    final looksTechnical =
        text.contains('@') ||
        RegExp(r'\b[a-z]+(\.[a-z0-9]+){2,}').hasMatch(text);
    return looksTechnical ? null : text;
  }

  FutureOr<void> _onReverifyStartEvent(
    ReverifyStartEvent event,
    Emitter<AuthState> emit,
  ) async {
    emit(state.copyWith(reverifyStartStatus: ReverifyStartStatus.loading));
    final res = await reverifyFaceStartUseCase(
      ReverifyStartParams(
        challengeId: event.challengeId,
        midLogin: event.midLogin,
      ),
    );
    res.fold(
      (f) => emit(
        state.copyWith(
          reverifyStartStatus: ReverifyStartStatus.failure,
          // 410 عند فتح الجلسة = التحدّي انتهى قبل الالتقاط. نرفع علَم الوجه
          // النهائي كي يعرض الزرّ "البدء من جديد" (تحدٍّ جديد) بدل "إعادة
          // المحاولة" على تحدٍّ ميت.
          reverifyFaceStatus: f.statusCode == 410
              ? ReverifyFaceStatus.expired
              : null,
          resetError: f.message,
          resetSessionExpired: _isStepSessionExpired(f, event.midLogin),
        ),
      ),
      (r) => emit(
        state.copyWith(
          reverifyStartStatus: ReverifyStartStatus.success,
          reverifySessionId: r.sessionId,
        ),
      ),
    );
  }
}
