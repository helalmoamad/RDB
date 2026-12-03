abstract class Failure {
  final String message;
  final int statusCode;

  /// رمز الخطأ الدلالي من جسم رد الخادم (`body.code`) حين يرسله — مثل
  /// `LIVENESS_SESSION_REQUIRED`. اختياري ويبقى `null` لمعظم الردود.
  ///
  /// سببه: `statusCode` وحده لا يكفي للتفريق بين خطأين يتشاركان نفس الرمز
  /// (422 «حمولة ناقصة» مقابل 422 «المستأجر لا يدعم المسار أحادي الإطار»)،
  /// و`message` نصّ موجَّه للمستخدم وقد يُعاد صياغته فلا يصلح للتفريق البرمجي.
  final String? code;

  const Failure(this.message, this.statusCode, {this.code});
}

// General failures
class ServerFailure extends Failure {
  const ServerFailure(
    String s, {
    String? message,
    required int statusCode,
    super.code,
  }) : super(message ?? "ServerFailure", statusCode);
}

class OperationFailedFailure extends Failure {
  const OperationFailedFailure({
    String? message,
    required int statusCode,
    super.code,
  }) : super(message ?? "OperationFailedFailure", statusCode);
}

class DioFailure extends Failure {
  const DioFailure({String? message, required int statusCode, super.code})
    : super(message ?? "DioFailure", statusCode);
}

class TryAgainFailure extends Failure {
  final int tryCount;
  const TryAgainFailure({
    String? message,
    required this.tryCount,
    required int statusCode,
    super.code,
  }) : super(message ?? "TryAgainFailure", statusCode);
}
