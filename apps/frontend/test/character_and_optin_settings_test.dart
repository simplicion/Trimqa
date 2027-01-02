import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/offline/outbox.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/features/video_agent/data/video_agent_api.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';
import 'package:social_studio_mobile/features/video_agent/providers/video_agent_providers.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/character_studio_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/create_2d_video_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/skills_picker_sheet.dart';

class _MemKv implements KeyValueStore {
  final Map<String, String> _m = {};
  @override
  Future<void> delete(String key) async => _m.remove(key);
  @override
  Future<String?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String value) async => _m[key] = value;
  Future<void> deleteAll() async => _m.clear();
}

class _CapturingCharacterApi extends VideoAgentApi {
  _CapturingCharacterApi()
      : super(ApiClient(
          baseUrl: 'https://api.test.local',
          tokens: TokenStore(_MemKv()),
        ));

  Map<String, dynamic>? lastInstructions;
  String? lastSpeakingCharacterId;
  String? lastGeneratedPrompt;
  String? lastSavedCharacterCode;
  String? lastSavedByProvider;
  bool previewPolled = false;

  @override
  Future<VideoAgentAccountsSnapshot> fetchAccounts({String? projectId}) async =>
      VideoAgentAccountsSnapshot(
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
        accounts: const [
          VideoAgentAccount(
            provider: VideoAgentProvider.antigravity,
            connected: true,
            status: 'CONNECTED',
            isDefault: true,
          ),
        ],
      );

  @override
  Future<CharacterGenerationSession> startCharacterPreviewSession({
    required String descriptionPrompt,
    String? projectId,
    String? existingCharacterId,
    VideoAgentProvider? preferredProvider,
  }) async {
    lastGeneratedPrompt = descriptionPrompt;
    return CharacterGenerationSession(
      id: 'csess_1',
      projectId: projectId ?? 'proj_1',
      provider: (preferredProvider ?? VideoAgentProvider.antigravity).apiValue,
      providerLabel: 'Google Antigravity',
      existingCharacterId: existingCharacterId,
      descriptionPrompt: descriptionPrompt,
      status: 'running',
      progressMessage: 'Building character code & preview with Google Antigravity...',
    );
  }

  @override
  Future<CharacterGenerationSession> getCharacterPreviewSession(
    String sessionId, {
    String? projectId,
  }) async {
    previewPolled = true;
    return CharacterGenerationSession(
      id: sessionId,
      projectId: projectId ?? 'proj_1',
      provider: 'ANTIGRAVITY',
      providerLabel: 'Google Antigravity',
      descriptionPrompt: lastGeneratedPrompt ?? 'Cyberpunk founder',
      status: 'ready',
      progressMessage: 'Generated with Google Antigravity',
      suggestedName: 'Nova Founder',
      visualSpecJson: const {'hairStyle': 'bob', 'outfitColor': '#1D4ED8'},
      characterCode: 'export const CustomCharacter = () => null;',
      previewImageKey: 'video-agent-characters/u1/proj_1/prev.png',
      previewImageUrl: null,
    );
  }

  @override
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
    lastSavedCharacterCode = characterCode;
    lastSavedByProvider = generatedByProvider;
    return VideoAgentCharacter(
      id: 'char_saved_1',
      projectId: projectId ?? 'proj_1',
      name: name,
      descriptionPrompt: descriptionPrompt,
      visualSpecJson: visualSpecJson ?? const {},
      characterCode: characterCode,
      generatedByProvider: generatedByProvider,
      previewImageKey: previewImageKey,
      previewImageUrl: previewImageUrl,
    );
  }

  final List<VideoAgentEditingStyle> savedStyles = [];

  @override
  Future<List<VideoAgentEditingStyle>> listStyles({
    String? projectId,
    String? search,
    bool includeOfficial = true,
  }) async =>
      List.of(savedStyles);

  @override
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
    final created = VideoAgentEditingStyle(
      id: 'custom_tpl_${savedStyles.length + 1}',
      name: name,
      description: description,
      guidelinesPrompt: guidelinesPrompt,
      colorGuidelines: colorGuidelines,
      renderMode: renderMode,
      referenceAssets: referenceAssets,
      defaultSkillIds: defaultSkillIds,
      linkedCharacterId: linkedCharacterId,
      useBrandIdentity: useBrandIdentity,
      preferredAspectRatio: preferredAspectRatio,
      preferredDurationSec: preferredDurationSec,
      preferredVoiceMode: preferredVoiceMode,
      preferredVoiceId: preferredVoiceId,
      preferredVoiceStyle: preferredVoiceStyle,
      upscaleQuality: upscaleQuality,
      enhanceMedia: enhanceMedia,
      denoiseVoice: denoiseVoice,
      enhanceBeauty: enhanceBeauty,
      stabilizeVolume: stabilizeVolume,
      stabilizeVideo: stabilizeVideo,
      useStockImages: useStockImages,
      useBackgroundMusic: useBackgroundMusic,
      useSoundEffects: useSoundEffects,
      useVideoEffects: useVideoEffects,
      toolOverridesJson: toolOverridesJson ?? const {},
      isDefault: isDefault,
    );
    savedStyles.add(created);
    return created;
  }

  @override
  Future<VideoSkillsCatalog> listSkills({String? projectId, String? search, String? category}) async =>
      const VideoSkillsCatalog(
        categories: [
          VideoSkillCategory(id: '2d_animation', label: '2D Animation'),
        ],
        skills: [
          VideoAgentSkill(
            id: 'builtin:2d-animation',
            slug: '2d-animation',
            name: '2D Animation Master Workflow',
            category: '2d_animation',
            source: 'core_base',
            isBase: false,
            isCustom: false,
            description: '2D motion graphics pipeline',
            instructionsMd: '# 2D',
            tags: ['2d'],
          ),
        ],
      );

  @override
  Future<List<VideoAgentCharacter>> listCharacters({String? projectId, String? search}) async => const [
        VideoAgentCharacter(
          id: 'char_tech_anil',
          projectId: 'proj_1',
          name: 'Tech Creator',
          descriptionPrompt: 'Chibi creator with black spiky hair, beard, hoodie and headphones',
          characterCode: 'export const CustomCharacter = () => null;',
          generatedByProvider: 'ANTIGRAVITY',
          visualSpecJson: {
            'hairStyle': 'spiky',
            'outfitColor': '#1E3A5F',
            'headphones': true,
            'beard': 'short_beard',
          },
        ),
      ];

  @override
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
    lastInstructions = instructions;
    lastSpeakingCharacterId = instructions?['speakingCharacterId']?.toString();
    return VideoRenderJob(
      id: 'job_char_opt_1',
      projectId: projectId,
      provider: provider ?? VideoAgentProvider.antigravity,
      prompt: prompt,
      status: 'QUEUED',
      progressPercent: 10,
    );
  }
}

