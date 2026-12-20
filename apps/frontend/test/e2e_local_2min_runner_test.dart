import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/ai/ai_inference_router.dart';
import 'package:social_studio_mobile/core/ai/ai_settings_repository.dart';
import 'package:social_studio_mobile/core/ai/cloud_byok_client.dart';
import 'package:social_studio_mobile/core/ai/device_capability_service.dart';
import 'package:social_studio_mobile/core/ai/local_litert_engine.dart';
import 'package:social_studio_mobile/core/ai/local_model_catalog.dart';
import 'package:social_studio_mobile/core/ai/local_model_manager.dart';
import 'package:social_studio_mobile/core/ai/local_script_generator.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/features/director/ai_2d_director_service.dart';

class _HttpLiteRtBackend implements LocalLlmBackend {
  InstalledLocalModel? _installed;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<void> activate(String installationId) async {}

  @override
  Future<void> install(
    LocalModelSpec spec, {
    required void Function(int percent) onProgress,
    dynamic cancelToken,
  }) async {
    _installed = InstalledLocalModel(
      installationId: spec.id,
      spec: spec,
      isActive: true,
      sizeBytes: spec.sizeBytes,
    );
    onProgress(100);
  }

  @override
  Future<List<InstalledLocalModel>> listInstalled() async =>
      _installed != null ? [_installed!] : const [];

  @override
  Future<void> uninstall(String installationId) async => _installed = null;

  @override
  Future<void> unloadModel() async {}

  @override
  Future<String> generateText({
    required LocalModelSpec spec,
    required String systemPrompt,
    required String userPrompt,
    Map<String, Object?>? jsonSchema,
    double temperature = 0.7,
    int maxOutputTokens = 1400,
  }) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final payload = utf8.encode(jsonEncode({
        'systemPrompt': systemPrompt,
        'userPrompt': userPrompt,
        'jsonSchema': jsonSchema,
        'temperature': temperature,
        'maxOutputTokens': maxOutputTokens,
      }));
      final req = await client.postUrl(Uri.parse('http://127.0.0.1:18445/generate'));
      req.headers.contentType = ContentType.json;
      req.contentLength = payload.length;
      req.add(payload);
      await req.flush();
      final resp = await req.close().timeout(const Duration(minutes: 6));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) {
        throw StateError('LiteRTBridge HTTP ${resp.statusCode}: $body');
      }
      final parsed = jsonDecode(body) as Map<String, dynamic>;
      return parsed['text'] as String;
    } finally {
      client.close(force: true);
    }
  }
}

