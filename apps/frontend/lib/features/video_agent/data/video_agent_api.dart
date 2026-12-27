import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../core/network/api_client.dart';
import '../models/video_agent_models.dart';

class VideoAgentApi {
  VideoAgentApi(this._client, [this._directDioOverride]);

  final ApiClient _client;
  final Dio? _directDioOverride;
  static const _base = '/api/v1/video-agent';

  Future<VideoAgentAccountsSnapshot> fetchAccounts({String? projectId}) async {
    final json = await _client.get(
      '$_base/accounts',
      query: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
    return VideoAgentAccountsSnapshot.fromJson(json);
  }

  Future<VideoAgentAuthSession> startAuth(VideoAgentProvider provider, {String? projectId}) async {
    final json = await _client.post(
      '$_base/accounts/${provider.apiValue}/auth/start',
      body: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
    return VideoAgentAuthSession.fromJson(json);
  }

  Future<VideoAgentAccount> completeAuth({
    required VideoAgentProvider provider,
    required String sessionId,
    required String authCode,
    String? accountLabel,
    String? projectId,
  }) async {
    final json = await _client.post(
      '$_base/accounts/${provider.apiValue}/auth/complete',
      body: {
        'sessionId': sessionId,
        'authCode': authCode,
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (accountLabel != null && accountLabel.trim().isNotEmpty) 'accountLabel': accountLabel.trim(),
      },
    );
    return VideoAgentAccount.fromJson(Map<String, dynamic>.from(json['account'] as Map));
  }

  Future<VideoAgentAuthStatus> getAuthStatus(
    VideoAgentProvider provider,
    String sessionId, {
    String? projectId,
  }) async {
    final json = await _client.get(
      '$_base/accounts/${provider.apiValue}/auth/$sessionId/status',
      query: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
    return VideoAgentAuthStatus.fromJson(json);
  }

  Future<VideoAgentAccount> connectFreeTier(
    VideoAgentProvider provider, {
    String? accountLabel,
    String? projectId,
  }) async {
    final json = await _client.post(
      '$_base/accounts/${provider.apiValue}/free-tier',
      body: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (accountLabel != null && accountLabel.trim().isNotEmpty) 'accountLabel': accountLabel.trim(),
      },
    );
    return VideoAgentAccount.fromJson(Map<String, dynamic>.from(json['account'] as Map));
  }

  Future<VideoAgentAccount> connectApiKey({
    required VideoAgentProvider provider,
    required String apiKey,
    String? accountLabel,
    String? projectId,
  }) async {
    final json = await _client.post(
      '$_base/accounts/${provider.apiValue}/api-key',
      body: {
        'apiKey': apiKey.trim(),
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (accountLabel != null && accountLabel.trim().isNotEmpty) 'accountLabel': accountLabel.trim(),
      },
    );
    return VideoAgentAccount.fromJson(Map<String, dynamic>.from(json['account'] as Map));
  }

  Future<VideoAgentAccount> setDefault(VideoAgentProvider provider, {String? projectId}) async {
    final json = await _client.patch(
      '$_base/accounts/${provider.apiValue}/default',
      body: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
    return VideoAgentAccount.fromJson(Map<String, dynamic>.from(json['account'] as Map));
  }

  Future<VideoAgentAccount> disconnect(VideoAgentProvider provider, {String? projectId}) async {
    final json = await _client.delete(
      '$_base/accounts/${provider.apiValue}',
      body: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
    return VideoAgentAccount.fromJson(Map<String, dynamic>.from(json['account'] as Map));
  }

  Future<VideoRenderJob> createJob({
    required String prompt,
    VideoAgentProvider? provider,
    Map<String, dynamic>? instructions,
    String? projectId,
    String? calendarPieceId,
    List<String>? skillIds,
    List<UploadedVideoAsset>? sourceAssets,
    String? styleId,
  }) async {
    final json = await _client.post(
      '$_base/jobs',
      body: {
        'prompt': prompt.trim(),
        if (provider != null) 'provider': provider.apiValue,
        'instructions': ?instructions,
        'projectId': ?projectId,
        'calendarPieceId': ?calendarPieceId,
        if (styleId != null && styleId.isNotEmpty) 'styleId': styleId,
        if (skillIds != null && skillIds.isNotEmpty) 'skillIds': skillIds,
        if (sourceAssets != null && sourceAssets.isNotEmpty)
          'sourceAssets': sourceAssets.map((a) => a.toJson()).toList(),
      },
    );
    return VideoRenderJob.fromJson(Map<String, dynamic>.from(json['job'] as Map));
  }

  static DioMediaType? _mediaTypeFor(String filename) {
    final ext = filename.toLowerCase().split('.').lastOrNull ?? '';
    return switch (ext) {
      'mp4' || 'm4v' => DioMediaType('video', 'mp4'),
      'mov' => DioMediaType('video', 'quicktime'),
      'webm' => DioMediaType('video', 'webm'),
      'mkv' => DioMediaType('video', 'x-matroska'),
      'png' => DioMediaType('image', 'png'),
      'jpg' || 'jpeg' => DioMediaType('image', 'jpeg'),
      'webp' => DioMediaType('image', 'webp'),
      'gif' => DioMediaType('image', 'gif'),
      'svg' => DioMediaType('image', 'svg+xml'),
      'mp3' => DioMediaType('audio', 'mpeg'),
      'wav' => DioMediaType('audio', 'wav'),
      'm4a' => DioMediaType('audio', 'mp4'),
      'aac' => DioMediaType('audio', 'aac'),
      'ogg' => DioMediaType('audio', 'ogg'),
      'flac' => DioMediaType('audio', 'flac'),
      'opus' => DioMediaType('audio', 'opus'),
      _ => null,
    };
  }

  static const int _multipartThresholdBytes = 20 * 1024 * 1024;
  static const int _defaultPartSizeBytes = 16 * 1024 * 1024;
  static const int _directBackendUploadMaxBytes = 10 * 1024 * 1024;

  static Exception _describeUploadFailure(Object error) {
    if (error is DioException) {
      final code = error.response?.statusCode;
      final raw = error.response?.data?.toString() ?? '';
      final xmlCode = RegExp(r'<Code>([^<]+)</Code>').firstMatch(raw)?.group(1);
      final xmlMsg = RegExp(r'<Message>([^<]+)</Message>').firstMatch(raw)?.group(1);
      if (xmlCode != null || xmlMsg != null) {
        return Exception('Storage upload rejected (${code ?? 'HTTP'} $xmlCode): ${xmlMsg ?? ''}'.trim());
      }
      if (code != null) {
        return Exception('Upload failed (HTTP $code). Please check connection and retry.');
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.receiveTimeout) {
        return Exception('Upload timed out. Please check internet speed and retry.');
      }
      return Exception('Upload failed: ${error.message ?? 'Network error'}');
    }
    return error is Exception ? error : Exception(error.toString());
  }

  Future<UploadedVideoAsset> uploadAttachment({
    required String filePath,
    List<int>? fileBytes,
    required String filename,
    void Function(int sent, int total)? onProgress,
  }) async {
    final mediaType = _mediaTypeFor(filename);
    final mimeStr = mediaType?.toString() ?? 'application/octet-stream';

    int sizeBytes = fileBytes?.length ?? 0;
    if (sizeBytes <= 0 && !kIsWeb && filePath.isNotEmpty) {
      sizeBytes = await File(filePath).length();
    }

    Object? multipartError;

    // 1) Resilient Chunked Multipart Upload directly to Cloudflare R2 (16 MB chunks, per-chunk retry)
    //    for files > 20 MB — avoids single-shot TCP drops and Cloudflare's 100 MB proxy cap.
    if (sizeBytes > _multipartThresholdBytes && !kIsWeb && filePath.isNotEmpty) {
      try {
        final multipartAsset = await _tryUploadMultipartChunked(
          filePath: filePath,
          filename: filename,
          mimeType: mimeStr,
          sizeBytes: sizeBytes,
          onProgress: onProgress,
        );
        if (multipartAsset != null) {
          return multipartAsset;
        }
      } catch (e) {
        multipartError = e;
        debugPrint('[VideoAgentApi] Multipart upload failed for $filename ($sizeBytes B), trying single-PUT presign: $e');
      }
    }

    // 2) Direct-to-R2 Presigned Single PUT for medium/small files or single-PUT fallback
    Object? presignError;
    if (sizeBytes > 0) {
      try {
        final presign = await _client.post(
          '$_base/uploads/presign',
          body: {
            'filename': filename,
            'mimeType': mimeStr,
            'sizeBytes': sizeBytes,
          },
        );
        final uploadUrl = presign['uploadUrl']?.toString() ?? '';
        final rawAsset = presign['asset'];
        if (uploadUrl.isNotEmpty && rawAsset is Map) {
          final headers = <String, dynamic>{
            'Content-Type': mimeStr,
            'Content-Length': sizeBytes,
          };
          final rawHeaders = presign['headers'];
          if (rawHeaders is Map) {
            for (final entry in rawHeaders.entries) {
              headers[entry.key.toString()] = entry.value;
            }
          }
          final directDio = _directDioOverride ??
              Dio(
                BaseOptions(
                  connectTimeout: const Duration(seconds: 30),
                  sendTimeout: const Duration(minutes: 20),
                  receiveTimeout: const Duration(minutes: 5),
                ),
              );
          final Object payload = (!kIsWeb && filePath.isNotEmpty)
              ? File(filePath).openRead()
              : (fileBytes ?? const <int>[]);
          await directDio.put<void>(
            uploadUrl,
            data: payload,
            options: Options(headers: headers),
            onSendProgress: onProgress,
          );
          return UploadedVideoAsset.fromJson(Map<String, dynamic>.from(rawAsset));
        }
      } catch (e) {
        presignError = e;
        // Larger files (> 10 MB) cannot reliably traverse reverse proxies/nginx caps; fail clearly.
        if (sizeBytes > _directBackendUploadMaxBytes) {
          throw _describeUploadFailure(multipartError ?? e);
        }
      }
    }

    if (sizeBytes > _directBackendUploadMaxBytes && (multipartError != null || presignError != null)) {
      throw _describeUploadFailure(multipartError ?? presignError!);
    }

    final json = await _client.upload(
      '$_base/uploads',
      filePath: filePath,
      fileBytes: fileBytes,
      filename: filename,
      contentType: mediaType,
      onProgress: onProgress,
      timeout: const Duration(minutes: 10),
    );
    return UploadedVideoAsset.fromJson(Map<String, dynamic>.from(json['asset'] as Map));
  }

  Future<UploadedVideoAsset?> _tryUploadMultipartChunked({
    required String filePath,
    required String filename,
    required String mimeType,
    required int sizeBytes,
    void Function(int sent, int total)? onProgress,
  }) async {
    Map<String, dynamic>? startRes;
    try {
      startRes = await _client.post(
        '$_base/uploads/multipart/start',
        body: {
          'filename': filename,
          'mimeType': mimeType,
          'sizeBytes': sizeBytes,
          'partSizeBytes': _defaultPartSizeBytes,
        },
      );
    } catch (_) {
      return null;
    }

    final key = startRes['key']?.toString() ?? '';
    final uploadId = startRes['uploadId']?.toString() ?? '';
    final partSize = (startRes['partSizeBytes'] as num?)?.toInt() ?? _defaultPartSizeBytes;
    final rawParts = (startRes['parts'] as List?)?.whereType<Map>().toList() ?? const [];
    final rawAsset = startRes['asset'];
    if (key.isEmpty || uploadId.isEmpty || rawParts.isEmpty || rawAsset is! Map) {
      return null;
    }

    final chunkDio = _directDioOverride ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 30),
            sendTimeout: const Duration(minutes: 10),
            receiveTimeout: const Duration(minutes: 3),
          ),
        );

    final raf = await File(filePath).open();
    final completedParts = <Map<String, dynamic>>[];
    int uploadedSoFar = 0;

    try {
      for (final p in rawParts) {
        final partNumber = (p['partNumber'] as num).toInt();
        final partUrl = p['uploadUrl']?.toString() ?? '';
        if (partUrl.isEmpty) {
          throw Exception('Missing uploadUrl for part $partNumber');
        }
        final offset = (partNumber - 1) * partSize;
        final length = (offset + partSize <= sizeBytes) ? partSize : (sizeBytes - offset);
        if (length <= 0) break;

        await raf.setPosition(offset);
        final chunkBytes = await raf.read(length);

        String? etag;
        Object? lastErr;
        for (int attempt = 0; attempt < 3; attempt++) {
          try {
            final res = await chunkDio.put<void>(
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

      await _client.post(
        '$_base/uploads/multipart/complete',
        body: {
          'key': key,
          'uploadId': uploadId,
          'parts': completedParts,
        },
      );
      return UploadedVideoAsset.fromJson(Map<String, dynamic>.from(rawAsset));
    } catch (_) {
      try {
        await _client.post(
          '$_base/uploads/multipart/abort',
          body: {'key': key, 'uploadId': uploadId},
        );
      } catch (_) {}
      rethrow;
    } finally {
      await raf.close();
    }
  }

  Future<VideoSkillsCatalog> listSkills({String? projectId, String? search, String? category}) async {
    final json = await _client.get(
      '$_base/skills',
      query: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        if (category != null && category.trim().isNotEmpty) 'category': category.trim(),
      },
    );
    return VideoSkillsCatalog.fromJson(json);
  }

  Future<VideoAgentSkill> createCustomSkill({
    required String name,
    required String description,
    required String instructionsMd,
    List<String> tags = const [],
    String? projectId,
  }) async {
    final json = await _client.post(
      '$_base/skills',
      body: {
        'name': name.trim(),
        'description': description.trim(),
        'instructionsMd': instructionsMd.trim(),
        'tags': tags,
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
      },
    );
    return VideoAgentSkill.fromJson(Map<String, dynamic>.from(json['skill'] as Map));
  }

  Future<void> deleteCustomSkill(String skillId, {String? projectId}) async {
    await _client.delete(
      '$_base/skills/$skillId',
      body: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
  }

  Future<List<VideoAgentEditingStyle>> listStyles({String? projectId, String? search}) async {
    final json = await _client.get(
      '$_base/styles',
      query: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      },
    );
    final raw = (json['styles'] as List?) ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => VideoAgentEditingStyle.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<VideoAgentEditingStyle> createStyle({
    required String name,
    String? description,
    required String guidelinesPrompt,
    List<UploadedVideoAsset> referenceAssets = const [],
    List<String> defaultSkillIds = const [],
    String? preferredAspectRatio,
    String? preferredVoiceMode,
    String? preferredVoiceId,
    bool isDefault = false,
    String? projectId,
  }) async {
    final json = await _client.post(
      '$_base/styles',
      body: {
        'name': name.trim(),
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (description != null && description.trim().isNotEmpty) 'description': description.trim(),
        'guidelinesPrompt': guidelinesPrompt.trim(),
        'referenceAssets': referenceAssets.map((a) => a.toJson()).toList(),
        'defaultSkillIds': defaultSkillIds,
        'preferredAspectRatio': ?preferredAspectRatio,
        'preferredVoiceMode': ?preferredVoiceMode,
        'preferredVoiceId': ?preferredVoiceId,
        'isDefault': isDefault,
      },
    );
    return VideoAgentEditingStyle.fromJson(Map<String, dynamic>.from(json['style'] as Map));
  }

  Future<VideoAgentEditingStyle> updateStyle({
    required String styleId,
    String? name,
    String? description,
    String? guidelinesPrompt,
    List<UploadedVideoAsset>? referenceAssets,
    List<String>? defaultSkillIds,
    bool? isDefault,
    String? projectId,
  }) async {
    final json = await _client.patch(
      '$_base/styles/$styleId',
      body: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (name != null) 'name': name.trim(),
        if (description != null) 'description': description.trim(),
        if (guidelinesPrompt != null) 'guidelinesPrompt': guidelinesPrompt.trim(),
        if (referenceAssets != null) 'referenceAssets': referenceAssets.map((a) => a.toJson()).toList(),
        'defaultSkillIds': ?defaultSkillIds,
        'isDefault': ?isDefault,
      },
    );
    return VideoAgentEditingStyle.fromJson(Map<String, dynamic>.from(json['style'] as Map));
  }

  Future<void> deleteStyle(String styleId, {String? projectId}) async {
    await _client.delete(
      '$_base/styles/$styleId',
      body: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
  }

  Future<VideoRenderJob> reviseJob({
    required String parentJobId,
    required String prompt,
    Map<String, dynamic>? instructions,
    String? projectId,
  }) async {
    final json = await _client.post(
      '$_base/jobs/$parentJobId/revise',
      body: {
        'prompt': prompt.trim(),
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        'instructions': ?instructions,
      },
    );
    return VideoRenderJob.fromJson(Map<String, dynamic>.from(json['job'] as Map));
  }

  Future<VideoRenderJob> resumeJob({
    required String jobId,
    VideoAgentProvider? provider,
    String? prompt,
    String? projectId,
  }) async {
    final json = await _client.post(
      '$_base/jobs/$jobId/resume',
      body: {
        if (provider != null) 'provider': provider.apiValue,
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (prompt != null && prompt.trim().isNotEmpty) 'prompt': prompt.trim(),
      },
    );
    return VideoRenderJob.fromJson(Map<String, dynamic>.from(json['job'] as Map));
  }

  Future<List<VideoRenderJob>> listJobs({String? projectId, int limit = 25}) async {
    final json = await _client.get(
      '$_base/jobs',
      query: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        'limit': limit,
      },
    );
    final list = (json['jobs'] as List?) ?? const [];
    return list
        .whereType<Map>()
        .map((e) => VideoRenderJob.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<VideoRenderJob> getJob(String jobId, {String? projectId}) async {
    final json = await _client.get(
      '$_base/jobs/$jobId',
      query: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
    return VideoRenderJob.fromJson(Map<String, dynamic>.from(json['job'] as Map));
  }

  Future<({String title, String caption})> generateSocialCopy(
    String jobId, {
    String? projectId,
    bool force = false,
  }) async {
    final json = await _client.post(
      '$_base/jobs/$jobId/social-copy',
      body: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (force) 'force': true,
      },
    );
    return (
      title: json['title']?.toString().trim() ?? '',
      caption: json['caption']?.toString().trim() ?? '',
    );
  }

  Future<VideoRenderJob> cancelJob(String jobId, {String? projectId}) async {
    final json = await _client.post(
      '$_base/jobs/$jobId/cancel',
      body: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
    return VideoRenderJob.fromJson(Map<String, dynamic>.from(json['job'] as Map));
  }

  Future<void> deleteJob(String jobId, {String? projectId}) async {
    await _client.delete(
      '$_base/jobs/$jobId',
      body: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
  }

  Future<Map<String, dynamic>> deleteCheckpoint(String jobId, {String? projectId}) async {
    return _client.delete(
      '$_base/jobs/$jobId/checkpoint',
      body: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
  }

  Future<Map<String, dynamic>> batchDeleteJobs({
    required List<String> jobIds,
    required String target, // 'history' | 'checkpoints'
    String? projectId,
  }) async {
    return _client.post(
      '$_base/jobs/batch-delete',
      body: {
        'jobIds': jobIds,
        'target': target,
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
      },
    );
  }

  Future<CalendarAutomationOverview> listCalendarAutomations(String calendarId) async {
    final json = await _client.get('$_base/calendar-automation/$calendarId');
    return CalendarAutomationOverview.fromJson(json);
  }

  Future<List<VideoCalendarAutomation>> scheduleCalendarAi2dBatch({
    required String calendarId,
    required List<String> calendarPieceIds,
    VideoAgentProvider? provider,
    String? styleId,
    List<String> skillIds = const [],
    String voiceMode = 'ai_voice',
    String voiceId = 'ryan',
    String aspectRatio = '9:16',
    int durationSec = 60,
    required String postingTime,
    required String timezone,
    required List<String> socialAccountIds,
    Map<String, dynamic> productionConfig = const {},
    String delayedPolicy = 'auto_publish_when_ready',
  }) async {
    final json = await _client.post(
      '$_base/calendar-automation/batch',
      body: {
        'calendarId': calendarId,
        'calendarPieceIds': calendarPieceIds,
        if (provider != null) 'provider': provider.apiValue,
        if (styleId != null && styleId.isNotEmpty) 'styleId': styleId,
        'skillIds': skillIds,
        'voiceMode': voiceMode,
        'voiceId': voiceId,
        'aspectRatio': aspectRatio,
        'durationSec': durationSec,
        'postingTime': postingTime,
        'timezone': timezone,
        'socialAccountIds': socialAccountIds,
        if (productionConfig.isNotEmpty) 'productionConfig': productionConfig,
        'delayedPolicy': delayedPolicy,
      },
    );
    final rawList = (json['automations'] as List?) ?? const [];
    return rawList
        .whereType<Map>()
        .map((e) => VideoCalendarAutomation.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<Map<String, dynamic>> publishDelayedAutomation(String automationId) {
    return _client.post('$_base/calendar-automation/$automationId/publish-delayed');
  }

  Future<int> disableCalendarAi2dBatch({
    required String calendarId,
    required List<String> calendarPieceIds,
  }) async {
    final json = await _client.delete(
      '$_base/calendar-automation/$calendarId/pieces',
      body: {'calendarPieceIds': calendarPieceIds},
    );
    return (json['removedCount'] as num?)?.toInt() ?? 0;
  }

  Future<Map<String, dynamic>> triggerCalendarAutomationNow(String automationId) async {
    return _client.post('$_base/calendar-automation/$automationId/trigger-now');
  }
}
