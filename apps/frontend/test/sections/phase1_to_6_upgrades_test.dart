import 'package:flutter/material.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart' as edge_ai;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/ai/device_capability_service.dart';
import 'package:social_studio_mobile/core/ai/local_litert_engine.dart';
import 'package:social_studio_mobile/core/ai/local_model_catalog.dart';
import 'package:social_studio_mobile/core/ai/local_model_manager.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/widgets/ai_brand_icon.dart';
import 'package:social_studio_mobile/core/widgets/platform_brand_icon.dart';
import 'package:social_studio_mobile/features/library/save_to_folder_sheet.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/manager/manager_copilot_sheet.dart';
import 'package:social_studio_mobile/features/studio/studio_session_screen.dart';
import 'package:social_studio_mobile/features/trend_lab/draft_post_sheet.dart';
import 'package:social_studio_mobile/features/trend_lab/trend_lab_sheet.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

class _FakeCapService extends DeviceCapabilityService {
  @override
  Future<DeviceEligibilityReport> evaluate() async => const DeviceEligibilityReport(
        capabilities: DeviceCapabilities(
          platform: 'android',
          totalRamBytes: 8 * 1024 * 1024 * 1024,
          availRamBytes: 4 * 1024 * 1024 * 1024,
          freeDiskBytes: 12 * 1024 * 1024 * 1024,
          totalDiskBytes: 64 * 1024 * 1024 * 1024,
          lowMemory: false,
          abis: ['arm64-v8a'],
          deviceModel: 'Pixel',
        ),
        tier1: TierEligibility(tier: LocalModelTier.fastCreator, eligible: true, recommended: true, reason: null),
        tier2: TierEligibility(tier: LocalModelTier.proDirector, eligible: true, recommended: false, reason: null),
      );
}

class _FakeLocalBackend implements LocalLlmBackend {
  bool activated = false;

  @override
  Future<void> activate(String installationId) async {
    activated = true;
  }

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String> generateText({
    required LocalModelSpec spec,
    required String systemPrompt,
    required String userPrompt,
    Map<String, Object?>? jsonSchema,
    double temperature = 0.7,
    int maxOutputTokens = 1400,
  }) async {
    if (!activated) {
      throw const LocalModelNotActiveException();
    }
    return 'local response';
  }

  @override
  Future<void> install(
    LocalModelSpec spec, {
    required void Function(int percent) onProgress,
    edge_ai.CancelToken? cancelToken,
  }) async {
    onProgress(100);
  }

  @override
  Future<List<InstalledLocalModel>> listInstalled() async => [
        InstalledLocalModel(
          installationId: 'inst_e2b',
          spec: LocalModelCatalog.byTier(LocalModelTier.fastCreator),
          isActive: activated,
          sizeBytes: 1000,
        ),
      ];

  @override
  Future<void> uninstall(String installationId) async {}

  @override
  Future<void> unloadModel() async {}
}

