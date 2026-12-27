import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Snapshot emitted by Android `MediaUploadService` or Dart chunked fallback.
class MediaUploadSnapshot {
  const MediaUploadSnapshot({
    required this.taskId,
    required this.title,
    required this.status,
    required this.progress,
    required this.sentBytes,
    required this.totalBytes,
    this.resultJson,
    this.error,
  });

  final String taskId;
  final String title;
  final String status; // 'uploading' | 'completed' | 'failed' | 'cancelled'
  final double progress;
  final int sentBytes;
  final int totalBytes;
  final String? resultJson;
  final String? error;

  factory MediaUploadSnapshot.fromMap(Map<dynamic, dynamic> map) => MediaUploadSnapshot(
        taskId: map['taskId']?.toString() ?? '',
        title: map['title']?.toString() ?? 'Uploading media',
        status: map['status']?.toString() ?? 'uploading',
        progress: (map['progress'] as num?)?.toDouble() ?? 0.0,
        sentBytes: (map['sentBytes'] as num?)?.toInt() ?? 0,
        totalBytes: (map['totalBytes'] as num?)?.toInt() ?? 0,
        resultJson: map['resultJson']?.toString(),
        error: map['error']?.toString(),
      );
}

/// Bridges Dart media uploads to Android's Foreground Service (`MediaUploadService.kt`)
/// so turning off the screen, locking the device, or closing Trimqa never aborts uploads.
/// Falls back cleanly to Dart `Dio` chunked upload on web/desktop or inside unit tests.
class MediaUploadBridge {
  MediaUploadBridge._();

  static const _methodChannel = MethodChannel('com.workspace180.socialmanager/device');
  static const _eventChannel = EventChannel('com.workspace180.socialmanager/media_uploads');

  static StreamSubscription<dynamic>? _sub;
  static final Map<String, void Function(MediaUploadSnapshot)> _listeners = {};
  static final Map<String, Completer<MediaUploadSnapshot>> _completers = {};

  static void _ensureListening() {
    if (_sub != null) return;
    try {
      _sub = _eventChannel.receiveBroadcastStream().listen(
        (event) {
          if (event is! Map) return;
          final snap = MediaUploadSnapshot.fromMap(event);
          if (snap.taskId.isEmpty) return;
          _listeners[snap.taskId]?.call(snap);
          if (snap.status == 'completed' || snap.status == 'failed' || snap.status == 'cancelled') {
            _listeners.remove(snap.taskId);
            final c = _completers.remove(snap.taskId);
            if (c != null && !c.isCompleted) {
              c.complete(snap);
            }
          }
        },
        onError: (_) {},
      );
    } catch (_) {
      // Tests / unsupported platforms ignore EventChannel setup
    }
  }

  /// Queries persisted native upload progress (used when app reopens mid-upload or after reboot).
  static Future<MediaUploadSnapshot?> getNativeSnapshot(String taskId) async {
    if (kIsWeb || !Platform.isAndroid || taskId.isEmpty) return null;
    try {
      final raw = await _methodChannel.invokeMethod<dynamic>(
        'getBackgroundMediaUploadStatus',
        {'taskId': taskId},
      );
      if (raw is Map) return MediaUploadSnapshot.fromMap(raw);
    } catch (_) {}
    return null;
  }

  static Future<void> cancelNativeUpload(String taskId) async {
    if (kIsWeb || !Platform.isAndroid || taskId.isEmpty) return;
    try {
      await _methodChannel.invokeMethod<void>('cancelBackgroundMediaUpload', {'taskId': taskId});
    } catch (_) {}
  }

