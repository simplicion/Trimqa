import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/native_engine/device_media_handoff_service.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/command_center/channel_analytics_sheet.dart';
import 'package:social_studio_mobile/features/info/more_info_screen.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/capture/camera_screen.dart';
import 'package:social_studio_mobile/features/capture/teleprompter_setup_sheet.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('DeviceMediaHandoffService setKeepScreenOn safely communicates on device channel', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.workspace180.socialmanager/device'), (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('com.workspace180.socialmanager/device'), null);
    });

    await DeviceMediaHandoffService.setKeepScreenOn(true);
    await DeviceMediaHandoffService.setKeepScreenOn(false);
    expect(calls.length, 2);
    expect(calls[0].method, 'setKeepScreenOn');
    expect((calls[0].arguments as Map)['enabled'], isTrue);
    expect((calls[1].arguments as Map)['enabled'], isFalse);
  });

  test('generateTeleprompterScriptFilename formats local YYYY-MM-DD_HH-mm and avoids same-minute overwrites', () {
    final now = DateTime(2026, 12, 25, 18, 5);
    expect(generateTeleprompterScriptFilename(now, const []), '2026-12-25_18-05');
    expect(
      generateTeleprompterScriptFilename(now, const ['2026-12-25_18-05']),
      '2026-12-25_18-05-2',
    );
    expect(
      generateTeleprompterScriptFilename(now, const ['2026-12-25_18-05', '2026-12-25_18-05-2']),
      '2026-12-25_18-05-3',
    );
    expect(estimateSpeakingSeconds(countTeleprompterWords('one two three four five six'), 120), 3);
  });

  testWidgets('TeleprompterSetupSheet opens directly into script editor and offers Skip & Shoot or Save options', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultFoldersProvider.overrideWith(() => _StaticFolders([
                VaultFolder(id: 'f1', name: 'Launch Takes', createdAt: DateTime(2026)),
              ])),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showTeleprompterSetupSheet(context, projectId: 'p1'),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // Initial screen is a clean single script editor with word count, duration & WPM selector (no initial folder clutter)
    expect(find.text('Shoot Video'), findsOneWidget);
    expect(find.text('New Folder'), findsNothing);
    expect(find.text('Existing Folder'), findsNothing);
    expect(find.byKey(const Key('teleprompter.statsText')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('teleprompter.scriptInput')),
      'Hello world this is a test script with ten words total',
    );
    await tester.pump();
    expect(find.textContaining('11 words'), findsOneWidget);

    final openBtn = find.byKey(const Key('teleprompter.openCamera'));
    await tester.scrollUntilVisible(
      openBtn,
      200,
      scrollable: find.descendant(
        of: find.byType(TeleprompterSetupSheet),
        matching: find.byType(Scrollable),
      ).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(openBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('teleprompter.skipAndShoot')), findsOneWidget);
    expect(find.byKey(const Key('teleprompter.saveOption')), findsOneWidget);
  });

  testWidgets('MoreInfoScreen supports live search, category filter chips, and topic highlight', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MoreInfoScreen(initialTopicId: 'competitor_analyzer'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('More Info'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Competitor Watch & Counter-Scripts'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Competitor Watch & Counter-Scripts'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Cloud');
    await tester.pump();
    expect(find.text('Trimqa Cloud AI & Flexible Billing'), findsOneWidget);
    expect(find.text('What Instagram Rewards'), findsNothing);
  });

  appTest('LibraryScreen displays 4-column monochrome folder grid, full-screen folder view without bottom nav, and video export options', (tester) async {
    final defaultFolder = VaultFolder(id: 'f0', name: 'Mono Check');
    expect(defaultFolder.colorValue, 0xFF18181B);

    final h = await pumpApp(tester, seededBackend(), location: '/library');
    late VaultFolder created;
    for (var i = 1; i <= 4; i++) {
      final f = await h.container.read(vaultFoldersProvider.notifier).createFolder(name: 'Folder $i');
      if (i == 1) created = f;
    }
    await h.container.read(vaultItemsProvider.notifier).addItem(
          folderId: created.id,
          name: 'Take 1.mp4',
          type: VaultItemType.video,
          localPath: '/tmp/take1.mp4',
        );
    await settle(tester);

    expect(find.text('Folder 1'), findsOneWidget);
    expect(find.text('Folder 4'), findsOneWidget);
    expect(find.byKey(const Key('appShell.floatingNavBar')), findsOneWidget);

    await tester.longPress(find.text('Folder 1'));
    await settle(tester);
    expect(find.text('Add Note or Script'), findsOneWidget);
    expect(find.text('Import Files'), findsOneWidget);
    expect(find.text('Rename Folder'), findsOneWidget);
    expect(find.text('Delete Folder'), findsOneWidget);
    expect(find.text('Shoot with Teleprompter'), findsNothing);
    expect(find.text('Edit in Studio'), findsNothing);
    Navigator.of(tester.element(find.text('Rename Folder'))).pop();
    await settle(tester);

    // Entering a folder switches to full-screen view (no bottom NavigationBar, no Vault Root)
    await tester.tap(find.text('Folder 1'));
    await settle(tester);
    expect(find.text('Vault Root'), findsNothing);
    expect(find.byKey(const Key('appShell.floatingNavBar')), findsNothing);
    expect(find.text('Take 1.mp4'), findsOneWidget);

    // Tapping video item removes Open in Instagram Edits and shows Size Summary, Edit in Studio, Share, Move & Delete
    await tester.tap(find.text('Take 1.mp4'));
    await settle(tester);
    expect(find.text('Open in Instagram Edits'), findsNothing);
    expect(find.text('Edit in Studio'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Move to Another Folder'), findsOneWidget);
  });

  appTest('Home screen hides Overview, In progress, and hardcoded 12 days left text', (tester) async {
    await pumpApp(tester, seededBackend(), location: '/home');
    await settle(tester);

    expect(find.text('Overview'), findsNothing);
    expect(find.text('In progress'), findsNothing);
    expect(find.textContaining('12 days left'), findsNothing);
  });

  appTest('ChannelAnalyticsSheet opens clean disconnected state from Home platform card', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/platform-team/:platform/videos', {
        'success': true,
        'data': {
          'platform': 'instagram',
          'connected': false,
          'accounts': [],
          'totalPosts': 0,
          'publishedCount': 0,
          'scheduledCount': 0,
          'pendingTasksCount': 0,
          'totalViews': 0,
          'totalVideosUploaded': 0,
          'items': [],
        },
      });
    await pumpApp(tester, b, location: '/home');
    await settle(tester);

    final ctx = tester.element(find.byType(Scaffold).last);
    showChannelAnalyticsSheet(
      ctx,
      platform: 'instagram',
      projectId: 'p1',
      projectName: 'Demo Brand',
    );
    await settle(tester);

    expect(find.text('Instagram'), findsWidgets);
    expect(find.text('No Instagram account connected'), findsOneWidget);
    expect(find.text('Connect Instagram'), findsOneWidget);
    expect(find.text('24h AI Agent'), findsNothing);
  });

  testWidgets('showPostShootClipSheet locks sheet & Shoot Next Clip until saved, and uses 2x2 Save rows with Share icon', (tester) async {
    bool retaken = false;
    bool nextShot = false;
    bool savedPhone = false;
    bool edited = false;
    bool shared = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () {
                  showPostShootClipSheet(
                    ctx,
                    clipTitle: 'Clip 1',
                    durationSeconds: 14,
                    onRetake: () => retaken = true,
                    onShootNextClip: () async {
                      nextShot = true;
                      return true;
                    },
                    onAddToFolder: (_) async => 'Reels',
                    onSaveToPhone: () async {
                      savedPhone = true;
                      return true;
                    },
                    onEditVideo: () async {
                      edited = true;
                      return true;
                    },
                    onOpenInstagramEdits: () async {
                      shared = true;
                    },
                  );
                },
                child: const Text('Open Post Shoot'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Post Shoot'));
    await tester.pumpAndSettle();

    // First sheet: clean title, no "Take Shoot", Done hidden & Shoot Next Clip disabled before saving to a folder
    expect(find.text('Clip 1'), findsOneWidget);
    expect(find.text('14s'), findsOneWidget);
    expect(find.textContaining('Take Shoot'), findsNothing);
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Retake'), findsOneWidget);
    expect(find.text('Shoot Next Clip'), findsOneWidget);
    expect(find.byKey(const ValueKey('camera.doneAfterSave')), findsNothing);

    // Tapping outside barrier must NOT dismiss the sheet while unsaved
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Clip 1'), findsOneWidget);

    // Tapping Shoot Next Clip before saving to folder must NOT fire
    await tester.tap(find.byKey(const ValueKey('camera.shootNext')));
    await tester.pumpAndSettle();
    expect(nextShot, isFalse);

    // Tapping Save opens second sheet with 2 side-by-side rows and NO "Open in Instagram Edits" text
    await tester.tap(find.byKey(const ValueKey('camera.savePrimary')));
    await tester.pumpAndSettle();

    expect(find.text('Save Clip 1'), findsOneWidget);
    expect(find.text('Add Clip to Folder'), findsOneWidget);
    expect(find.text('Edit Video'), findsOneWidget);
    expect(find.text('Save to Phone'), findsOneWidget);
    expect(find.text('Open in Instagram Edits'), findsNothing);
    expect(find.byIcon(Icons.share_rounded), findsOneWidget);

    // Row 1 side-by-side: Add Clip to Folder & Edit Video share the same row center Y
    final folderY = tester.getCenter(find.byKey(const ValueKey('camera.addToFolder'))).dy;
    final editY = tester.getCenter(find.byKey(const ValueKey('camera.editVideo'))).dy;
    expect((folderY - editY).abs(), lessThan(4.0));

    // Row 2 side-by-side: Save to Phone & Share icon share the same row center Y
    final phoneY = tester.getCenter(find.byKey(const ValueKey('camera.saveToGallery'))).dy;
    final shareY = tester.getCenter(find.byKey(const ValueKey('camera.openInstagramEdits'))).dy;
    expect((phoneY - shareY).abs(), lessThan(4.0));

    // Save to folder unlocks Shoot Next Clip + Done on Sheet 1
    await tester.tap(find.byKey(const ValueKey('camera.addToFolder')));
    await tester.pumpAndSettle();
    expect(find.text('Saved in "Reels"'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('camera.saveToGallery')));
    await tester.pumpAndSettle();
    expect(savedPhone, isTrue);

    await tester.tap(find.byKey(const ValueKey('camera.openInstagramEdits')));
    await tester.pumpAndSettle();
    expect(shared, isTrue);

    // Close Save options sheet -> Sheet 1 now shows Shoot Next Clip unlocked and Done button
    await tester.tap(find.byKey(const ValueKey('camera.closeSaveOptions')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('camera.doneAfterSave')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('camera.shootNext')));
    await tester.pumpAndSettle();
    expect(nextShot, isTrue);

    // Reopen Sheet 1 -> test Save -> Edit Video
    await tester.tap(find.text('Open Post Shoot'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('camera.savePrimary')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('camera.editVideo')));
    await tester.pumpAndSettle();
    expect(edited, isTrue);

    // Reopen Sheet 1 -> test Retake
    await tester.tap(find.text('Open Post Shoot'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('camera.retake')));
    await tester.pumpAndSettle();
    expect(retaken, isTrue);
  });

  testWidgets('showPostShootClipSheet unlocks Shoot Next Clip immediately when active session folder exists', (tester) async {
    bool nextShot = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () {
                  showPostShootClipSheet(
                    ctx,
                    clipTitle: 'Clip 2',
                    durationSeconds: 10,
                    initialActiveFolderName: 'Reels',
                    onRetake: () {},
                    onShootNextClip: () async {
                      nextShot = true;
                      return true;
                    },
                    onAddToFolder: (_) async => 'Reels',
                    onSaveToPhone: () async => true,
                    onEditVideo: () async => true,
                    onOpenInstagramEdits: () async {},
                  );
                },
                child: const Text('Open Clip 2'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Clip 2'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Target folder: "Reels"'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('camera.shootNext')));
    await tester.pumpAndSettle();
    expect(nextShot, isTrue);
  });
}

class _StaticFolders extends VaultFoldersNotifier {
  _StaticFolders(this._folders);
  final List<VaultFolder> _folders;
  @override
  Future<List<VaultFolder>> build() async => _folders;
}
