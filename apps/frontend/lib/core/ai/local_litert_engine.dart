import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_edge_ai/flutter_edge_ai.dart' hide CancelToken;
import 'package:flutter_edge_ai/flutter_edge_ai.dart' as edge_ai show CancelToken;
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';
import 'package:path_provider/path_provider.dart';

import '../config/app_config.dart';
import 'device_capability_service.dart';
import 'local_model_catalog.dart';

/// Thrown when native LiteRT-LM storage has no active inference model ready.
class LocalModelNotActiveException implements Exception {
  const LocalModelNotActiveException([
    this.message = 'No local AI model is activated yet. Open Settings → Local AI to install or activate a model.',
  ]);
  final String message;

  @override
  String toString() => message;
}

/// Represents one installed local tier on disk.
class InstalledLocalModel {
  const InstalledLocalModel({
    required this.installationId,
    required this.spec,
    required this.isActive,
    required this.sizeBytes,
  });

  final String installationId;
  final LocalModelSpec spec;
  final bool isActive;
  final int sizeBytes;
}

/// Abstract seam over the native LiteRT-LM runtime so tests can mock it cleanly.
abstract class LocalLlmBackend {
  Future<void> ensureInitialized();
  Future<List<InstalledLocalModel>> listInstalled();
  Future<void> install(
    LocalModelSpec spec, {
    required void Function(int percent) onProgress,
    edge_ai.CancelToken? cancelToken,
  });
  Future<void> activate(String installationId);
  Future<void> uninstall(String installationId);
  Future<void> unloadModel();
  Future<String> generateText({
    required LocalModelSpec spec,
    required String systemPrompt,
    required String userPrompt,
    Map<String, Object?>? jsonSchema,
    double temperature = 0.7,
    int maxOutputTokens = 1400,
  });
}

/// Optional capability for backends that detect pre-staged `.litertlm` bundles
/// copied into app-specific external storage (e.g. via USB / `adb push`).
abstract class PreStagedLocalLlmBackend {
  Future<bool> hasPreStaged(LocalModelSpec spec);
}

