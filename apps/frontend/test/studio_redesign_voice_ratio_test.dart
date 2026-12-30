import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/theme/app_theme.dart';
import 'package:social_studio_mobile/core/widgets/brand_logo.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/shared_content/content_viewer_sheet.dart';
import 'package:social_studio_mobile/features/studio/studio_screen.dart';
import 'package:social_studio_mobile/features/video_agent/data/video_agent_api.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';
import 'package:social_studio_mobile/features/video_agent/providers/video_agent_providers.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/render_job_status_card.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/render_jobs_section.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/video_versions_sheet.dart';
import 'package:video_player/video_player.dart';

class _FakeVideoAgentApi extends Fake implements VideoAgentApi {
  _FakeVideoAgentApi(this._versions);
  final List<VideoRenderVersion> _versions;
  final List<({String jobId, String? projectId, bool deleteFamily})> deletedCalls = [];

  @override
  Future<({String rootJobId, String rootPrompt, int versionCount, List<VideoRenderVersion> versions})> getJobVersions(
    String jobId, {
    String? projectId,
  }) async =>
      (
        rootJobId: 'job_v1',
        rootPrompt: '5 AI video hooks that stop scrolling',
        versionCount: _versions.length,
        versions: _versions,
      );

  @override
  Future<void> deleteJob(String jobId, {String? projectId, bool deleteFamily = false}) async {
    deletedCalls.add((jobId: jobId, projectId: projectId, deleteFamily: deleteFamily));
  }
}

class _FakeVideoPlayerController extends Fake implements VideoPlayerController {
  _FakeVideoPlayerController(VideoPlayerValue initialValue) : _notifier = ValueNotifier(initialValue);

  final ValueNotifier<VideoPlayerValue> _notifier;

  @override
  VideoPlayerValue get value => _notifier.value;

  @override
  void addListener(VoidCallback listener) => _notifier.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _notifier.removeListener(listener);

  @override
  Future<void> dispose() async {
    _notifier.dispose();
  }
}

