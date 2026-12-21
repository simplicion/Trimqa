import 'dart:io';

import 'package:flutter_edge_ai/flutter_edge_ai.dart' as edge_ai show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/ai/ai_inference_router.dart';
import 'package:social_studio_mobile/core/ai/ai_settings_repository.dart';
import 'package:social_studio_mobile/core/ai/cloud_byok_client.dart';
import 'package:social_studio_mobile/core/ai/device_capability_service.dart';
import 'package:social_studio_mobile/core/ai/local_litert_engine.dart';
import 'package:social_studio_mobile/core/ai/local_model_catalog.dart';
import 'package:social_studio_mobile/core/ai/local_model_manager.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/data/models/engagement_rule.dart';

class _SlowHydratingBackend implements LocalLlmBackend {
  bool installed = true;
  bool active = true;
  int generateCalls = 0;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<List<InstalledLocalModel>> listInstalled() async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (!installed) return const [];
    return [
      InstalledLocalModel(
        installationId: 'inst_e2b',
        spec: LocalModelCatalog.fastCreator,
        isActive: active,
        sizeBytes: LocalModelCatalog.fastCreator.sizeBytes,
      ),
    ];
  }

  @override
  Future<void> install(
    LocalModelSpec spec, {
    required void Function(int percent) onProgress,
    edge_ai.CancelToken? cancelToken,
  }) async {
    installed = true;
    active = true;
    onProgress(100);
  }

  @override
  Future<void> activate(String installationId) async => active = true;

  @override
  Future<void> uninstall(String installationId) async {
    installed = false;
    active = false;
  }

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
    generateCalls++;
    return '{"ideas":[{"title":"Local Idea","hook":"Hook","caption":"Body","platform":"instagram"}]}';
  }
}

void main() {
  test('ensureReady waits for in-flight cold-start refresh and routes locally (never hits server)', () async {
    final store = InMemoryKeyValueStore();
    final backend = _SlowHydratingBackend();
    final settings = AiSettingsRepository(store);
    final mgr = LocalModelManager(
      capabilityService: DeviceCapabilityService(
        fetcher: () async => const DeviceCapabilities(
          platform: 'android',
          totalRamBytes: 12 * 1024 * 1024 * 1024,
          availRamBytes: 8 * 1024 * 1024 * 1024,
          freeDiskBytes: 24 * 1024 * 1024 * 1024,
          totalDiskBytes: 128 * 1024 * 1024 * 1024,
          lowMemory: false,
          abis: ['arm64-v8a'],
          deviceModel: 'Test Phone',
        ),
      ),
      backend: backend,
      store: store,
    );
    final router = AiInferenceRouter(
      settings: settings,
      byokClient: CloudByokClient(),
      localModels: mgr,
    );

    // Fire unawaited cold-start refresh just like providers.dart does.
    final refreshFut = mgr.refresh();
    await settings.ensureLoaded();
    await mgr.ensureReady();
    expect(mgr.state.hasUsableLocalModel, isTrue);
    expect(router.shouldUseDirectLocalOrByok, isTrue);
    await refreshFut;

    var serverCalled = false;
    final res = await router.complete(
      systemPrompt: 'sys',
      userPrompt: 'usr',
      expectJson: true,
      studioServerCall: () async {
        serverCalled = true;
        throw StateError('The built-in template engine is disabled on this server.');
      },
    );
    expect(serverCalled, isFalse);
    expect(res.source, AiExecutionSource.localGemma4);
    expect(backend.generateCalls, 1);
  });

  test('FlutterEdgeAiLitertBackend keeps in-place FileSource weights after install()', () {
    final src = File('lib/core/ai/local_litert_engine.dart').readAsStringSync();
    expect(src.contains('if (await finalFile.exists()) {\n        await finalFile.delete();'), isFalse);
    expect(src.contains('Do NOT delete `finalFile`! FlutterEdgeAi FileSource reads `finalFile.path` in place'), isTrue);
    expect(src.contains('PreferredBackend.cpu'), isTrue);
  });

  test('EngagementRule parses targetPostTitle, replies, follow-verified count & activity logs', () {
    final rule = EngagementRule.fromJson({
      'id': 'r1',
      'companyId': 'c1',
      'name': 'IG Funnel',
      'triggerType': 'comment_any',
      'actionDmTemplate': '',
      'targetPostTitle': 'How to Scale Reels',
      'statsTriggeredCount': 4,
      'statsDmsSentCount': 3,
      'statsCommentsLiked': 4,
      'totalCommentReplies': 3,
      'totalFollowVerified': 2,
      'logs': [
        {
          'id': 'l1',
          'recipientHandle': 'snapyio',
          'status': 'success',
          'followStatus': 'verified',
          'commentLiked': true,
          'publicReplySent': 'Sent you the guide!',
          'dmSent': 'Here is your link',
          'createdAt': '2026-12-21T10:00:00.000Z',
        },
      ],
    });
    expect(rule.targetPostTitle, 'How to Scale Reels');
    expect(rule.totalCommentReplies, 3);
    expect(rule.totalFollowVerified, 2);
    expect(rule.totalDmsSent, 3);
    expect(rule.totalLiked, 4);
    expect(rule.logs.length, 1);
    expect(rule.logs.first.recipientHandle, 'snapyio');
    expect(rule.logs.first.commentLiked, isTrue);
    expect(rule.logs.first.followStatus, 'verified');
  });

  test('LocalModelManager detects pre-staged USB bundle and clears flag after import', () async {
    final store = InMemoryKeyValueStore();
    final backend = _PreStagedFakeBackend();
    final mgr = LocalModelManager(
      capabilityService: DeviceCapabilityService(
        fetcher: () async => const DeviceCapabilities(
          platform: 'android',
          totalRamBytes: 8 * 1024 * 1024 * 1024,
          availRamBytes: 5 * 1024 * 1024 * 1024,
          freeDiskBytes: 26 * 1024 * 1024 * 1024,
          totalDiskBytes: 128 * 1024 * 1024 * 1024,
          lowMemory: false,
          abis: ['arm64-v8a'],
          deviceModel: 'OnePlus CPH2467',
        ),
      ),
      backend: backend,
      store: store,
    );

    await mgr.refresh();
    expect(mgr.state.isTierPreStaged(LocalModelTier.fastCreator), isTrue);
    expect(mgr.state.hasUsableLocalModel, isFalse);

    await mgr.downloadAndActivate(LocalModelTier.fastCreator);
    expect(mgr.state.installState, LocalModelInstallState.ready);
    expect(mgr.state.hasUsableLocalModel, isTrue);
    expect(mgr.state.isTierPreStaged(LocalModelTier.fastCreator), isFalse);
  });
}

class _PreStagedFakeBackend extends _SlowHydratingBackend
    implements PreStagedLocalLlmBackend {
  _PreStagedFakeBackend() {
    installed = false;
    active = false;
  }

  @override
  Future<bool> hasPreStaged(LocalModelSpec spec) async =>
      !installed && spec.tier == LocalModelTier.fastCreator;
}
