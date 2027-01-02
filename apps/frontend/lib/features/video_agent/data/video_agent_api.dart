import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../core/network/api_client.dart';
import '../../../core/services/media_upload_service.dart';
import '../models/video_agent_models.dart';

class VideoAgentApi {
  VideoAgentApi(this._client, [this._directDioOverride]);

  final ApiClient _client;
  final Dio? _directDioOverride;
  static const _base = '/api/v1/video-agent';

  String? get apiBaseUrl {
    try {
      return _client.dio.options.baseUrl.replaceAll(RegExp(r'/+$'), '');
    } catch (_) {
      return null;
    }
  }

  Future<String?> getCurrentAccessToken() async {
    try {
      return await _client.tokens.accessToken;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> buildCreateJobPayload({
    required String prompt,
    VideoAgentProvider? provider,
    Map<String, dynamic>? instructions,
    String? projectId,
    String? calendarPieceId,
    List<String>? skillIds,
    List<UploadedVideoAsset>? sourceAssets,
    String? styleId,
  }) {
    final charId = instructions?['speakingCharacterId']?.toString().trim();
    return {
      'prompt': prompt.trim(),
      if (provider != null) 'provider': provider.apiValue,
      'instructions': ?instructions,
      'projectId': ?projectId,
      'calendarPieceId': ?calendarPieceId,
      if (styleId != null && styleId.isNotEmpty) 'styleId': styleId,
      if (charId != null && charId.isNotEmpty) 'speakingCharacterId': charId,
      if (skillIds != null && skillIds.isNotEmpty) 'skillIds': skillIds,
      if (sourceAssets != null && sourceAssets.isNotEmpty)
        'sourceAssets': sourceAssets.map((a) => a.toJson()).toList(),
    };
  }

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
      timeout: const Duration(seconds: 45),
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
      timeout: const Duration(seconds: 45),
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
    String? gatewayId,
    String? baseUrl,
    String? model,
    String? accountId,
    String? email,
    bool verify = true,
  }) async {
    final json = await _client.post(
      '$_base/accounts/${provider.apiValue}/api-key',
      body: {
        'apiKey': apiKey.trim(),
        'verify': verify,
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (accountLabel != null && accountLabel.trim().isNotEmpty) 'accountLabel': accountLabel.trim(),
        if (gatewayId != null && gatewayId.isNotEmpty) 'gatewayId': gatewayId,
        if (baseUrl != null && baseUrl.trim().isNotEmpty) 'baseUrl': baseUrl.trim(),
        if (model != null && model.trim().isNotEmpty) 'model': model.trim(),
        if (accountId != null && accountId.trim().isNotEmpty) 'accountId': accountId.trim(),
        if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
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
      body: buildCreateJobPayload(
        prompt: prompt,
        provider: provider,
        instructions: instructions,
        projectId: projectId,
        calendarPieceId: calendarPieceId,
        skillIds: skillIds,
        sourceAssets: sourceAssets,
        styleId: styleId,
      ),
    );
    return VideoRenderJob.fromJson(Map<String, dynamic>.from(json['job'] as Map));
  }

  // ── Speaking Characters (project-isolated) ────────────────────────────────

  Future<List<VideoAgentCharacter>> listCharacters({String? projectId, String? search}) async {
    final json = await _client.get(
      '$_base/characters',
      query: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      },
    );
    final raw = (json['characters'] as List?) ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => VideoAgentCharacter.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<CharacterGenerationSession> startCharacterPreviewSession({
    required String descriptionPrompt,
    String? projectId,
    String? existingCharacterId,
    VideoAgentProvider? preferredProvider,
  }) async {
    final json = await _client.post(
      '$_base/characters/preview',
      body: {
        'descriptionPrompt': descriptionPrompt.trim(),
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (existingCharacterId != null && existingCharacterId.isNotEmpty)
          'existingCharacterId': existingCharacterId,
        if (preferredProvider != null) 'preferredProvider': preferredProvider.apiValue,
      },
    );
    final rawSession = json['session'];
    if (rawSession is Map) {
      return CharacterGenerationSession.fromJson(Map<String, dynamic>.from(rawSession));
    }
    return CharacterGenerationSession.fromJson(Map<String, dynamic>.from(json));
  }

  Future<CharacterGenerationSession> getCharacterPreviewSession(
    String sessionId, {
    String? projectId,
  }) async {
    final json = await _client.get(
      '$_base/characters/preview/$sessionId',
      query: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
      },
    );
    return CharacterGenerationSession.fromJson(
      Map<String, dynamic>.from((json['session'] as Map?) ?? json),
    );
  }

