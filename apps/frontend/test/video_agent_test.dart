import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:go_router/go_router.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/native_engine/media_engine_service.dart';
import 'package:social_studio_mobile/core/services/active_tasks_service.dart';
import 'package:social_studio_mobile/core/services/push_notifications.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/core/widgets/common.dart';
import 'package:social_studio_mobile/data/models/content_calendar.dart';
import 'package:social_studio_mobile/features/posts/post_composer_screen.dart';
import 'package:social_studio_mobile/features/projects/project_provider.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';
import 'package:social_studio_mobile/features/video_agent/providers/video_agent_providers.dart';
import 'package:social_studio_mobile/features/video_agent/data/video_agent_api.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/agent_connect_flow_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/agent_provider_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/calendar_ai_automation_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/cli_agents_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/create_2d_video_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/editing_style_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/render_jobs_section.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/revise_video_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/skills_picker_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/video_agent_settings_screen.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/video_job_actions.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/video_render_player_screen.dart';

class _FakeVideoAgentApi implements VideoAgentApi {
  @override
  Future<VideoRenderJob> createJob({
    required String prompt,
    VideoAgentProvider? provider = VideoAgentProvider.claudeCode,
    String? projectId,
    String? calendarPieceId,
    String? styleId,
    List<String>? skillIds = const [],
    List<UploadedVideoAsset>? sourceAssets = const [],
    Map<String, dynamic>? instructions = const {},
  }) async {
    return VideoRenderJob(
      id: 'srv_job_1',
      projectId: projectId,
      provider: provider ?? VideoAgentProvider.claudeCode,
      prompt: prompt,
      status: 'QUEUED',
      progressPercent: 10,
      progressMessage: 'Queued on server',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('VideoAgentModels', () {
    test('parses provider aliases accurately', () {
      expect(VideoAgentProvider.fromApi('CLAUDE_CODE'), VideoAgentProvider.claudeCode);
      expect(VideoAgentProvider.fromApi('claude'), VideoAgentProvider.claudeCode);
      expect(VideoAgentProvider.fromApi('ANTIGRAVITY'), VideoAgentProvider.antigravity);
      expect(VideoAgentProvider.fromApi('agy'), VideoAgentProvider.antigravity);
      expect(VideoAgentProvider.fromApi('DEVIN'), VideoAgentProvider.devin);
      expect(VideoAgentProvider.fromApi('devin_cli'), VideoAgentProvider.devin);
      expect(VideoAgentProvider.fromApi('cognition'), VideoAgentProvider.devin);
    });

    test('parses VideoSkillsCatalog with base, built-in, and private custom skills', () {
      final catalog = VideoSkillsCatalog.fromJson({
        'categories': [
          {'id': 'base', 'label': 'Base Building Blocks'},
          {'id': 'custom', 'label': 'My Custom Skills'},
        ],
        'skills': [
          {
            'id': 'builtin:base-beat-sheet',
            'slug': 'base-beat-sheet',
            'name': 'Beat Sheet & Storyboard',
            'category': 'base',
            'source': 'core_base',
            'isBase': true,
            'isCustom': false,
            'description': 'Structure prompts into timed beats',
            'instructionsMd': '# Beat Sheet',
            'tags': ['base'],
          },
          {
            'id': 'custom_uuid_1',
            'slug': 'brand-hooks',
            'name': 'Brand Kinetic Hooks',
            'category': 'custom',
            'source': 'user_custom',
            'isBase': false,
            'isCustom': true,
            'description': 'Private brand hook recipe',
            'instructionsMd': '# Custom Hook',
            'tags': ['brand'],
          },
        ],
      });

      expect(catalog.skills.length, 2);
      expect(catalog.skills.first.isBase, isTrue);
      expect(catalog.skills.last.isCustom, isTrue);
      expect(catalog.categories.length, 2);
    });

    test('routes FCM push notification payloads for 2D renders', () {
      expect(
        PushNotificationService.locationFor({
          'type': 'video_render_completed',
          'jobId': 'job_123',
        }),
        '/video-agent/job_123',
      );
      expect(
        PushNotificationService.locationFor({
          'type': 'video_render_failed',
          'jobId': 'job_999',
        }),
        '/video-agent/job_999',
      );
    });
  });

  group('VideoAgent Widgets', () {
    testWidgets('AgentProviderSheet opens app-style Configure CLI Agents without search, showing Free logo-only box, 4-col OAuth apps, and Custom button', (tester) async {
      final snap = VideoAgentAccountsSnapshot(
        accounts: [
          VideoAgentAccount(provider: VideoAgentProvider.kiloCode, connected: true, status: 'CONNECTED', authMode: 'free_tier', isDefault: true),
          VideoAgentAccount(provider: VideoAgentProvider.opencode, connected: true, status: 'CONNECTED', authMode: 'free_tier', isDefault: false),
          for (final p in VideoAgentProvider.values.where((p) => !p.isDefaultFreePool))
            VideoAgentAccount(provider: p, connected: false, status: 'DISCONNECTED', isDefault: false),
        ],
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.kiloCode,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentAccountsProvider.overrideWith((ref) async => snap),
          ],
          child: const MaterialApp(
            home: Scaffold(body: AgentProviderSheet()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Configure CLI Agents'), findsOneWidget);
      expect(find.byKey(const Key('cliAgents.searchInput')), findsNothing);
      expect(find.byKey(const Key('cliAgents.freeBox')), findsNothing);
      expect(find.byKey(const Key('cliAgents.skipBtn')), findsNothing);

      // Unified 4-col grid sorts connected engines (Kilo, OpenCode) first, then direct apps + Custom app icon
      expect(find.byKey(const Key('cliAgents.appsGrid')), findsOneWidget);
      expect(find.byKey(const Key('cliAgents.item.ANTIGRAVITY')), findsOneWidget);
      expect(find.byKey(const Key('cliAgents.item.CLAUDE_CODE')), findsOneWidget);
      expect(find.byKey(const Key('cliAgents.item.DEVIN')), findsOneWidget);
      expect(find.byKey(const Key('cliAgents.item.CODEX_CLI')), findsOneWidget);
      expect(find.byKey(const Key('cliAgents.item.GITHUB_COPILOT')), findsOneWidget);
      expect(find.byKey(const Key('cliAgents.item.KILO_CODE')), findsOneWidget);
      expect(find.byKey(const Key('cliAgents.item.OPENCODE')), findsOneWidget);
      expect(find.byKey(const Key('cliAgents.customBtn')), findsOneWidget);
      expect(find.byKey(const Key('cliAgents.item.KIRO_CLI')), findsNothing);
      expect(find.byKey(const Key('cliAgents.item.GEMINI_CLI')), findsNothing);
      expect(find.byKey(const Key('cliAgents.item.MISTRAL_VIBE')), findsNothing);

      // Connected/default Kilo Code sorts before disconnected Antigravity; Custom sits at the end
      final kiloLeft = tester.getTopLeft(find.byKey(const Key('cliAgents.item.KILO_CODE')));
      final antiLeft = tester.getTopLeft(find.byKey(const Key('cliAgents.item.ANTIGRAVITY')));
      final customBottom = tester.getTopLeft(find.byKey(const Key('cliAgents.customBtn')));
      expect(kiloLeft.dx, lessThan(antiLeft.dx));
      expect(customBottom.dy, greaterThan(kiloLeft.dy));
    });

    testWidgets('Brand Identity checkbox moved inside Custom Template Editor and template propagates useBrandIdentity=false to AI Studio',
        (tester) async {
      final fakeApi = _CapturingVideoAgentApi();
      final snap = VideoAgentAccountsSnapshot(
        accounts: [
          VideoAgentAccount(provider: VideoAgentProvider.kiloCode, connected: true, status: 'CONNECTED', authMode: 'free_tier', isDefault: true),
        ],
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.kiloCode,
      );
      const noBrandTemplate = VideoAgentEditingStyle(
        id: 'tpl_no_brand',
        name: 'Pure Visual Template',
        guidelinesPrompt: 'Dark obsidian neon glow',
        useBrandIdentity: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(fakeApi),
            videoAgentAccountsProvider.overrideWith((ref) async => snap),
            videoAgentSkillsProvider.overrideWith((ref) async => const VideoSkillsCatalog(categories: [], skills: [])),
            videoAgentStylesProvider.overrideWith((ref) async => const [noBrandTemplate]),
            activeVideoAgentProjectIdProvider.overrideWithValue('proj_brand_test'),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => Create2dVideoSheet.show(ctx, snapshot: snap, projectId: 'proj_brand_test'),
                    child: const Text('Open Sheet'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();

      // Main AI Studio sheet no longer clutters with top-level Brand Identity checkbox
      expect(find.byKey(const Key('videoAgent.brandIdentityCheckbox')), findsNothing);

      // Selecting template in Templates sheet shows Brand Identity inside Custom Template Editor
      final tplBtn = find.byKey(const Key('videoAgent.templatesButton'));
      await tester.ensureVisible(tplBtn);
      await tester.tap(tplBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('templates.newCustomBtn')));
      await tester.pumpAndSettle();
      final cbFinder = find.byKey(const Key('templateEditor.brandIdentityCheckbox'));
      await tester.ensureVisible(cbFinder);
      expect(tester.widget<CheckboxListTile>(cbFinder).value, isTrue);
      Navigator.of(tester.element(cbFinder)).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('templates.card.tpl_no_brand')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('videoAgent.promptField')), 'Explain dark obsidian neon glow with English voice');
      final createBtn = find.text('Create Video');
      await tester.ensureVisible(createBtn);
      await tester.pumpAndSettle();
      await tester.tap(createBtn);
      await tester.pumpAndSettle();

      expect(fakeApi.lastInstructions?['useBrandIdentity'], isFalse);
    });

    testWidgets('Direct OAuth CLIs (Codex, Antigravity, Claude, Devin, Copilot) omit API key/email fields and show device code ABOVE Open Device Sign-In button',
        (tester) async {
      final fakeApi = _CapturingVideoAgentApi();
      for (final p in [
        VideoAgentProvider.codexCli,
        VideoAgentProvider.githubCopilot,
        VideoAgentProvider.claudeCode,
        VideoAgentProvider.antigravity,
        VideoAgentProvider.devin,
      ]) {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [videoAgentApiProvider.overrideWithValue(fakeApi)],
            child: MaterialApp(
              home: Scaffold(body: AgentConnectFlowSheet(provider: p)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('API Key'), findsNothing);
        expect(find.text('Account Email or Label (optional)'), findsNothing);
        expect(find.byKey(const Key('agentConnect.openSignInBtn')), findsOneWidget);
      }

      // Verify Codex device code box renders directly ABOVE the button once started
      await tester.pumpWidget(
        ProviderScope(
          overrides: [videoAgentApiProvider.overrideWithValue(fakeApi)],
          child: const MaterialApp(
            home: Scaffold(body: AgentConnectFlowSheet(provider: VideoAgentProvider.codexCli)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('agentConnect.openSignInBtn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final codeFinder = find.byKey(const Key('agentConnect.deviceCodeCard'));
      final btnFinder = find.byKey(const Key('agentConnect.openSignInBtn'));
      expect(codeFinder, findsOneWidget);
      expect(btnFinder, findsOneWidget);
      expect(tester.getTopLeft(codeFinder).dy, lessThan(tester.getTopLeft(btnFinder).dy));
    });

    testWidgets('SkillsPickerSheet searches, filters categories, and selects checkboxes', (tester) async {
      final mockCatalog = VideoSkillsCatalog(
        categories: const [
          VideoSkillCategory(id: 'base', label: 'Base Building Blocks'),
          VideoSkillCategory(id: 'reel_engine', label: 'Reel Engine'),
          VideoSkillCategory(id: 'custom', label: 'My Custom Skills'),
        ],
        skills: const [
          VideoAgentSkill(
            id: 'builtin:base-beat-sheet',
            slug: 'base-beat-sheet',
            name: 'Beat Sheet & Storyboard',
            category: 'base',
            source: 'core_base',
            isBase: true,
            isCustom: false,
            description: 'Timed beats',
            instructionsMd: '# Base',
            tags: ['base'],
          ),
          VideoAgentSkill(
            id: 'builtin:reel-kinetic-captions',
            slug: 'reel-kinetic-captions',
            name: 'Kinetic ASS Captions',
            category: 'reel_engine',
            source: 'rahul_vidat',
            isBase: false,
            isCustom: false,
            description: 'Word-by-word captions',
            instructionsMd: '# Captions',
            tags: ['captions'],
          ),
          VideoAgentSkill(
            id: 'custom_1',
            slug: 'my-secret-sauce',
            name: 'My Private Brand Style',
            category: 'custom',
            source: 'user_custom',
            isBase: false,
            isCustom: true,
            description: 'Private skill',
            instructionsMd: '# Secret',
            tags: ['brand'],
          ),
        ],
      );

      Set<String>? result;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentSkillsProvider.overrideWith((ref) async => mockCatalog),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      result = await SkillsPickerSheet.show(ctx, initialSelectedIds: {});
                    },
                    child: const Text('Open Skills'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Skills'));
      await tester.pumpAndSettle();

      expect(find.text('Beat Sheet & Storyboard'), findsOneWidget);
      expect(find.text('Kinetic ASS Captions'), findsOneWidget);
      expect(find.text('My Private Brand Style'), findsOneWidget);
      expect(find.text('PRIVATE'), findsOneWidget);

      // Search filters list
      await tester.enterText(find.byType(TextField), 'captions');
      await tester.pumpAndSettle();
      expect(find.text('Kinetic ASS Captions'), findsOneWidget);
      expect(find.text('My Private Brand Style'), findsNothing);

      // Select checkbox and apply
      await tester.tap(find.text('Kinetic ASS Captions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply Skills (1 extra + 6 base)'));
      await tester.pumpAndSettle();

      expect(result, equals({'builtin:reel-kinetic-captions'}));
    });

    test('parses quota exhaustion countdown, usage metrics, and resumable job state', () {
      final futureReset = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 20));
      final snap = VideoAgentAccountsSnapshot.fromJson({
        'hasConnectedAgent': true,
        'defaultProvider': 'ANTIGRAVITY',
        'usageSummary': {
          'jobsTotal': 4,
          'jobsCompleted': 3,
          'jobsFailed': 1,
          'jobsQuotaPaused': 1,
          'renderDurationSec': 84,
          'computeDurationSec': 310,
        },
        'accounts': [
          {
            'provider': 'ANTIGRAVITY',
            'connected': true,
            'status': 'CONNECTED',
            'isDefault': true,
            'quotaExhausted': true,
            'quotaResetAt': futureReset.toIso8601String(),
            'usage': {
              'jobsTotal': 4,
              'jobsCompleted': 3,
              'jobsQuotaPaused': 1,
              'renderDurationSec': 84,
              'computeDurationSec': 310,
            },
          },
        ],
      });

      final agy = snap.accountFor(VideoAgentProvider.antigravity);
      expect(agy.isQuotaActivelyExhausted, isTrue);
      expect(agy.quotaResetLabel, isNotNull);
      expect(snap.usageSummary.jobsCompleted, 3);

      final pausedJob = VideoRenderJob.fromJson({
        'id': 'job-paused-1',
        'provider': 'ANTIGRAVITY',
        'prompt': 'Edit clip',
        'status': 'FAILED',
        'progressPercent': 60,
        'errorCode': 'AGENT_QUOTA_REACHED',
        'hasSourceBundle': true,
      });
      expect(pausedJob.isQuotaExhausted, isTrue);
      expect(pausedJob.canContinue, isTrue);
      expect(pausedJob.hasSourceBundle, isTrue);
    });

    testWidgets('VideoAgentSettingsScreen shows AI 2D Studio usage stats without duplicate Claude/encryption clutter', (tester) async {
      final futureReset = DateTime.now().toUtc().add(const Duration(hours: 4));
      final mockSnapshot = VideoAgentAccountsSnapshot(
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
        usageSummary: const VideoAgentUsageStats(
          jobsTotal: 5,
          jobsCompleted: 4,
          jobsQuotaPaused: 1,
          renderDurationSec: 120,
          computeDurationSec: 420,
        ),
        accounts: [
          VideoAgentAccount(
            provider: VideoAgentProvider.antigravity,
            connected: true,
            status: 'CONNECTED',
            isDefault: true,
            accountLabel: 'Google Antigravity',
            quotaExhausted: true,
            quotaResetAt: futureReset,
            usage: const VideoAgentUsageStats(
              jobsTotal: 5,
              jobsCompleted: 4,
              jobsQuotaPaused: 1,
              renderDurationSec: 120,
              computeDurationSec: 420,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentAccountsProvider.overrideWith((ref) async => mockSnapshot),
            videoRenderJobsProvider.overrideWith((ref) async => const <VideoRenderJob>[]),
          ],
          child: const MaterialApp(
            home: VideoAgentSettingsScreen(focusProvider: VideoAgentProvider.antigravity),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('AI Studio'), findsOneWidget);
      expect(find.byKey(const Key('videoAgentSettings.summaryCard')), findsOneWidget);
      expect(find.textContaining('AI Credits'), findsOneWidget);
      expect(find.text('Videos'), findsOneWidget);
      expect(find.text('Runs'), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
      expect(find.text('Editing Style'), findsNothing);
      expect(find.byKey(const Key('videoAgentSettings.searchInput')), findsOneWidget);
      expect(find.byKey(const Key('videoAgentSettings.dateFilterBtn')), findsOneWidget);
      expect(find.textContaining('AES-256-GCM'), findsNothing);
      expect(find.textContaining('Current Provider'), findsNothing);
      expect(find.textContaining('Unavailable'), findsNothing);
      expect(find.text('Claude Code'), findsNothing);
      expect(find.byIcon(Icons.refresh_rounded), findsNothing);
      expect(find.byKey(const Key('videoAgentSettings.moreMenu')), findsOneWidget);

      // Opening header 3-dot sheet surfaces Disconnect without Reconnect / Switch Account
      await tester.tap(find.byKey(const Key('videoAgentSettings.moreMenu')));
      await tester.pumpAndSettle();
      expect(find.text('Disconnect Google Antigravity'), findsOneWidget);
      expect(find.text('Reconnect / Switch Account'), findsNothing);
    });

    test('parses VideoAgentEditingStyle with MP4 references and learned memory', () {
      final style = VideoAgentEditingStyle.fromJson({
        'id': 'style_1',
        'name': 'Dark Neon Reels',
        'guidelinesPrompt': 'Bold cyan pill captions, punch-in zoom, dark glassmorphic charts.',
        'defaultSkillIds': ['builtin:reel-kinetic-captions'],
        'learnedNotesMd': '- Font: Inter Bold\n- BG: #060913',
        'usageCount': 7,
        'isDefault': true,
        'referenceAssets': [
          {
            'key': 'video-agent-uploads/c1/u1/r1/ref.mp4',
            'url': 'https://r2.example/ref.mp4',
            'category': 'video',
            'filename': 'ref.mp4',
            'mimeType': 'video/mp4',
            'sizeBytes': 1234567,
          },
        ],
      });
      expect(style.name, 'Dark Neon Reels');
      expect(style.referenceVideoCount, 1);
      expect(style.usageCount, 7);
      expect(style.isDefault, isTrue);
      expect(style.learnedNotesMd, contains('#060913'));
    });

    testWidgets('EditingStylesManagerSheet displays custom styles, reference count, and memory indicator', (tester) async {
      final mockStyles = [
        const VideoAgentEditingStyle(
          id: 's1',
          name: 'My Agency Reel Style',
          guidelinesPrompt: 'Fast cuts, Hinglish yellow pills, subtle bass hits.',
          usageCount: 3,
          isDefault: true,
          learnedNotesMd: 'Inter Black + #0B1220 canvas',
          referenceAssets: [
            UploadedVideoAsset(
              key: 'video-agent-uploads/c1/u1/r1/demo.mp4',
              url: 'https://r2.example/demo.mp4',
              category: 'video',
              filename: 'demo.mp4',
              mimeType: 'video/mp4',
              sizeBytes: 500000,
            ),
          ],
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentStylesProvider.overrideWith((ref) async => mockStyles),
          ],
          child: const MaterialApp(
            home: Scaffold(body: EditingStylesManagerSheet()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('My Agency Reel Style'), findsOneWidget);
      expect(find.text('1 ref'), findsOneWidget);
      expect(find.text('Brand Identity On'), findsOneWidget);
      expect(find.text('Memory learned'), findsOneWidget);
    });

    test('parses CalendarAutomationOverview, status chips, and connected target platforms', () {
      final overview = CalendarAutomationOverview.fromJson({
        'calendarId': 'cal_1',
        'projectId': 'proj_1',
        'defaultTimezone': 'Asia/Kolkata',
        'connectedAccounts': [
          {
            'id': 'acc_ig',
            'platform': 'instagram',
            'accountName': 'Trimqa Studio',
            'username': 'trimqa.ai',
            'reauthRequired': false,
          },
          {
            'id': 'acc_yt',
            'platform': 'youtube',
            'accountName': 'Trimqa Channel',
            'username': 'TrimqaYT',
            'reauthRequired': false,
          },
        ],
        'automations': [
          {
            'id': 'auto_1',
            'calendarId': 'cal_1',
            'calendarPieceId': 'piece_1',
            'enabled': true,
            'provider': 'ANTIGRAVITY',
            'postingTime': '18:30',
            'timezone': 'Asia/Kolkata',
            'leadMinutes': 30,
            'targetPlatforms': ['instagram', 'youtube'],
            'socialAccountIds': {'instagram': 'acc_ig', 'youtube': 'acc_yt'},
            'status': 'SCHEDULED',
          },
          {
            'id': 'auto_2',
            'calendarId': 'cal_1',
            'calendarPieceId': 'piece_2',
            'enabled': true,
            'provider': 'ANTIGRAVITY',
            'postingTime': '19:00',
            'timezone': 'Asia/Kolkata',
            'leadMinutes': 30,
            'targetPlatforms': ['linkedin'],
            'socialAccountIds': {'linkedin': 'acc_li'},
            'status': 'POSTED',
          },
        ],
      });

      expect(overview.defaultTimezone, 'Asia/Kolkata');
      expect(overview.connectedAccounts.length, 2);
      expect(overview.connectedAccounts.first.platformTitle, 'Instagram');
      expect(overview.byPieceId['piece_1']?.shortStatusLabel, 'Video · 18:30');
      expect(overview.byPieceId['piece_1']?.leadMinutes, 30);
      expect(overview.byPieceId['piece_2']?.isPosted, isTrue);
      expect(overview.byPieceId['piece_2']?.shortStatusLabel, 'Auto-Posted');
    });

    testWidgets('CalendarAiAutomationSheet configures AI Auto Post with conditional sections & Set Automation CTA',
        (tester) async {
      final mockAccounts = VideoAgentAccountsSnapshot(
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
        accounts: [
          const VideoAgentAccount(
            provider: VideoAgentProvider.antigravity,
            connected: true,
            status: 'CONNECTED',
            isDefault: true,
            accountLabel: 'user@gmail.com',
          ),
        ],
      );

      final mockOverview = CalendarAutomationOverview.fromJson({
        'calendarId': 'cal_test',
        'defaultTimezone': 'Asia/Kolkata',
        'connectedAccounts': [
          {'id': 'acc_ig', 'platform': 'instagram', 'accountName': 'Brand IG', 'username': 'brandig'},
          {'id': 'acc_yt', 'platform': 'youtube', 'accountName': 'Brand YT', 'username': 'brandyt'},
          {'id': 'acc_fb', 'platform': 'facebook', 'accountName': 'Brand FB'},
          {'id': 'acc_li', 'platform': 'linkedin', 'accountName': 'Brand LI'},
        ],
        'automations': const [],
      });

      final pieces = [
        CalendarPiece.fromJson({
          'id': 'piece_day1',
          'calendarId': 'cal_test',
          'dateScheduled': '2026-12-26T00:00:00.000Z',
          'platform': 'instagram',
          'contentType': 'reel',
          'headline': 'Day 1 Hook Script',
        }),
        CalendarPiece.fromJson({
          'id': 'piece_day2',
          'calendarId': 'cal_test',
          'dateScheduled': '2026-12-27T00:00:00.000Z',
          'platform': 'linkedin',
          'contentType': 'Text Post',
          'headline': 'Day 2 Text Insight',
        }),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentAccountsProvider.overrideWith((ref) async => mockAccounts),
            videoAgentStylesProvider.overrideWith((ref) async => const <VideoAgentEditingStyle>[]),
            videoAgentCalendarAutomationsProvider('cal_test').overrideWith((ref) async => mockOverview),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: CalendarAiAutomationSheet(
                calendarId: 'cal_test',
                pieces: pieces,
                initialOverview: mockOverview,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('AI Auto Post'), findsOneWidget);
      expect(find.text('Text Post Settings'), findsOneWidget);
      expect(find.text('Video Settings'), findsOneWidget);
      expect(find.text('Carousel Settings'), findsNothing); // Only shown when carousels selected
      expect(find.text('Create Video Before'), findsNothing); // Removed completely
      expect(find.text('Instagram'), findsOneWidget);
      expect(find.text('Facebook'), findsOneWidget);
      expect(find.text('LinkedIn'), findsOneWidget);
      expect(find.text('Set Automation'), findsOneWidget);
    });

    test('exposes both Gemini Studio and local Piper voices in kVideoAgentVoices', () {
      expect(kAllowedVideoVoiceIds.contains('gemini_kore'), isTrue);
      expect(kAllowedVideoVoiceIds.contains('gemini_puck'), isTrue);
      expect(kAllowedVideoVoiceIds.contains('gemini_charon'), isTrue);
      expect(kAllowedVideoVoiceIds.contains('gemini_aoede'), isTrue);
      expect(kAllowedVideoVoiceIds.contains('gemini_fenrir'), isTrue);
      expect(kAllowedVideoVoiceIds.contains('gemini_sulafat'), isTrue);
      expect(kAllowedVideoVoiceIds.contains('auto'), isTrue);
      expect(kAllowedVideoVoiceIds.contains('gemini_in_kabir'), isTrue);
      expect(kAllowedVideoVoiceIds.contains('ryan'), isTrue);
      expect(kAllowedVideoVoiceIds.contains('rohan'), isTrue);
      expect(kVideoAgentVoices.where((v) => v.isGemini).length, 11);
    });

    testWidgets('Create2dVideoSheet uses White & Orange default style and pre-selected skills dropdown', (tester) async {
      final mockAccounts = VideoAgentAccountsSnapshot(
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
        accounts: const [
          VideoAgentAccount(
            provider: VideoAgentProvider.antigravity,
            connected: true,
            status: 'CONNECTED',
            isDefault: true,
            accountLabel: 'creator@gmail.com',
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentAccountsProvider.overrideWith((ref) async => mockAccounts),
            videoAgentStylesProvider.overrideWith((ref) async => const <VideoAgentEditingStyle>[]),
            videoAgentSkillsProvider.overrideWith(
              (ref) async => const VideoSkillsCatalog(categories: [], skills: []),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Create2dVideoSheet(snapshot: mockAccounts),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('AI Studio'), findsOneWidget);
      expect(find.byKey(const Key('videoAgent.studioTypeSelector')), findsNothing);
      expect(find.byKey(const Key('videoAgent.brandIdentityCheckbox')), findsNothing);
      expect(find.byKey(const Key('videoAgent.advancedSettingsButton')), findsNothing);
      expect(find.byKey(const Key('videoAgent.mode.video')), findsOneWidget);
      expect(find.byKey(const Key('videoAgent.mode.script')), findsOneWidget);
      expect(find.byKey(const Key('videoAgent.mode.voice')), findsOneWidget);
      expect(find.text('Audio'), findsOneWidget);
      // Searchable AI engine selector replaces the cramped 3-card row
      expect(find.byKey(const Key('videoAgent.providerRow')), findsNothing);
      expect(find.byKey(const Key('videoAgent.engineSelector')), findsOneWidget);
      expect(find.byKey(const Key('videoAgent.templatesButton')), findsOneWidget);
      expect(find.textContaining('2D · 9:16 · Auto'), findsOneWidget);
      expect(find.textContaining('Dark Cyan'), findsNothing);
      // Unified + Add media strip with NO + Video / + Image / + Audio tag pills
      expect(find.byKey(const Key('videoAgent.mediaPreviewStrip')), findsOneWidget);
      expect(find.byKey(const Key('videoAgent.addMediaTile')), findsOneWidget);
      expect(find.byKey(const Key('videoAgent.addVideoClipBtn')), findsNothing);
      expect(find.byKey(const Key('videoAgent.addImageBtn')), findsNothing);
      expect(find.byKey(const Key('videoAgent.addAudioBtn')), findsNothing);
      // Enhancement toggles live inside Custom Template Editor, NOT cluttering the main sheet
      expect(find.byKey(const Key('videoAgent.enhanceToggle')), findsNothing);
      expect(find.byKey(const Key('videoAgent.stabilizeVolumeToggle')), findsNothing);

      // Tap Templates -> + Custom to verify Aspect Ratio, Script Length, Skills, Voiceover & Enhancements
      final tplBtn = find.byKey(const Key('videoAgent.templatesButton'));
      await tester.ensureVisible(tplBtn);
      await tester.tap(tplBtn);
      await tester.pumpAndSettle();

      expect(find.text('Templates'), findsWidgets);
      await tester.tap(find.byKey(const Key('templates.newCustomBtn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('templateEditor.mode.normal')), findsOneWidget);
      expect(find.byKey(const Key('templateEditor.mode.2d')), findsOneWidget);
      expect(find.byKey(const Key('templateEditor.mode.3d')), findsOneWidget);
      expect(find.text('Aspect Ratio'), findsOneWidget);
      expect(find.textContaining('Script Length'), findsOneWidget);
      expect(find.text('Skills'), findsOneWidget);
      expect(find.text('Upscale & Beauty Polish'), findsOneWidget);
      expect(find.text('Clean Audio (Denoise Voice)'), findsOneWidget);
      expect(find.text('Auto Volume (-14 LUFS)'), findsOneWidget);
      expect(find.text('1080p'), findsOneWidget);
      expect(find.text('2K'), findsOneWidget);
    });

    testWidgets('Create2dVideoSheet pops immediately and queues optimistic render job in background', (tester) async {
      final mockAccounts = VideoAgentAccountsSnapshot(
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
      final fakeApi = _FakeVideoAgentApi();
      VideoRenderJob? poppedResult;
      late ProviderContainer rootContainer;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(fakeApi),
            videoAgentAccountsProvider.overrideWith((ref) async => mockAccounts),
            videoAgentStylesProvider.overrideWith((ref) async => const <VideoAgentEditingStyle>[]),
            videoAgentSkillsProvider.overrideWith(
              (ref) async => const VideoSkillsCatalog(categories: [], skills: []),
            ),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                rootContainer = ProviderScope.containerOf(context);
                return Scaffold(
                  body: ElevatedButton(
                    onPressed: () async {
                      poppedResult = await Create2dVideoSheet.show(
                        context,
                        snapshot: mockAccounts,
                        projectId: 'p1',
                      );
                    },
                    child: const Text('Open Studio Sheet'),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Studio Sheet'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Animate a clean white & orange SaaS explainer');
      await tester.tap(find.text('Create Video'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('AI Studio'), findsNothing);
      expect(poppedResult, isNotNull);
      expect(poppedResult!.status, 'QUEUED');

      final overlay = rootContainer.read(optimisticVideoJobsOverlayForProjectProvider('p1'));
      expect(
        overlay.inserted.any((j) => j.id == 'srv_job_1') || overlay.patches.containsKey('srv_job_1'),
        isTrue,
      );
    });

    testWidgets('cancelling an optimistic in-flight opt_render_ job aborts locally without network cancel call',
        (tester) async {
      final completer = Completer<UploadedVideoAsset>();
      final fakeApi = _FakeVideoAgentApi();
      late WidgetRef capturedRef;
      late ProviderContainer rootContainer;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(fakeApi),
            videoAgentAccountsProvider.overrideWith(
              (ref) async => VideoAgentAccountsSnapshot(hasConnectedAgent: true, accounts: const []),
            ),
            videoRenderJobsProvider.overrideWith((ref) async => const []),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                capturedRef = ref;
                rootContainer = ProviderScope.containerOf(context);
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        ),
      );

      final optJob = submit2dVideoOptimisticallyInBackground(
        api: fakeApi,
        overlayNotifier: rootContainer.read(optimisticVideoJobsOverlayForProjectProvider('').notifier),
        tasksNotifier: rootContainer.read(activeTasksProvider.notifier),
        invalidateJobs: () {},
        prompt: 'Cancel test animation',
        provider: VideoAgentProvider.antigravity,
        projectId: null,
        calendarPieceId: null,
        styleId: null,
        skillIds: const [],
        instructions: const {},
        readyAssets: const [],
        pendingUploads: [completer.future],
        uploadProgressStream: null,
      );
      await tester.pump();
      expect(optJob.id.startsWith('opt_render_'), isTrue);

      await cancelVideoJobOptimistically(capturedRef, optJob);
      expect(isOptimisticVideoSubmissionCancelled(optJob.id), isTrue);

      completer.complete(const UploadedVideoAsset(
        key: 'k1',
        url: 'https://cdn.test/a.mp4',
        category: 'video',
        filename: 'a.mp4',
        mimeType: 'video/mp4',
        sizeBytes: 123,
      ));
      await tester.pumpAndSettle();

      final jobsAfter = rootContainer.read(optimisticVideoRenderJobsProvider).valueOrNull ?? const [];
      expect(jobsAfter.any((j) => j.id == optJob.id), isFalse);
    });

    testWidgets('RenderJobsSection keeps recent failed cards visible for action while hiding cancelled cards',
        (tester) async {
      final mockAccounts = VideoAgentAccountsSnapshot(
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
        accounts: const [
          VideoAgentAccount(
            provider: VideoAgentProvider.antigravity,
            connected: true,
            status: 'CONNECTED',
            isDefault: true,
          ),
          VideoAgentAccount(
            provider: VideoAgentProvider.claudeCode,
            connected: false,
            status: 'DISCONNECTED',
            isDefault: false,
          ),
        ],
      );

      final jobs = [
        const VideoRenderJob(
          id: 'job_active',
          provider: VideoAgentProvider.antigravity,
          prompt: 'Active render job prompt',
          status: 'RENDERING',
          progressPercent: 64,
          progressMessage: 'Rendering video frames: 576/900 (64%)',
        ),
        const VideoRenderJob(
          id: 'job_failed',
          provider: VideoAgentProvider.antigravity,
          prompt: 'Old failed render should stay hidden',
          status: 'FAILED',
          progressPercent: 35,
          errorMessage: 'Failed earlier',
        ),
        const VideoRenderJob(
          id: 'job_cancelled',
          provider: VideoAgentProvider.antigravity,
          prompt: 'Old cancelled render should stay hidden',
          status: 'CANCELLED',
          progressPercent: 0,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentAccountsProvider.overrideWith((ref) async => mockAccounts),
            videoRenderJobsProvider.overrideWith((ref) async => jobs),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: RenderJobsSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('studio.providerStrip')), findsNothing);
      expect(find.text('64%'), findsOneWidget);
      expect(find.text('Active render job prompt'), findsOneWidget);
      expect(find.text('Old failed render should stay hidden'), findsOneWidget);
      expect(find.text('Old cancelled render should stay hidden'), findsNothing);
    });

    testWidgets('CliAgentsManagerSheet long-press opens Engine Actions without Reconnect/Switch Account & renders exhausted free warning',
        (tester) async {
      final exhaustedFreeSnap = VideoAgentAccountsSnapshot(
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.kiloCode,
        accounts: [
          VideoAgentAccount(
            provider: VideoAgentProvider.kiloCode,
            connected: true,
            status: 'CONNECTED',
            authMode: 'free_tier',
            isDefault: true,
            quotaExhausted: true,
            quotaResetAt: DateTime.now().add(const Duration(hours: 2)),
          ),
          VideoAgentAccount(
            provider: VideoAgentProvider.opencode,
            connected: true,
            status: 'CONNECTED',
            authMode: 'free_tier',
            isDefault: false,
            quotaExhausted: true,
            quotaResetAt: DateTime.now().add(const Duration(hours: 2)),
          ),
          const VideoAgentAccount(
            provider: VideoAgentProvider.devin,
            connected: true,
            status: 'CONNECTED',
            isDefault: false,
          ),
        ],
      );

      final freeOnlyExhaustedSnap = VideoAgentAccountsSnapshot(
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.kiloCode,
        accounts: [
          exhaustedFreeSnap.accounts[0],
          exhaustedFreeSnap.accounts[1],
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentAccountsProvider.overrideWith((ref) async => freeOnlyExhaustedSnap),
            videoRenderJobsProvider.overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(
            home: Scaffold(body: CliAgentsManagerSheet()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Shows clear free-credit exhausted warning when only free models exist & are depleted
      expect(find.textContaining('Free AI model credits are exhausted'), findsOneWidget);

      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('devinHoldScope'),
          overrides: [
            videoAgentAccountsProvider.overrideWith((ref) async => exhaustedFreeSnap),
            videoRenderJobsProvider.overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(
            home: Scaffold(body: CliAgentsManagerSheet()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Hold (long-press) Devin app icon -> opens Engine Actions with Set Primary, Render History, Disconnect (NO Reconnect)
      await tester.longPress(find.byKey(const Key('cliAgents.item.DEVIN')));
      await tester.pumpAndSettle();
      expect(find.text('Set as Primary Engine'), findsOneWidget);
      expect(find.text('Render History & Usage'), findsOneWidget);
      expect(find.text('Disconnect'), findsOneWidget);
      expect(find.text('Reconnect / Switch Account'), findsNothing);
    });

    test('humanizeTechnicalText strips technical jargon, HTTP codes, and raw engine errors', () {
      expect(
        humanizeTechnicalText('Sandbox render failed (exit 124): root agent idle stderr'),
        'Could not finish creating your video. Tap Continue or Try Again to resume.',
      );
      expect(
        humanizeTechnicalText('Cloudflare R2 upload failed (HTTP 503)'),
        contains('cloud storage'),
      );
      expect(humanizeTechnicalText('Cloudflare R2 upload failed (HTTP 503)'), isNot(contains('R2')));
      expect(humanizeTechnicalText('Cloudflare R2 upload failed (HTTP 503)'), isNot(contains('HTTP')));
      expect(
        humanizeTechnicalText('Uploading to R2 (45%)...'),
        'Uploading (45%)...',
      );
    });

    test('VideoRenderJob maps QUEUED status to Pending stageLabel for 3rd+ waiting renders', () {
      const job = VideoRenderJob(
        id: 'j_pending',
        provider: VideoAgentProvider.antigravity,
        prompt: 'Queue third animation cleanly',
        status: 'QUEUED',
        progressPercent: 0,
        progressMessage: 'Pending (#1) — waiting for current renders to finish...',
      );
      expect(job.isActive, isTrue);
      expect(job.stageLabel, 'Pending');
    });

    testWidgets('VideoRenderPlayerScreen shows full-screen layout with Download, Post, Revise AI and Share controls',
        (tester) async {
      const job = VideoRenderJob(
        id: 'job_done_1',
        provider: VideoAgentProvider.antigravity,
        prompt: 'Test full-screen video player layout and controls',
        status: 'COMPLETED',
        progressPercent: 100,
        outputVideoUrl: 'https://cdn.example.com/final.mp4',
        socialTitle: 'Ready Title',
        socialCaption: 'Ready Caption #reels',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(_CapturingVideoAgentApi()),
          ],
          child: const MaterialApp(
            home: VideoRenderPlayerScreen(job: job),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('player.fitToggle')), findsOneWidget);
      expect(find.byKey(const Key('player.downloadBtn')), findsOneWidget);
      expect(find.text('Post'), findsOneWidget);
      expect(find.text('Revise AI'), findsOneWidget);
      expect(find.byIcon(Icons.share_rounded), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
    });

    testWidgets('Revise AI opens ReviseVideoSheet pre-populated with parent settings and submits customized options',
        (tester) async {
      final api = _CapturingVideoAgentApi();
      const job = VideoRenderJob(
        id: 'job_parent_1',
        projectId: 'proj_1',
        provider: VideoAgentProvider.claudeCode,
        prompt: 'Explain AI automations in 3 steps',
        status: 'COMPLETED',
        progressPercent: 100,
        hasSourceBundle: true,
        outputVideoUrl: 'https://cdn.example.com/final.mp4',
        instructions: {
          'inputMode': 'script',
          'aspectRatio': '9:16',
          'style': 'clean_white_orange',
          'voiceMode': 'ai_voice',
          'voiceId': 'ryan',
          'upscaleQuality': 'hd_1080',
          'skillIds': ['builtin:2d-animation', 'builtin:reel-caption-sync-engine'],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(api),
          ],
          child: const MaterialApp(
            home: VideoRenderPlayerScreen(job: job),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Revise AI'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byKey(const Key('videoAgent.revise.checkpointBadge')), findsOneWidget);
      expect(find.text('Checkpoint Ready'), findsOneWidget);
      expect(find.byKey(const Key('videoAgent.revise.customizeButton')), findsOneWidget);
      expect(find.byKey(const Key('videoAgent.revise.templatesButton')), findsOneWidget);
      expect(find.textContaining('White & Orange (Default)'), findsWidgets);
      expect(find.textContaining('9:16'), findsWidgets);

      // Open Customize Settings (shared AdvancedVideoSettingsSheet) and switch Aspect Ratio + Background Music
      await tester.tap(find.byKey(const Key('videoAgent.revise.customizeButton')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byKey(const Key('videoAgent.adv.aspectRatio')), findsOneWidget);
      await tester.tap(find.byKey(const Key('videoAgent.adv.aspectRatio')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('16:9 (YouTube)').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final bgmFinder = find.byKey(const Key('videoAgent.adv.useBackgroundMusic'));
      await tester.ensureVisible(bgmFinder);
      await tester.tap(bgmFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(find.text('Done'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Edited'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('videoAgent.revise.promptField')),
        'Switch layout to landscape widescreen with subtle music',
      );
      final submitBtn = find.byKey(const Key('videoAgent.revise.submitButton'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(api.lastRevisedParentJobId, 'job_parent_1');
      expect(api.lastRevisedPrompt, 'Switch layout to landscape widescreen with subtle music');
      expect(api.lastRevisedInstructions?['aspectRatio'], '16:9');
      expect(api.lastRevisedInstructions?['useBackgroundMusic'], isTrue);
    });

    testWidgets('ReviseVideoSheet template switch propagates renderMode, useBrandIdentity, denoiseVoice, and handles audio mode',
        (tester) async {
      final api = _CapturingVideoAgentApi();
      const stylesList = [
        VideoAgentEditingStyle(
          id: 'official_normal_clean_captions',
          name: 'Clean Creator Reels',
          guidelinesPrompt: 'Fast captions.',
          renderMode: 'normal',
          isOfficial: true,
          useBrandIdentity: false,
          denoiseVoice: true,
          enhanceMedia: false,
          stabilizeVolume: true,
          useBackgroundMusic: true,
          defaultSkillIds: ['builtin:reel-silence-trim'],
        ),
      ];
      const job = VideoRenderJob(
        id: 'job_audio_parent',
        provider: VideoAgentProvider.antigravity,
        prompt: 'Explain creator systems',
        status: 'COMPLETED',
        progressPercent: 100,
        instructions: {
          'inputMode': 'audio',
          'renderMode': '2d',
          'aspectRatio': '9:16',
          'voiceMode': 'custom_audio',
          'useBrandIdentity': true,
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(api),
            videoAgentStylesProvider.overrideWith((_) async => stylesList),
          ],
          child: const MaterialApp(
            home: Scaffold(body: ReviseVideoSheet(job: job, projectId: 'p1')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tplBtn = find.byKey(const Key('videoAgent.revise.templatesButton'));
      await tester.ensureVisible(tplBtn);
      await tester.pumpAndSettle();
      await tester.tap(tplBtn);
      await tester.pumpAndSettle();
      final cleanCard = find.text('Clean Creator Reels');
      await tester.ensureVisible(cleanCard);
      await tester.pumpAndSettle();
      await tester.tap(cleanCard);
      await tester.pumpAndSettle();

      final submitBtn = find.byKey(const Key('videoAgent.revise.submitButton'));
      await tester.ensureVisible(submitBtn);
      await tester.pumpAndSettle();
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(api.lastRevisedStyleId, 'official_normal_clean_captions');
      expect(api.lastRevisedInstructions?['inputMode'], 'voice');
      expect(api.lastRevisedInstructions?['renderMode'], 'normal');
      expect(api.lastRevisedInstructions?['useBrandIdentity'], isFalse);
      expect(api.lastRevisedInstructions?['denoiseVoice'], isTrue);
      expect(api.lastRevisedInstructions?['enhanceMedia'], isFalse);
    });

    testWidgets('VideoAgentSettingsScreen shows exact Logged in ID without Reconnect option & CliAgentsManagerSheet opens Custom searchable flow',
        (tester) async {
      final snap = VideoAgentAccountsSnapshot(
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
        accounts: const [
          VideoAgentAccount(
            provider: VideoAgentProvider.antigravity,
            connected: true,
            status: 'CONNECTED',
            isDefault: true,
            accountLabel: 'creator.agy@gmail.com',
          ),
          VideoAgentAccount(
            provider: VideoAgentProvider.claudeCode,
            connected: true,
            status: 'CONNECTED',
            isDefault: false,
            accountLabel: 'creator.claude@gmail.com',
          ),
          VideoAgentAccount(
            provider: VideoAgentProvider.devin,
            connected: true,
            status: 'CONNECTED',
            isDefault: false,
            accountLabel: 'creator.devin@company.io',
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentAccountsProvider.overrideWith((ref) async => snap),
            videoRenderJobsProvider.overrideWith((ref) async => const []),
            videoAgentStylesProvider.overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(
            home: VideoAgentSettingsScreen(focusProvider: VideoAgentProvider.antigravity),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Google Antigravity'), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('Logged in ID'), findsOneWidget);
      expect(find.text('creator.agy@gmail.com'), findsOneWidget);

      final capturingApi = _CapturingVideoAgentApi()..throwCreditErrorNextConnect = true;
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('cliAgentsManagerScope'),
          overrides: [
            videoAgentApiProvider.overrideWithValue(capturingApi),
            videoAgentAccountsProvider.overrideWith((ref) async => snap),
            videoRenderJobsProvider.overrideWith((ref) async => const []),
            videoAgentStylesProvider.overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(
            home: Scaffold(body: CliAgentsManagerSheet()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tapping + Custom opens CustomAgentConnectSheet with Select Model, Email, and API Key
      await tester.ensureVisible(find.byKey(const Key('cliAgents.customBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cliAgents.customBtn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('customAgent.selectModel')), findsOneWidget);
      expect(find.byKey(const Key('customAgent.emailField')), findsOneWidget);
      expect(find.byKey(const Key('customAgent.apiKeyField')), findsOneWidget);
      expect(find.byKey(const Key('customAgent.connectBtn')), findsOneWidget);

      // Tapping Select Model opens Searchable Model Picker and selects AWS Kiro CLI
      await tester.tap(find.byKey(const Key('customAgent.selectModel')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('customAgent.modelSearch')), 'Kiro');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('customAgent.modelOption.KIRO_CLI')));
      await tester.pumpAndSettle();
      expect(find.text('AWS Kiro CLI'), findsOneWidget);

      // Enter Email & API Key -> exhausted credits surfaces inline error and does NOT close sheet
      await tester.enterText(find.byKey(const Key('customAgent.emailField')), 'founder@trimqa.app');
      await tester.enterText(find.byKey(const Key('customAgent.apiKeyField')), 'ksk_test_live_key_123456');
      await tester.ensureVisible(find.byKey(const Key('customAgent.connectBtn')));
      await tester.tap(find.byKey(const Key('customAgent.connectBtn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Credits are not available'), findsOneWidget);

      // Next attempt with funded key verifies & connects cleanly ("connected and running")
      capturingApi.throwCreditErrorNextConnect = false;
      await tester.tap(find.byKey(const Key('customAgent.connectBtn')));
      await tester.pumpAndSettle();
      expect(capturingApi.lastConnectedProvider, VideoAgentProvider.kiroCli);
      expect(capturingApi.lastConnectedVerified, isTrue);
      expect(find.textContaining('connected and running'), findsOneWidget);
    });

    testWidgets('Create2dVideoSheet shows Auto Volume Stabilization toggle ON by default and submits stabilizeVolume flag',
        (tester) async {
      final snap = VideoAgentAccountsSnapshot(
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
        accounts: const [
          VideoAgentAccount(
            provider: VideoAgentProvider.antigravity,
            connected: true,
            status: 'CONNECTED',
            isDefault: true,
            accountLabel: 'creator@trimqa.app',
          ),
        ],
      );

      final api = _CapturingVideoAgentApi();
      const templateNoVolume = VideoAgentEditingStyle(
        id: 'tpl_no_vol',
        name: 'Raw Audio Template',
        guidelinesPrompt: 'Keep natural speech dynamics',
        stabilizeVolume: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(api),
            videoAgentAccountsProvider.overrideWith((ref) async => snap),
            videoAgentSkillsProvider.overrideWith((ref) async => const VideoSkillsCatalog(skills: [], categories: [])),
            videoAgentStylesProvider.overrideWith((ref) async => const [templateNoVolume]),
            videoRenderJobsProvider.overrideWith((ref) async => const []),
          ],
          child: MaterialApp(
            home: Scaffold(body: Create2dVideoSheet(snapshot: snap, projectId: 'p1')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Animate a 30s tutorial video');
      await tester.tap(find.text('Create Video'));
      await tester.pumpAndSettle();

      expect(api.lastInstructions?['stabilizeVolume'], isFalse);
      expect(api.lastInstructions?['durationMode'], 'auto');
      expect(api.lastInstructions?.containsKey('durationSec'), isFalse);
    });

    testWidgets('Post button from VideoRenderPlayerScreen generates AI Title & Caption instead of pasting raw render prompt',
        (tester) async {
      final api = _CapturingVideoAgentApi();
      const rawPrompt =
          'Enhance my attached video clip with crisp 2D motion graphics, dynamic hook framing, animated visual callout cards, synchronized high-contrast captions, and subtle background pulse while keeping my spoken voice clear.';

      expect(looksLikeRenderDirectivePrompt(rawPrompt), isTrue);
      expect(
        looksLikeRenderDirectivePrompt(
          'Create a 2D animated video for: The Brutal Truth About Scaling Your Business\n\nHook: Stop lying to yourself.\n\nScript:\nYou are paying with your time.',
        ),
        isTrue,
      );

      const job = VideoRenderJob(
        id: 'job_post_1',
        provider: VideoAgentProvider.antigravity,
        prompt: rawPrompt,
        status: 'COMPLETED',
        progressPercent: 100,
        outputVideoUrl: 'https://cdn.example.com/final.mp4',
      );

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (ctx, _) => Scaffold(
              body: ElevatedButton(
                onPressed: () => openSocialPostWithVideo(ctx, job),
                child: const Text('Go Post'),
              ),
            ),
          ),
          GoRoute(
            path: '/posts/new',
            builder: (_, s) {
              final extra = s.extra is Map ? (s.extra as Map).cast<String, dynamic>() : const <String, dynamic>{};
              return PostComposerScreen(
                projectId: s.uri.queryParameters['projectId'],
                prefill: extra,
              );
            },
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(api),
            activeProjectProvider.overrideWithValue(const AsyncData(null)),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.tap(find.text('Go Post'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Enhance my attached video clip'), findsNothing);
      expect(find.text('Why Viewers Drop in 3 Seconds'), findsOneWidget);
      expect(find.textContaining('Fix your opening 3 seconds'), findsOneWidget);
    });

    testWidgets('Video/Voice modes hide Target Length in Advanced Settings and Script mode shows empty prompt',
        (tester) async {
      final snap = VideoAgentAccountsSnapshot(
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
      final api = _CapturingVideoAgentApi();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(api),
            videoAgentAccountsProvider.overrideWith((ref) async => snap),
            videoAgentSkillsProvider.overrideWith((ref) async => const VideoSkillsCatalog(skills: [], categories: [])),
            videoAgentStylesProvider.overrideWith((ref) async => const []),
            videoRenderJobsProvider.overrideWith((ref) async => const []),
          ],
          child: MaterialApp(
            home: Scaffold(body: Create2dVideoSheet(snapshot: snap, projectId: 'p1')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default Script mode starts with an empty prompt and shows Auto duration in Templates summary
      final promptField = find.byKey(const Key('videoAgent.promptField'));
      expect(tester.widget<TextField>(promptField).controller?.text ?? '', isEmpty);
      expect(find.textContaining('· Auto ·'), findsOneWidget);

      // Switch to Video mode -> prefills enhancement prompt, sets Keep Video Speech & omits Auto duration
      await tester.tap(find.byKey(const Key('videoAgent.mode.video')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(promptField).controller?.text,
        contains('Enhance my attached video clip'),
      );
      expect(find.textContaining('· Auto ·'), findsNothing);
      expect(find.textContaining('Keep Video Speech'), findsOneWidget);

      // Switch to Audio mode -> prompt clears back to optional, Audio defaults to My Audio File
      final voicePill = find.byKey(const Key('videoAgent.mode.voice'));
      await tester.ensureVisible(voicePill);
      await tester.tap(voicePill);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(promptField).controller?.text ?? '', isEmpty);
      expect(find.textContaining('My Audio File'), findsOneWidget);
    });

    testWidgets('Create2dVideoSheet accepts >300 MB video, compresses automatically on-device, and uploads compressed segments',
        (tester) async {
      final tmp = Directory.systemTemp.createTempSync('trimqa_big_vid_test_');
      try {
        // Sparse 420 MB dummy file to simulate oversized phone recording
        final bigFile = File('${tmp.path}/big_4k_shoot.mp4');
        final raf = bigFile.openSync(mode: FileMode.write);
        raf.truncateSync(420 * 1024 * 1024);
        raf.closeSync();

        final compressedFile = File('${tmp.path}/compressed_under_300.mp4');
        compressedFile.writeAsBytesSync(List<int>.filled(4096, 7));

        bool compressCalled = false;
        MediaEngineService.testVoiceoverDirOverride = tmp.path;
        MediaEngineService.testCompressVideoOverride = ({
          required String sourcePath,
          required String destPath,
          int maxBytes = 280 * 1024 * 1024,
          int maxChunks = 3,
          void Function(double progress)? onProgress,
        }) async {
          compressCalled = true;
          onProgress?.call(0.5);
          onProgress?.call(1.0);
          return (
            paths: [compressedFile.path],
            compressed: true,
            chunked: false,
            totalBytes: 4096,
          );
        };

        final snap = VideoAgentAccountsSnapshot(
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
        final api = _CapturingVideoAgentApi();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              videoAgentApiProvider.overrideWithValue(api),
              videoAgentAccountsProvider.overrideWith((ref) async => snap),
              videoAgentSkillsProvider.overrideWith((ref) async => const VideoSkillsCatalog(skills: [], categories: [])),
              videoAgentStylesProvider.overrideWith((ref) async => const []),
              videoRenderJobsProvider.overrideWith((ref) async => const []),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Create2dVideoSheet(
                  snapshot: snap,
                  projectId: 'p1',
                  initialAttachmentPaths: [bigFile.path],
                ),
              ),
            ),
          ),
        );
        // First pump fires addPostFrameCallback -> _enqueueLocalPaths -> _startCompressAndUploadVideo
        await tester.pump();
        await tester.runAsync(() async {
          for (int i = 0; i < 60 && api.uploadedPaths.isEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
        });
        await tester.pump(const Duration(milliseconds: 100));

        expect(compressCalled, isTrue);
        expect(find.textContaining('exceeds 300 MB'), findsNothing);
        expect(api.uploadedPaths, contains(compressedFile.path));
      } finally {
        MediaEngineService.testCompressVideoOverride = null;
        MediaEngineService.testVoiceoverDirOverride = null;
        tmp.deleteSync(recursive: true);
      }
    });

    testWidgets('Create2dVideoSheet accepts 6 multi-clip videos (900 MB total), auto-compresses each, and blocks >1 GB total',
        (tester) async {
      final tmp = Directory.systemTemp.createTempSync('trimqa_multiclip_1gb_');
      try {
        final okClips = <String>[];
        for (int i = 0; i < 6; i++) {
          final f = File('${tmp.path}/clip_$i.mp4');
          final raf = f.openSync(mode: FileMode.write);
          raf.truncateSync(150 * 1024 * 1024); // 6 x 150 MB = 900 MB <= 1024 MB
          raf.closeSync();
          okClips.add(f.path);
        }
        final overflowClip = File('${tmp.path}/clip_overflow.mp4');
        final overRaf = overflowClip.openSync(mode: FileMode.write);
        overRaf.truncateSync(160 * 1024 * 1024); // 900 + 160 = 1060 MB > 1 GB
        overRaf.closeSync();

        int compressCount = 0;
        MediaEngineService.testVoiceoverDirOverride = tmp.path;
        MediaEngineService.testCompressVideoOverride = ({
          required String sourcePath,
          required String destPath,
          int maxBytes = 280 * 1024 * 1024,
          int maxChunks = 12,
          void Function(double progress)? onProgress,
        }) async {
          compressCount++;
          final out = File('${tmp.path}/compressed_$compressCount.mp4');
          out.writeAsBytesSync(List<int>.filled(2048, compressCount));
          onProgress?.call(1.0);
          return (
            paths: [out.path],
            compressed: true,
            chunked: false,
            totalBytes: 2048,
          );
        };

        final snap = VideoAgentAccountsSnapshot(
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
        final api = _CapturingVideoAgentApi();

        // 1) 6 clips = 900 MB -> all accepted & compressed automatically
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              videoAgentApiProvider.overrideWithValue(api),
              videoAgentAccountsProvider.overrideWith((ref) async => snap),
              videoAgentSkillsProvider.overrideWith((ref) async => const VideoSkillsCatalog(skills: [], categories: [])),
              videoAgentStylesProvider.overrideWith((ref) async => const []),
              videoRenderJobsProvider.overrideWith((ref) async => const []),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Create2dVideoSheet(
                  snapshot: snap,
                  projectId: 'p1',
                  initialAttachmentPaths: okClips,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(() async {
          for (int i = 0; i < 80 && api.uploadedPaths.length < 6; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
        });
        await tester.pump(const Duration(milliseconds: 100));

        expect(compressCount, equals(6));
        expect(api.uploadedPaths.length, equals(6));
        expect(find.textContaining('exceeds the 1 GB'), findsNothing);

        // 2) Adding a 7th clip pushing total > 1 GB -> rejected with reduce/trim warning
        compressCount = 0;
        api.uploadedPaths.clear();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              videoAgentApiProvider.overrideWithValue(api),
              videoAgentAccountsProvider.overrideWith((ref) async => snap),
              videoAgentSkillsProvider.overrideWith((ref) async => const VideoSkillsCatalog(skills: [], categories: [])),
              videoAgentStylesProvider.overrideWith((ref) async => const []),
              videoRenderJobsProvider.overrideWith((ref) async => const []),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Create2dVideoSheet(
                  key: const ValueKey('overflow_sheet'),
                  snapshot: snap,
                  projectId: 'p1',
                  initialAttachmentPaths: [...okClips, overflowClip.path],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(() async {
          for (int i = 0; i < 80 && api.uploadedPaths.length < 6; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
        });
        await tester.pump(const Duration(milliseconds: 100));

        expect(compressCount, equals(6));
        expect(api.uploadedPaths.length, equals(6));
        expect(find.textContaining('exceeds the 1 GB'), findsOneWidget);
      } finally {
        MediaEngineService.testCompressVideoOverride = null;
        MediaEngineService.testVoiceoverDirOverride = null;
        tmp.deleteSync(recursive: true);
      }
    });

    testWidgets(
        'Create2dVideoSheet supports multi-file + Add picking across Script, Video & Voice modes and queues Create Video immediately while uploads are still running',
        (tester) async {
      final tmp = Directory.systemTemp.createTempSync('trimqa_extra_files_');
      try {
        final extraClip = File('${tmp.path}/broll_clip.mp4')..writeAsBytesSync(List<int>.filled(4096, 1));
        final extraImg = File('${tmp.path}/overlay_chart.png')..writeAsBytesSync(List<int>.filled(1024, 2));
        final extraAudio = File('${tmp.path}/bgm_track.mp3')..writeAsBytesSync(List<int>.filled(2048, 3));

        final pickedExtensionsLog = <List<String>>[];
        Create2dVideoSheet.testPickFilesOverride = (exts) async {
          pickedExtensionsLog.add(exts);
          return [extraClip.path, extraImg.path, extraAudio.path];
        };

        final snap = VideoAgentAccountsSnapshot(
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
        final uploadGate = Completer<UploadedVideoAsset>();
        final delayedApi = _DelayedUploadVideoAgentApi(uploadGate.future);
        VideoRenderJob? poppedJob;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              videoAgentApiProvider.overrideWithValue(delayedApi),
              videoAgentAccountsProvider.overrideWith((ref) async => snap),
              videoAgentSkillsProvider.overrideWith((ref) async => const VideoSkillsCatalog(skills: [], categories: [])),
              videoAgentStylesProvider.overrideWith((ref) async => const []),
              videoRenderJobsProvider.overrideWith((ref) async => const []),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () async {
                      poppedJob = await Create2dVideoSheet.show(ctx, snapshot: snap, projectId: 'p1');
                    },
                    child: const Text('Open 2D'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open 2D'));
        await tester.pumpAndSettle();

        // Main sheet uses unified + Add tile with NO + Video / + Image / + Audio tag pills
        expect(find.byKey(const Key('videoAgent.addMediaTile')), findsOneWidget);
        expect(find.byKey(const Key('videoAgent.addVideoClipBtn')), findsNothing);
        expect(find.byKey(const Key('videoAgent.addImageBtn')), findsNothing);
        expect(find.byKey(const Key('videoAgent.addAudioBtn')), findsNothing);

        await tester.tap(find.byKey(const Key('videoAgent.addMediaTile')));
        await tester.pump();
        expect(pickedExtensionsLog, hasLength(1));
        expect(delayedApi.startedUploads, hasLength(3));
        expect(find.text('Media & Reference Files (3)'), findsOneWidget);

        // User enters script and clicks Create Video IMMEDIATELY while all 3 uploads are still pending!
        await tester.enterText(find.byKey(const Key('videoAgent.promptField')), 'Explain our new launch with these 3 assets');
        await tester.tap(find.text('Create Video'));
        await tester.pumpAndSettle();

        // Sheet closes instantaneously without waiting for uploads; backend job creation waits cleanly in background
        expect(poppedJob, isNotNull);
        expect(delayedApi.createdJobsCount, 0);

        uploadGate.complete(
          const UploadedVideoAsset(
            key: 'video-agent-uploads/u1/uploaded_clip.mp4',
            url: 'https://r2.example/uploaded_clip.mp4',
            category: 'video',
            filename: 'uploaded_clip.mp4',
            mimeType: 'video/mp4',
            sizeBytes: 4096,
          ),
        );
        for (int i = 0; i < 6 && delayedApi.createdJobsCount == 0; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();
        expect(delayedApi.createdJobsCount, 1);
      } finally {
        Create2dVideoSheet.testPickFilesOverride = null;
        tmp.deleteSync(recursive: true);
      }
    });

    testWidgets(
        'open2dAnimationFlow retries fresh accounts fetch after initial AsyncError and RenderJobsSection shows retry bar',
        (tester) async {
      int fetchAttempt = 0;
      final snap = VideoAgentAccountsSnapshot(
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
        accounts: const [
          VideoAgentAccount(
            provider: VideoAgentProvider.antigravity,
            connected: true,
            status: 'CONNECTED',
            accountLabel: 'creator@gmail.com',
            isDefault: true,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentAccountsProvider.overrideWith((ref) async {
              fetchAttempt++;
              if (fetchAttempt == 1) {
                throw Exception('Taking too long to respond.');
              }
              return snap;
            }),
            videoRenderJobsProvider.overrideWith((ref) async => const []),
            videoAgentSkillsProvider.overrideWith((ref) async => const VideoSkillsCatalog(skills: [], categories: [])),
            videoAgentStylesProvider.overrideWith((ref) async => const []),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (ctx, ref, _) => Column(
                  children: [
                    ElevatedButton(
                      onPressed: () => open2dAnimationFlow(ctx, ref, projectId: 'p1'),
                      child: const Text('AI Studio'),
                    ),
                    const RenderJobsSection(),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Engine strip was moved out of Studio into Profile -> Configure CLI Agents & Engine Selector
      expect(find.byKey(const Key('studio.providerStrip')), findsNothing);

      // Tapping AI Studio forces ref.refresh (attempt 2) instead of re-throwing cached AsyncError
      await tester.tap(find.text('AI Studio'));
      await tester.pumpAndSettle();

      expect(fetchAttempt, greaterThanOrEqualTo(2));
      expect(find.byKey(const Key('videoAgent.modeSelector')), findsOneWidget);
    });

    test('VideoAgentApi splits files >20 MB into multipart chunks with ETag tracking and complete', () async {
      final tmp = Directory.systemTemp.createTempSync('trimqa_chunk_api_');
      try {
        final file = File('${tmp.path}/chunked_shoot.mp4');
        const totalBytes = 35 * 1024 * 1024; // 35 MB -> 3 parts at 16 MB partSize (16 + 16 + 3)
        final raf = file.openSync(mode: FileMode.write);
        raf.truncateSync(totalBytes);
        raf.closeSync();

        final apiCalls = <(String method, String path, dynamic body)>[];
        final chunkSizes = <int>[];
        final kv = InMemoryKeyValueStore(const {
          'auth.accessToken': 'tok_1',
          'auth.refreshToken': 'ref_1',
        });

        final controlAdapter = _LambdaHttpAdapter((opts, stream) async {
          dynamic decodedBody;
          if (stream != null) {
            final collected = <int>[];
            await for (final c in stream) {
              collected.addAll(c);
            }
            if (collected.isNotEmpty) {
              decodedBody = jsonDecode(utf8.decode(collected));
            }
          } else {
            decodedBody = opts.data;
          }
          apiCalls.add((opts.method, opts.path, decodedBody));
          if (opts.path.endsWith('/uploads/multipart/start')) {
            return ResponseBody.fromString(
              jsonEncode({
                'success': true,
                'key': 'video-agent-uploads/u1/mp1/chunked_shoot.mp4',
                'uploadId': 'up_live_1',
                'partSizeBytes': 16 * 1024 * 1024,
                'parts': [
                  {'partNumber': 1, 'uploadUrl': 'https://r2.test/part1'},
                  {'partNumber': 2, 'uploadUrl': 'https://r2.test/part2'},
                  {'partNumber': 3, 'uploadUrl': 'https://r2.test/part3'},
                ],
                'asset': {
                  'key': 'video-agent-uploads/u1/mp1/chunked_shoot.mp4',
                  'url': 'https://cdn.test/chunked_shoot.mp4',
                  'category': 'video',
                  'filename': 'chunked_shoot.mp4',
                  'mimeType': 'video/mp4',
                  'sizeBytes': totalBytes,
                },
              }),
              201,
              headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
            );
          }
          if (opts.path.endsWith('/uploads/multipart/complete')) {
            return ResponseBody.fromString(
              jsonEncode({'success': true, 'key': 'video-agent-uploads/u1/mp1/chunked_shoot.mp4'}),
              200,
              headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
            );
          }
          return ResponseBody.fromString('{}', 200);
        });

        final directDio = Dio()..httpClientAdapter = _LambdaHttpAdapter((opts, stream) async {
          int byteLen = 0;
          if (stream != null) {
            await for (final c in stream) {
              byteLen += c.length;
            }
          } else if (opts.data is List<int>) {
            byteLen = (opts.data as List<int>).length;
          }
          chunkSizes.add(byteLen);
          final idx = chunkSizes.length;
          return ResponseBody.fromString(
            '',
            200,
            headers: {
              'etag': ['"etag_part_$idx"'],
            },
          );
        });

        final client = ApiClient(baseUrl: 'https://api.test', tokens: TokenStore(kv), adapter: controlAdapter);
        final api = VideoAgentApi(client, directDio);
        int lastSent = 0;

        final asset = await api.uploadAttachment(
          filePath: file.path,
          filename: 'chunked_shoot.mp4',
          onProgress: (sent, total) => lastSent = sent,
        );

        expect(asset.key, 'video-agent-uploads/u1/mp1/chunked_shoot.mp4');
        expect(chunkSizes, [16 * 1024 * 1024, 16 * 1024 * 1024, 3 * 1024 * 1024]);
        expect(lastSent, totalBytes);
        final completeCall = apiCalls.firstWhere((c) => c.$2.endsWith('/uploads/multipart/complete'));
        final partsSent = (completeCall.$3 as Map)['parts'] as List;
        expect(partsSent, hasLength(3));
        expect(partsSent[0]['etag'], '"etag_part_1"');
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });

    test('bestAvailableProvider prioritizes Antigravity -> Claude -> Devin -> Codex -> Kilo -> Copilot -> Gemini -> OpenCode -> Vibe and fails over on quota', () {
      final resetFuture = DateTime.now().add(const Duration(hours: 2));
      final snapA = VideoAgentAccountsSnapshot(
        accounts: [
          VideoAgentAccount(provider: VideoAgentProvider.opencode, connected: true, status: 'CONNECTED', isDefault: false),
          VideoAgentAccount(provider: VideoAgentProvider.codexCli, connected: true, status: 'CONNECTED', isDefault: false),
          VideoAgentAccount(provider: VideoAgentProvider.antigravity, connected: true, status: 'CONNECTED', isDefault: true, quotaExhausted: true, quotaResetAt: resetFuture),
        ],
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
      );
      // ANTIGRAVITY is quota exhausted -> automatically selects CODEX_CLI ahead of OPENCODE
      expect(snapA.bestAvailableProvider, VideoAgentProvider.codexCli);

      expect(VideoAgentProvider.fromApi('codex'), VideoAgentProvider.codexCli);
      expect(VideoAgentProvider.fromApi('kilo'), VideoAgentProvider.kiloCode);
      expect(VideoAgentProvider.fromApi('copilot'), VideoAgentProvider.githubCopilot);
      expect(VideoAgentProvider.fromApi('gemini_cli'), VideoAgentProvider.geminiCli);
      expect(VideoAgentProvider.fromApi('opencode'), VideoAgentProvider.opencode);
      expect(VideoAgentProvider.fromApi('mistral_vibe'), VideoAgentProvider.mistralVibe);
    });

    testWidgets('RenderJobsSection hides engine strip cards while keeping jobs section clean', (tester) async {
      final snap = VideoAgentAccountsSnapshot(
        accounts: [
          VideoAgentAccount(provider: VideoAgentProvider.antigravity, connected: true, status: 'CONNECTED', isDefault: true),
        ],
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentAccountsProvider.overrideWith((ref) async => snap),
            videoRenderJobsProvider.overrideWith((ref) async => const <VideoRenderJob>[]),
          ],
          child: const MaterialApp(
            home: Scaffold(body: RenderJobsSection()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studio.providerStrip')), findsNothing);
    });

    testWidgets('Create2dVideoSheet auto-selects highest-priority non-exhausted CLI & switches via searchable CliAgentsManagerSheet', (tester) async {
      final fakeApi = _CapturingVideoAgentApi();
      final futureReset = DateTime.now().add(const Duration(hours: 3));
      final snap = VideoAgentAccountsSnapshot(
        accounts: [
          VideoAgentAccount(
            provider: VideoAgentProvider.antigravity,
            connected: true,
            status: 'CONNECTED',
            isDefault: true,
            quotaExhausted: true,
            quotaResetAt: futureReset,
          ),
          VideoAgentAccount(
            provider: VideoAgentProvider.codexCli,
            connected: true,
            status: 'CONNECTED',
            isDefault: false,
            accountLabel: 'codex@creator.dev',
          ),
          VideoAgentAccount(
            provider: VideoAgentProvider.opencode,
            connected: true,
            status: 'CONNECTED',
            isDefault: false,
            accountLabel: r'OpenCode Free Models ($0)',
          ),
        ],
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(fakeApi),
            videoAgentAccountsProvider.overrideWith((ref) async => snap),
            videoAgentSkillsProvider.overrideWith((ref) async => const VideoSkillsCatalog(categories: [], skills: [])),
            videoAgentStylesProvider.overrideWith((ref) async => const <VideoAgentEditingStyle>[]),
            activeVideoAgentProjectIdProvider.overrideWithValue('proj_cli'),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => Create2dVideoSheet.show(ctx, snapshot: snap, projectId: 'proj_cli'),
                    child: const Text('Open 2D'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open 2D'));
      await tester.pumpAndSettle();

      // Card row removed; searchable engine selector auto-picks CODEX_CLI because ANTIGRAVITY is exhausted
      expect(find.byKey(const Key('videoAgent.providerRow')), findsNothing);
      final selectorFinder = find.byKey(const Key('videoAgent.engineSelector'));
      expect(selectorFinder, findsOneWidget);
      expect(find.descendant(of: selectorFinder, matching: find.text('OpenAI Codex CLI')), findsOneWidget);

      // Open app-launcher Configure CLI sheet & switch directly to OpenCode Free icon
      await tester.tap(selectorFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cliAgents.searchInput')), findsNothing);
      await tester.tap(find.byKey(const Key('cliAgents.item.OPENCODE')));
      await tester.pumpAndSettle();

      expect(find.descendant(of: selectorFinder, matching: find.text('OpenCode')), findsOneWidget);
    });

    testWidgets('Continue From Checkpoint uses existing searchable CliAgentsManagerSheet instead of 9 Sign in new buttons', (tester) async {
      final futureReset = DateTime.now().add(const Duration(days: 2, hours: 23));
      final fakeApi = _CapturingVideoAgentApi();
      final snap = VideoAgentAccountsSnapshot(
        accounts: [
          VideoAgentAccount(
            provider: VideoAgentProvider.antigravity,
            connected: true,
            status: 'CONNECTED',
            isDefault: true,
            quotaExhausted: true,
            quotaResetAt: futureReset,
          ),
          VideoAgentAccount(
            provider: VideoAgentProvider.devin,
            connected: true,
            status: 'CONNECTED',
            isDefault: false,
          ),
          VideoAgentAccount(
            provider: VideoAgentProvider.opencode,
            connected: true,
            status: 'CONNECTED',
            isDefault: false,
          ),
        ],
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
      );
      const pausedJob = VideoRenderJob(
        id: 'job_paused_ckpt',
        projectId: 'proj_1',
        provider: VideoAgentProvider.antigravity,
        prompt: 'Paused render checkpoint test',
        status: 'FAILED',
        errorCode: 'AGENT_QUOTA_REACHED',
        progressPercent: 48,
        hasSourceBundle: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(fakeApi),
            videoAgentAccountsProvider.overrideWith((ref) async => snap),
            activeVideoAgentProjectIdProvider.overrideWithValue('proj_1'),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (ctx, ref, _) => ElevatedButton(
                  onPressed: () => resumeOrSwitchAccountForJob(ctx, ref, pausedJob),
                  child: const Text('Resume Trigger'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Resume Trigger'));
      await tester.pumpAndSettle();

      expect(find.text('Continue From Checkpoint'), findsOneWidget);
      expect(find.textContaining('Sign in new'), findsNothing);
      expect(find.byKey(const Key('videoAgent.resumeChooseCliBtn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('videoAgent.resumeChooseCliBtn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cliAgents.appsGrid')), findsOneWidget);
      await tester.tap(find.byKey(const Key('cliAgents.item.OPENCODE')));
      await tester.pumpAndSettle();
      expect(fakeApi.lastResumedProvider, VideoAgentProvider.opencode);
    });

    testWidgets('Create2dVideoSheet uploads <= 280 MB clips directly without pre-compression and surfaces failure + Retry',
        (tester) async {
      final tmp = Directory.systemTemp.createTempSync('trimqa_direct_35mb_');
      try {
        final normalClip = File('${tmp.path}/normal_35mb.mp4');
        final raf = normalClip.openSync(mode: FileMode.write);
        raf.truncateSync(35 * 1024 * 1024); // 35 MB (well below 280 MB compress threshold)
        raf.closeSync();

        bool compressCalled = false;
        MediaEngineService.testCompressVideoOverride = ({
          required String sourcePath,
          required String destPath,
          int maxBytes = 280 * 1024 * 1024,
          int maxChunks = 3,
          void Function(double progress)? onProgress,
        }) async {
          compressCalled = true;
          return (paths: [sourcePath], compressed: false, chunked: false, totalBytes: 35 * 1024 * 1024);
        };

        final snap = VideoAgentAccountsSnapshot(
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

        int uploadAttempts = 0;
        final failThenPassApi = _FailingOnceVideoAgentApi(() {
          uploadAttempts++;
          return uploadAttempts == 1;
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              videoAgentApiProvider.overrideWithValue(failThenPassApi),
              videoAgentAccountsProvider.overrideWith((ref) async => snap),
              videoAgentSkillsProvider.overrideWith((ref) async => const VideoSkillsCatalog(skills: [], categories: [])),
              videoAgentStylesProvider.overrideWith((ref) async => const []),
              videoRenderJobsProvider.overrideWith((ref) async => const []),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Create2dVideoSheet(
                  snapshot: snap,
                  projectId: 'p1',
                  initialAttachmentPaths: [normalClip.path],
                ),
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();

        expect(compressCalled, isFalse);
        expect(find.byKey(const Key('videoAgent.retryUploadBtn')), findsOneWidget);
        expect(find.textContaining('Storage upload rejected'), findsOneWidget);

        await tester.tap(find.byKey(const Key('videoAgent.retryUploadBtn')));
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();

        expect(uploadAttempts, equals(2));
        expect(find.byKey(const Key('videoAgent.retryUploadBtn')), findsNothing);
      } finally {
        MediaEngineService.testCompressVideoOverride = null;
        tmp.deleteSync(recursive: true);
      }
    });

    test('VideoAgentApi falls back to single-PUT presign when multipart chunk upload fails under 300 MB', () async {
      final tmp = Directory.systemTemp.createTempSync('trimqa_mp_fallback_');
      try {
        final file = File('${tmp.path}/fallback_30mb.mp4');
        const totalBytes = 30 * 1024 * 1024;
        final raf = file.openSync(mode: FileMode.write);
        raf.truncateSync(totalBytes);
        raf.closeSync();

        bool singlePutCalled = false;
        bool aborted = false;
        final kv = InMemoryKeyValueStore(const {
          'auth.accessToken': 'tok_1',
          'auth.refreshToken': 'ref_1',
        });

        final controlAdapter = _LambdaHttpAdapter((opts, _) async {
          if (opts.path.endsWith('/uploads/multipart/start')) {
            return ResponseBody.fromString(
              jsonEncode({
                'success': true,
                'key': 'video-agent-uploads/u1/mp2/fallback_30mb.mp4',
                'uploadId': 'up_fail_1',
                'partSizeBytes': 16 * 1024 * 1024,
                'parts': [
                  {'partNumber': 1, 'uploadUrl': 'https://r2.test/mp_part1'},
                  {'partNumber': 2, 'uploadUrl': 'https://r2.test/mp_part2'},
                ],
                'asset': {
                  'key': 'video-agent-uploads/u1/mp2/fallback_30mb.mp4',
                  'url': 'https://cdn.test/mp_fallback.mp4',
                  'category': 'video',
                  'filename': 'fallback_30mb.mp4',
                  'mimeType': 'video/mp4',
                  'sizeBytes': totalBytes,
                },
              }),
              201,
              headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
            );
          }
          if (opts.path.endsWith('/uploads/multipart/abort')) {
            aborted = true;
            return ResponseBody.fromString('{"success":true}', 200);
          }
          if (opts.path.endsWith('/uploads/presign')) {
            return ResponseBody.fromString(
              jsonEncode({
                'success': true,
                'method': 'PUT',
                'uploadUrl': 'https://r2.test/single_put_ok',
                'asset': {
                  'key': 'video-agent-uploads/u1/single/fallback_30mb.mp4',
                  'url': 'https://cdn.test/single_put_ok.mp4',
                  'category': 'video',
                  'filename': 'fallback_30mb.mp4',
                  'mimeType': 'video/mp4',
                  'sizeBytes': totalBytes,
                },
              }),
              201,
              headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
            );
          }
          return ResponseBody.fromString('{}', 200);
        });

        final directDio = Dio()..httpClientAdapter = _LambdaHttpAdapter((opts, _) async {
          if (opts.path.contains('mp_part')) {
            return ResponseBody.fromString(
              '<Error><Code>SignatureDoesNotMatch</Code><Message>bad sig</Message></Error>',
              403,
            );
          }
          if (opts.path.contains('single_put_ok')) {
            singlePutCalled = true;
            return ResponseBody.fromString('', 200);
          }
          return ResponseBody.fromString('', 404);
        });

        final client = ApiClient(baseUrl: 'https://api.test', tokens: TokenStore(kv), adapter: controlAdapter);
        final api = VideoAgentApi(client, directDio);
        final asset = await api.uploadAttachment(
          filePath: file.path,
          filename: 'fallback_30mb.mp4',
        );

        expect(aborted, isTrue);
        expect(singlePutCalled, isTrue);
        expect(asset.key, 'video-agent-uploads/u1/single/fallback_30mb.mp4');
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });

    testWidgets('Expanded 15 CLI providers and 8 Free BYOK Gateway Presets render cleanly in AgentConnectFlowSheet',
        (tester) async {
      expect(VideoAgentProvider.values.length, 15);
      expect(kFreeByokGateways.length, 8);
      expect(VideoAgentProvider.fromApi('kiro'), VideoAgentProvider.kiroCli);
      expect(VideoAgentProvider.fromApi('cline'), VideoAgentProvider.clineCli);
      expect(VideoAgentProvider.fromApi('goose'), VideoAgentProvider.gooseCli);
      expect(VideoAgentProvider.fromApi('qwen'), VideoAgentProvider.qwenCode);
      expect(VideoAgentProvider.fromApi('aider'), VideoAgentProvider.aiderCli);
      expect(VideoAgentProvider.fromApi('rovodev'), VideoAgentProvider.rovoDev);

      final fakeApi = _CapturingVideoAgentApi();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [videoAgentApiProvider.overrideWithValue(fakeApi)],
          child: const MaterialApp(
            home: Scaffold(
              body: AgentConnectFlowSheet(provider: VideoAgentProvider.clineCli),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Connect Cline CLI'), findsOneWidget);
      expect(find.text('AI Studio'), findsOneWidget);
      expect(find.text('OpenRouter'), findsOneWidget);
      expect(find.text('NVIDIA NIM'), findsOneWidget);
      expect(find.text('Cloudflare AI'), findsOneWidget);
      expect(find.text('Model Override (optional)'), findsOneWidget);
    });
  });
}

class _LambdaHttpAdapter implements HttpClientAdapter {
  _LambdaHttpAdapter(this._handler);
  final Future<ResponseBody> Function(RequestOptions options, Stream<List<int>>? requestStream) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      _handler(options, requestStream);

  @override
  void close({bool force = false}) {}
}

class _FailingOnceVideoAgentApi extends _CapturingVideoAgentApi {
  _FailingOnceVideoAgentApi(this._shouldFail);
  final bool Function() _shouldFail;

  @override
  Future<UploadedVideoAsset> uploadAttachment({
    required String filePath,
    List<int>? fileBytes,
    required String filename,
    String? nativeTaskId,
    void Function(int sent, int total)? onProgress,
  }) async {
    if (_shouldFail()) {
      throw Exception('Storage upload rejected (403 SignatureDoesNotMatch)');
    }
    return super.uploadAttachment(
      filePath: filePath,
      fileBytes: fileBytes,
      filename: filename,
      nativeTaskId: nativeTaskId,
      onProgress: onProgress,
    );
  }
}

class _CapturingVideoAgentApi extends _FakeVideoAgentApi {
  Map<String, dynamic>? lastInstructions;
  VideoAgentProvider? lastResumedProvider;
  String? lastRevisedParentJobId;
  String? lastRevisedStyleId;
  String? lastRevisedPrompt;
  Map<String, dynamic>? lastRevisedInstructions;
  final List<String> uploadedPaths = [];
  bool throwCreditErrorNextConnect = false;
  VideoAgentProvider? lastConnectedProvider;
  bool lastConnectedVerified = false;

  @override
  Future<VideoAgentAuthSession> startAuth(
    VideoAgentProvider provider, {
    String? projectId,
  }) async {
    return VideoAgentAuthSession(
      sessionId: 'sess_${provider.apiValue}',
      provider: provider,
      authUrl: 'https://auth.example.com/${provider.apiValue}',
      instructions: 'Sign in',
      expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      deviceCode: provider.supportsDeviceCode ? 'ABCD-9876' : null,
      authFlowType: provider.supportsDeviceCode ? 'device_code' : 'oauth_code',
    );
  }

  @override
  Future<VideoAgentAuthStatus> getAuthStatus(
    VideoAgentProvider provider,
    String sessionId, {
    String? projectId,
  }) async {
    return VideoAgentAuthStatus(
      sessionId: sessionId,
      provider: provider,
      status: 'pending',
      completed: false,
      deviceCode: provider.supportsDeviceCode ? 'ABCD-9876' : null,
    );
  }

  @override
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
    if (throwCreditErrorNextConnect) {
      throw Exception('Credits are not available in this ${provider.displayName} account.');
    }
    lastConnectedProvider = provider;
    lastConnectedVerified = verify;
    return VideoAgentAccount(
      provider: provider,
      connected: true,
      status: 'CONNECTED',
      authMode: 'api_key',
      accountLabel: email ?? accountLabel,
      isDefault: false,
    );
  }

  @override
  Future<UploadedVideoAsset> uploadAttachment({
    required String filePath,
    List<int>? fileBytes,
    required String filename,
    String? nativeTaskId,
    void Function(int sent, int total)? onProgress,
  }) async {
    uploadedPaths.add(filePath);
    onProgress?.call(100, 100);
    final lower = filename.toLowerCase();
    final cat = (lower.endsWith('.mp3') || lower.endsWith('.m4a') || lower.endsWith('.wav'))
        ? 'audio'
        : ((lower.endsWith('.png') || lower.endsWith('.jpg') || lower.endsWith('.webp')) ? 'image' : 'video');
    return UploadedVideoAsset(
      key: 'video-agent-uploads/u1/${uploadedPaths.length}/$filename',
      url: 'https://cdn.example.com/$filename',
      category: cat,
      filename: filename,
      mimeType: cat == 'audio' ? 'audio/mpeg' : (cat == 'image' ? 'image/png' : 'video/mp4'),
      sizeBytes: 4096,
    );
  }

  @override
  Future<VideoRenderJob> createJob({
    required String prompt,
    VideoAgentProvider? provider = VideoAgentProvider.claudeCode,
    String? projectId,
    String? calendarPieceId,
    String? styleId,
    List<String>? skillIds = const [],
    List<UploadedVideoAsset>? sourceAssets = const [],
    Map<String, dynamic>? instructions = const {},
  }) async {
    lastInstructions = instructions;
    return VideoRenderJob(
      id: 'job_created_1',
      projectId: projectId,
      provider: provider ?? VideoAgentProvider.antigravity,
      prompt: prompt,
      status: 'QUEUED',
      progressPercent: 10,
    );
  }

  @override
  Future<VideoRenderJob> resumeJob({
    required String jobId,
    VideoAgentProvider? provider,
    String? prompt,
    String? projectId,
  }) async {
    lastResumedProvider = provider;
    return VideoRenderJob(
      id: jobId,
      projectId: projectId,
      provider: provider ?? VideoAgentProvider.opencode,
      prompt: prompt ?? 'Paused render checkpoint test',
      status: 'QUEUED',
      progressPercent: 48,
      hasSourceBundle: true,
    );
  }

  @override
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
    lastRevisedParentJobId = parentJobId;
    lastRevisedStyleId = styleId;
    lastRevisedPrompt = prompt;
    lastRevisedInstructions = instructions;
    return VideoRenderJob(
      id: 'job_revised_1',
      parentJobId: parentJobId,
      projectId: projectId,
      provider: provider ?? VideoAgentProvider.claudeCode,
      prompt: prompt,
      status: 'QUEUED',
      progressPercent: 0,
      hasSourceBundle: true,
      instructions: instructions ?? const {},
    );
  }

  @override
  Future<({String title, String caption})> generateSocialCopy(
    String jobId, {
    String? projectId,
    bool force = false,
  }) async {
    return (
      title: 'Why Viewers Drop in 3 Seconds',
      caption: 'Fix your opening 3 seconds to stop the swipe.\n\nSave this & follow for more. #creators',
    );
  }
}

class _DelayedUploadVideoAgentApi extends _CapturingVideoAgentApi {
  _DelayedUploadVideoAgentApi(this._uploadFuture);
  final Future<UploadedVideoAsset> _uploadFuture;
  final List<String> startedUploads = [];
  int resolvedUploads = 0;
  int createdJobsCount = 0;

  @override
  Future<UploadedVideoAsset> uploadAttachment({
    required String filePath,
    List<int>? fileBytes,
    required String filename,
    String? nativeTaskId,
    void Function(int sent, int total)? onProgress,
  }) async {
    startedUploads.add(filePath);
    onProgress?.call(45, 100);
    final res = await _uploadFuture;
    resolvedUploads++;
    return res;
  }

  @override
  Future<VideoRenderJob> createJob({
    required String prompt,
    VideoAgentProvider? provider = VideoAgentProvider.claudeCode,
    String? projectId,
    String? calendarPieceId,
    String? styleId,
    List<String>? skillIds = const [],
    List<UploadedVideoAsset>? sourceAssets = const [],
    Map<String, dynamic>? instructions = const {},
  }) async {
    createdJobsCount++;
    return super.createJob(
      prompt: prompt,
      provider: provider,
      projectId: projectId,
      calendarPieceId: calendarPieceId,
      styleId: styleId,
      skillIds: skillIds,
      sourceAssets: sourceAssets,
      instructions: instructions,
    );
  }
}