void main() {
  test('Phase 2: LocalModelManager auto-activates inactive installed model on refresh', () async {
    final backend = _FakeLocalBackend();
    final mgr = LocalModelManager(
      capabilityService: _FakeCapService(),
      backend: backend,
      store: InMemoryKeyValueStore(),
    );

    expect(backend.activated, isFalse);
    await mgr.refresh();
    expect(backend.activated, isTrue);
    expect(mgr.state.hasUsableLocalModel, isTrue);
    final out = await mgr.generate(systemPrompt: 'sys', userPrompt: 'hi');
    expect(out, 'local response');
  });

  test('Phase 4: VaultFoldersNotifier enforces max 15 characters for folder names', () {
    expect(VaultFoldersNotifier.normalizeFolderName('VeryLongFolderName12345'), 'VeryLongFolderN');
    expect(VaultFoldersNotifier.normalizeFolderName('  Short  '), 'Short');
    expect(VaultFoldersNotifier.normalizeFolderName('   '), 'Folder');
  });

  appTest('Phase 1 & 3: Manager AI uses unified AiBrandIcon and global header omits Analytics button', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b);

    // Analytics removed from global header; 180 Manager AI uses unified AiBrandIcon
    expect(find.byTooltip('Analytics'), findsNothing);
    expect(find.byType(AiBrandIcon), findsWidgets);
    expect(find.byIcon(Icons.psychology_rounded), findsNothing);

    await tester.tap(find.byTooltip('180 Manager AI'));
    await settle(tester);
    expect(find.byType(ManagerCopilotSheet), findsOneWidget);
    expect(find.byIcon(Icons.psychology_rounded), findsNothing);
  });

  appTest('V3 Phase 2: Auto Keeper sheet shows unified title and all platforms supported badge', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b, location: '/projects/p1/auto_clipper');

    expect(find.text('Auto Keeper'), findsWidgets);
    expect(find.text('All platforms supported'), findsOneWidget);
    expect(find.textContaining('Convert long videos into viral'), findsNothing);
  });

  appTest('Phase 3: Inbox Reply All opens chat selection with Select All & Conversation shows AI toggle beside input', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/inbox/conversations', {
        'success': true,
        'conversations': [
          {
            'id': 'c1',
            'platform': 'instagram',
            'participantName': 'Jamie Doe',
            'participantHandle': 'jamiedoe',
            'lastMessageSnippet': 'Pricing details?',
            'isRead': false,
            'aiAgentActive': false,
            'isHumanTakeover': false,
            'lastMessageAt': '2026-12-20T00:00:00Z',
          },
        ],
      })
      ..json('GET', '$sm/inbox/conversations/c1', {
        'success': true,
        'conversation': {
          'id': 'c1',
          'platform': 'instagram',
          'participantName': 'Jamie Doe',
          'participantHandle': 'jamiedoe',
          'isRead': false,
          'aiAgentActive': false,
          'isHumanTakeover': false,
          'lastMessageAt': '2026-12-20T00:00:00Z',
          'messages': [
            {'id': 'm1', 'senderType': 'participant', 'content': 'Pricing details?', 'createdAt': '2026-12-20T00:00:00Z'},
          ],
        },
      });

    await pumpApp(tester, b, location: '/inbox');
    await tester.tap(find.text('Reply All'));
    await settle(tester);

    expect(find.text('Select Chats for AI Reply'), findsOneWidget);
    expect(find.text('Jamie Doe'), findsWidgets);
    expect(find.text('Auto-Reply (1)'), findsOneWidget);

    // Navigate directly to conversation screen and check clean unboxed AI toggle in AppBar & reply field
    await pumpApp(tester, b, location: '/inbox/c1');
    expect(find.byTooltip('Enable AI for this chat'), findsOneWidget);
    expect(find.text('Take over'), findsNothing);
    expect(find.widgetWithText(TextField, 'Reply'), findsOneWidget);
  });

  appTest('Phase 4: StudioSessionScreen empty state removes Record with teleprompter', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: testLocalAiOverrides(),
        child: const MaterialApp(
          home: StudioSessionScreen(autoPickGallery: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Choose a video or photo to edit'), findsOneWidget);
    expect(find.text('Open Gallery'), findsOneWidget);
    expect(find.text('Record with teleprompter'), findsNothing);
  });

  appTest('Phase 6: Trend Lab Draft from Idea opens bottom sheets with Platform Picker, 1-10m slider & Check Hook Before/After', (tester) async {
    final b = seededBackend()
      ..json('POST', '$sm/platform-team/:platform/hooks/score', {
        'success': true,
        'data': {
          'spoken': true,
          'ranked': [
            {'hook': 'Weak opener', 'totalScore': 45, 'grade': 'WEAK', 'recommendations': ['Add specifics']},
          ],
        },
      })
      ..json('POST', '$sm/platform-team/:platform/hooks/improve', {
        'success': true,
        'data': {
          'before': {'hook': 'Weak opener', 'totalScore': 45},
          'after': {'hook': '3 shortcuts cutting video edits in half', 'totalScore': 88},
          'delta': 43,
          'whatChanged': ['Added concrete number and benefit'],
        },
      });

    await pumpApp(tester, b);
    await tester.tap(find.text('Trend Lab'));
    await settle(tester);
    expect(find.byType(TrendLabSheet), findsOneWidget);

    // 1. Draft from Idea -> Choice Bottom Sheet -> Draft a Post -> Platform Picker + Duration 1-10m
    await tester.tap(find.text('Draft from Idea'));
    await settle(tester);
    expect(find.text('Draft a Post'), findsOneWidget);
    expect(find.text('Repurpose Long Content'), findsOneWidget);

    await tester.tap(find.text('Draft a Post'));
    await settle(tester);
    expect(find.byType(DraftPostSheet), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);

    await tester.tap(find.text('Change'));
    await settle(tester);
    expect(find.text('All Platforms'), findsOneWidget);
    await tester.tap(find.text('All Platforms'));
    await settle(tester);
    await tester.tap(find.text('Apply (4)'));
    await settle(tester);

    // Close DraftPostSheet
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await settle(tester);

    // 2. Check My Content -> Bottom Sheet -> Score & Improve Hook Before/After
    await tester.tap(find.text('Trend Lab'));
    await settle(tester);
    await tester.tap(find.text('Check My Content'));
    await settle(tester);
    expect(find.text('Score your hook'), findsOneWidget);
    await tester.tap(find.text('Score your hook'));
    await settle(tester);

    await tester.enterText(find.byType(TextField).first, 'Weak opener');
    await tester.tap(find.text('Score Hook'));
    await settle(tester);
    expect(find.textContaining('45/100'), findsWidgets);

    await tester.tap(find.text('Improve'));
    await settle(tester);
    expect(find.text('Before & After'), findsOneWidget);
    expect(find.text('3 shortcuts cutting video edits in half'), findsOneWidget);

    // Scroll down inside the Hook Scorer sheet -> Centralized SaveToFolderSheet opens
    await tester.drag(find.byType(ListView).last, const Offset(0, -400));
    await settle(tester);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.byType(SaveToFolderSheet), findsOneWidget);
  });

  appTest('DraftPostSheet uses clean 1m-10m video slider (no duplicate chip boxes) and Text Post sliders', (tester) async {
    await pumpApp(tester, seededBackend());
    await tester.tap(find.text('Trend Lab'));
    await settle(tester);
    await tester.tap(find.text('Draft from Idea'));
    await settle(tester);
    await tester.tap(find.text('Draft a Post'));
    await settle(tester);

    expect(find.text('10m'), findsNothing);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('1 min'), findsOneWidget);

    await tester.tap(find.text('Text Post'));
    await settle(tester);
    expect(find.text('Max Characters'), findsOneWidget);
    expect(find.text('Max Paragraphs'), findsOneWidget);
    expect(find.text('Max Lines'), findsOneWidget);
  });

  appTest('StudioSessionScreen compact header fits at 320dp width with zero overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: testLocalAiOverrides(),
        child: const MaterialApp(
          home: StudioSessionScreen(autoPickGallery: false),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.undo_rounded), findsOneWidget);
    expect(find.byIcon(Icons.redo_rounded), findsOneWidget);
    expect(find.text('Export'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  appTest('V2 Phase 3: Home hides Workspace header/pulse card & shows Milestones + Leads box', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/projects/:id/milestones', {
        'success': true,
        'milestones': [
          {
            'id': 'ms1',
            'title': '30 Videos in 30 Days',
            'targetCount': 30,
            'currentCount': 6,
            'unit': 'videos',
            'cadence': '1 video per day',
            'isCompleted': false,
          },
        ],
      })
      ..json('GET', '$sm/engagement/leads', {
        'success': true,
        'leads': [
          {
            'id': 'l1',
            'conversationId': 'conv1',
            'platform': 'instagram',
            'name': 'Rohan',
            'handle': 'rohan_dev',
            'profileUrl': 'https://instagram.com/rohan_dev',
            'phone': '9876543210',
            'need': 'Editing workflow',
            'leadStage': 'qualified',
          },
        ],
      });

    await pumpApp(tester, b);
    expect(find.text('Workspace'), findsNothing);
    expect(find.text('30 Videos in 30 Days'), findsOneWidget);
    expect(find.text('Leads Captured'), findsOneWidget);

    await tapVisible(tester, find.text('Leads Captured'));
    await settle(tester);
    expect(find.text('rohan_dev'), findsNothing); // formatted with @
    expect(find.text('@rohan_dev'), findsOneWidget);
    expect(find.text('9876543210'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    expect(find.byTooltip('Open Profile'), findsOneWidget);
  });

  appTest('V3 Phase 5: Analytics page is completely deleted & Home shows elongated platform cards', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b, location: '/home');

    expect(find.text('Analytics'), findsNothing);
    expect(find.text('Facebook'), findsOneWidget);
    expect(find.text('Instagram'), findsOneWidget);
    expect(find.text('LinkedIn'), findsOneWidget);
    expect(find.text('YouTube'), findsOneWidget);
  });

  appTest('V3 Phase 3: Composer is single-screen and Next opens Schedule & Auto-DM Bottom Sheet', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b, location: '/posts/new?projectId=p1');

    expect(find.byType(PlatformBrandIcon), findsNWidgets(4));
    expect(find.text('1. Content'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Caption *'), 'Test post launch');
    await tapVisible(tester, find.text('Instagram'));
    if (find.text('Save Instagram Settings').evaluate().isNotEmpty) {
      await tapVisible(tester, find.text('Save Instagram Settings'));
    }

    await tapVisible(tester, find.text('Next'));
    await settle(tester);
    expect(find.text('Finalize & Schedule'), findsOneWidget);
    expect(find.text('Enable Auto-DM & Comment'), findsOneWidget);
    expect(find.textContaining('Visibility'), findsNothing);
  });

  appTest('V2 Phase 5: Inbox Auto-DM sheet shows master toggle & platform checkboxes; Engagement omits Quick Templates', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/inbox/ai-settings', {
        'success': true,
        'accounts': [
          {'id': 'a1', 'platform': 'instagram', 'accountName': 'Acme IG', 'username': 'acme_ig', 'aiInboxMode': 'qualify', 'dmSupported': true},
        ],
      })
      ..json('GET', '$sm/engagement/stats', {
        'success': true,
        'stats': {'totalRules': 2, 'totalAutomations': 2, 'totalDmsSent': 14, 'totalLiked': 8, 'totalLeadsGenerated': 3},
      })
      ..json('GET', '$sm/engagement/rules', {'success': true, 'rules': []});

    await pumpApp(tester, b, location: '/inbox');
    await tester.tap(find.text('Auto-DM'));
    await settle(tester);
    expect(find.text('Enable Auto-DM'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsWidgets);

    await pumpApp(tester, b, location: '/projects/p1/engagement');
    expect(find.text('Automations'), findsOneWidget);
    expect(find.text('Leads'), findsOneWidget);
    expect(find.text('Network metrics'), findsNothing);

    await tester.tap(find.text('New Automation'));
    await settle(tester);
    expect(find.text('QUICK TEMPLATES'), findsNothing);
    expect(find.text('Enable AI Multi-Turn Agent'), findsNothing);
    expect(find.text('Required Follow'), findsOneWidget);
  });
}
