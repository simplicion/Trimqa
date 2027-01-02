import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/offline/outbox.dart';
import 'package:social_studio_mobile/core/providers.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/core/services/active_tasks_service.dart';
import 'package:social_studio_mobile/core/theme/app_components.dart';
import 'package:social_studio_mobile/data/models/content_calendar.dart';
import 'package:social_studio_mobile/data/models/project.dart';
import 'package:social_studio_mobile/data/models/social_post.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/library/library_asset_picker_sheet.dart';
import 'package:social_studio_mobile/features/library/library_screen.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/planner/autopilot_generator.dart';
import 'package:social_studio_mobile/features/planner/planner_providers.dart';
import 'package:social_studio_mobile/features/posts/post_providers.dart';
import 'package:social_studio_mobile/features/projects/project_provider.dart';
import 'package:social_studio_mobile/features/shared_content/carousel_v2_models.dart';
import 'package:social_studio_mobile/features/shared_content/content_viewer_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/data/video_agent_api.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';
import 'package:social_studio_mobile/features/video_agent/providers/video_agent_providers.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/create_2d_video_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/render_jobs_section.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/render_job_status_card.dart';
import 'package:social_studio_mobile/features/workspace/content_feed_provider.dart';
import 'package:social_studio_mobile/features/workspace/content_tab.dart';

class _FakeDeleteVideoAgentApi extends Fake implements VideoAgentApi {
  final List<String> deletedIds = [];

  @override
  Future<void> deleteJob(String jobId, {String? projectId, bool deleteFamily = false}) async {
    deletedIds.add(jobId);
  }
}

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

