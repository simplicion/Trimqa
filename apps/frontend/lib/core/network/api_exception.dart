import 'package:dio/dio.dart';

enum ApiErrorKind {
  /// No connection, DNS failure, or the server could not be reached.
  network,
  timeout,
  cancelled,

  /// 401 that could not be fixed by refreshing: the user must sign in again.
  unauthorized,

  /// Generic 403.
  forbidden,

  /// 403 `code: APP_DISABLED` from `moduleGuard`.
  appDisabled,

  /// 403 `{ subscriptionExpired: true }` from `subscriptionGuard`.
  subscriptionExpired,

  /// 403 `{ companySuspended: true }` from `subscriptionGuard`.
  accountSuspended,

  /// 403 `DESKTOP_APP_REQUIRED` from `requireDesktopDevice` (missing or invalid device token).
  deviceRequired,
  notFound,
  conflict,
  validation,
  tooLarge,
  rateLimited,
  server,
  unavailable,
  unknown,
}

/// Every failure from the HTTP layer is one of these. The [message] is the server's own text
/// whenever the server sent one; the UI shows it as-is rather than inventing a success.
class ApiException implements Exception {
  ApiException({
    required this.kind,
    required this.message,
    this.statusCode,
    this.code,
    this.data,
  });

  final ApiErrorKind kind;
  final String message;
  final int? statusCode;
  final String? code;
  final Object? data;

  bool get isNetwork => kind == ApiErrorKind.network || kind == ApiErrorKind.timeout;

  /// Whether retrying the same request later could succeed (network, 408/429/5xx).
  bool get isTransient =>
      isNetwork ||
      kind == ApiErrorKind.rateLimited ||
      kind == ApiErrorKind.server ||
      kind == ApiErrorKind.unavailable;

  bool get isAccessLock =>
      kind == ApiErrorKind.appDisabled ||
      kind == ApiErrorKind.subscriptionExpired ||
      kind == ApiErrorKind.accountSuspended;

  bool get isPlanLocked =>
      code == 'PLAN_FEATURE_LOCKED' ||
      code == 'PLAN_QUOTA_EXCEEDED' ||
      code == 'PLAN_DURATION_EXCEEDED' ||
      code == 'PLAN_REVISION_LIMIT_REACHED' ||
      (data is Map && (data as Map)['upgradeRequired'] == true);

  String? get lockedFeature => data is Map ? (data as Map)['feature']?.toString() : null;
  String? get requiredPlanId => data is Map ? (data as Map)['requiredPlanId']?.toString() : null;
  int? get requiredPriceInr {
    final v = data is Map ? (data as Map)['requiredPriceInr'] : null;
    return v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');
  }

  /// Field-level issues from a Zod 400 (`issues`), if any.
  List<String> get issues {
    final d = data;
    if (d is Map && d['issues'] is List) {
      return (d['issues'] as List).map((i) {
        if (i is Map) {
          final path = i['path'] is List ? (i['path'] as List).join('.') : '';
          return path.isEmpty ? '${i['message']}' : '$path: ${i['message']}';
        }
        return '$i';
      }).toList();
    }
    return [];
  }

  @override
  String toString() => 'ApiException(${statusCode ?? '-'} ${code ?? kind.name}): $message';

  static final _codePattern = RegExp(r'^[A-Z][A-Z0-9_]+$');

  factory ApiException.fromDio(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return ApiException(
          kind: ApiErrorKind.timeout,
          message: 'Taking too long to respond. Please check your connection and try again.',
        );
      case DioExceptionType.cancel:
        return ApiException(kind: ApiErrorKind.cancelled, message: 'Request cancelled.');
      case DioExceptionType.connectionError:
        return ApiException(
          kind: ApiErrorKind.network,
          message: 'You appear to be offline. Please check your internet connection.',
        );
      case DioExceptionType.badCertificate:
        return ApiException(kind: ApiErrorKind.network, message: 'Could not establish a secure connection. Please try again.');
      case DioExceptionType.badResponse:
      case DioExceptionType.unknown:
        final response = e.response;
        if (response == null) {
          final inner = e.error;
          if (inner is ApiException) return inner;
          final innerStr = inner?.toString() ?? e.message ?? '';
          String userMsg = 'Could not connect. Please check your internet and try again.';
          if (innerStr.contains('Broken pipe') || innerStr.contains('errno = 32') || innerStr.contains('Connection reset')) {
            userMsg = 'Connection was interrupted during upload. Please check your connection and try again.';
          } else if (innerStr.contains('Connection refused')) {
            userMsg = 'Service is temporarily unreachable. Please try again in a moment.';
          }
          return ApiException(
            kind: ApiErrorKind.network,
            message: userMsg,
          );
        }
        return ApiException.fromResponse(response.statusCode ?? 0, response.data);
    }
  }

  factory ApiException.fromResponse(int status, Object? body) {
    String? message;
    String? code;
    if (body is Map) {
      final m = body['message'];
      final err = body['error'];
      if (m is String && m.trim().isNotEmpty) message = m;
      if (err is String && err.trim().isNotEmpty) {
        if (_codePattern.hasMatch(err)) {
          code = err;
        } else {
          message ??= err;
        }
      } else if (err is Map && err['message'] is String) {
        message ??= err['message'] as String;
      }
      if (body['code'] is String) code = body['code'] as String;
    } else if (body is String && body.trim().isNotEmpty && body.length < 300 && !body.contains('<html')) {
      message = body.trim();
    }

    ApiErrorKind kind;
    if (status == 401) {
      kind = ApiErrorKind.unauthorized;
    } else if (status == 403) {
      if (code == 'APP_DISABLED') {
        kind = ApiErrorKind.appDisabled;
      } else if (code == 'SUBSCRIPTION_EXPIRED' ||
          (body is Map &&
              (body['subscriptionExpired'] == true ||
                  body['lockReason'] == 'subscriptionExpired'))) {
        kind = ApiErrorKind.subscriptionExpired;
      } else if (body is Map && (body['accountSuspended'] == true || body['companySuspended'] == true)) {
        kind = ApiErrorKind.accountSuspended;
      } else if (code == 'DESKTOP_APP_REQUIRED') {
        kind = ApiErrorKind.deviceRequired;
      } else {
        kind = ApiErrorKind.forbidden;
      }
    } else if (status == 404) {
      kind = ApiErrorKind.notFound;
    } else if (status == 409) {
      kind = ApiErrorKind.conflict;
    } else if (status == 413) {
      kind = ApiErrorKind.tooLarge;
    } else if (status == 408 || status == 429) {
      kind = ApiErrorKind.rateLimited;
    } else if (status == 400 || status == 415 || status == 422) {
      kind = ApiErrorKind.validation;
    } else if (status == 503) {
      kind = ApiErrorKind.unavailable;
    } else if (status >= 500) {
      kind = ApiErrorKind.server;
    } else {
      kind = ApiErrorKind.unknown;
    }

    message ??= switch (kind) {
      ApiErrorKind.unauthorized => 'Your session has expired. Please sign in again.',
      ApiErrorKind.notFound => 'This item could not be found.',
      ApiErrorKind.tooLarge => 'This file is too large to upload. Please choose a smaller file.',
      ApiErrorKind.rateLimited => 'Too many requests right now. Please wait a moment and try again.',
      ApiErrorKind.server => 'Something went wrong on our side. Please try again shortly.',
      ApiErrorKind.unavailable => 'This service is temporarily unavailable. Please try again shortly.',
      _ => 'Something went wrong. Please try again.',
    };
    return ApiException(kind: kind, message: message, statusCode: status, code: code, data: body);
  }
}
