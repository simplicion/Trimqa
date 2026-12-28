import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/theme/app_theme.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/library/library_screen.dart';
import 'package:social_studio_mobile/features/library/url_media_import_sheet.dart';
import 'package:social_studio_mobile/features/library/vault_action_sheet.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';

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

    final folderSelect = find.byKey(const Key('library.folders.selectBtn'));
    final itemSelect = find.byKey(const Key('library.items.selectBtn'));
    expect(folderSelect, findsOneWidget);
    expect(itemSelect, findsOneWidget);

    // Verify Select pill height matches 26px crisp alignment
    expect(tester.getSize(folderSelect).height, 26);
    expect(tester.getSize(itemSelect).height, 26);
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
    expect(find.textContaining('Video · Cloud'), findsOneWidget);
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
    expect(find.byIcon(Icons.lock_outline_rounded), findsAtLeastNWidgets(1));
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
  final List<VaultItem> _items;

  @override
  Future<List<VaultItem>> build() async => _items;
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
