import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/native_engine/device_media_handoff_service.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/command_center/channel_analytics_sheet.dart';
import 'package:social_studio_mobile/features/info/more_info_screen.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/studio/teleprompter_setup_sheet.dart';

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

  testWidgets('TeleprompterSetupSheet removes Folder Color picker and YouTube Reel example clutter', (tester) async {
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

    expect(find.text('Teleprompter Camera'), findsOneWidget);
    expect(find.text('New Folder'), findsOneWidget);
    expect(find.text('Existing Folder'), findsOneWidget);
    expect(find.textContaining('Folder Color'), findsNothing);
    expect(find.textContaining('YouTube Reel'), findsNothing);
    expect(find.textContaining('Shoot takes, scroll script'), findsNothing);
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
    expect(find.byType(NavigationBar), findsOneWidget);

    await tester.longPress(find.text('Folder 1'));
    await settle(tester);
    expect(find.text('Add Note'), findsOneWidget);
    expect(find.text('Add Video'), findsOneWidget);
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
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Take 1.mp4'), findsOneWidget);

    // Tapping video item shows Open in Instagram Edits & Share / Open in Other App
    await tester.tap(find.text('Take 1.mp4'));
    await settle(tester);
    expect(find.text('Open in Instagram Edits'), findsOneWidget);
    expect(find.text('Share / Open in Other App'), findsOneWidget);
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
}

class _StaticFolders extends VaultFoldersNotifier {
  _StaticFolders(this._folders);
  final List<VaultFolder> _folders;
  @override
  Future<List<VaultFolder>> build() async => _folders;
}