/// Production LiteRT-LM backend backed by `flutter_edge_ai` + `flutter_edge_ai_litertlm`.
///
/// Uses a direct byte-resumable HTTP Range downloader (`Dio`) instead of
/// `background_downloader`'s 9-minute WorkManager slice loop (which drops weak-ETag
/// Hugging Face downloads and can exhaust mobile data or crash on Android 14/15).
class FlutterEdgeAiLitertBackend implements LocalLlmBackend, PreStagedLocalLlmBackend {
  FlutterEdgeAiLitertBackend({Dio? http})
      : _dio = http ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(minutes: 5),
              followRedirects: true,
              maxRedirects: 8,
            ));

  final Dio _dio;
  bool _initialized = false;
  Future<void>? _initFuture;
  InferenceModel? _loadedModel;
  String? _loadedModelId;

  // Serialize inference/lifecycle so two concurrent prompts never contend for NPU/GPU memory.
  Future<void> _serial = Future.value();

  Future<T> _runSerial<T>(Future<T> Function() fn) {
    final completer = Completer<T>();
    _serial = _serial.then((_) async {
      try {
        completer.complete(await fn());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  @override
  Future<void> ensureInitialized() {
    if (kIsWeb) {
      throw UnsupportedError('On-device LiteRT-LM models require Android or iOS.');
    }
    if (_initialized) return Future.value();
    return _initFuture ??= FlutterEdgeAi.initialize(
      inferenceEngines: const [LiteRtLmEngine(backendFallback: true)],
    ).then((_) {
      _initialized = true;
    }).catchError((Object e) {
      _initFuture = null;
      throw e;
    });
  }

  @override
  Future<List<InstalledLocalModel>> listInstalled() async {
    if (kIsWeb) return const [];
    await ensureInitialized();
    final infos = await FlutterEdgeAi.listInstallations(
      type: ModelManagementType.inference,
    );
    final out = <InstalledLocalModel>[];
    for (final info in infos) {
      if (info.state == InstallationState.damaged) continue;
      final spec = LocalModelCatalog.matchVariant(
        info.catalogVariant,
        info.displayName,
      ) ??
          LocalModelCatalog.matchVariant(
            null,
            info.files.isNotEmpty ? info.files.first : null,
          );
      if (spec == null) continue;
      out.add(InstalledLocalModel(
        installationId: info.installationId,
        spec: spec,
        isActive: info.isActive,
        sizeBytes: info.sizeBytes ?? spec.sizeBytes,
      ));
    }
    return out;
  }

  List<String> _candidateUrls(LocalModelSpec spec) {
    final mirrorBase = AppConfig.localModelMirrorBaseUrl
        .trim()
        .replaceAll(RegExp(r'/+$'), '');
    final hfUrl =
        'https://huggingface.co/${spec.variant.file.repo}/resolve/${spec.variant.file.revision}/${spec.variant.file.path}';
    return [
      if (mirrorBase.isNotEmpty) '$mirrorBase/${spec.variant.file.installFilename}',
      hfUrl,
    ];
  }

  Future<File?> _preStagedFile(LocalModelSpec spec) async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final extDir = await getExternalStorageDirectory();
      if (extDir == null) return null;
      final candidate = File(
        '${extDir.path}${Platform.pathSeparator}local_models${Platform.pathSeparator}${spec.variant.file.installFilename}',
      );
      if (!await candidate.exists()) return null;
      final expectedSize = spec.variant.file.sizeBytes;
      if (expectedSize > 0 && await candidate.length() != expectedSize) {
        return null;
      }
      return candidate;
    } catch (e) {
      debugPrint('[LocalLitertEngine] pre-staged check skipped: $e');
      return null;
    }
  }

  @override
  Future<bool> hasPreStaged(LocalModelSpec spec) async =>
      (await _preStagedFile(spec)) != null;

  Future<void> _importPreStaged({
    required File sourceFile,
    required File partFile,
    required File finalFile,
    required int expectedSize,
    required void Function(int percent) onProgress,
    edge_ai.CancelToken? cancelToken,
  }) async {
    final totalBytes = expectedSize > 0 ? expectedSize : await sourceFile.length();
    var copied = 0;
    var lastPct = -1;
    IOSink? sink;
    try {
      if (await partFile.exists()) await partFile.delete();
      sink = partFile.openWrite(mode: FileMode.write);
      await for (final chunk in sourceFile.openRead()) {
        cancelToken?.throwIfCancelled();
        sink.add(chunk);
        copied += chunk.length;
        if (totalBytes > 0) {
          final pct = ((copied * 96) ~/ totalBytes).clamp(0, 96);
          if (pct != lastPct) {
            lastPct = pct;
            onProgress(pct);
          }
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (expectedSize > 0 && copied != expectedSize) {
        throw StateError('Pre-staged copy incomplete ($copied / $expectedSize bytes).');
      }
      if (await finalFile.exists()) await finalFile.delete();
      await partFile.rename(finalFile.path);
      // Reclaim duplicate staging storage only after verifying the permanent bundle.
      try {
        if (await finalFile.exists() &&
            (expectedSize <= 0 || await finalFile.length() == expectedSize)) {
          await sourceFile.delete();
        }
      } catch (e) {
        debugPrint('[LocalLitertEngine] staging cleanup skipped: $e');
      }
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<void> install(
    LocalModelSpec spec, {
    required void Function(int percent) onProgress,
    edge_ai.CancelToken? cancelToken,
  }) async {
    await ensureInitialized();
    cancelToken?.throwIfCancelled();

    final supportDir = await getApplicationSupportDirectory();
    final modelsDir = Directory(
      '${supportDir.path}${Platform.pathSeparator}local_models',
    );
    if (!await modelsDir.exists()) {
      await modelsDir.create(recursive: true);
    }

    // Store downloaded weights at a PERMANENT path because `FlutterEdgeAi.installModel().fromFile(...)`
    // registers FileSource IN PLACE and never copies the multi-GB bundle!
    final finalFile = File(
      '${modelsDir.path}${Platform.pathSeparator}${spec.variant.file.installFilename}',
    );
    final legacyFile = File(
      '${modelsDir.path}${Platform.pathSeparator}downloads${Platform.pathSeparator}${spec.variant.file.installFilename}',
    );
    final partFile = File('${finalFile.path}.part');
    final expectedSize = spec.variant.file.sizeBytes;

    // Migrate an intact file from the legacy downloads/ folder if present.
    if (!await finalFile.exists() && await legacyFile.exists()) {
      try {
        await legacyFile.rename(finalFile.path);
      } catch (e) {
        debugPrint('[LocalLitertEngine] Legacy model migration notice: $e');
      }
    }

    // 1. Import from pre-staged USB/sideload file or download into a resumable .part file.
    final alreadyComplete = await finalFile.exists() &&
        (expectedSize <= 0 || await finalFile.length() == expectedSize);

    if (!alreadyComplete) {
      final stagedFile = await _preStagedFile(spec);
      if (stagedFile != null) {
        debugPrint('[LocalLitertEngine] Importing pre-staged bundle from ${stagedFile.path}');
        await _importPreStaged(
          sourceFile: stagedFile,
          partFile: partFile,
          finalFile: finalFile,
          expectedSize: expectedSize,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
      } else {
        await _downloadWithRangeResume(
          urls: _candidateUrls(spec),
          partFile: partFile,
          finalFile: finalFile,
          expectedSize: expectedSize,
          onProgress: (pct) => onProgress(pct.clamp(0, 96)),
          cancelToken: cancelToken,
        );
      }
    } else {
      onProgress(96);
    }

    cancelToken?.throwIfCancelled();

    // 2. Register and verify the local artifact with LiteRT-LM V2 storage (in-place FileSource).
    onProgress(97);
    final builder = FlutterEdgeAi.installModel(
      modelType: spec.variant.modelType,
      fileType: spec.variant.fileType,
    )
        .fromFile(finalFile.path)
        .withProgress((p) {
          final mapped = 97 + ((p.clamp(0, 100) * 3) ~/ 100);
          onProgress(mapped.clamp(97, 100));
        });
    if (cancelToken != null) {
      builder.withCancelToken(cancelToken);
    }
    await builder.install();

    // Ensure the newly installed model is explicitly activated in LiteRT-LM V2 storage.
    try {
      final installed = await listInstalled();
      final match = installed.where((m) => m.spec.id == spec.id).firstOrNull ?? installed.firstOrNull;
      if (match != null && !match.isActive) {
        await FlutterEdgeAi.activateModel(match.installationId);
      }
    } catch (e) {
      debugPrint('[LocalLitertEngine] Post-install activation notice: $e');
    }

    // CRITICAL: Do NOT delete `finalFile`! FlutterEdgeAi FileSource reads `finalFile.path` in place.
    // Clean up only stale `.part` temp files if left behind.
    try {
      if (await partFile.exists()) {
        await partFile.delete();
      }
    } catch (_) {}

    onProgress(100);
  }

  Future<void> _downloadWithRangeResume({
    required List<String> urls,
    required File partFile,
    required File finalFile,
    required int expectedSize,
    required void Function(int percent) onProgress,
    edge_ai.CancelToken? cancelToken,
  }) async {
    Object? lastError;

    for (final url in urls) {
      cancelToken?.throwIfCancelled();

      // Allow up to 3 transparent resume attempts per mirror on transient network blips.
      for (var attempt = 0; attempt < 3; attempt++) {
        cancelToken?.throwIfCancelled();
        final dioCancel = CancelToken();
        StreamSubscription<void>? cancelPoll;
        if (cancelToken != null) {
          cancelPoll = Stream<void>.periodic(const Duration(milliseconds: 250)).listen((_) {
            if (cancelToken.isCancelled && !dioCancel.isCancelled) {
              dioCancel.cancel('Cancelled by user');
            }
          });
        }

        RandomAccessFile? raf;
        try {
          var existingBytes = await partFile.exists() ? await partFile.length() : 0;
          if (expectedSize > 0 && existingBytes > expectedSize) {
            await partFile.delete();
            existingBytes = 0;
          }

          if (expectedSize > 0 && existingBytes == expectedSize) {
            await partFile.rename(finalFile.path);
            return;
          }

          final headers = <String, dynamic>{
            if (existingBytes > 0) 'Range': 'bytes=$existingBytes-',
          };

          final response = await _dio.get<ResponseBody>(
            url,
            cancelToken: dioCancel,
            options: Options(
              responseType: ResponseType.stream,
              headers: headers,
              validateStatus: (s) => s != null && (s == 200 || s == 206 || s == 416),
            ),
          );

          final statusCode = response.statusCode ?? 0;
          if (statusCode == 416 && expectedSize > 0 && existingBytes >= expectedSize) {
            await partFile.rename(finalFile.path);
            return;
          }

          // If server ignored Range and returned 200 OK, start clean from byte 0.
          final isResume = statusCode == 206 && existingBytes > 0;
          var downloaded = isResume ? existingBytes : 0;

          final contentLength = int.tryParse(response.headers.value('content-length') ?? '') ?? 0;
          final totalBytes = expectedSize > 0
              ? expectedSize
              : (isResume ? existingBytes + contentLength : contentLength);

          raf = await partFile.open(mode: isResume ? FileMode.append : FileMode.write);
          var lastReportedPct = totalBytes > 0 ? ((downloaded * 100) ~/ totalBytes).clamp(0, 99) : 0;
          onProgress(lastReportedPct);

          final stream = response.data?.stream;
          if (stream == null) {
            throw StateError('Empty response stream from model host');
          }

          await for (final chunk in stream) {
            cancelToken?.throwIfCancelled();
            await raf.writeFrom(chunk);
            downloaded += chunk.length;
            if (totalBytes > 0) {
              final pct = ((downloaded * 100) ~/ totalBytes).clamp(0, 99);
              if (pct != lastReportedPct) {
                lastReportedPct = pct;
                onProgress(pct);
              }
            }
          }
          await raf.close();
          raf = null;

          if (expectedSize > 0 && downloaded < expectedSize) {
            lastError = StateError(
              'Download interrupted at ${(downloaded / (1024 * 1024)).toStringAsFixed(0)} MB / ${(expectedSize / (1024 * 1024)).toStringAsFixed(0)} MB.',
            );
            continue;
          }

          if (await finalFile.exists()) {
            await finalFile.delete();
          }
          await partFile.rename(finalFile.path);
          return;
        } on DioException catch (e) {
          if (CancelToken.isCancel(e) || cancelToken?.isCancelled == true) {
            cancelToken?.throwIfCancelled();
            rethrow;
          }
          final status = e.response?.statusCode;
          debugPrint('[LocalLitertEngine] Download error from $url (HTTP $status): ${e.message}');
          lastError = e;
          if (status == 404 || status == 403 || status == 401) break;
          await Future<void>.delayed(Duration(seconds: 2 * (attempt + 1)));
        } on DownloadCancelledException {
          rethrow;
        } catch (e) {
          debugPrint('[LocalLitertEngine] Unexpected download error from $url: $e');
          lastError = e;
          await Future<void>.delayed(Duration(seconds: 2 * (attempt + 1)));
        } finally {
          await cancelPoll?.cancel();
          try {
            await raf?.close();
          } catch (_) {}
        }
      }
    }

    throw lastError ?? StateError('Failed to download ${finalFile.path}');
  }

  @override
  Future<void> activate(String installationId) async {
    await unloadModel();
    await ensureInitialized();
    await FlutterEdgeAi.activateModel(installationId);
  }

  @override
  Future<void> uninstall(String installationId) async {
    await unloadModel();
    await ensureInitialized();
    // Lookup matching spec filenames before uninstalling so we reclaim the in-place FileSource weights.
    final filenamesToRemove = <String>[];
    try {
      final infos = await FlutterEdgeAi.listInstallations(type: ModelManagementType.inference);
      for (final info in infos) {
        if (info.installationId == installationId) {
          final spec = LocalModelCatalog.matchVariant(info.catalogVariant, info.displayName) ??
              LocalModelCatalog.matchVariant(null, info.files.isNotEmpty ? info.files.first : null);
          if (spec != null) filenamesToRemove.add(spec.variant.file.installFilename);
        }
      }
    } catch (_) {}

    await FlutterEdgeAi.uninstallModel(installationId);

    // Remove in-place permanent file and any stale downloads copy to reclaim multi-GB disk space.
    try {
      final supportDir = await getApplicationSupportDirectory();
      for (final fname in filenamesToRemove) {
        for (final rel in [
          'local_models${Platform.pathSeparator}$fname',
          'local_models${Platform.pathSeparator}$fname.part',
          'local_models${Platform.pathSeparator}downloads${Platform.pathSeparator}$fname',
        ]) {
          final f = File('${supportDir.path}${Platform.pathSeparator}$rel');
          if (await f.exists()) await f.delete();
        }
      }
    } catch (_) {}
  }

  @override
  Future<void> unloadModel() async {
    final model = _loadedModel;
    _loadedModel = null;
    _loadedModelId = null;
    if (model != null && !model.isClosed) {
      try {
        await model.close();
      } catch (_) {}
    }
  }

  Future<InferenceModel> _obtainModel(LocalModelSpec spec) async {
    final cached = _loadedModel;
    if (cached != null && !cached.isClosed && _loadedModelId == spec.id) {
      return cached;
    }
    await unloadModel();

    // Ensure the requested tier (or any installed tier) is explicitly marked active in FlutterEdgeAi
    // before invoking getActiveModel(), avoiding "Bad state: No active inference model set".
    final installed = await listInstalled();
    if (installed.isEmpty) {
      throw const LocalModelNotActiveException();
    }
    final target = installed.where((m) => m.spec.id == spec.id).firstOrNull ??
        installed.where((m) => m.isActive).firstOrNull ??
        installed.first;
    if (!target.isActive) {
      await FlutterEdgeAi.activateModel(target.installationId);
    }

    Future<InferenceModel> openActive(PreferredBackend backend) => FlutterEdgeAi.getActiveModel(
          defaults: target.spec.variant.runtimeDefaults,
          maxTokens: 4096,
          preferredBackend: backend,
          supportImage: false,
          supportAudio: false,
          maxConcurrentSessions: 1,
        );

    try {
      // Try GPU first; automatically fall back to CPU on chipsets without working Vulkan/OpenCL delegation.
      InferenceModel model;
      try {
        model = await openActive(PreferredBackend.gpu);
      } catch (gpuErr) {
        final gpuMsg = '$gpuErr';
        if (gpuMsg.contains('No active inference model') || gpuMsg.contains('installModel')) {
          rethrow;
        }
        debugPrint('[LocalLitertEngine] GPU init failed, falling back to CPU: $gpuErr');
        model = await openActive(PreferredBackend.cpu);
      }
      _loadedModel = model;
      _loadedModelId = target.spec.id;
      return model;
    } catch (e) {
      final msg = '$e';
      if (msg.contains('No active inference model') || msg.contains('installModel')) {
        // Retry once after explicitly re-activating the installation ID
        try {
          await FlutterEdgeAi.activateModel(target.installationId);
          final model = await openActive(PreferredBackend.cpu);
          _loadedModel = model;
          _loadedModelId = target.spec.id;
          return model;
        } catch (_) {
          throw const LocalModelNotActiveException();
        }
      }
      rethrow;
    }
  }

  @override
  Future<String> generateText({
    required LocalModelSpec spec,
    required String systemPrompt,
    required String userPrompt,
    Map<String, Object?>? jsonSchema,
    double temperature = 0.7,
    int maxOutputTokens = 1400,
  }) {
    return _runSerial(() async {
      await ensureInitialized();
      final model = await _obtainModel(spec);
      ResponseFormat? format;
      if (jsonSchema != null) {
        final candidate = ResponseFormat.jsonSchema(jsonSchema, name: 'response');
        if (model.refusalFor(candidate) == null) {
          format = candidate;
        }
      }
      final session = await model.openSession(
        systemInstruction: systemPrompt,
        temperature: temperature,
        maxOutputTokens: maxOutputTokens,
        enableThinking: false,
        responseFormat: format,
      );
      try {
        await session.addQueryChunk(Message.text(text: userPrompt, isUser: true));
        final out = await session.getResponse();
        return out.trim();
      } finally {
        await session.close();
      }
    });
  }
}

/// Helper to pick the best installed tier given device eligibility.
LocalModelTier? pickPreferredInstalledTier(
  List<InstalledLocalModel> installed, {
  LocalModelTier? preferred,
}) {
  if (installed.isEmpty) return null;
  if (preferred != null && installed.any((m) => m.spec.tier == preferred)) {
    return preferred;
  }
  final active = installed.where((m) => m.isActive).firstOrNull;
  if (active != null) return active.spec.tier;
  return installed.first.spec.tier;
}