  Future<CharacterGenerationSession> generateCharacterWithCli({
    required String descriptionPrompt,
    String? projectId,
    String? existingCharacterId,
    VideoAgentProvider? preferredProvider,
    void Function(CharacterGenerationSession session)? onProgress,
    bool Function()? isDisposed,
  }) async {
    var session = await startCharacterPreviewSession(
      descriptionPrompt: descriptionPrompt,
      projectId: projectId,
      existingCharacterId: existingCharacterId,
      preferredProvider: preferredProvider,
    );
    onProgress?.call(session);

    final deadline = DateTime.now().add(const Duration(minutes: 4, seconds: 15));
    while (!session.isTerminal) {
      if (isDisposed?.call() == true) {
        throw Exception('Character generation cancelled.');
      }
      if (DateTime.now().isAfter(deadline)) {
        throw Exception('Character generation timed out. Check CLI engine status and try again.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (isDisposed?.call() == true) {
        throw Exception('Character generation cancelled.');
      }
      session = await getCharacterPreviewSession(session.id, projectId: projectId);
      onProgress?.call(session);
    }

    if (session.isFailed) {
      throw Exception(
        (session.errorMessage?.trim().isNotEmpty ?? false)
            ? session.errorMessage!
            : 'CLI agent failed to generate character.',
      );
    }
    return session;
  }

  Future<VideoAgentCharacter> createCharacter({
    required String name,
    required String descriptionPrompt,
    Map<String, dynamic>? visualSpecJson,
    String? characterCode,
    String? generatedByProvider,
    String? previewImageKey,
    String? previewImageUrl,
    String? projectId,
  }) async {
    final json = await _client.post(
      '$_base/characters',
      body: {
        'name': name.trim(),
        'descriptionPrompt': descriptionPrompt.trim(),
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        'visualSpecJson': ?visualSpecJson,
        if (characterCode != null && characterCode.trim().isNotEmpty)
          'characterCode': characterCode.trim(),
        if (generatedByProvider != null && generatedByProvider.trim().isNotEmpty)
          'generatedByProvider': generatedByProvider.trim(),
        'previewImageKey': ?previewImageKey,
        'previewImageUrl': ?previewImageUrl,
      },
    );
    return VideoAgentCharacter.fromJson(Map<String, dynamic>.from(json['character'] as Map));
  }

  Future<VideoAgentCharacter> updateCharacter({
    required String characterId,
    String? name,
    String? descriptionPrompt,
    Map<String, dynamic>? visualSpecJson,
    String? characterCode,
    String? generatedByProvider,
    String? previewImageKey,
    String? previewImageUrl,
    String? projectId,
  }) async {
    final json = await _client.patch(
      '$_base/characters/$characterId',
      body: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (name != null) 'name': name.trim(),
        if (descriptionPrompt != null) 'descriptionPrompt': descriptionPrompt.trim(),
        'visualSpecJson': ?visualSpecJson,
        if (characterCode != null && characterCode.trim().isNotEmpty)
          'characterCode': characterCode.trim(),
        if (generatedByProvider != null && generatedByProvider.trim().isNotEmpty)
          'generatedByProvider': generatedByProvider.trim(),
        'previewImageKey': ?previewImageKey,
        'previewImageUrl': ?previewImageUrl,
      },
    );
    return VideoAgentCharacter.fromJson(Map<String, dynamic>.from(json['character'] as Map));
  }

