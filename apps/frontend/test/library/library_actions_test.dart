import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/theme/app_theme.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/library/library_asset_picker_sheet.dart';
import 'package:social_studio_mobile/features/library/library_screen.dart';
import 'package:social_studio_mobile/features/library/url_media_import_sheet.dart';
import 'package:social_studio_mobile/features/library/vault_action_sheet.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/create_2d_video_sheet.dart';

void main() {
  test('classifyLibraryFileType & LibraryImportDetectionSummary detect mixed files accurately', () {
    final files = [
      'clip_intro.mp4',
      'voiceover.m4a',
      'slide1.png',
      'slide2.webp',
      'brief.pdf',
    ];
    final types = [for (final f in files) classifyLibraryFileType(f)];
    expect(types, [
      VaultItemType.video,
      VaultItemType.audio,
      VaultItemType.image,
      VaultItemType.image,
      VaultItemType.document,
    ]);

    final summary = LibraryImportDetectionSummary.fromTypes(types, completed: 2, active: true);
    expect(summary.videos, 1);
    expect(summary.audios, 1);
    expect(summary.images, 2);
    expect(summary.documents, 1);
    expect(summary.breakdownLabel, '1 video · 1 audio · 2 images · 1 doc');
  });

  testWidgets('Library + sheet displays 4 focused options and Note/Script 2-toggle editor', (tester) async {
    late WidgetRef capturedRef;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Consumer(
            builder: (context, ref, _) {
              capturedRef = ref;
              return Scaffold(
                floatingActionButton: FloatingActionButton(
                  onPressed: () => showVaultActionSheet(context, ref),
                  child: const Icon(Icons.add),
                ),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();

    expect(find.text('New Folder'), findsOneWidget);
    expect(find.text('Import Files'), findsOneWidget);
    expect(find.text('Import from URL'), findsOneWidget);
    expect(find.text('New Note or Script'), findsOneWidget);
    // Removed cluttered split options
    expect(find.text('Import Videos & Photos'), findsNothing);
    expect(find.text('Import Audio / Voice'), findsNothing);
    expect(find.text('Import Document'), findsNothing);

    // Open New Note or Script -> verify 2 toggles (Note | Script) + big box
    await tester.tap(find.byKey(const Key('library.action.newNoteOrScript')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('library.note.toggleNote')), findsOneWidget);
    expect(find.byKey(const Key('library.note.toggleScript')), findsOneWidget);
    expect(find.byKey(const Key('library.note.bodyField')), findsOneWidget);

    await tester.tap(find.byKey(const Key('library.note.toggleScript')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('library.note.titleField')), 'Launch Hook');
    await tester.enterText(find.byKey(const Key('library.note.bodyField')), 'Stop scrolling — watch how we compress 4K clips.');
    await tester.tap(find.byKey(const Key('library.note.saveBtn')));
    await tester.pumpAndSettle();

    final items = capturedRef.read(vaultItemsProvider).valueOrNull ?? [];
    expect(items.any((i) => i.name == 'Launch Hook' && i.noteCategory == VaultNoteCategory.script), isTrue);
  });

  testWidgets('UrlMediaImportSheet closes immediately on Download tap and tracks background job', (tester) async {
    final fakeNotifier = _FakeUrlDownloadsNotifier();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          libraryUrlDownloadsProvider.overrideWith((_) => fakeNotifier),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showUrlMediaImportSheet(context, ref),
                  child: const Text('Open URL Sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open URL Sheet'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('library.urlImport.urlField')),
      'https://www.instagram.com/p/test_carousel/',
    );
    await tester.tap(find.byKey(const Key('library.urlImport.downloadBtn')));
    await tester.pumpAndSettle();

    // Sheet closes immediately without waiting for download to finish
    expect(find.byKey(const Key('library.urlImport.urlField')), findsNothing);
    expect(fakeNotifier.startedUrls, ['https://www.instagram.com/p/test_carousel/']);
  });

  testWidgets('UrlMediaImportSheet rejects invalid/local URLs inline without closing', (tester) async {
    final fakeNotifier = _FakeUrlDownloadsNotifier();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          libraryUrlDownloadsProvider.overrideWith((_) => fakeNotifier),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showUrlMediaImportSheet(context, ref),
                  child: const Text('Open URL Sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open URL Sheet'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('library.urlImport.urlField')), 'http://localhost/evil.mp4');
    await tester.tap(find.byKey(const Key('library.urlImport.downloadBtn')));
    await tester.pumpAndSettle();

    expect(find.text('Enter a valid public social media or media URL.'), findsOneWidget);
    expect(find.byKey(const Key('library.urlImport.urlField')), findsOneWidget);
    expect(fakeNotifier.startedUrls, isEmpty);
  });

  testWidgets('LibraryScreen aligns Select pills cleanly and renders live batch & URL progress banners', (tester) async {
    final fakeNotifier = _FakeUrlDownloadsNotifier()
      ..state = const [
        LibraryUrlDownloadTask(
          jobId: 'job_live_1',
          url: 'https://instagram.com/reel/xyz',
          status: 'downloading',
          progress: 45,
          stage: 'Downloading from URL...',
        ),
      ];

    final folder = VaultFolder(id: 'f1', name: 'Reels Batch');
    final item = VaultItem(
      id: 'i1',
      name: 'Hook Script',
      type: VaultItemType.note,
      noteCategory: VaultNoteCategory.script,
      noteContent: 'Three quick tips...',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultFoldersProvider.overrideWith(() => _FakeFoldersNotifier([folder])),
          vaultItemsProvider.overrideWith(() => _FakeItemsNotifier([item])),
          libraryUrlDownloadsProvider.overrideWith((_) => fakeNotifier),
          libraryImportBatchProvider.overrideWith(
            (_) => const LibraryImportDetectionSummary(
              videos: 1,
              audios: 1,
              images: 2,
              documents: 0,
              completed: 1,
              total: 4,
              active: true,
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('library.importBatchBanner')), findsOneWidget);
    expect(find.text('1 video · 1 audio · 2 images · 0 docs'), findsOneWidget);
    expect(find.byKey(const Key('library.urlJobBanner.job_live_1')), findsOneWidget);
    expect(find.text('Downloading from URL...'), findsOneWidget);

    // Inline Select pills were moved into long-press action sheets
    expect(find.byKey(const Key('library.folders.selectBtn')), findsNothing);
    expect(find.byKey(const Key('library.items.selectBtn')), findsNothing);

    // Compact filter dropdown sits beside Cloud Library storage bar
    final filterDropdown = find.byKey(const Key('library.filterDropdown'));
    expect(filterDropdown, findsOneWidget);
    expect(tester.getRect(filterDropdown).top, lessThan(220));

    await tester.tap(filterDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scripts').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Hook Script').first);
    expect(find.text('Hook Script'), findsOneWidget);

    // Reset filter to All
    await tester.ensureVisible(filterDropdown);
    await tester.tap(filterDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All').last);
    await tester.pumpAndSettle();

    // Long-press reveals Select option inside action sheet and triggers selection mode
    await tester.ensureVisible(find.text('Hook Script').first);
    await tester.longPress(find.text('Hook Script').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library.sheet.select')), findsOneWidget);
    await tester.tap(find.byKey(const Key('library.sheet.select')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library.items.selectAllBtn')), findsOneWidget);
    expect(find.byKey(const Key('library.items.doneBtn')), findsOneWidget);
  });

  testWidgets('VaultItem shows raw -> optimized MB savings once compressed', (tester) async {
    final optimizedVideo = VaultItem(
      id: 'v_opt_1',
      name: 'VID-WA0039.mp4',
      type: VaultItemType.video,
      r2Key: 'library-media/u1/v_opt_1/VID-WA0039.mp4',
      r2Url: 'https://r2.example/VID-WA0039.mp4',
      compressionStatus: 'ready',
      rawSizeBytes: 14365491, // 13.7 MB
      compressedSizeBytes: 5662310, // 5.4 MB
      fileSizeBytes: 5662310,
    );

    expect(optimizedVideo.formattedSizeWithSavings, '13.7 MB → 5.4 MB');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultFoldersProvider.overrideWith(() => _FakeFoldersNotifier(const [])),
          vaultItemsProvider.overrideWith(() => _FakeItemsNotifier([optimizedVideo])),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('13.7 MB → 5.4 MB'), findsOneWidget);
    expect(find.textContaining('Video · MP4'), findsOneWidget);
  });

  test('validateLibraryCandidateLimits enforces 300 MB hard ceiling and VaultItem.isProcessedReady gates workspace', () async {
    final overLimit = await validateLibraryCandidateLimits(
      name: 'huge_4k_vlog.mov',
      type: VaultItemType.video,
      sizeBytes: 315 * 1024 * 1024,
    );
    expect(overLimit.error, contains('300 MB'));

    final okLimit = await validateLibraryCandidateLimits(
      name: 'clean_reel.mp4',
      type: VaultItemType.video,
      sizeBytes: 17 * 1024 * 1024,
    );
    expect(okLimit.error, isNull);

    final processing = VaultItem(
      id: 'v_proc',
      name: 'Clip.mp4',
      type: VaultItemType.video,
      compressionStatus: 'processing',
    );
    final ready = VaultItem(
      id: 'v_ready',
      name: 'Ready.mp4',
      type: VaultItemType.video,
      r2Key: 'library-media/u1/v_ready/hls/master.m3u8',
      r2Url: 'https://r2.example/library-media/u1/v_ready/hls/master.m3u8',
      hlsMasterUrl: 'https://r2.example/library-media/u1/v_ready/hls/master.m3u8',
      compressionStatus: 'ready',
      rawSizeBytes: 17825792,
      compressedSizeBytes: 4508877,
      fileSizeBytes: 4508877,
    );

    expect(processing.isProcessedReady, isFalse);
    expect(ready.isProcessedReady, isTrue);
    expect(ready.savingsPercent, 75);
  });

  testWidgets('LibraryAssetPickerSheet locks failed items and allows processing & ready media immediately', (tester) async {
    final failedItem = VaultItem(
      id: 'v_fail',
      name: 'Failed_Clip.mp4',
      type: VaultItemType.video,
      compressionStatus: 'failed',
      rawSizeBytes: 25 * 1024 * 1024,
      fileSizeBytes: 25 * 1024 * 1024,
    );
    final processingItem = VaultItem(
      id: 'v_proc',
      name: 'Processing_Clip.mp4',
      type: VaultItemType.video,
      compressionStatus: 'processing',
      rawSizeBytes: 25 * 1024 * 1024,
      fileSizeBytes: 25 * 1024 * 1024,
    );
    final readyItem = VaultItem(
      id: 'v_ready',
      name: 'Ready_Clip.mp4',
      type: VaultItemType.video,
      r2Key: 'library-media/u1/v_ready/hls/master.m3u8',
      r2Url: 'https://r2.example/library-media/u1/v_ready/hls/master.m3u8',
      hlsMasterUrl: 'https://r2.example/library-media/u1/v_ready/hls/master.m3u8',
      compressionStatus: 'ready',
      rawSizeBytes: 17 * 1024 * 1024,
      compressedSizeBytes: 4 * 1024 * 1024,
      fileSizeBytes: 4 * 1024 * 1024,
      mediaMetadata: const {'format': 'hls_fmp4', 'variants': ['1080p', '360p']},
    );

    List<VaultItem>? picked;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultFoldersProvider.overrideWith(() => _FakeFoldersNotifier(const [])),
          vaultItemsProvider.overrideWith(() => _FakeItemsNotifier([failedItem, processingItem, readyItem])),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    picked = await LibraryAssetPickerSheet.show(context);
                  },
                  child: const Text('Pick Media'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Pick Media'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Try tapping failed item -> stays unselected, Add button stays disabled
    await tester.tap(find.byKey(const ValueKey('lib_pick_v_fail')));
    await tester.pump(const Duration(milliseconds: 200));
    final confirmBtn = tester.widget<ElevatedButton>(find.byKey(const Key('libraryPicker.confirmAddBtn')));
    expect(confirmBtn.onPressed, isNull);

    // Tap processing item & ready item -> both enabled and selectable immediately
    await tester.tap(find.byKey(const ValueKey('lib_pick_v_proc')));
    await tester.tap(find.byKey(const ValueKey('lib_pick_v_ready')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const Key('libraryPicker.confirmAddBtn')));
    await tester.pumpAndSettle();

    expect(picked?.length, 2);
    expect(picked?.map((e) => e.id).toList(), ['v_proc', 'v_ready']);
  });

  testWidgets('Library item detail sheet hides Open in Instagram Edits and shows Raw vs Processed card', (tester) async {
    final readyItem = VaultItem(
      id: 'v_detail_1',
      name: 'Launch_Master.mp4',
      type: VaultItemType.video,
      r2Key: 'library-media/u1/v_detail_1/hls/master.m3u8',
      r2Url: 'https://r2.example/library-media/u1/v_detail_1/hls/master.m3u8',
      hlsMasterUrl: 'https://r2.example/library-media/u1/v_detail_1/hls/master.m3u8',
      compressionStatus: 'ready',
      rawSizeBytes: 17825792, // 17.0 MB
      compressedSizeBytes: 4404019, // 4.2 MB
      fileSizeBytes: 4404019,
      mediaMetadata: const {'format': 'hls_fmp4', 'variants': ['1080p', '360p']},
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultFoldersProvider.overrideWith(() => _FakeFoldersNotifier(const [])),
          vaultItemsProvider.overrideWith(() => _FakeItemsNotifier([readyItem])),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Launch_Master.mp4'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('library.sheet.sizeCard')), findsOneWidget);
    expect(find.text('17.0 MB'), findsOneWidget);
    expect(find.text('4.2 MB (-75%)'), findsOneWidget);
    expect(find.text('Open in Instagram Edits'), findsNothing);
    expect(find.text('Share / Open in Other App'), findsNothing);
    expect(find.byKey(const Key('library.sheet.editInStudio')), findsOneWidget);
    expect(find.byKey(const Key('library.sheet.share')), findsOneWidget);
    expect(find.byKey(const Key('library.sheet.rename')), findsOneWidget);
    expect(find.byKey(const Key('library.sheet.move')), findsOneWidget);
    expect(find.byKey(const Key('library.sheet.delete')), findsOneWidget);

    await tester.tap(find.byKey(const Key('library.sheet.rename')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('library.rename.field')), 'Renamed_Master.mp4');
    await tester.tap(find.byKey(const Key('library.rename.saveBtn')));
    await tester.pumpAndSettle();
    expect(find.text('Renamed_Master.mp4'), findsOneWidget);

    final mediaQueued = VaultItem(
      id: 'v_mq',
      name: 'Queued.mp4',
      type: VaultItemType.video,
      compressionStatus: 'media_queued',
    );
    expect(mediaQueued.isCompressing, isTrue);
    expect(mediaQueued.isProcessedReady, isFalse);
  });

  testWidgets('Edit in Studio works for cloud-only HLS ready Library video (no localPath)', (tester) async {
    final cloudOnlyVideo = VaultItem(
      id: 'v_cloud_hls',
      name: 'Cloud_Only_Master.mp4',
      type: VaultItemType.video,
      localPath: null,
      r2Key: 'library-media/u1/v_cloud_hls/hls/master.m3u8',
      r2Url: 'https://r2.example/library-media/u1/v_cloud_hls/hls/master.m3u8',
      hlsMasterUrl: 'https://r2.example/library-media/u1/v_cloud_hls/hls/master.m3u8',
      compressionStatus: 'ready',
      rawSizeBytes: 15728640,
      compressedSizeBytes: 3670016,
      fileSizeBytes: 3670016,
      mediaMetadata: const {'format': 'hls_fmp4', 'variants': ['1080p', '360p']},
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultFoldersProvider.overrideWith(() => _FakeFoldersNotifier(const [])),
          vaultItemsProvider.overrideWith(() => _FakeItemsNotifier([cloudOnlyVideo])),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Cloud_Only_Master.mp4'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('library.sheet.editInStudio')));
    await tester.pumpAndSettle();

    expect(find.text('Shorts Caption & Template Editor'), findsOneWidget);
    expect(find.text('AI 2D Studio'), findsOneWidget);
    expect(find.text('Video Editor'), findsNothing);
  });

  testWidgets('Library renders Required Assets lock icon and full 64-char Carousel folder name', (tester) async {
    final reqFolder = VaultFolder(
      id: 'req_proj_1',
      name: 'Required Assets',
      kind: 'required_assets',
      isProtected: true,
    );
    final carouselFolder = VaultFolder(
      id: 'car_folder_1',
      name: 'Carousel - 2026-12-28 21:00',
      kind: 'carousel',
      isProtected: false,
      coverImageUrl: 'https://cdn.example.com/slide1.png',
    );
    final lockedItem = VaultItem(
      id: 'asset_ref_1',
      folderId: reqFolder.id,
      name: 'Reference Shot.png',
      type: VaultItemType.image,
      r2Key: 'library/ref.png',
      r2Url: 'https://cdn.example.com/ref.png',
      compressionStatus: 'ready',
      isProtected: true,
      protectedReason: 'Carousel Template "Agency"',
      fileSizeBytes: 512000,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultFoldersProvider.overrideWith(() => _FakeFoldersNotifier([reqFolder, carouselFolder])),
          vaultItemsProvider.overrideWith(() => _FakeItemsNotifier([lockedItem])),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Required Assets'), findsOneWidget);
    expect(find.text('Carousel - 2026-12-28 21:00'), findsOneWidget);
    expect(find.byIcon(Icons.folder_special_rounded), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);
  });

  test('VaultItem exposes non-blocking usability flags while uploading or processing', () {
    final uploadingItem = VaultItem(
      id: 'up_1',
      name: 'uploading.mp4',
      type: VaultItemType.video,
      localPath: null,
      compressionStatus: 'uploading',
      fileSizeBytes: 12000000,
    );
    final processingItem = VaultItem(
      id: 'proc_1',
      name: 'processing.mp4',
      type: VaultItemType.video,
      r2Key: 'library-raw/u1/proc_1.mp4',
      r2Url: 'https://cdn.example.com/raw/proc_1.mp4',
      compressionStatus: 'processing',
      fileSizeBytes: 24000000,
    );
    final failedItem = VaultItem(
      id: 'fail_1',
      name: 'failed.mp4',
      type: VaultItemType.video,
      compressionStatus: 'failed',
      fileSizeBytes: 5000000,
    );
    final readyItem = VaultItem(
      id: 'ok_1',
      name: 'ready.mp4',
      type: VaultItemType.video,
      r2Key: 'library-media/u1/ok_1.mp4',
      r2Url: 'https://cdn.example.com/ok_1.mp4',
      compressionStatus: 'ready',
      fileSizeBytes: 8000000,
    );

    expect(uploadingItem.isUsableImmediately, isTrue);
    expect(uploadingItem.isProcessedReady, isFalse);
    expect(processingItem.isUsableImmediately, isTrue);
    expect(processingItem.canPreviewImmediately, isTrue);
    expect(processingItem.canShareImmediately, isTrue);
    expect(failedItem.isUsableImmediately, isFalse);
    expect(failedItem.canPreviewImmediately, isFalse);
    expect(readyItem.isProcessedReady, isTrue);
    expect(readyItem.isUsableImmediately, isTrue);
  });

  testWidgets('Library actions stay enabled while video is processing and Edit in Studio opens immediately', (tester) async {
    final processingVideo = VaultItem(
      id: 'vid_proc_1',
      name: 'Hook_Draft.mp4',
      type: VaultItemType.video,
      r2Key: 'library-raw/u1/vid_proc_1.mp4',
      r2Url: 'https://cdn.example.com/raw/vid_proc_1.mp4',
      compressionStatus: 'processing',
      fileSizeBytes: 26700000,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultFoldersProvider.overrideWith(() => _FakeFoldersNotifier(const [])),
          vaultItemsProvider.overrideWith(() => _FakeItemsNotifier([processingVideo])),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Hook_Draft.mp4'), findsOneWidget);
    await tester.tap(find.text('Hook_Draft.mp4'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Play / Preview'), findsOneWidget);
    expect(find.text('Instant preview · Optimizing in background'), findsOneWidget);
    expect(find.text('Edit in Studio'), findsOneWidget);
    expect(find.text('Start immediately · Optimizes automatically before render'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Available after processing'), findsNothing);

    await tester.tap(find.text('Edit in Studio'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Destination sheet opens immediately rather than blocking on compression.
    expect(find.text('Choose Video Editor'), findsOneWidget);
    expect(find.text('Shorts Caption & Template Editor'), findsOneWidget);
    expect(find.text('AI 2D Studio'), findsOneWidget);
    expect(find.text('Video Editor'), findsNothing);
  });

  testWidgets('LibraryAssetPickerSheet selects uploading & processing assets immediately and disables failed items', (tester) async {
    final uploadingImage = VaultItem(
      id: 'img_up_1',
      name: 'Slide_Uploading.png',
      type: VaultItemType.image,
      compressionStatus: 'uploading',
      fileSizeBytes: 1200000,
    );
    final processingVideo = VaultItem(
      id: 'vid_proc_2',
      name: 'Demo_Processing.mp4',
      type: VaultItemType.video,
      r2Key: 'library-raw/u1/vid_proc_2.mp4',
      r2Url: 'https://cdn.example.com/raw/vid_proc_2.mp4',
      compressionStatus: 'processing',
      fileSizeBytes: 18000000,
    );
    final failedVideo = VaultItem(
      id: 'vid_fail_1',
      name: 'Corrupt_Clip.mp4',
      type: VaultItemType.video,
      compressionStatus: 'failed',
      fileSizeBytes: 4000000,
    );

    List<VaultItem>? pickedResult;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultFoldersProvider.overrideWith(() => _FakeFoldersNotifier(const [])),
          vaultItemsProvider.overrideWith(
            () => _FakeItemsNotifier([uploadingImage, processingVideo, failedVideo]),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    pickedResult = await LibraryAssetPickerSheet.show(context);
                  },
                  child: const Text('Pick Assets'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Pick Assets'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.textContaining('Uploading · Use now'), findsOneWidget);
    expect(find.textContaining('Optimizing in background · Use now'), findsOneWidget);
    expect(find.textContaining('Failed'), findsOneWidget);
    expect(find.byIcon(Icons.lock_clock_rounded), findsNothing);

    await tester.tap(find.text('Slide_Uploading.png'));
    await tester.tap(find.text('Demo_Processing.mp4'));
    await tester.tap(find.text('Corrupt_Clip.mp4'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Add 2 Files'), findsOneWidget);
    await tester.tap(find.byKey(const Key('libraryPicker.confirmAddBtn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(pickedResult, hasLength(2));
    expect(pickedResult!.map((e) => e.id).toList(), ['img_up_1', 'vid_proc_2']);
  });

  testWidgets('Create2dVideoSheet attaches processing Library video immediately without blocking error', (tester) async {
    final processingVideo = VaultItem(
      id: 'vid_proc_sheet_1',
      name: 'Immediate_Edit.mp4',
      type: VaultItemType.video,
      r2Key: 'library-raw/u1/vid_proc_sheet_1.mp4',
      r2Url: 'https://cdn.example.com/raw/vid_proc_sheet_1.mp4',
      compressionStatus: 'processing',
      fileSizeBytes: 15400000,
    );
    const emptySnapshot = VideoAgentAccountsSnapshot(
      accounts: <VideoAgentAccount>[],
      hasConnectedAgent: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultItemsProvider.overrideWith(() => _FakeItemsNotifier([processingVideo])),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Create2dVideoSheet(
              snapshot: emptySnapshot,
              initialLibraryItems: [processingVideo],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Immediate_Edit.mp4'), findsOneWidget);
    expect(find.textContaining('Processing in progress'), findsNothing);
    expect(find.textContaining('has not finished uploading'), findsNothing);
  });

  testWidgets('LibraryScreen radial + FAB reveals 4 icon-only circular actions without opening bottom sheet', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultFoldersProvider.overrideWith(() => _FakeFoldersNotifier(const [])),
          vaultItemsProvider.overrideWith(() => _FakeItemsNotifier(const [])),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('library.fabPlus')), findsOneWidget);
    await tester.tap(find.byKey(const Key('library.fabPlus')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('library.action.newFolder')), findsOneWidget);
    expect(find.byKey(const Key('library.action.importFiles')), findsOneWidget);
    expect(find.byKey(const Key('library.action.importUrl')), findsOneWidget);
    expect(find.byKey(const Key('library.action.newNoteOrScript')), findsOneWidget);
    // Icon-only radial arc: no bottom sheet title "Add to Library"
    expect(find.text('Add to Library'), findsNothing);
  });

  testWidgets('Folder view shows Upload to Cloud banner & per-item cloud upload trigger for local-only clips', (tester) async {
    final folder = VaultFolder(id: 'f_tp', name: 'Teleprompter Clips');
    final localClip = VaultItem(
      id: 'clip_local_1',
      folderId: 'f_tp',
      name: 'Clip 1 (00:14)',
      type: VaultItemType.video,
      localPath: '/data/user/0/app/clips/take_1.mp4',
      fileSizeBytes: 10 * 1024 * 1024,
      durationMs: 14000,
      compressionStatus: 'none',
      tags: const ['take-1', 'teleprompter', 'local-only'],
    );
    final cloudReadyClip = VaultItem(
      id: 'clip_cloud_1',
      folderId: 'f_tp',
      name: 'Clip 2 (00:20)',
      type: VaultItemType.video,
      localPath: '/data/user/0/app/clips/take_2.mp4',
      r2Key: 'library-media/u1/clip_cloud_1/hls/master.m3u8',
      r2Url: 'https://r2.example/clip_cloud_1/master.m3u8',
      hlsMasterKey: 'library-media/u1/clip_cloud_1/hls/master.m3u8',
      hlsMasterUrl: 'https://r2.example/clip_cloud_1/master.m3u8',
      compressionStatus: 'ready',
      rawSizeBytes: 14 * 1024 * 1024,
      compressedSizeBytes: 5 * 1024 * 1024,
      fileSizeBytes: 5 * 1024 * 1024,
    );

    final fakeItems = _FakeItemsNotifier([localClip, cloudReadyClip]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultFoldersProvider.overrideWith(() => _FakeFoldersNotifier([folder])),
          vaultItemsProvider.overrideWith(() => fakeItems),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Navigate into the Teleprompter Clips folder
    await tester.tap(find.text('Teleprompter Clips'));
    await tester.pumpAndSettle();

    // Folder header & banner show 1 local-only clip ready for cloud upload
    expect(find.byKey(const Key('library.folder.uploadAllCloud')), findsOneWidget);
    expect(find.byKey(const Key('library.folder.localCloudBanner')), findsOneWidget);
    expect(find.byKey(const Key('library.folder.uploadBannerBtn')), findsOneWidget);
    expect(find.text('1 clip saved locally on device'), findsOneWidget);

    // Local clip has per-item Cloud Upload button; already-uploaded cloud clip does not
    expect(find.byKey(const Key('library.item.uploadCloud.clip_local_1')), findsOneWidget);
    expect(find.byKey(const Key('library.item.uploadCloud.clip_cloud_1')), findsNothing);

    // Tapping item shows "Upload to Cloud" sheet option & local-only summary
    await tester.tap(find.text('Clip 1 (00:14)'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library.sheet.uploadCloud')), findsOneWidget);
    expect(find.text('On device only'), findsOneWidget);

    // Tapping Upload to Cloud inside sheet triggers uploadLocalItemToCloud with clip_local_1
    await tester.tap(find.byKey(const Key('library.sheet.uploadCloud')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(fakeItems.uploadedItemIds, ['clip_local_1']);
    expect(find.textContaining('Compressing…'), findsOneWidget);
  });
}

class _FakeFoldersNotifier extends VaultFoldersNotifier {
  _FakeFoldersNotifier(this._folders);
  final List<VaultFolder> _folders;

  @override
  Future<List<VaultFolder>> build() async => _folders;
}

class _FakeItemsNotifier extends VaultItemsNotifier {
  _FakeItemsNotifier(this._items);
  List<VaultItem> _items;
  final List<String> uploadedItemIds = [];

  @override
  Future<List<VaultItem>> build() async => _items;

  @override
  Future<VaultItem> uploadLocalItemToCloud(String itemId) async {
    uploadedItemIds.add(itemId);
    final item = _items.firstWhere((i) => i.id == itemId);
    final updated = item.copyWith(compressionStatus: 'media_queued');
    _items = _items.map((i) => i.id == itemId ? updated : i).toList();
    state = AsyncData(_items);
    return updated;
  }

  @override
  Future<void> renameItem(String id, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    _items = _items.map((i) => i.id == id ? i.copyWith(name: trimmed) : i).toList();
    state = AsyncData(_items);
  }
}

class _FakeUrlDownloadsNotifier extends StateNotifier<List<LibraryUrlDownloadTask>> implements LibraryUrlDownloadsNotifier {
  _FakeUrlDownloadsNotifier() : super(const []);
  final List<String> startedUrls = [];

  @override
  Future<void> startDownload({required String url, String? folderId, bool extractAudio = false}) async {
    startedUrls.add(url);
    state = [
      LibraryUrlDownloadTask(
        jobId: 'job_1',
        url: url,
        status: 'downloading',
        progress: 25,
        stage: 'Downloading from URL...',
        extractAudio: extractAudio,
      ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