void main() {
  group('Studio Redesign, Voice Language Auto-Routing & Version Lineage', () {
    test('kVideoAgentVoices includes auto and Indian/Hinglish neural & offline voices', () {
      expect(kAllowedVideoVoiceIds, containsAll(<String>[
        'auto',
        'gemini_in_kabir',
        'gemini_in_ananya',
        'gemini_in_aarav',
        'gemini_in_meera',
        'edge_in_prabhat',
        'edge_in_neerja',
        'edge_in_madhur',
        'edge_in_swara',
        'rohan',
        'pratham',
        'priyamvada',
      ]));
    });

    test('VideoRenderJob parses family version lineage and cleanFirstLineTitle', () {
      final job = VideoRenderJob.fromJson({
        'id': 'job_v2',
        'parentJobId': 'job_v1',
        'provider': 'ANTIGRAVITY',
        'prompt': 'Make captions bigger',
        'status': 'COMPLETED',
        'progressPercent': 100,
        'versionNumber': 2,
        'versionCount': 2,
        'isRevised': true,
        'instructions': {
          'rootJobId': 'job_v1',
          'rootPrompt': '# Clinic Growth Tips\nExplain 3 hooks clearly',
          'voiceId': 'auto',
          'aspectRatio': '9:16',
        },
        'versions': [
          {
            'id': 'job_v2',
            'parentJobId': 'job_v1',
            'rootJobId': 'job_v1',
            'versionNumber': 2,
            'isOriginal': false,
            'isRevised': true,
            'prompt': 'Make captions bigger',
            'editPrompt': 'Make captions bigger with bold orange keywords',
            'changedFields': ['Captions', 'Hook'],
            'status': 'COMPLETED',
            'progressPercent': 100,
            'outputVideoUrl': 'https://cdn.example/v2.mp4',
          },
          {
            'id': 'job_v1',
            'rootJobId': 'job_v1',
            'versionNumber': 1,
            'isOriginal': true,
            'isRevised': false,
            'prompt': '# Clinic Growth Tips\nExplain 3 hooks clearly',
            'editPrompt': '# Clinic Growth Tips\nExplain 3 hooks clearly',
            'status': 'COMPLETED',
            'progressPercent': 100,
            'outputVideoUrl': 'https://cdn.example/v1.mp4',
          },
        ],
      });

      expect(job.rootJobId, 'job_v1');
      expect(job.cleanFirstLineTitle, 'Clinic Growth Tips');
      expect(job.isRevision, isTrue);
      expect(job.versionNumber, 2);
      expect(job.versionCount, 2);
      expect(job.versions, hasLength(2));
      expect(job.versions.first.changedFields, ['Captions', 'Hook']);

      final calendarJob = VideoRenderJob.fromJson({
        'id': 'cal_job_1',
        'provider': 'ANTIGRAVITY',
        'prompt':
            'Create a polished 60-second 2D animated video matching this content calendar entry.\n\nTitle/Hook: 3 Dental Myths in India',
        'status': 'COMPLETED',
        'progressPercent': 100,
      });
      expect(calendarJob.cleanFirstLineTitle, '3 Dental Myths in India');
    });

    testWidgets('RenderJobsSection consolidates same-family revisions into 1 card & renders Trimqa logo on active job',
        (tester) async {
      final now = DateTime.now();
      final activeFamilyV2 = VideoRenderJob(
        id: 'job_v2',
        parentJobId: 'job_v1',
        provider: VideoAgentProvider.antigravity,
        prompt: 'Make captions punchier',
        status: 'RENDERING',
        progressPercent: 48,
        progressMessage: 'Upscaling video to sharp 1080p...',
        outputVideoUrl: null,
        isRevisedOverride: true,
        versionNumber: 2,
        versionCount: 2,
        instructions: const {
          'rootJobId': 'job_v1',
          'rootPrompt': 'Hinglish clinic marketing guide\nSecond line details',
        },
        queuedAt: now,
        updatedAt: now,
      );
      final staleDuplicateSameFamily = VideoRenderJob(
        id: 'job_v1',
        provider: VideoAgentProvider.antigravity,
        prompt: 'Hinglish clinic marketing guide\nSecond line details',
        status: 'COMPLETED',
        progressPercent: 100,
        outputVideoUrl: 'https://cdn.example/v1.mp4',
        instructions: const {
          'rootJobId': 'job_v1',
          'rootPrompt': 'Hinglish clinic marketing guide\nSecond line details',
        },
        queuedAt: now.subtract(const Duration(minutes: 15)),
        completedAt: now.subtract(const Duration(minutes: 12)),
        updatedAt: now.subtract(const Duration(minutes: 12)),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoRenderJobsProvider.overrideWith((_) async => [activeFamilyV2, staleDuplicateSameFamily]),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: RenderJobsSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Only 1 card shown for the family (no duplicate cards on revise!)
      expect(find.byType(RenderJobStatusCard), findsOneWidget);
      expect(find.byType(BrandLogoIcon), findsOneWidget);
      expect(find.text('48%'), findsOneWidget);
      expect(find.text('v2'), findsOneWidget);
      expect(find.text('Upscaling video to sharp 1080p...'), findsOneWidget);
    });

    testWidgets('Tap opens Action sheet -> Video Versions -> Version Detail; Long-press opens Video Versions directly',
        (tester) async {
      final now = DateTime.now();
      final jobWithVersions = VideoRenderJob(
        id: 'job_v2',
        parentJobId: 'job_v1',
        provider: VideoAgentProvider.antigravity,
        prompt: 'Increase font size & speed up hook',
        status: 'COMPLETED',
        progressPercent: 100,
        outputVideoUrl: 'https://cdn.example/v2.mp4',
        isRevisedOverride: true,
        versionNumber: 2,
        versionCount: 2,
        instructions: const {
          'rootJobId': 'job_v1',
          'rootPrompt': '5 AI video hooks that stop scrolling',
        },
        versions: [
          VideoRenderVersion(
            id: 'job_v2',
            parentJobId: 'job_v1',
            rootJobId: 'job_v1',
            versionNumber: 2,
            isOriginal: false,
            isRevised: true,
            prompt: 'Increase font size & speed up hook',
            editPrompt: 'Increase font size & speed up hook',
            changedFields: const ['Hook', 'Captions'],
            aspectRatio: '9:16',
            voiceId: 'gemini_in_kabir',
            styleName: 'clean_white_orange',
            outputVideoUrl: 'https://cdn.example/v2.mp4',
            createdAt: now.subtract(const Duration(minutes: 5)),
            completedAt: now.subtract(const Duration(minutes: 2)),
          ),
          VideoRenderVersion(
            id: 'job_v1',
            rootJobId: 'job_v1',
            versionNumber: 1,
            isOriginal: true,
            isRevised: false,
            prompt: '5 AI video hooks that stop scrolling',
            editPrompt: '5 AI video hooks that stop scrolling',
            aspectRatio: '9:16',
            voiceId: 'auto',
            outputVideoUrl: 'https://cdn.example/v1.mp4',
            createdAt: now.subtract(const Duration(minutes: 25)),
            completedAt: now.subtract(const Duration(minutes: 20)),
          ),
        ],
        queuedAt: now.subtract(const Duration(minutes: 5)),
        completedAt: now.subtract(const Duration(minutes: 2)),
        updatedAt: now.subtract(const Duration(minutes: 2)),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(_FakeVideoAgentApi(jobWithVersions.versions)),
            videoRenderJobsProvider.overrideWith((_) async => [jobWithVersions]),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const Scaffold(
              body: SingleChildScrollView(child: RenderJobsSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap card -> Action sheet (no X close icon)
      await tester.tap(find.byKey(const Key('studio.renderCard.job_v2')));
      await tester.pumpAndSettle();
      expect(find.byType(StudioVideoActionsSheet), findsOneWidget);
      expect(find.byKey(const Key('studioVideoActions.watch')), findsOneWidget);
      expect(find.byKey(const Key('studioVideoActions.revise')), findsOneWidget);
      expect(find.byKey(const Key('studioVideoActions.versions')), findsOneWidget);
      expect(find.byIcon(Icons.close_rounded), findsNothing);

      // Tap Video Versions -> VideoVersionsSheet -> Tap v1 -> VideoVersionDetailSheet
      await tester.tap(find.byKey(const Key('studioVideoActions.versions')));
      await tester.pumpAndSettle();
      expect(find.byType(VideoVersionsSheet), findsOneWidget);
      expect(find.text('Video Versions (2)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('videoVersion.row.2')));
      await tester.pumpAndSettle();
      expect(find.byType(VideoVersionDetailSheet), findsOneWidget);
      expect(find.text('Increase font size & speed up hook'), findsWidgets);
      expect(find.text('Hook'), findsOneWidget);
      expect(find.byKey(const Key('videoVersionDetail.watchBtn')), findsOneWidget);

      // Pop back and test Long-Press on card
      Navigator.of(tester.element(find.byType(VideoVersionDetailSheet))).pop();
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(VideoVersionsSheet))).pop();
      await tester.pumpAndSettle();

      await tester.longPress(find.byKey(const Key('studio.renderCard.job_v2')));
      await tester.pumpAndSettle();
      expect(find.byType(VideoVersionsSheet), findsOneWidget);
    });

    testWidgets('StudioScreen reveals icon-only radial tools closely hugging + with no text labels',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoRenderJobsProvider.overrideWith((_) async => const <VideoRenderJob>[]),
            videoAgentAccountsProvider.overrideWith(
              (_) async => const VideoAgentAccountsSnapshot(accounts: [], hasConnectedAgent: false),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const StudioScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('studio.fabPlus')), findsOneWidget);
      expect(find.byKey(const Key('studio.fab.ai2d')), findsNothing);

      // Tapping floating + reveals all 4 circular icon-only buttons hugging the + button
      await tester.tap(find.byKey(const Key('studio.fabPlus')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studio.fab.ai2d')), findsOneWidget);
      expect(find.byKey(const Key('studio.fab.shoot')), findsOneWidget);
      expect(find.byKey(const Key('studio.fab.videoEditor')), findsOneWidget);
      expect(find.byKey(const Key('studio.fab.autoClipper')), findsOneWidget);
      // Icon-only: no text labels or COMING SOON badges rendered underneath
      expect(find.text('Shoot'), findsNothing);
      expect(find.text('AI Studio'), findsNothing);
      expect(find.text('Editor'), findsNothing);
      expect(find.text('Clipper'), findsNothing);
      expect(find.text('AI 2D Studio'), findsNothing);
      expect(find.text('COMING SOON'), findsNothing);

      final mainCenter = tester.getCenter(find.byKey(const Key('studio.fabPlus')));
      for (final keyStr in [
        'studio.fab.ai2d',
        'studio.fab.shoot',
        'studio.fab.videoEditor',
        'studio.fab.autoClipper',
      ]) {
        final itemCenter = tester.getCenter(find.byKey(Key(keyStr)));
        final dist = (itemCenter - mainCenter).distance;
        expect(dist, lessThanOrEqualTo(96.0));
      }
    });

    testWidgets('Tapping Delete Video on a failed Studio card confirms and permanently deletes via API without disposed ref error',
        (tester) async {
      final fakeApi = _FakeVideoAgentApi(const []);
      final failedJob = VideoRenderJob(
        id: 'fail_del_1',
        projectId: 'p1',
        provider: VideoAgentProvider.antigravity,
        prompt: 'Broken Clip To Delete',
        status: 'FAILED',
        progressPercent: 40,
        errorMessage: 'Sandbox failed',
        queuedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeVideoAgentProjectIdProvider.overrideWithValue('p1'),
            videoAgentApiProvider.overrideWithValue(fakeApi),
            videoRenderJobsProvider.overrideWith((_) async => [failedJob]),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const Scaffold(
              body: SingleChildScrollView(child: RenderJobsSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('studio.renderCard.fail_del_1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studioVideoActions.delete')), findsOneWidget);

      await tester.tap(find.byKey(const Key('studioVideoActions.delete')));
      await tester.pumpAndSettle();
      expect(find.text('Delete video?'), findsOneWidget);

      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();

      expect(fakeApi.deletedCalls, hasLength(1));
      expect(fakeApi.deletedCalls.first.jobId, 'fail_del_1');
      expect(fakeApi.deletedCalls.first.projectId, 'p1');
      expect(fakeApi.deletedCalls.first.deleteFamily, isTrue);
      expect(find.text('Broken Clip To Delete'), findsNothing);
    });

    testWidgets('Failed Studio card shows exact error reason & Switch Model in sheet, and deduplicates duplicate failed cards',
        (tester) async {
      final now = DateTime.now();
      final fail1 = VideoRenderJob(
        id: 'fail_dup_1',
        projectId: 'p1',
        provider: VideoAgentProvider.githubCopilot,
        prompt: 'Stop Using ChatGPT Like a Search Engine',
        status: 'FAILED',
        progressPercent: 18,
        errorCode: 'Sandbox render failed (exit 1)',
        errorMessage: 'CLI native addon could not load inside sandbox (/tmp noexec). Retry or switch AI model.',
        queuedAt: now.subtract(const Duration(minutes: 2)),
      );
      final fail2 = VideoRenderJob(
        id: 'fail_dup_2',
        projectId: 'p1',
        provider: VideoAgentProvider.githubCopilot,
        prompt: 'Stop Using ChatGPT Like a Search Engine',
        status: 'FAILED',
        progressPercent: 0,
        errorMessage: 'Older duplicate attempt',
        queuedAt: now.subtract(const Duration(minutes: 5)),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoRenderJobsProvider.overrideWith((_) async => [fail1, fail2]),
            videoAgentAccountsProvider.overrideWith(
              (_) async => const VideoAgentAccountsSnapshot(accounts: [], hasConnectedAgent: false),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const Scaffold(
              body: SingleChildScrollView(child: RenderJobsSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Only 1 consolidated card is shown for identical standalone failed attempts
      expect(find.byType(RenderJobStatusCard), findsOneWidget);
      expect(find.byKey(const Key('studio.renderCard.fail_dup_1')), findsOneWidget);
      expect(find.byKey(const Key('studio.renderCard.fail_dup_2')), findsNothing);

      // Tapping card reveals exact failure reason box + Continue Video + Switch Model
      await tester.tap(find.byKey(const Key('studio.renderCard.fail_dup_1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studioVideoActions.errorBox')), findsOneWidget);
      expect(
        find.text('CLI native addon could not load inside sandbox (/tmp noexec). Retry or switch AI model.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('studioVideoActions.resume')), findsOneWidget);
      expect(find.byKey(const Key('studioVideoActions.switchModel')), findsOneWidget);
      expect(find.text('Switch Model'), findsOneWidget);
    });

    testWidgets('Studio renders 3 cards per row in 9:16 ratio without Ready tag, Play overlay, Watch Video, or 3-dot, and places History below Search',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now();
      final jobs = [
        for (int i = 1; i <= 3; i++)
          VideoRenderJob(
            id: 'done_$i',
            provider: VideoAgentProvider.kiloCode,
            prompt: 'Solo Creator vs Media Agency #$i',
            status: 'COMPLETED',
            progressPercent: 100,
            durationMs: 54000,
            outputVideoUrl: 'https://cdn.example/v$i.mp4',
            queuedAt: now.subtract(Duration(hours: i)),
            completedAt: now.subtract(Duration(minutes: 40)),
          ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoRenderJobsProvider.overrideWith((_) async => jobs),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const Scaffold(
              body: SingleChildScrollView(child: RenderJobsSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Header clutter removed, History placed below Search bar
      expect(find.text('AI Videos'), findsNothing);
      final searchRect = tester.getRect(find.byKey(const Key('studio.rendersSearchInput')));
      final historyRect = tester.getRect(find.byKey(const Key('studio.historyBtn')));
      expect(historyRect.top, greaterThanOrEqualTo(searchRect.bottom - 2));

      // All 3 cards sit in the same horizontal row with true 9:16 thumbnails
      expect(find.byType(RenderJobStatusCard), findsNWidgets(3));
      final r1 = tester.getRect(find.byKey(const Key('studio.renderCard.done_1')));
      final r2 = tester.getRect(find.byKey(const Key('studio.renderCard.done_2')));
      final r3 = tester.getRect(find.byKey(const Key('studio.renderCard.done_3')));
      expect(r1.top, closeTo(r2.top, 2.0));
      expect(r2.top, closeTo(r3.top, 2.0));

      final thumbSize = tester.getSize(
        find.descendant(
          of: find.byKey(const Key('studio.renderCard.done_1')),
          matching: find.byType(AspectRatio),
        ).first,
      );
      expect(thumbSize.width / thumbSize.height, closeTo(9 / 16, 0.03));

      // Full-bleed 9:16 card (zero extra black footer below thumbnail)
      expect(r1.height, closeTo(thumbSize.height + 2.0, 3.0));

      // Card chrome removed: no Ready badge, no Play overlay icon, no Watch Video button, no 3-dot icon
      expect(find.text('Ready to watch'), findsNothing);
      expect(find.text('Watch Video'), findsNothing);
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
      expect(find.byIcon(Icons.more_horiz_rounded), findsNothing);
      expect(find.byIcon(Icons.more_vert_rounded), findsNothing);

      // Top-left small readable created date | time + provider below it
      final createdWidget = tester.widget<Text>(find.byKey(const Key('studio.renderCard.created.done_1')));
      expect(createdWidget.data, contains('|'));
      final createdRect = tester.getRect(find.byKey(const Key('studio.renderCard.created.done_1')));
      final providerRect = tester.getRect(find.byKey(const Key('studio.renderCard.provider.done_1')));
      expect(createdRect.top - r1.top, lessThan(20));
      expect(providerRect.top, greaterThan(createdRect.top));
      expect(find.text('Kilo Code'), findsNWidgets(3));

      // Single-line truncated title in bottom shadow
      final titleFinder = find.byKey(const Key('studio.renderCard.title.done_1'));
      final titleWidget = tester.widget<Text>(titleFinder);
      expect(titleWidget.maxLines, 1);
      expect(titleWidget.overflow, TextOverflow.ellipsis);
      expect(tester.getRect(titleFinder).bottom, greaterThan(r1.center.dy));

      // Tap card -> opens main StudioVideoActionsSheet with Watch, Revise, Versions, Share, Delete
      await tester.tap(find.byKey(const Key('studio.renderCard.done_1')));
      await tester.pumpAndSettle();
      expect(find.byType(StudioVideoActionsSheet), findsOneWidget);
      expect(find.byKey(const Key('studioVideoActions.watch')), findsOneWidget);
      expect(find.byKey(const Key('studioVideoActions.revise')), findsOneWidget);
      expect(find.byKey(const Key('studioVideoActions.versions')), findsOneWidget);
      expect(find.byKey(const Key('studioVideoActions.share')), findsOneWidget);
      expect(find.byKey(const Key('studioVideoActions.delete')), findsOneWidget);
    });

    testWidgets('ContentViewerSheet preserves native 9:16 portrait video ratio and removes X close icon',
        (tester) async {
      final fakeCtrl = _FakeVideoPlayerController(
        const VideoPlayerValue(
          duration: Duration(seconds: 22),
          position: Duration(seconds: 4),
          size: Size(1080, 1920),
          isInitialized: true,
        ),
      );
      final videoItem = VaultItem(
        id: 'vid_portrait',
        name: 'VID-20261207-WA0000.mp4',
        type: VaultItemType.video,
        r2Url: 'https://r2.example/portrait.mp4',
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ContentViewerSheet(
                target: ContentViewerTarget.vaultItem(projectId: '', item: videoItem),
                videoControllerOverride: fakeCtrl,
                videoSurfaceBuilder: (_, _) => const ColoredBox(
                  key: Key('test.videoSurface'),
                  color: Colors.black,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.close_rounded), findsNothing);
      final surfaceSize = tester.getSize(find.byKey(const Key('test.videoSurface')));
      // Must retain true vertical portrait proportion (width / height ~= 9/16 = 0.5625), not squished to full width
      expect(surfaceSize.width / surfaceSize.height, closeTo(9 / 16, 0.03));
      expect(surfaceSize.width, lessThan(surfaceSize.height));
    });
  });
}
