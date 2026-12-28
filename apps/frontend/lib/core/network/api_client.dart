import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../config/app_config.dart';
import '../storage/token_store.dart';
import 'api_exception.dart';

typedef ApiErrorListener = void Function(ApiException error);
typedef ReachabilityListener = void Function(bool reachable);

/// The single HTTP client of the app.
///
/// * Sends `Authorization: Bearer <access token>`; the tenant comes from the JWT, so no
///   `x-company-id` header is ever sent.
/// * On a 401 it refreshes the access token once (single-flight: concurrent 401s share one
///   `/api/auth/refresh` call) and retries the request. If refresh is rejected the session is
///   cleared and [onSessionExpired] fires.
/// * Sends `x-device-token` only for requests that opt in (`device: true`).
/// * Every failure is thrown as an [ApiException] carrying the server's own message.
class ApiClient {
  ApiClient({
    required TokenStore tokens,
    String? baseUrl,
    HttpClientAdapter? adapter,
    this.onSessionExpired,
    this.onAccessLocked,
    this.onReachability,
  })  : _tokens = tokens,
        dio = Dio(_options(baseUrl ?? AppConfig.apiBaseUrl)),
        _refreshDio = Dio(_options(baseUrl ?? AppConfig.apiBaseUrl)) {
    if (adapter != null) {
      dio.httpClientAdapter = adapter;
      _refreshDio.httpClientAdapter = adapter;
    }
    dio.interceptors.add(InterceptorsWrapper(onRequest: _onRequest, onResponse: _onResponse, onError: _onError));
  }