  Future<void> deleteCharacter(String characterId, {String? projectId}) async {
    await _client.delete(
      '$_base/characters/$characterId',
      body: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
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
    String? nativeTaskId,
    void Function(int sent, int total)? onProgress,
  }) async {
    final mediaType = _mediaTypeFor(filename);
    final mimeStr = mediaType?.toString() ?? 'application/octet-stream';

    int sizeBytes = fileBytes?.length ?? 0;
    if (sizeBytes <= 0 && !kIsWeb && filePath.isNotEmpty) {
      sizeBytes = await File(filePath).length();
    }

    Object? multipartError;

    // 1) Resilient Chunked Multipart Upload directly to Cloudflare R2 (16 MB chunks, per-chunk retry).
    //    Used on Android for ALL local files (or >20 MB elsewhere) so native Foreground Service
    //    keeps uploads alive across screen-off / app-kill and supports native job-batch chaining.
    final preferNativeForeground = !kIsWeb && Platform.isAndroid && filePath.isNotEmpty && sizeBytes > 0;
    if ((preferNativeForeground || sizeBytes > _multipartThresholdBytes) && !kIsWeb && filePath.isNotEmpty) {
      try {
        final multipartAsset = await _tryUploadMultipartChunked(
          filePath: filePath,
          filename: filename,
          mimeType: mimeStr,
          sizeBytes: sizeBytes,
          nativeTaskId: nativeTaskId,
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
    String? nativeTaskId,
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

    if (_directDioOverride == null && !kIsWeb && Platform.isAndroid) {
      final token = await _client.tokens.accessToken;
      final baseUrl = _client.dio.options.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final nativeDone = await MediaUploadBridge.tryUploadMultipartNatively(
        taskId: (nativeTaskId != null && nativeTaskId.isNotEmpty)
            ? nativeTaskId
            : 'studio_${uploadId}_${DateTime.now().millisecondsSinceEpoch}',
        title: filename,
        filePath: filePath,
        sizeBytes: sizeBytes,
        partSizeBytes: partSize,
        parts: rawParts.map((p) => Map<String, dynamic>.from(p)).toList(),
        completeApiUrl: '$baseUrl$_base/uploads/multipart/complete',
        completeBody: {'key': key, 'uploadId': uploadId},
        uploadedAssetMeta: Map<String, dynamic>.from(rawAsset),
        authToken: token,
        onProgress: onProgress,
      );
      if (nativeDone != null) {
        return UploadedVideoAsset.fromJson(Map<String, dynamic>.from(rawAsset));
      }
    }

    final chunkDio = _directDioOverride ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 30),
            sendTimeout: const Duration(minutes: 10),
            receiveTimeout: const Duration(minutes: 3),
          ),
        );

    await MediaUploadBridge.uploadPartsViaDio(
      dio: chunkDio,
      filePath: filePath,
      sizeBytes: sizeBytes,
      partSizeBytes: partSize,
      parts: rawParts.map((p) => Map<String, dynamic>.from(p)).toList(),
      onProgress: onProgress,
      onComplete: (completedParts) => _client.post(
        '$_base/uploads/multipart/complete',
        body: {
          'key': key,
          'uploadId': uploadId,
          'parts': completedParts,
        },
      ),
      onAbort: () => _client.post(
        '$_base/uploads/multipart/abort',
        body: {'key': key, 'uploadId': uploadId},
      ),
    );
    return UploadedVideoAsset.fromJson(Map<String, dynamic>.from(rawAsset));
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

  Future<List<VideoAgentEditingStyle>> listStyles({
    String? projectId,
    String? search,
    bool includeOfficial = true,
  }) async {
    final json = await _client.get(
      '$_base/templates',
      query: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        if (!includeOfficial) 'includeOfficial': 'false',
      },
    );
    final raw = (json['templates'] as List?) ?? (json['styles'] as List?) ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => VideoAgentEditingStyle.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<VideoAgentEditingStyle> createStyle({
    required String name,
    String? description,
    required String guidelinesPrompt,
    String? colorGuidelines,
    String renderMode = '2d',
    List<UploadedVideoAsset> referenceAssets = const [],
    List<String> defaultSkillIds = const [],
    String? linkedCharacterId,
    bool useBrandIdentity = true,
    String? preferredAspectRatio,
    int? preferredDurationSec,
    String? preferredVoiceMode,
    String? preferredVoiceId,
    String? preferredVoiceStyle,
    String upscaleQuality = 'hd_1080',
    bool enhanceMedia = true,
    bool denoiseVoice = true,
    bool enhanceBeauty = true,
    bool stabilizeVolume = true,
    bool stabilizeVideo = false,
    bool useStockImages = false,
    bool useBackgroundMusic = false,
    bool useSoundEffects = false,
    bool useVideoEffects = false,
    Map<String, dynamic>? toolOverridesJson,
    bool isDefault = false,
    String? projectId,
  }) async {
    final json = await _client.post(
      '$_base/templates',
      body: {
        'name': name.trim(),
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (description != null && description.trim().isNotEmpty) 'description': description.trim(),
        'guidelinesPrompt': guidelinesPrompt.trim(),
        if (colorGuidelines != null && colorGuidelines.trim().isNotEmpty)
          'colorGuidelines': colorGuidelines.trim(),
        'renderMode': renderMode,
        'referenceAssets': referenceAssets.map((a) => a.toJson()).toList(),
        'defaultSkillIds': defaultSkillIds,
        if (linkedCharacterId != null && linkedCharacterId.isNotEmpty)
          'linkedCharacterId': linkedCharacterId,
        'useBrandIdentity': useBrandIdentity,
        'preferredAspectRatio': ?preferredAspectRatio,
        'preferredDurationSec': ?preferredDurationSec,
        'preferredVoiceMode': ?preferredVoiceMode,
        'preferredVoiceId': ?preferredVoiceId,
        if (preferredVoiceStyle != null && preferredVoiceStyle.trim().isNotEmpty)
          'preferredVoiceStyle': preferredVoiceStyle.trim(),
        'upscaleQuality': upscaleQuality,
        'enhanceMedia': enhanceMedia,
        'denoiseVoice': denoiseVoice,
        'enhanceBeauty': enhanceBeauty,
        'stabilizeVolume': stabilizeVolume,
        'stabilizeVideo': stabilizeVideo,
        'useStockImages': useStockImages,
        'useBackgroundMusic': useBackgroundMusic,
        'useSoundEffects': useSoundEffects,
        'useVideoEffects': useVideoEffects,
        if (toolOverridesJson != null && toolOverridesJson.isNotEmpty)
          'toolOverridesJson': toolOverridesJson,
        'isDefault': isDefault,
      },
    );
    final raw = (json['template'] ?? json['style']) as Map;
    return VideoAgentEditingStyle.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<VideoAgentEditingStyle> updateStyle({
    required String styleId,
    String? name,
    String? description,
    String? guidelinesPrompt,
    String? colorGuidelines,
    String? renderMode,
    List<UploadedVideoAsset>? referenceAssets,
    List<String>? defaultSkillIds,
    String? linkedCharacterId,
    bool clearLinkedCharacter = false,
    bool? useBrandIdentity,
    String? preferredAspectRatio,
    int? preferredDurationSec,
    bool clearPreferredDuration = false,
    String? preferredVoiceMode,
    String? preferredVoiceId,
    String? preferredVoiceStyle,
    String? upscaleQuality,
    bool? enhanceMedia,
    bool? denoiseVoice,
    bool? enhanceBeauty,
    bool? stabilizeVolume,
    bool? stabilizeVideo,
    bool? useStockImages,
    bool? useBackgroundMusic,
    bool? useSoundEffects,
    bool? useVideoEffects,
    Map<String, dynamic>? toolOverridesJson,
    bool? isDefault,
    String? projectId,
  }) async {
    final json = await _client.patch(
      '$_base/templates/$styleId',
      body: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (name != null) 'name': name.trim(),
        if (description != null) 'description': description.trim(),
        if (guidelinesPrompt != null) 'guidelinesPrompt': guidelinesPrompt.trim(),
        if (colorGuidelines != null) 'colorGuidelines': colorGuidelines.trim(),
        'renderMode': ?renderMode,
        if (referenceAssets != null) 'referenceAssets': referenceAssets.map((a) => a.toJson()).toList(),
        'defaultSkillIds': ?defaultSkillIds,
        if (clearLinkedCharacter)
          'linkedCharacterId': null
        else
          'linkedCharacterId': ?linkedCharacterId,
        'useBrandIdentity': ?useBrandIdentity,
        'preferredAspectRatio': ?preferredAspectRatio,
        if (clearPreferredDuration)
          'preferredDurationSec': null
        else
          'preferredDurationSec': ?preferredDurationSec,
        'preferredVoiceMode': ?preferredVoiceMode,
        'preferredVoiceId': ?preferredVoiceId,
        'preferredVoiceStyle': ?preferredVoiceStyle,
        'upscaleQuality': ?upscaleQuality,
        'enhanceMedia': ?enhanceMedia,
        'denoiseVoice': ?denoiseVoice,
        'enhanceBeauty': ?enhanceBeauty,
        'stabilizeVolume': ?stabilizeVolume,
        'stabilizeVideo': ?stabilizeVideo,
        'useStockImages': ?useStockImages,
        'useBackgroundMusic': ?useBackgroundMusic,
        'useSoundEffects': ?useSoundEffects,
        'useVideoEffects': ?useVideoEffects,
        'toolOverridesJson': ?toolOverridesJson,
        'isDefault': ?isDefault,
      },
    );
    final raw = (json['template'] ?? json['style']) as Map;
    return VideoAgentEditingStyle.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<VideoAgentEditingStyle> setDefaultTemplate(String templateId, {String? projectId}) async {
    final json = await _client.post(
      '$_base/templates/$templateId/set-default',
      body: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
    final raw = (json['template'] ?? json['style']) as Map;
    return VideoAgentEditingStyle.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<void> deleteStyle(String styleId, {String? projectId}) async {
    await _client.delete(
      '$_base/templates/$styleId',
      body: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
  }

  Future<List<Map<String, dynamic>>> listTools() async {
    final json = await _client.get('$_base/tools');
    final raw = (json['tools'] as List?) ?? const [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<VideoRenderJob> reviseJob({
    required String parentJobId,
    required String prompt,
    VideoAgentProvider? provider,
    String? styleId,
    bool clearCustomStyle = false,
    List<String>? skillIds,
    String? speakingCharacterId,
    bool clearSpeakingCharacter = false,
    Map<String, dynamic>? instructions,
    String? projectId,
  }) async {
    final json = await _client.post(
      '$_base/jobs/$parentJobId/revise',
      body: {
        'prompt': prompt.trim(),
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (provider != null) 'provider': provider.apiValue,
        if (clearCustomStyle)
          'styleId': null
        else if (styleId != null && styleId.isNotEmpty)
          'styleId': styleId,
        'skillIds': ?skillIds,
        if (clearSpeakingCharacter)
          'speakingCharacterId': null
        else if (speakingCharacterId != null && speakingCharacterId.isNotEmpty)
          'speakingCharacterId': speakingCharacterId,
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

  Future<List<VideoRenderJob>> listJobs({
    String? projectId,
    int limit = 25,
    bool grouped = false,
  }) async {
    final json = await _client.get(
      '$_base/jobs',
      query: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        'limit': limit,
        if (grouped) 'grouped': 'true',
      },
    );
    final list = (json['jobs'] as List?) ?? const [];
    return list
        .whereType<Map>()
        .map((e) => VideoRenderJob.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<
      ({
        String rootJobId,
        String rootPrompt,
        int versionCount,
        List<VideoRenderVersion> versions,
      })> getJobVersions(
    String jobId, {
    String? projectId,
  }) async {
    final json = await _client.get(
      '$_base/jobs/$jobId/versions',
      query: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
      },
    );
    final raw = (json['versions'] as List?) ?? const [];
    final versions = raw
        .whereType<Map>()
        .map((e) => VideoRenderVersion.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return (
      rootJobId: json['rootJobId']?.toString() ?? jobId,
      rootPrompt: json['rootPrompt']?.toString() ?? '',
      versionCount: (json['versionCount'] as num?)?.toInt() ?? versions.length,
      versions: versions,
    );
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

  Future<void> deleteJob(String jobId, {String? projectId, bool deleteFamily = false}) async {
    final qp = <String, String>{};
    if (projectId != null && projectId.isNotEmpty) qp['projectId'] = projectId;
    if (deleteFamily) qp['family'] = 'true';
    final qs = qp.isEmpty ? '' : '?${Uri(queryParameters: qp).query}';
    await _client.delete(
      '$_base/jobs/$jobId$qs',
      body: {
        if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
        if (deleteFamily) 'family': true,
      },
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
    String? carouselTemplateId,
    List<String> skillIds = const [],
    String voiceMode = 'ai_voice',
    String voiceId = 'auto',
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
        if (carouselTemplateId != null && carouselTemplateId.isNotEmpty) 'carouselTemplateId': carouselTemplateId,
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

  Future<Map<String, dynamic>> retryCalendarAutomation(String automationId) async {
    return _client.post('$_base/calendar-automation/$automationId/retry');
  }
}