  /// Registers a server-side job creation batch directly inside Android's Foreground
  /// Upload Service so that even if the user swipes/kills the app mid-upload or turns
  /// the phone off after uploads finish, native Kotlin immediately POSTs the job to the server.
  static Future<bool> attachPendingJobBatch({
    required String batchId,
    required List<String> taskIds,
    required List<Map<String, dynamic>> readyAssets,
    required String createJobUrl,
    required Map<String, dynamic> createJobBody,
    required String? authToken,
  }) async {
    if (kIsWeb || !Platform.isAndroid || taskIds.isEmpty) return false;
    try {
      final batchSpecJson = jsonEncode({
        'batchId': batchId,
        'taskIds': taskIds,
        'readyAssets': readyAssets,
        'createJobUrl': createJobUrl,
        'createJobBody': createJobBody,
        'authToken': authToken ?? '',
      });
      final ok = await _methodChannel.invokeMethod<bool>(
        'attachPendingJobBatch',
        {'batchSpecJson': batchSpecJson},
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> cancelPendingJobBatch(String batchId) async {
    if (kIsWeb || !Platform.isAndroid || batchId.isEmpty) return;
    try {
      await _methodChannel.invokeMethod<void>('cancelPendingJobBatch', {'batchId': batchId});
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> getPendingJobBatchStatus(String batchId) async {
    if (kIsWeb || !Platform.isAndroid || batchId.isEmpty) return null;
    try {
      final raw = await _methodChannel.invokeMethod<dynamic>(
        'getPendingJobBatchStatus',
        {'batchId': batchId},
      );
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (_) {}
    return null;
  }

  /// Attempts native Android Foreground Service multipart upload. Returns `null` if native
  /// service is unavailable (web, desktop, or headless tests without Android plugin).
  static Future<Map<String, dynamic>?> tryUploadMultipartNatively({
    required String taskId,
    required String title,
    required String filePath,
    required int sizeBytes,
    required int partSizeBytes,
    required List<Map<String, dynamic>> parts,
    required String completeApiUrl,
    required Map<String, dynamic> completeBody,
    String? postCompleteApiUrl,
    Map<String, dynamic>? postCompleteBody,
    Map<String, dynamic>? uploadedAssetMeta,
    required String? authToken,
    void Function(int sent, int total)? onProgress,
  }) async {
    if (kIsWeb || !Platform.isAndroid || filePath.isEmpty) return null;

    _ensureListening();
    final completer = Completer<MediaUploadSnapshot>();
    _completers[taskId] = completer;
    _listeners[taskId] = (snap) {
      if (onProgress != null && snap.totalBytes > 0) {
        onProgress(snap.sentBytes.clamp(0, snap.totalBytes), snap.totalBytes);
      }
    };

    try {
      final spec = jsonEncode({
        'taskId': taskId,
        'title': title,
        'filePath': filePath,
        'sizeBytes': sizeBytes,
        'partSizeBytes': partSizeBytes,
        'parts': parts,
        'completeApiUrl': completeApiUrl,
        'completeBody': completeBody,
        if (postCompleteApiUrl != null && postCompleteApiUrl.isNotEmpty) 'postCompleteApiUrl': postCompleteApiUrl,
        'postCompleteBody': ?postCompleteBody,
        'uploadedAssetMeta': ?uploadedAssetMeta,
        'authToken': authToken ?? '',
      });
      final started = await _methodChannel.invokeMethod<bool>(
        'startBackgroundMediaUpload',
        {'specJson': spec},
      );
      if (started != true) {
        _listeners.remove(taskId);
        _completers.remove(taskId);
        return null;
      }

      final resultSnap = await completer.future;
      if (resultSnap.status == 'cancelled') {
        throw Exception('Upload cancelled.');
      }
      if (resultSnap.status == 'failed') {
        throw Exception(resultSnap.error ?? 'Background upload failed.');
      }
      final rawJson = resultSnap.resultJson;
      if (rawJson != null && rawJson.trim().isNotEmpty) {
        final decoded = jsonDecode(rawJson);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      }
      return {'success': true};
    } on MissingPluginException {
      _listeners.remove(taskId);
      _completers.remove(taskId);
      return null;
    } on PlatformException {
      _listeners.remove(taskId);
      _completers.remove(taskId);
      return null;
    }
  }

  /// Pure Dart chunked fallback for non-Android targets & automated Flutter widget tests.
  static Future<void> uploadPartsViaDio({
    required Dio dio,
    required String filePath,
    required int sizeBytes,
    required int partSizeBytes,
    required List<Map<String, dynamic>> parts,
    required Future<void> Function(List<Map<String, dynamic>> completedParts) onComplete,
    Future<void> Function()? onAbort,
    void Function(int sent, int total)? onProgress,
  }) async {
    final raf = await File(filePath).open();
    final completedParts = <Map<String, dynamic>>[];
    int uploadedSoFar = 0;

    try {
      for (final p in parts) {
        final partNumber = (p['partNumber'] as num).toInt();
        final partUrl = p['uploadUrl']?.toString() ?? '';
        if (partUrl.isEmpty) throw Exception('Missing uploadUrl for part $partNumber');

        final offset = (partNumber - 1) * partSizeBytes;
        final length = (offset + partSizeBytes <= sizeBytes) ? partSizeBytes : (sizeBytes - offset);
        if (length <= 0) break;

        await raf.setPosition(offset);
        final chunkBytes = await raf.read(length);

        String? etag;
        Object? lastErr;
        for (int attempt = 0; attempt < 3; attempt++) {
          try {
            final res = await dio.put<void>(
              partUrl,
              data: chunkBytes,
              options: Options(
                headers: {
                  'Content-Length': chunkBytes.length,
                  'Content-Type': 'application/octet-stream',
                },
              ),
              onSendProgress: (sent, _) {
                if (onProgress != null) {
                  onProgress((uploadedSoFar + sent).clamp(0, sizeBytes), sizeBytes);
                }
              },
            );
            etag = res.headers.value('etag') ?? res.headers.value('ETag');
            if (etag != null && etag.trim().isNotEmpty) break;
          } catch (e) {
            lastErr = e;
            await Future<void>.delayed(Duration(milliseconds: 500 * (attempt + 1)));
          }
        }
        if (etag == null || etag.trim().isEmpty) {
          throw lastErr ?? Exception('Chunk $partNumber upload did not return ETag.');
        }

        uploadedSoFar += chunkBytes.length;
        onProgress?.call(uploadedSoFar.clamp(0, sizeBytes), sizeBytes);
        completedParts.add({'partNumber': partNumber, 'etag': etag.trim()});
      }

      await onComplete(completedParts);
    } catch (_) {
      if (onAbort != null) {
        await onAbort().catchError((_) {});
      }
      rethrow;
    } finally {
      await raf.close();
    }
  }
}
