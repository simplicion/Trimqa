import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/auth_provider.dart';
import '../../features/projects/project_provider.dart';
import '../../features/shared_content/shared_content_models.dart';
import '../network/api_client.dart';
import '../providers.dart';

class IncomingSharePayload {
  const IncomingSharePayload({
    this.text,
    this.url,
    this.platformHint,
    this.mimeType,
    this.files = const [],
  });

  final String? text;
  final String? url;
  final String? platformHint;
  final String? mimeType;
  final List<Map<String, String>> files;

  bool get isEmpty => (text == null || text!.trim().isEmpty) && (url == null || url!.trim().isEmpty) && files.isEmpty;

  factory IncomingSharePayload.fromMap(Map<dynamic, dynamic> raw) {
    final filesRaw = raw['files'];
    final files = <Map<String, String>>[];
    if (filesRaw is List) {
      for (final f in filesRaw) {
        if (f is Map && f['path'] != null) {
          files.add({
            'path': f['path'].toString(),
            'name': (f['name'] ?? 'shared_media').toString(),
            'mimeType': (f['mimeType'] ?? 'application/octet-stream').toString(),
          });
        }
      }
    }
    return IncomingSharePayload(
      text: raw['text']?.toString().trim(),
      url: raw['url']?.toString().trim(),
      platformHint: raw['platformHint']?.toString().trim(),
      mimeType: raw['mimeType']?.toString().trim(),
      files: files,
    );
  }

  Map<String, dynamic> toJson() => {
        'text': text,
        'url': url,
        'platformHint': platformHint,
        'mimeType': mimeType,
        'files': files,
      };
}

final shareIntakeProvider = Provider<ShareIntakeService>((ref) => ShareIntakeService(ref));

/// Live controller for an active share intake so UI pops open immediately upon OS share receipt.
class ShareIntakeSession extends ChangeNotifier {
  ShareIntakeSession({required this.projectId, required this.payload, this.isPreparing = false});

  final String projectId;
  IncomingSharePayload payload;
  bool isPreparing;
  double? uploadProgress;
  SharedContentItem? item;
  String? errorMessage;

  void updatePayload(IncomingSharePayload nextPayload) {
    payload = nextPayload;
    isPreparing = false;
    notifyListeners();
  }

  void setUploadProgress(double? value) {
    uploadProgress = value;
    notifyListeners();
  }

  void setItem(SharedContentItem nextItem) {
    item = nextItem;
    isPreparing = false;
    uploadProgress = 1.0;
    notifyListeners();
  }

  void setError(String error) {
    errorMessage = error;
    isPreparing = false;
    notifyListeners();
  }
}

/// Receives OS Share Sheet payloads (LinkedIn, Instagram, YouTube, Facebook -> Trimqa),
/// buffers them cleanly if the user is still logging in / loading their project, opens an instant
/// progress pop-up, and ingests into `/api/v1/social-media/shared-content/ingest`.
class ShareIntakeService {
  ShareIntakeService(this._ref);
  static const _channel = MethodChannel('com.workspace180.socialmanager/share_intake');
  static const _pendingKey = 'trimqa_pending_share_queue_v1';

  final Ref _ref;
  bool _started = false;
  ShareIntakeSession? _activePreparingSession;
  void Function(ShareIntakeSession session)? _onShareStarted;
  void Function(String projectId, String platform)? _onIngested;