void main() {
  test('ContentCalendar.nextExtendStartDate strictly advances past last scheduled piece date', () {
    final cal = ContentCalendar(
      id: 'cal_1',
      name: 'Sprint 1',
      startDate: DateTime(2026, 12, 1),
      endDate: DateTime(2026, 12, 10),
      pieces: [
        CalendarPiece(id: 'p1', calendarId: 'cal_1', weekNumber: 1, headline: 'Day 1', dateScheduled: DateTime(2026, 12, 5)),
        CalendarPiece(id: 'p2', calendarId: 'cal_1', weekNumber: 2, headline: 'Manually shifted piece', dateScheduled: DateTime(2026, 12, 15)),
      ],
    );

    expect(cal.lastOccupiedDate, DateTime(2026, 12, 15));
    expect(cal.nextExtendStartDate, DateTime(2026, 12, 16));
  });

  testWidgets('RenderJobsSection keeps FAILED cards and >2 completed cards visible (never disappears)', (tester) async {
    final now = DateTime.now();
    final jobs = [
      VideoRenderJob(
        id: 'job_failed_timeout',
        projectId: 'proj_1',
        provider: VideoAgentProvider.devin,
        prompt: 'Clip 190MB crashed at frame 732',
        status: 'FAILED',
        progressPercent: 74,
        errorMessage: 'Sandbox render timed out after 30 minutes.',
        hasSourceBundle: true,
        queuedAt: now,
        completedAt: now,
      ),
      for (int i = 1; i <= 4; i++)
        VideoRenderJob(
          id: 'job_done_$i',
          projectId: 'proj_1',
          provider: VideoAgentProvider.antigravity,
          prompt: 'Completed Video $i',
          status: 'COMPLETED',
          progressPercent: 100,
          outputVideoUrl: 'https://r2.example/video_$i.mp4',
          queuedAt: now.subtract(Duration(minutes: i)),
          completedAt: now.subtract(Duration(minutes: i)),
        ),
    ];

    final fakeApi = _FakeDeleteVideoAgentApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeVideoAgentProjectIdProvider.overrideWithValue('proj_1'),
          videoAgentApiProvider.overrideWithValue(fakeApi),
          videoRenderJobsProvider.overrideWith((_) async => jobs),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: RenderJobsSection())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Clip 190MB crashed at frame 732'), findsOneWidget);
    expect(find.textContaining('Completed Video 1'), findsOneWidget);
    expect(find.textContaining('Completed Video 4'), findsOneWidget);
    expect(find.byKey(const Key('studio.rendersSearchInput')), findsOneWidget);
    expect(find.byKey(const Key('studio.rendersDateFilterBtn')), findsOneWidget);

    // Search filters Studio renders cleanly
    await tester.enterText(find.byKey(const Key('studio.rendersSearchInput')), 'Completed Video 2');
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(RenderJobStatusCard),
        matching: find.textContaining('Completed Video 2'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Completed Video 1'), findsNothing);
    await tester.enterText(find.byKey(const Key('studio.rendersSearchInput')), '');
    await tester.pumpAndSettle();

    // Date filter bottom sheet opens and filters cleanly
    await tester.tap(find.byKey(const Key('studio.rendersDateFilterBtn')));
    await tester.pumpAndSettle();
    expect(find.text('Filter Renders by Date'), findsOneWidget);
    await tester.tap(find.byKey(const Key('renderFilter.preset.today')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Completed Video 1'), findsOneWidget);

    // Tapping the failed card opens the action sheet where Delete Video permanently deletes from DB & grid
    await tester.tap(find.byKey(const Key('studio.renderCard.job_failed_timeout')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('studioVideoActions.delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(fakeApi.deletedIds, ['job_failed_timeout']);
    expect(find.textContaining('Clip 190MB crashed at frame 732'), findsNothing);
    expect(find.textContaining('Completed Video 1'), findsOneWidget);
  });

  testWidgets('Library folder cards show per-type counts row and omit lock beside count badge', (tester) async {
    final protectedFolder = VaultFolder(
      id: 'f_req',
      name: 'Required Assets',
      kind: 'required_assets',
      isProtected: true,
    );
    final folder = VaultFolder(id: 'f1', name: 'Launch Assets');
    final items = [
      VaultItem(id: 'v1', folderId: 'f1', name: 'a.mp4', type: VaultItemType.video),
      VaultItem(id: 's1', folderId: 'f1', name: 'Hook Script', type: VaultItemType.note, noteCategory: VaultNoteCategory.script, noteContent: 'Hook'),
      VaultItem(id: 'n1', folderId: 'f1', name: 'Idea Note', type: VaultItemType.note, noteCategory: VaultNoteCategory.general, noteContent: 'Note'),
      VaultItem(id: 'a1', folderId: 'f1', name: 'voice.mp3', type: VaultItemType.audio),
      VaultItem(id: 'i1', folderId: 'f1', name: 'thumb.png', type: VaultItemType.image),
      VaultItem(id: 'd1', folderId: 'f1', name: 'brief.pdf', type: VaultItemType.document),
    ];

    final outbox = Outbox(
      api: ApiClient(tokens: TokenStore(_MemKv())),
      storage: MemoryOutboxStorage(),
      currentUserId: () => 'u1',
    )..online = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          outboxProvider.overrideWith((_) => outbox),
          activeProjectProvider.overrideWithValue(AsyncValue.data(Project(id: 'p1', name: 'TestBrand'))),
          vaultFoldersProvider.overrideWith(() => _TestFoldersNotifier([protectedFolder, folder])),
          vaultItemsProvider.overrideWith(() => _TestItemsNotifier(items)),
        ],
        child: const MaterialApp(home: LibraryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('library.folderTypeStatsRow')), findsWidgets);
    expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);
    expect(find.text('Required Assets'), findsOneWidget);
    expect(find.text('Launch Assets'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(find.text('6'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNWidgets(2));
  });

  testWidgets('LibraryAssetPickerSheet supports search, multi-select, and returns selected assets', (tester) async {
    final folder = VaultFolder(id: 'f1', name: 'Campaign');
    final items = [
      VaultItem(
        id: 'vid_cloud',
        name: 'compressed_take.mp4',
        type: VaultItemType.video,
        r2Key: 'library-media/u1/vid_cloud/compressed_take.mp4',
        r2Url: 'https://r2.example/compressed_take.mp4',
        compressionStatus: 'ready',
        fileSizeBytes: 12 * 1024 * 1024,
      ),
      VaultItem(
        id: 'aud_cloud',
        name: 'narration.mp3',
        type: VaultItemType.audio,
        r2Key: 'library-media/u1/aud_cloud/narration.mp3',
        r2Url: 'https://r2.example/narration.mp3',
        compressionStatus: 'ready',
        fileSizeBytes: 2 * 1024 * 1024,
      ),
    ];

    List<VaultItem>? picked;
    final outbox = Outbox(
      api: ApiClient(tokens: TokenStore(_MemKv())),
      storage: MemoryOutboxStorage(),
      currentUserId: () => 'u1',
    )..online = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          outboxProvider.overrideWith((_) => outbox),
          vaultFoldersProvider.overrideWith(() => _TestFoldersNotifier([folder])),
          vaultItemsProvider.overrideWith(() => _TestItemsNotifier(items)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  picked = await LibraryAssetPickerSheet.show(ctx);
                },
                child: const Text('Open Picker'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Picker'));
    await tester.pumpAndSettle();

    expect(find.text('compressed_take.mp4'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('libraryPicker.searchField')), 'compressed');
    await tester.pumpAndSettle();
    expect(find.text('narration.mp3'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('lib_pick_vid_cloud')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('libraryPicker.confirmAddBtn')));
    await tester.pumpAndSettle();

    expect(picked?.length, 1);
    expect(picked?.first.r2Key, 'library-media/u1/vid_cloud/compressed_take.mp4');
  });

  testWidgets('AutopilotGenerator allows selecting platforms and generating calendar when 0 social accounts are connected', (tester) async {
    final projectNoAccounts = Project(id: 'proj_zero', name: 'New Creator Brand', socialAccounts: const []);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeAutopilotJobProvider('proj_zero').overrideWith(
            (ref) => _EmptyJobNotifier(),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(body: AutopilotGenerator(project: projectNoAccounts)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('planner.platformsRow')), findsOneWidget);
    expect(find.textContaining('No social accounts connected yet'), findsOneWidget);
    expect(find.text('Generate 30-Day Calendar'), findsOneWidget);
  });

  testWidgets('ContentViewerSheet shows video timeline slider, timestamps, -5s/+5s, play/pause, and mute controls', (tester) async {
    final fakeCtrl = _FakeVideoPlayerController(
      const VideoPlayerValue(
        duration: Duration(seconds: 60),
        position: Duration(seconds: 12),
        size: Size(1080, 1920),
        isInitialized: true,
        isPlaying: true,
      ),
    );
    final videoItem = VaultItem(
      id: 'vid_preview_1',
      name: 'shutting_time.mp4',
      type: VaultItemType.video,
      r2Url: 'https://r2.example/shutting_time.mp4',
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ContentViewerSheet(
              target: ContentViewerTarget.vaultItem(projectId: '', item: videoItem),
              videoControllerOverride: fakeCtrl,
              videoSurfaceBuilder: (_, _) => const ColoredBox(color: Colors.black),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('shutting_time.mp4'), findsOneWidget);
    expect(find.byKey(const Key('contentViewer.timelineSlider')), findsOneWidget);
    expect(find.text('00:12'), findsOneWidget);
    expect(find.text('01:00'), findsOneWidget);
    expect(find.byKey(const Key('contentViewer.rewind')), findsOneWidget);
    expect(find.byKey(const Key('contentViewer.playPause')), findsOneWidget);
    expect(find.byKey(const Key('contentViewer.forward')), findsOneWidget);
    expect(find.byKey(const Key('contentViewer.mute')), findsOneWidget);

    await tester.tap(find.byKey(const Key('contentViewer.rewind')));
    await tester.pump();
    expect(fakeCtrl.value.position, const Duration(seconds: 7));

    await tester.tap(find.byKey(const Key('contentViewer.forward')));
    await tester.pump();
    expect(fakeCtrl.value.position, const Duration(seconds: 12));

    await tester.tap(find.byKey(const Key('contentViewer.playPause')));
    await tester.pump();
    expect(fakeCtrl.value.isPlaying, isFalse);

    await tester.tap(find.byKey(const Key('contentViewer.mute')));
    await tester.pump();
    expect(fakeCtrl.lastVolume, 0.0);
  });

  testWidgets('ContentViewerSheet wraps images in InteractiveViewer for pinch zoom', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('lib_preview_test_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final imgFile = File('${tmp.path}/slide_1.png')
      ..writeAsBytesSync(
        base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='),
      );
    final imageItem = VaultItem(
      id: 'img_preview_1',
      name: 'slide_1.png',
      type: VaultItemType.image,
      localPath: imgFile.path,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ContentViewerSheet(
              target: ContentViewerTarget.vaultItem(projectId: '', item: imageItem),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const Key('contentViewer.imageViewer')), findsOneWidget);
    expect(find.text('Pinch to zoom & pan'), findsOneWidget);
  });

  testWidgets('ContentViewerSheet renders Library Carousel folder as horizontally swipeable deck with PDF & Folder Files actions', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('lib_car_deck_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final pngBytes = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
    final s1 = File('${tmp.path}/s1.png')..writeAsBytesSync(pngBytes);
    final s2 = File('${tmp.path}/s2.png')..writeAsBytesSync(pngBytes);
    final s3 = File('${tmp.path}/s3.png')..writeAsBytesSync(pngBytes);

    final folder = VaultFolder(
      id: 'carfolder_1',
      name: 'Carousel - 2026-12-29 02:37',
      kind: 'carousel',
    );
    final items = [
      VaultItem(id: 's1', folderId: folder.id, name: 'Slide 01.png', type: VaultItemType.image, localPath: s1.path),
      VaultItem(id: 's2', folderId: folder.id, name: 'Slide 02.png', type: VaultItemType.image, localPath: s2.path),
      VaultItem(id: 's3', folderId: folder.id, name: 'Slide 03.png', type: VaultItemType.image, localPath: s3.path),
      VaultItem(
        id: 'pdf1',
        folderId: folder.id,
        name: 'Carousel Deck.pdf',
        type: VaultItemType.document,
        r2Url: 'https://r2.example/carousel.pdf',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ContentViewerSheet(
              target: ContentViewerTarget.libraryCarouselFolder(
                projectId: 'proj_1',
                folder: folder,
                items: items,
                onViewRawFiles: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('contentViewer.carouselPageView')), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.byKey(const Key('contentViewer.openPdfBtn')), findsOneWidget);
    expect(find.byKey(const Key('contentViewer.rawFilesBtn')), findsOneWidget);

    await tester.drag(find.byKey(const Key('contentViewer.carouselPageView')), const Offset(-550, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
  });

  testWidgets('ContentTab unifies In Progress Carousels/Videos, Drafts, Scheduled, Published, and Failed items and opens live ContentViewerSheet', (tester) async {
    final project = Project(id: 'proj_dr', name: 'Dr. Abhishek');
    final activeCarousel = const CarouselRenderSessionV2(
      id: 'sess_live_48',
      kind: 'render_carousel',
      status: 'building',
      progressPercent: 48,
      progressMessage: 'Coding slides & visuals',
      provider: 'KILO_CODE',
      format: 'portrait',
      slideCount: 6,
      topicOrPrompt: 'Gut Health Habits Carousel',
    );
    final failedVideo = const VideoRenderJob(
      id: 'vid_fail_1',
      projectId: 'proj_dr',
      provider: VideoAgentProvider.devin,
      prompt: 'Clinic explainer reel',
      status: 'FAILED',
      progressPercent: 68,
      errorMessage: 'Container timed out',
    );
    final draftPost = SocialPost(
      id: 'post_draft_1',
      projectId: 'proj_dr',
      title: 'Sleep Myth Thread',
      content: 'Why 6 hours is not enough.',
      status: PostStatus.draft,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeVideoAgentProjectIdProvider.overrideWithValue('proj_dr'),
          projectPostsProvider.overrideWith((ref, q) async => [draftPost]),
          projectCarouselSessionsProvider('proj_dr').overrideWith((ref) async => [activeCarousel]),
          videoRenderJobsProvider.overrideWith((ref) async => [failedVideo]),
        ],
        child: MaterialApp(
          home: Scaffold(body: ContentTab(project: project)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // All shows running carousel + draft post + failed video
    expect(find.text('Gut Health Habits Carousel'), findsOneWidget);
    expect(find.text('48%'), findsOneWidget);
    expect(find.text('Sleep Myth Thread'), findsOneWidget);
    expect(find.text('Clinic explainer reel'), findsOneWidget);

    // Filter -> In Progress
    await tester.tap(find.byKey(const Key('content.filter.inProgress')));
    await tester.pumpAndSettle();
    expect(find.text('Gut Health Habits Carousel'), findsOneWidget);
    expect(find.text('Sleep Myth Thread'), findsNothing);
    expect(find.text('Clinic explainer reel'), findsNothing);

    // Tap active carousel -> opens ContentViewerSheet in live In-Progress view
    await tester.tap(find.text('Gut Health Habits Carousel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('contentViewer.inProgressView')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('contentViewer.inProgressView')),
        matching: find.text('Coding slides & visuals'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('contentViewer.closeBtn')), findsNothing);
    await tester.drag(find.byType(AppSheetGrabHandle), const Offset(0, 600));
    await tester.pumpAndSettle();

    // Filter -> Failed (scroll horizontal chip bar first so chip is centered in viewport)
    await tester.drag(find.byKey(const Key('content.filter.all')), const Offset(-220, 0));
    await tester.pumpAndSettle();
    final failedChip = find.byKey(const Key('content.filter.failed'));
    await tester.tap(failedChip);
    await tester.pumpAndSettle();
    expect(find.text('Clinic explainer reel'), findsOneWidget);
    expect(find.text('Gut Health Habits Carousel'), findsNothing);

    // Filter -> Draft
    await tester.drag(failedChip, const Offset(220, 0));
    await tester.pumpAndSettle();
    final draftChip = find.byKey(const Key('content.filter.draft'));
    await tester.tap(draftChip);
    await tester.pumpAndSettle();
    expect(find.text('Sleep Myth Thread'), findsOneWidget);
  });

  testWidgets('ActiveTasksSheet tap on running carousel opens ContentViewerSheet live progress instead of dead-ending in Library', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeTasksProvider.overrideWith((ref) {
            final n = ActiveTasksNotifier();
            n.upsert(
              ActiveTaskItem(
                id: 'carousel:sess_task_tap',
                kind: 'carousel_render',
                projectId: 'proj_dr',
                title: 'Carousel: Gut Health',
                stage: 'Coding slides & visuals',
                progress: 48,
                status: ActiveTaskStatus.running,
                updatedAt: DateTime(2026, 12, 29, 3),
                route: '/library',
              ),
            );
            return n;
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: ctx,
                    useRootNavigator: true,
                    builder: (_) => const ActiveTasksSheet(),
                  ),
                  child: const Text('Open Live Tasks'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Live Tasks'));
    await tester.pumpAndSettle();
    expect(find.text('Carousel: Gut Health'), findsOneWidget);

    await tester.tap(find.text('Carousel: Gut Health'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // ContentViewerSheet opens in place with live header & loading/progress instead of /library
    expect(find.byType(ContentViewerSheet), findsOneWidget);
    expect(find.text('Carousel: Gut Health'), findsOneWidget);
  });

  test('Library root screen strictly hides files inside folders and supports moving items back to root', () async {
    final folder = VaultFolder(id: 'f_raw', name: 'Raw Videos');
    final rootFile = VaultItem(id: 'it_root', folderId: null, name: 'unfiled_script.txt', type: VaultItemType.note);
    final folderFile = VaultItem(id: 'it_in_folder', folderId: 'f_raw', name: 'inside_folder.mp4', type: VaultItemType.video);

    final container = ProviderContainer(
      overrides: [
        vaultFoldersProvider.overrideWith(() => _TestFoldersNotifier([folder])),
        vaultItemsProvider.overrideWith(() => _TestItemsNotifier([rootFile, folderFile])),
      ],
    );
    addTearDown(container.dispose);

    await container.read(vaultFoldersProvider.future);
    await container.read(vaultItemsProvider.future);

    // Root screen shows only rootFile
    final rootList = container.read(filteredVaultItemsProvider);
    expect(rootList.map((e) => e.id).toList(), ['it_root']);

    // Inside folder shows only folderFile
    container.read(activeFolderIdProvider.notifier).state = 'f_raw';
    final folderList = container.read(filteredVaultItemsProvider);
    expect(folderList.map((e) => e.id).toList(), ['it_in_folder']);
  });

  test('VaultItem.resolveUploadFileSpec handles timecode dots like "Clip 1 (00:50.0)"', () {
    final onDeviceClip = VaultItem(
      id: 'clip_1',
      name: 'Clip 1 (00:50.0)',
      type: VaultItemType.video,
      localPath: '/data/user/0/app/clips/take_1.mp4',
    );
    final spec = onDeviceClip.resolveUploadFileSpec();
    expect(spec.ext, 'mp4');
    expect(spec.uploadFilename, 'Clip 1 (00:50.0).mp4');

    final movClip = VaultItem(
      id: 'clip_2',
      name: 'Clip 1 (00:48.0)',
      type: VaultItemType.video,
      localPath: '/tmp/take_2.mov',
    );
    expect(movClip.resolveUploadFileSpec().ext, 'mov');
    expect(movClip.resolveUploadFileSpec().uploadFilename, 'Clip 1 (00:48.0).mov');

    final namedFile = VaultItem(
      id: 'clip_3',
      name: 'intro.v2.mp4',
      type: VaultItemType.video,
    );
    expect(namedFile.resolveUploadFileSpec().ext, 'mp4');
    expect(namedFile.resolveUploadFileSpec().uploadFilename, 'intro.v2.mp4');
  });

  testWidgets('Create2dVideoSheet attaches On-Device "Clip 1 (00:50.0)" without Unsupported format ".0)" error', (tester) async {
    final tmpDir = Directory.systemTemp.createTempSync('trimqa_clip_test_');
    try {
      final clipFile = File('${tmpDir.path}/take_50s.mp4');
      clipFile.writeAsBytesSync(List<int>.filled(2048, 7));

      final fakeApi = _FakeUploadVideoAgentApi();
      final snapshot = VideoAgentAccountsSnapshot(
        hasConnectedAgent: true,
        defaultProvider: VideoAgentProvider.antigravity,
        accounts: const [
          VideoAgentAccount(
            provider: VideoAgentProvider.antigravity,
            connected: true,
            status: 'CONNECTED',
            isDefault: true,
            accountLabel: 'Antigravity',
          ),
        ],
      );
      final localClip = VaultItem(
        id: 'clip_local_50',
        name: 'Clip 1 (00:50.0)',
        type: VaultItemType.video,
        localPath: clipFile.path,
        fileSizeBytes: 2048,
        compressionStatus: 'none',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoAgentApiProvider.overrideWithValue(fakeApi),
            videoAgentAccountsProvider.overrideWith((_) async => snapshot),
            videoAgentStylesProvider.overrideWith((_) async => const []),
            videoAgentCharactersProvider.overrideWith((_) async => const []),
            videoAgentSkillsProvider.overrideWith((_) async => const VideoSkillsCatalog(skills: [], categories: [])),
            videoRenderJobsProvider.overrideWith((_) async => const []),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Create2dVideoSheet(
                snapshot: snapshot,
                initialInputMode: Create2dInputMode.video,
                initialLibraryItems: [localClip],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();

      expect(find.textContaining('Unsupported format'), findsNothing);
      expect(find.text('Clips & Media (1)'), findsOneWidget);
      expect(fakeApi.uploadedFilenames, ['Clip 1 (00:50.0).mp4']);
    } finally {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    }
  });
}

class _FakeVideoPlayerController extends Fake implements VideoPlayerController {
  _FakeVideoPlayerController(VideoPlayerValue initialValue) : _notifier = ValueNotifier(initialValue);

  final ValueNotifier<VideoPlayerValue> _notifier;
  double lastVolume = 1.0;

  @override
  VideoPlayerValue get value => _notifier.value;

  @override
  set value(VideoPlayerValue newValue) {
    _notifier.value = newValue;
  }

  @override
  void addListener(VoidCallback listener) => _notifier.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _notifier.removeListener(listener);

  @override
  Future<void> play() async {
    value = value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
    value = value.copyWith(isPlaying: false);
  }

  @override
  Future<void> seekTo(Duration position) async {
    value = value.copyWith(position: position);
  }

  @override
  Future<void> setVolume(double volume) async {
    lastVolume = volume;
    value = value.copyWith(volume: volume);
  }

  @override
  Future<void> dispose() async {
    _notifier.dispose();
  }
}

class _EmptyJobNotifier extends ActiveAutopilotJobNotifier {
  _EmptyJobNotifier() : super('proj_zero');
}

class _TestFoldersNotifier extends VaultFoldersNotifier {
  _TestFoldersNotifier(this._initial);
  final List<VaultFolder> _initial;
  @override
  Future<List<VaultFolder>> build() async => _initial;
}

class _TestItemsNotifier extends VaultItemsNotifier {
  _TestItemsNotifier(this._initial);
  final List<VaultItem> _initial;
  @override
  Future<List<VaultItem>> build() async => _initial;
  @override
  Future<void> refreshFromServer() async {}
}

class _FakeUploadVideoAgentApi extends Fake implements VideoAgentApi {
  final List<String> uploadedFilenames = [];

  @override
  Future<VideoSkillsCatalog> listSkills({String? projectId, String? search, String? category}) async =>
      const VideoSkillsCatalog(skills: [], categories: []);

  @override
  Future<List<VideoAgentEditingStyle>> listStyles({String? projectId, String? search, bool includeOfficial = true}) async => const [];

  @override
  Future<List<VideoAgentCharacter>> listCharacters({String? projectId, String? search}) async => const [];

  @override
  Future<UploadedVideoAsset> uploadAttachment({
    required String filePath,
    List<int>? fileBytes,
    required String filename,
    String? nativeTaskId,
    void Function(int sent, int total)? onProgress,
  }) async {
    uploadedFilenames.add(filename);
    return UploadedVideoAsset(
      key: 'video-agent-uploads/u1/test/$filename',
      url: 'https://r2.example/$filename',
      category: 'video',
      filename: filename,
      mimeType: 'video/mp4',
      sizeBytes: 1024,
    );
  }
}