void main() {
  final snapshot = VideoAgentAccountsSnapshot(
    hasConnectedAgent: true,
    defaultProvider: VideoAgentProvider.antigravity,
    accounts: const [
      VideoAgentAccount(
        provider: VideoAgentProvider.antigravity,
        connected: true,
        status: 'CONNECTED',
        isDefault: true,
      ),
    ],
  );

  testWidgets('Custom Template Editor opt-in chips start UNCHECKED and Speaking Character applies in Script mode only', (tester) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final fakeApi = _CapturingCharacterApi();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          videoAgentApiProvider.overrideWithValue(fakeApi),
          activeVideoAgentProjectIdProvider.overrideWithValue('proj_1'),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => Create2dVideoSheet.show(
                    ctx,
                    snapshot: snapshot,
                    projectId: 'proj_1',
                    initialInputMode: Create2dInputMode.script,
                  ),
                  child: const Text('Open AI Studio'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open AI Studio'));
    await tester.pumpAndSettle();

    // Open Templates -> + Custom Template Editor
    final tplBtn = find.byKey(const Key('videoAgent.templatesButton'));
    await tester.ensureVisible(tplBtn);
    await tester.tap(tplBtn);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('templates.newCustomBtn')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('templateEditor.nameField')), 'Tech Presenter Pro');
    await tester.enterText(
      find.byKey(const Key('templateEditor.guidelinesField')),
      'Crisp explainer cards and synchronized kinetic captions.',
    );

    // Link saved character 'Tech Creator' inside Custom Template Editor
    final charRow = find.text('Character');
    await tester.ensureVisible(charRow);
    await tester.tap(charRow);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Tech Creator'));
    await tester.tap(find.text('Tech Creator'));
    await tester.pumpAndSettle();

    // All 4 AI Stock Media & Effects chips MUST start unselected (false)
    FilterChip chipOf(String label) => tester.widget<FilterChip>(find.widgetWithText(FilterChip, label));
    await tester.ensureVisible(find.widgetWithText(FilterChip, 'Stock Images'));
    expect(chipOf('Stock Images').selected, isFalse);
    expect(chipOf('Background Music').selected, isFalse);
    expect(chipOf('Sound Effects').selected, isFalse);
    expect(chipOf('Video FX / Punches').selected, isFalse);

    // Select Stock Images + Sound Effects and Save template
    await tester.tap(find.widgetWithText(FilterChip, 'Stock Images'));
    await tester.tap(find.widgetWithText(FilterChip, 'Sound Effects'));
    await tester.pumpAndSettle();
    expect(chipOf('Stock Images').selected, isTrue);
    expect(chipOf('Sound Effects').selected, isTrue);

    final saveBtn = find.byKey(const Key('templateEditor.saveBtn'));
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    // Select the created template from Templates list to apply it to AI Studio
    await tester.tap(find.byKey(const Key('templates.card.custom_tpl_1')));
    await tester.pumpAndSettle();

    // Verify Script mode preserves linked character + opt-in media flags on submission
    await tester.enterText(
      find.byKey(const Key('videoAgent.promptField')),
      'Explain 30+ AI social agents in split screen with animated presenter.',
    );
    await tester.ensureVisible(find.text('Create Video'));
    await tester.tap(find.text('Create Video'));
    await tester.pumpAndSettle();

    expect(fakeApi.lastInstructions?['useStockImages'], isTrue);
    expect(fakeApi.lastInstructions?['useBackgroundMusic'], isFalse);
    expect(fakeApi.lastInstructions?['useSoundEffects'], isTrue);
    expect(fakeApi.lastInstructions?['useVideoEffects'], isFalse);
    expect(fakeApi.lastSpeakingCharacterId, 'char_tech_anil');
  });

  testWidgets('SkillsPickerSheet shows Speaking Character selector ONLY when enabled (Script/Voice) and hides it otherwise',
      (tester) async {
    final fakeApi = _CapturingCharacterApi();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          videoAgentApiProvider.overrideWithValue(fakeApi),
          activeVideoAgentProjectIdProvider.overrideWithValue('proj_1'),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SkillsPickerSheet(
              initialSelectedIds: {'builtin:2d-animation'},
              enableCharacterSelection: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('skillsPicker.characterSelector')), findsOneWidget);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          videoAgentApiProvider.overrideWithValue(fakeApi),
          activeVideoAgentProjectIdProvider.overrideWithValue('proj_1'),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SkillsPickerSheet(
              initialSelectedIds: {'builtin:2d-animation'},
              enableCharacterSelection: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('skillsPicker.characterSelector')), findsNothing);
  });

  test('ApiClient ignores background/wake socket aborts and Outbox.onAppResumed clears stale offline state', () async {
    final reachabilityEvents = <bool>[];
    final client = ApiClient(
      baseUrl: 'https://api.test.local',
      tokens: TokenStore(_MemKv()),
      onReachability: reachabilityEvents.add,
      adapter: _ConnErrorAdapter(),
    );

    // 1) Simulate app locked/backgrounded while an HTTP socket is aborted by Android
    client.setAppForeground(false);
    await expectLater(client.get('/api/v1/projects', auth: false), throwsException);
    expect(reachabilityEvents.contains(false), isFalse);

    // 2) Simulate app unlocked -> within 3-second radio wake window, transient connection error must NOT flash offline
    client.setAppForeground(true);
    await expectLater(client.get('/api/v1/projects', auth: false), throwsException);
    expect(reachabilityEvents.contains(false), isFalse);

    // 3) Outbox clears stale offline flag synchronously on resume when OS reports active network
    Outbox.platformNetworkConnectedOverride = () async => true;
    addTearDown(() => Outbox.platformNetworkConnectedOverride = null);
    final outbox = Outbox(
      api: client,
      storage: MemoryOutboxStorage(),
      currentUserId: () => 'u1',
    );
    outbox.online = false;
    outbox.state = SyncState.offline;
    await outbox.onAppResumed();
    expect(outbox.online, isTrue);
    expect(outbox.state, SyncState.idle);
  });

  testWidgets('CharacterStudioSheet removes preset chips and routes generation via CLI agent + saves code', (tester) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final fakeApi = _CapturingCharacterApi();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          videoAgentApiProvider.overrideWithValue(fakeApi),
          activeVideoAgentProjectIdProvider.overrideWithValue('proj_1'),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: CharacterStudioSheet(selectionEnabled: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Preset chips MUST be gone
    expect(find.text('Tech Creator Chibi'), findsNothing);
    expect(find.text('Studio Founder'), findsNothing);
    expect(find.text('Friendly Educator'), findsNothing);
    expect(find.byType(ActionChip), findsNothing);

    // Connected CLI engine indicator is displayed
    expect(find.text('Google Antigravity'), findsOneWidget);

    // Enter description & tap Generate Character
    await tester.enterText(
      find.byKey(const Key('characterStudio.descField')),
      'Female cyberpunk founder with silver hair, dark blue jacket, glowing visor, energetic smile',
    );
    await tester.tap(find.byKey(const Key('characterStudio.previewBtn')));
    await tester.pump(const Duration(milliseconds: 1400));
    await tester.pumpAndSettle();

    expect(fakeApi.lastGeneratedPrompt, contains('cyberpunk founder'));
    expect(fakeApi.previewPolled, isTrue);
    expect(find.text('Built by Google Antigravity · TSX code ready'), findsOneWidget);

    // Name prefilled by CLI & user saves character with its generated TSX code
    final nameField = tester.widget<TextField>(find.byKey(const Key('characterStudio.nameField')));
    expect(nameField.controller?.text, 'Nova Founder');
    await tester.tap(find.byKey(const Key('characterStudio.saveBtn')));
    await tester.pumpAndSettle();

    expect(fakeApi.lastSavedCharacterCode, contains('CustomCharacter'));
    expect(fakeApi.lastSavedByProvider, 'ANTIGRAVITY');
  });
}

class _ConnErrorAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    throw DioException.connectionError(
      requestOptions: options,
      reason: 'Software caused connection abort',
    );
  }
}