  Future<void> start({
    void Function(ShareIntakeSession session)? onShareStarted,
    void Function(String projectId, String platform)? onIngested,
  }) async {
    _onShareStarted = onShareStarted;
    _onIngested = onIngested;
    if (_started) return;
    _started = true;

    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharePreparing' && call.arguments is Map) {
        _handlePreparing(IncomingSharePayload.fromMap(call.arguments as Map));
      } else if (call.method == 'onShareReceived' && call.arguments is Map) {
        final payload = IncomingSharePayload.fromMap(call.arguments as Map);
        await _handlePayload(payload);
      }
    });

    try {
      final initial = await _channel.invokeMethod<dynamic>('getInitialShare');
      if (initial is Map) {
        if (initial['preparing'] == true) {
          _handlePreparing(IncomingSharePayload.fromMap(initial));
        } else {
          await _handlePayload(IncomingSharePayload.fromMap(initial));
        }
      } else {
        await flushPending();
      }
    } catch (e) {
      debugPrint('[ShareIntake] init failed: $e');
    }
  }

  void _handlePreparing(IncomingSharePayload payload) {
    final session = _ref.read(sessionProvider).valueOrNull;
    final project = _ref.read(activeProjectProvider).valueOrNull;
    if (session == null || project == null) return;
    final liveSession = ShareIntakeSession(projectId: project.id, payload: payload, isPreparing: true);
    _activePreparingSession = liveSession;
    _onShareStarted?.call(liveSession);
  }

  /// Starts an in-app share intake with immediate progress popup feedback.
  ShareIntakeSession startInAppShare({
    required String projectId,
    required IncomingSharePayload payload,
  }) {
    final liveSession = ShareIntakeSession(projectId: projectId, payload: payload);
    _onShareStarted?.call(liveSession);
    unawaited(_runIngestIntoSession(liveSession, projectId: projectId, payload: payload, queueOnFailure: false));
    return liveSession;
  }

  Future<void> _handlePayload(IncomingSharePayload payload) async {
    if (payload.isEmpty) return;
    final session = _ref.read(sessionProvider).valueOrNull;
    final project = _ref.read(activeProjectProvider).valueOrNull;
    if (session == null || project == null) {
      await _persistPending(payload);
      return;
    }
    final liveSession = _activePreparingSession != null && _activePreparingSession!.projectId == project.id
        ? (_activePreparingSession!..updatePayload(payload))
        : ShareIntakeSession(projectId: project.id, payload: payload);
    final wasAlreadyOpen = identical(liveSession, _activePreparingSession);
    _activePreparingSession = null;
    if (!wasAlreadyOpen) {
      _onShareStarted?.call(liveSession);
    }
    await _runIngestIntoSession(liveSession, projectId: project.id, payload: payload, queueOnFailure: true);
  }

  Future<void> _runIngestIntoSession(
    ShareIntakeSession liveSession, {
    required String projectId,
    required IncomingSharePayload payload,
    required bool queueOnFailure,
  }) async {
    try {
      final itemJson = await ingest(
        projectId: projectId,
        payload: payload,
        onProgress: (sent, total) {
          if (total > 0) liveSession.setUploadProgress((sent / total).clamp(0.0, 1.0));
        },
      );
      liveSession.setItem(SharedContentItem.fromJson(itemJson));
      _onIngested?.call(projectId, payload.platformHint ?? 'unknown');
    } catch (e) {
      debugPrint('[ShareIntake] ingest failed: $e');
      liveSession.setError(e.toString());
      if (queueOnFailure) {
        await _persistPending(payload);
      }
    }
  }

  Future<void> _persistPending(IncomingSharePayload payload) async {
    final store = _ref.read(keyValueStoreProvider);
    final raw = await store.read(_pendingKey);
    final list = raw != null && raw.isNotEmpty ? (jsonDecode(raw) as List<dynamic>) : <dynamic>[];
    list.add(payload.toJson());
    await store.write(_pendingKey, jsonEncode(list));
  }

  Future<void> flushPending() async {
    final session = _ref.read(sessionProvider).valueOrNull;
    final project = _ref.read(activeProjectProvider).valueOrNull;
    if (session == null || project == null) return;
    final store = _ref.read(keyValueStoreProvider);
    final raw = await store.read(_pendingKey);
    if (raw == null || raw.isEmpty) return;
    await store.delete(_pendingKey);
    final list = jsonDecode(raw) as List<dynamic>;
    for (final item in list) {
      if (item is Map) {
        final payload = IncomingSharePayload.fromMap(item);
        final liveSession = ShareIntakeSession(projectId: project.id, payload: payload);
        _onShareStarted?.call(liveSession);
        try {
          final itemJson = await ingest(
            projectId: project.id,
            payload: payload,
            onProgress: (sent, total) {
              if (total > 0) liveSession.setUploadProgress((sent / total).clamp(0.0, 1.0));
            },
          );
          liveSession.setItem(SharedContentItem.fromJson(itemJson));
          _onIngested?.call(project.id, payload.platformHint ?? 'unknown');
        } catch (e) {
          debugPrint('[ShareIntake] flush failed: $e');
          liveSession.setError(e.toString());
        }
      }
    }
  }

  Future<Map<String, dynamic>> ingest({
    required String projectId,
    required IncomingSharePayload payload,
    void Function(int sent, int total)? onProgress,
  }) async {
    final ApiClient api = _ref.read(apiClientProvider);
    final form = FormData();
    form.fields.add(MapEntry('projectId', projectId));
    if (payload.url != null && payload.url!.isNotEmpty) {
      form.fields.add(MapEntry('url', payload.url!));
    }
    if (payload.text != null && payload.text!.isNotEmpty) {
      form.fields.add(MapEntry('sharedText', payload.text!));
    }
    if (payload.platformHint != null && payload.platformHint!.isNotEmpty) {
      form.fields.add(MapEntry('sourceHint', payload.platformHint!));
    }
    for (final f in payload.files) {
      final path = f['path'] ?? '';
      if (path.isEmpty || !File(path).existsSync()) continue;
      final mime = (f['mimeType'] ?? 'application/octet-stream').split('/');
      form.files.add(
        MapEntry(
          'files',
          await MultipartFile.fromFile(
            path,
            filename: f['name'] ?? 'shared_media',
            contentType: mime.length == 2 ? DioMediaType(mime[0], mime[1]) : null,
          ),
        ),
      );
    }
    final res = await api.dio.post(
      '/api/v1/social-media/shared-content/ingest',
      data: form,
      onSendProgress: onProgress,
    );
    final data = res.data;
    if (data is Map && data['item'] is Map) {
      return Map<String, dynamic>.from(data['item'] as Map);
    }
    throw StateError('Unexpected share ingest response');
  }
}