void main() {
  final runDemo = Platform.environment['RUN_GEMMA4_2MIN_DEMO'] == '1';
  if (!runDemo) {
    test('Gemma 4 2-minute live harness (set RUN_GEMMA4_2MIN_DEMO=1 to invoke)', () {}, skip: true);
    return;
  }

  setUpAll(() {
    HttpOverrides.global = null;
  });

  const outDir = 'build/app-2min-demo';

  Future<AiInferenceRouter> buildRouter() async {
    final store = InMemoryKeyValueStore();
    final backend = _HttpLiteRtBackend();
    final mgr = LocalModelManager(
      capabilityService: DeviceCapabilityService(
        fetcher: () async => const DeviceCapabilities(
          platform: 'android',
          totalRamBytes: 16 * 1024 * 1024 * 1024,
          availRamBytes: 10 * 1024 * 1024 * 1024,
          freeDiskBytes: 32 * 1024 * 1024 * 1024,
          totalDiskBytes: 128 * 1024 * 1024 * 1024,
          lowMemory: false,
          abis: ['arm64-v8a'],
          deviceModel: '16GB Flagship',
        ),
      ),
      backend: backend,
      store: store,
    );
    await backend.install(LocalModelCatalog.fastCreator, onProgress: (_) {});
    await mgr.downloadAndActivate(LocalModelTier.fastCreator);
    return AiInferenceRouter(
      settings: AiSettingsRepository(store),
      byokClient: CloudByokClient(),
      localModels: mgr,
    );
  }

  test('Stage 1: App LocalScriptGenerator generates real 2-minute script using Gemma 4 E2B', timeout: const Timeout(Duration(minutes: 6)), () async {
    final stage = Platform.environment['DEMO_STAGE'] ?? 'script';
    if (stage != 'script') return;

    Directory(outDir).createSync(recursive: true);
    final router = await buildRouter();
    final gen = LocalScriptGenerator(router);

    const topic = 'Why 1% Daily Systems Beat Motivation: The Compounding Math of Creative Habits';
    final out = await gen.generateTopicScript(
      topic: topic,
      durationSec: 120,
      platforms: const ['youtube', 'instagram'],
      format: 'reel',
      mood: 'insightful',
    );

    final piece = out.job.piece!;
    final brief = jsonDecode(piece.videoScriptOrHooks) as Map<String, dynamic>;
    final prod = (brief['productionScript'] as Map).cast<String, dynamic>();
    final scenes = ((prod['scenes'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final lines = [
      for (final s in scenes)
        if ((s['spokenLine']?.toString().trim().isNotEmpty ?? false)) s['spokenLine'].toString().trim(),
    ];
    final wordCount = lines.join(' ').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;

    File('$outDir/script.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'topic': topic,
        'engineLabel': out.engineLabel,
        'headline': piece.headline,
        'hook': brief['spokenHook'],
        'onScreenHook': brief['onScreenHook'],
        'hookScore': brief['hookScore'],
        'estimatedDurationSec': prod['totalSeconds'],
        'wordCount': wordCount,
        'lines': lines,
        'scenes': scenes,
        'caption': piece.adCopyFull,
        'cta': piece.callToAction,
        'hashtags': piece.hashtags,
      }),
    );

    stderr.writeln('[AppStage1] Engine=${out.engineLabel} | scenes=${scenes.length} | words=$wordCount | estSec=${prod['totalSeconds']}');
    expect(wordCount, greaterThanOrEqualTo(180));
  });

  test('Stage 3: App Ai2dDirectorService builds synchronized 2-minute MobileEditIr using Gemma 4 E2B', timeout: const Timeout(Duration(minutes: 6)), () async {
    final stage = Platform.environment['DEMO_STAGE'] ?? 'script';
    if (stage != 'director') return;

    final scriptJson = jsonDecode(File('$outDir/script.json').readAsStringSync()) as Map<String, dynamic>;
    final segRaw = jsonDecode(File('$outDir/voice_segments.json').readAsStringSync()) as Map<String, dynamic>;
    final segments = [
      for (final s in (segRaw['segments'] as List).cast<Map<String, dynamic>>())
        (
          text: s['text'].toString(),
          startMs: (s['startMs'] as num).toInt(),
          endMs: (s['endMs'] as num).toInt(),
        ),
    ];
    final totalAudioMs = (segRaw['durationMs'] as num).toInt();
    final voiceWavPath = segRaw['wavPath'].toString();

    final router = await buildRouter();
    final director = Ai2dDirectorService(router);
    final draft = await director.createFromPromptOnly(
      prompt: scriptJson['topic'].toString(),
      templateId: 'warm_cream_editorial',
      aspect: '9:16',
      targetDurationSec: (totalAudioMs / 1000).round(),
      scriptLines: [for (final l in (scriptJson['lines'] as List)) l.toString()],
      transcriptSegments: segments,
      voiceAssetPathOverride: voiceWavPath,
      titleOverride: scriptJson['headline']?.toString(),
      hookOverride: scriptJson['hook']?.toString(),
    );

    File('$outDir/mobile_edit_ir.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(draft.ir.toJson()),
    );
    File('$outDir/studio_draft.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'id': draft.id,
        'title': draft.title,
        'hook': draft.hook,
        'script': draft.script,
        'durationMs': draft.ir.durationMs,
        'scenes2dCount': draft.ir.scenes2d.length,
        'captionsCount': draft.ir.captions.length,
        'sfxCount': draft.ir.audio.sfx.length,
        'sceneSummary': [
          for (final s in draft.ir.scenes2d)
            {'id': s.id, 'role': s.role, 'startMs': s.startMs, 'endMs': s.endMs},
        ],
      }),
    );
    stderr.writeln('[AppStage3] Draft=${draft.title} | dur=${draft.ir.durationMs}ms | scenes=${draft.ir.scenes2d.length} | captions=${draft.ir.captions.length}');
    expect(draft.ir.scenes2d.length, greaterThanOrEqualTo(12));
  });
}