  static BaseOptions _options(String baseUrl) => BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: AppConfig.connectTimeout,
        receiveTimeout: AppConfig.defaultReceiveTimeout,
        sendTimeout: AppConfig.defaultReceiveTimeout,
        headers: {'Accept': 'application/json'},
        responseType: ResponseType.json,
      );

  final Dio dio;
  final Dio _refreshDio;
  final TokenStore _tokens;

  void Function()? onSessionExpired;
  ApiErrorListener? onAccessLocked;
  ReachabilityListener? onReachability;

  bool _isAppForeground = true;
  DateTime _lastResumedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Updates app foreground/background state so requests aborted while the screen is
  /// locked or during the brief radio-wake window after unlocking never trigger false offline mode.
  void setAppForeground(bool foreground) {
    _isAppForeground = foreground;
    if (foreground) {
      _lastResumedAt = DateTime.now();
    }
  }

  Future<_RefreshOutcome>? _refreshing;
  final Map<String, Future<Map<String, dynamic>>> _inFlightMutations = {};
  int _mutationSeq = 0;

  String _nextIdempotencyKey() {
    _mutationSeq += 1;
    return 'm_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_$_mutationSeq';
  }

  static String _canonicalizeValue(Object? value) {
    if (value == null) return 'null';
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      return '{${keys.map((k) => '${jsonEncode(k)}:${_canonicalizeValue(value[k])}').join(',')}}';
    }
    if (value is List) {
      return '[${value.map(_canonicalizeValue).join(',')}]';
    }
    if (value is num || value is bool || value is String) {
      return jsonEncode(value);
    }
    return jsonEncode(value.toString());
  }

  String _mutationFlightKey(String method, String path, Object? body, Map<String, dynamic>? query) {
    return '$method|$path|${_canonicalizeValue(query)}|${_canonicalizeValue(body)}';
  }

  TokenStore get tokens => _tokens;

  // ── public verbs ───────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? query,
    Duration? timeout,
    bool auth = true,
    bool device = false,
    CancelToken? cancelToken,
  }) =>
      _send('GET', path, query: query, timeout: timeout, auth: auth, device: device, cancelToken: cancelToken);

  Future<Map<String, dynamic>> post(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    Duration? timeout,
    bool auth = true,
    bool device = false,
    String? idempotencyKey,
    CancelToken? cancelToken,
  }) =>
      _send('POST', path,
          body: body,
          query: query,
          timeout: timeout,
          auth: auth,
          device: device,
          idempotencyKey: idempotencyKey,
          cancelToken: cancelToken);

  Future<Map<String, dynamic>> put(
    String path, {
    Object? body,
    Duration? timeout,
    String? idempotencyKey,
  }) =>
      _send('PUT', path, body: body, timeout: timeout, idempotencyKey: idempotencyKey);

  Future<Map<String, dynamic>> patch(
    String path, {
    Object? body,
    Duration? timeout,
    String? idempotencyKey,
  }) =>
      _send('PATCH', path, body: body, timeout: timeout, idempotencyKey: idempotencyKey);

  Future<Map<String, dynamic>> delete(String path, {Object? body, String? idempotencyKey}) =>
      _send('DELETE', path, body: body, idempotencyKey: idempotencyKey);

  /// Generic entry point used by the offline outbox to replay a queued mutation.
  Future<Map<String, dynamic>> send(
    String method,
    String path, {
    Object? body,
    String? idempotencyKey,
  }) =>
      _send(method, path, body: body, idempotencyKey: idempotencyKey);

  /// Multipart upload of one local file (cross-platform: supports Web via bytes and Native via file).
  Future<Map<String, dynamic>> upload(
    String path, {
    required String filePath,
    List<int>? fileBytes,
    String field = 'file',
    String? filename,
    DioMediaType? contentType,
    Map<String, String> fields = const {},
    bool device = false,
    void Function(int sent, int total)? onProgress,
    CancelToken? cancelToken,
    Duration? timeout,
  }) async {
    final String cleanFilename = filename ?? filePath.split(RegExp(r'[/\\]')).lastOrNull ?? 'upload';

    DioMediaType? mediaType = contentType;
    if (mediaType == null) {
      final ext = cleanFilename.toLowerCase().split('.').lastOrNull ?? '';
      switch (ext) {
        case 'mp4':
          mediaType = DioMediaType('video', 'mp4');
          break;
        case 'mov':
          mediaType = DioMediaType('video', 'quicktime');
          break;
        case 'webm':
          mediaType = DioMediaType('video', 'webm');
          break;
        case 'png':
          mediaType = DioMediaType('image', 'png');
          break;
        case 'jpg':
        case 'jpeg':
          mediaType = DioMediaType('image', 'jpeg');
          break;
        case 'webp':
          mediaType = DioMediaType('image', 'webp');
          break;
      }
    }

    final MultipartFile multipartFile;
    if (kIsWeb || fileBytes != null) {
      List<int> bytes = fileBytes ?? const <int>[];
      if (bytes.isEmpty && filePath.isNotEmpty) {
        try {
          bytes = await XFile(filePath).readAsBytes();
        } catch (_) {}
      }
      multipartFile = MultipartFile.fromBytes(
        bytes,
        filename: cleanFilename,
        contentType: mediaType,
      );
    } else {
      multipartFile = await MultipartFile.fromFile(
        filePath,
        filename: cleanFilename,
        contentType: mediaType,
      );
    }

    final form = FormData.fromMap({
      ...fields,
      field: multipartFile,
    });
    return _send(
      'POST',
      path,
      body: form,
      device: device,
      timeout: timeout ?? AppConfig.uploadTimeout,
      onSendProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Multipart POST with a caller-built form (several files).
  Future<Map<String, dynamic>> postForm(
    String path,
    FormData form, {
    bool device = false,
    void Function(int sent, int total)? onProgress,
    CancelToken? cancelToken,
  }) =>
      _send('POST', path,
          body: form,
          device: device,
          timeout: AppConfig.uploadTimeout,
          onSendProgress: onProgress,
          cancelToken: cancelToken);

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    Duration? timeout,
    bool auth = true,
    bool device = false,
    String? idempotencyKey,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
  }) async {
    final upperMethod = method.toUpperCase();
    final isMutating = upperMethod == 'POST' ||
        upperMethod == 'PUT' ||
        upperMethod == 'PATCH' ||
        upperMethod == 'DELETE';
    final canDedupeInFlight = isMutating && body is! FormData && cancelToken == null;
    if (canDedupeInFlight) {
      final flightKey = _mutationFlightKey(upperMethod, path, body, query);
      final existing = _inFlightMutations[flightKey];
      if (existing != null) {
        return existing;
      }
      final effectiveIdemKey = (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
          ? idempotencyKey.trim()
          : _nextIdempotencyKey();
      final future = _executeSend(
        upperMethod,
        path,
        body: body,
        query: query,
        timeout: timeout,
        auth: auth,
        device: device,
        idempotencyKey: effectiveIdemKey,
        cancelToken: cancelToken,
        onSendProgress: onSendProgress,
      );
      _inFlightMutations[flightKey] = future;
      try {
        return await future;
      } finally {
        if (identical(_inFlightMutations[flightKey], future)) {
          _inFlightMutations.remove(flightKey);
        }
      }
    }

    return _executeSend(
      upperMethod,
      path,
      body: body,
      query: query,
      timeout: timeout,
      auth: auth,
      device: device,
      idempotencyKey: idempotencyKey,
      cancelToken: cancelToken,
      onSendProgress: onSendProgress,
    );
  }

  Future<Map<String, dynamic>> _executeSend(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    Duration? timeout,
    bool auth = true,
    bool device = false,
    String? idempotencyKey,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
  }) async {
    try {
      final response = await dio.request<Object?>(
        path,
        data: body,
        queryParameters: query,
        cancelToken: cancelToken,
        onSendProgress: onSendProgress,
        options: Options(
          method: method,
          receiveTimeout: timeout,
          sendTimeout: timeout,
          headers: {'Idempotency-Key': ?idempotencyKey},
          extra: {'auth': auth, 'device': device},
        ),
      );
      final data = response.data;
      if (data is Map) return data.cast<String, dynamic>();
      if (data == null || (data is String && data.isEmpty)) return <String, dynamic>{};
      return {'data': data};
    } on DioException catch (e) {
      final err = ApiException.fromDio(e);
      // APP_DISABLED names no app, so only a social-media route means *this* app is off.
      // A disabled media-editor (AI Director, transcription, stock) must not lock the whole
      // app; that error just surfaces on the Studio action that hit it.
      final locksApp = err.kind != ApiErrorKind.appDisabled || path.startsWith('/api/v1/social-media');
      if (err.isAccessLock && locksApp) onAccessLocked?.call(err);
      throw err;
    }
  }

  // ── interceptor ────────────────────────────────────────────────────────────

  /// Returns `true` if [token] is a JWT whose `exp` is already past or within 2 minutes.
  /// Non-JWT test tokens or tokens without an `exp` claim return `false` so nothing is
  /// altered needlessly.
  bool _isJwtExpiringSoon(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return false;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final decoded = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (decoded is! Map) return false;
      final exp = decoded['exp'];
      if (exp is! num) return false;
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      return exp.toInt() <= nowSec + 120;
    } catch (_) {
      return false;
    }
  }

  Future<void> _onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    if (options.extra['auth'] != false) {
      var token = await _tokens.accessToken;
      final isAuthEndpoint = options.path.contains('/api/auth/');
      if (!isAuthEndpoint && token != null && token.isNotEmpty && _isJwtExpiringSoon(token)) {
        final outcome = await _refreshAccessToken();
        if (outcome case _Refreshed(:final token_)) {
          token = token_;
        }
      }
      if (token != null && token.isNotEmpty) options.headers['Authorization'] = 'Bearer $token';
    }
    if (options.extra['device'] == true) {
      final deviceToken = await _tokens.deviceToken;
      if (deviceToken != null && deviceToken.isNotEmpty) options.headers['x-device-token'] = deviceToken;
    }
    handler.next(options);
  }

  void _onResponse(Response<Object?> response, ResponseInterceptorHandler handler) {
    onReachability?.call(true);
    handler.next(response);
  }

  Future<void> _onError(DioException err, ErrorInterceptorHandler handler) async {
    final status = err.response?.statusCode;
    if (err.response != null) {
      onReachability?.call(true);
    } else if (err.type == DioExceptionType.connectionError ||
        err.type == DioExceptionType.connectionTimeout) {
      final withinWakeWindow = DateTime.now().difference(_lastResumedAt) < const Duration(seconds: 3);
      if (_isAppForeground && !withinWakeWindow) {
        onReachability?.call(false);
      }
    }

    final opts = err.requestOptions;
    final path = opts.path;
    final isBilling = path.contains('/billing') || path.contains('/billing/status') || path.contains('/billing/checkout');
    final isMeCheck = path.contains('/auth/me');
    final canRefresh = status == 401 && opts.extra['auth'] != false && opts.extra['retried'] != true;
    if (!canRefresh) {
      if (status == 401 && opts.extra['auth'] != false && opts.extra['retried'] == true && !isBilling && isMeCheck) {
        await _tokens.clearSession();
        onSessionExpired?.call();
      }
      return handler.next(err);
    }

    final usedHeader = opts.headers['Authorization'] as String?;
    final current = await _tokens.accessToken;
    String? token;
    if (current != null && usedHeader != 'Bearer $current') {
      // Another request refreshed the token while this one was in flight.
      token = current;
    } else {
      final outcome = await _refreshAccessToken();
      switch (outcome) {
        case _Refreshed(:final token_):
          token = token_;
        case _RefreshNetworkFailure(:final error):
          return handler.next(error);
        case _RefreshRejected():
          if (!isBilling) onSessionExpired?.call();
          return handler.next(err);
      }
    }

    opts.headers['Authorization'] = 'Bearer $token';
    opts.extra['retried'] = true;
    try {
      final retried = await dio.fetch<Object?>(opts);
      return handler.resolve(retried);
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 && !isBilling && isMeCheck) {
        await _tokens.clearSession();
        onSessionExpired?.call();
      }
      return handler.next(e);
    }
  }

  Future<_RefreshOutcome> _refreshAccessToken() {
    final inFlight = _refreshing;
    if (inFlight != null) return inFlight;
    final future = _doRefresh();
    _refreshing = future;
    future.whenComplete(() => _refreshing = null);
    return future;
  }

  Future<_RefreshOutcome> _doRefresh() async {
    final refreshToken = await _tokens.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      await _tokens.clearSession();
      return const _RefreshRejected();
    }
    try {
      final res = await _refreshDio.post<Object?>(
        '/api/auth/refresh',
        data: {'refreshToken': refreshToken},
        options: Options(extra: {'auth': false}),
      );
      final data = res.data;
      final token = data is Map ? (data['token'] ?? data['accessToken']) as String? : null;
      if (token == null || token.isEmpty) {
        return _RefreshNetworkFailure(
          DioException(
            requestOptions: res.requestOptions,
            response: res,
            type: DioExceptionType.badResponse,
            message: 'Refresh response did not include an access token',
          ),
        );
      }
      // Servers with sliding rotation return a fresh refresh token; older ones do not.
      final rotated = data is Map ? (data['refreshToken'] ?? data['refresh_token']) as String? : null;
      await _tokens.saveSession(accessToken: token, refreshToken: (rotated?.isNotEmpty ?? false) ? rotated : null);
      return _Refreshed(token);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final body = e.response?.data;
      final code = body is Map ? body['code']?.toString() : null;
      final explicitSessionInvalid =
          (status == 401 || status == 403) && code != 'IDENTITY_UNAVAILABLE' && code != 'AUTH_STORAGE_UNAVAILABLE';
      if (explicitSessionInvalid) {
        await _tokens.clearSession();
        return const _RefreshRejected();
      }
      return _RefreshNetworkFailure(e);
    }
  }
}

sealed class _RefreshOutcome {
  const _RefreshOutcome();
}

class _Refreshed extends _RefreshOutcome {
  const _Refreshed(this.token_);
  final String token_;
}

class _RefreshRejected extends _RefreshOutcome {
  const _RefreshRejected();
}

class _RefreshNetworkFailure extends _RefreshOutcome {
  const _RefreshNetworkFailure(this.error);
  final DioException error;
}
