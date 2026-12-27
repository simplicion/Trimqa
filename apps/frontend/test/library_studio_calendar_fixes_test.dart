import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/offline/outbox.dart';
import 'package:social_studio_mobile/core/providers.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/data/models/content_calendar.dart';
import 'package:social_studio_mobile/data/models/project.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/library/library_asset_picker_sheet.dart';
import 'package:social_studio_mobile/features/library/library_screen.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/planner/autopilot_generator.dart';
import 'package:social_studio_mobile/features/planner/planner_providers.dart';
import 'package:social_studio_mobile/features/projects/project_provider.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';
import 'package:social_studio_mobile/features/video_agent/providers/video_agent_providers.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/render_jobs_section.dart';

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

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeVideoAgentProjectIdProvider.overrideWithValue('proj_1'),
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

    // Dismissing the failed card hides only that dismissed failure
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Clip 190MB crashed at frame 732'), findsNothing);
    expect(find.textContaining('Completed Video 1'), findsOneWidget);
  });

  testWidgets('Library folder card renders all 6 type tags (Videos, Scripts, Notes, Audios, Images, Documents) in one scrollable row', (tester) async {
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
          vaultFoldersProvider.overrideWith(() => _TestFoldersNotifier([folder])),
          vaultItemsProvider.overrideWith(() => _TestItemsNotifier(items)),
        ],
        child: const MaterialApp(home: LibraryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final rowFinder = find.byKey(const Key('library.folderTypeStatsRow'));
    expect(rowFinder, findsOneWidget);
    final scrollView = tester.widget<SingleChildScrollView>(rowFinder);
    expect(scrollView.scrollDirection, Axis.horizontal);

    expect(find.text('1 Videos'), findsOneWidget);
    expect(find.text('1 Scripts'), findsOneWidget);
    expect(find.text('1 Notes'), findsOneWidget);
    expect(find.text('1 Audios'), findsOneWidget);
    expect(find.text('1 Images'), findsOneWidget);
    expect(find.text('1 Documents'), findsOneWidget);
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
