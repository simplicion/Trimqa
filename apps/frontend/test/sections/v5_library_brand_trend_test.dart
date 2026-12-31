import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/data/models/brand_voice.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/capture/teleprompter_setup_sheet.dart';
import 'package:social_studio_mobile/features/trend_lab/trend_lab_sheet.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

void main() {
  group('V5 Library & Teleprompter Dedup', () {
    appTest('re-shooting an existing script updates in place without duplicating files', (tester) async {
      final h = await pumpApp(tester, seededBackend(), location: '/library');
      final folder = await h.container.read(vaultFoldersProvider.notifier).createFolder(name: 'Hook Ideas');
      final script = await h.container.read(vaultItemsProvider.notifier).addItem(
            folderId: folder.id,
            name: 'Original Hook',
            type: VaultItemType.note,
            noteCategory: VaultNoteCategory.script,
            noteContent: 'Line 1 before edit',
          );
      await settle(tester);

      // Open the folder first (items in folders stay strictly inside folders) and long-press script
      await tester.tap(find.text('Hook Ideas'));
      await settle(tester);
      await tester.longPress(find.text('Original Hook'));
      await settle(tester);
      expect(find.text('Edit in Studio'), findsNothing); // script notes never show Edit in Studio
      await tester.tap(find.text('Shoot with Teleprompter'));
      await settle(tester);

      expect(find.byType(TeleprompterSetupSheet), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Line 1 before edit'), 'Line 1 updated once');
      await settle(tester);

      final startBtn = find.text('Open Teleprompter Camera');
      await tester.scrollUntilVisible(
        startBtn,
        240,
        scrollable: find.descendant(
          of: find.byType(TeleprompterSetupSheet),
          matching: find.byType(Scrollable),
        ).first,
      );
      await settle(tester);
      await tester.tap(startBtn);
      await settle(tester);

      // Choose Save -> Save & Open Camera
      await tester.tap(find.byKey(const Key('teleprompter.saveOption')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('teleprompter.confirmSave')));
      await settle(tester);

      final notes = h.container
          .read(vaultItemsProvider)
          .valueOrNull!
          .where((i) => i.type == VaultItemType.note && i.folderId == folder.id)
          .toList();
      expect(notes, hasLength(1));
      expect(notes.single.id, script.id);
      expect(notes.single.noteContent, 'Line 1 updated once');
    });

    appTest('folder long-press hides Studio/Teleprompter; inside folder view hides camera/studio AppBar icons',
        (tester) async {
      final h = await pumpApp(tester, seededBackend(), location: '/library');
      await h.container.read(vaultFoldersProvider.notifier).createFolder(name: 'Shots');
      await settle(tester);

      await tester.longPress(find.text('Shots'));
      await settle(tester);
      expect(find.text('Add Note or Script'), findsOneWidget);
      expect(find.text('Import Files'), findsOneWidget);
      expect(find.text('Rename Folder'), findsOneWidget);
      expect(find.text('Delete Folder'), findsOneWidget);
      expect(find.text('Edit in Studio'), findsNothing);
      expect(find.text('Shoot with Teleprompter'), findsNothing);

      // Dismiss sheet cleanly by tapping modal barrier
      Navigator.of(tester.element(find.text('Rename Folder'))).pop();
      await settle(tester);
      await tester.tap(find.text('Shots'));
      await settle(tester);
      expect(find.byTooltip('Shoot with Teleprompter'), findsNothing);
      expect(find.byTooltip('Edit in Studio'), findsNothing);
    });

    appTest('bulk Select All & Delete removes multiple folders and multiple files cleanly', (tester) async {
      final h = await pumpApp(tester, seededBackend(), location: '/library');
      await h.container.read(vaultFoldersProvider.notifier).createFolder(name: 'Folder A');
      await h.container.read(vaultFoldersProvider.notifier).createFolder(name: 'Folder B');
      await h.container.read(vaultItemsProvider.notifier).addItem(
            name: 'Clip One.mp4',
            type: VaultItemType.video,
            fileSizeBytes: 2048,
          );
      await h.container.read(vaultItemsProvider.notifier).addItem(
            name: 'Clip Two.mp4',
            type: VaultItemType.video,
            fileSizeBytes: 4096,
          );
      await settle(tester);

      expect(find.byKey(const Key('library.items.selectBtn')), findsNothing);
      expect(find.byKey(const Key('library.folders.selectBtn')), findsNothing);

      // Long-press item -> Select in sheet -> Select All & Delete
      await tester.ensureVisible(find.text('Clip One.mp4').first);
      await tester.longPress(find.text('Clip One.mp4').first);
      await settle(tester);
      await tester.tap(find.byKey(const Key('library.sheet.select')));
      await settle(tester);
      expect(find.text('1 selected'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('library.items.selectAllBtn')));
      await tester.tap(find.byKey(const Key('library.items.selectAllBtn')));
      await settle(tester);
      expect(find.text('2 selected'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('library.items.deleteSelectedBtn')));
      await tester.tap(find.byKey(const Key('library.items.deleteSelectedBtn')));
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Delete').last);
      await settle(tester);
      expect(h.container.read(vaultItemsProvider).valueOrNull, isEmpty);

      // Long-press folder -> Select in sheet -> Select All & Delete
      await tester.ensureVisible(find.text('Folder A').first);
      await tester.longPress(find.text('Folder A').first);
      await settle(tester);
      await tester.tap(find.byKey(const Key('library.folderSheet.select')));
      await settle(tester);
      expect(find.text('1 selected'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('library.folders.selectAllBtn')));
      await tester.tap(find.byKey(const Key('library.folders.selectAllBtn')));
      await settle(tester);
      expect(find.text('2 selected'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('library.folders.deleteSelectedBtn')));
      await tester.tap(find.byKey(const Key('library.folders.deleteSelectedBtn')));
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Delete').last);
      await settle(tester);
      expect(h.container.read(vaultFoldersProvider).valueOrNull, isEmpty);
    });
  });

  group('V5 Brand Identity Searchable Sheets, Custom Color Picker & Trend Lab Ideas', () {
    appTest('Industry picker supports unlimited search + subtle custom add and color picker exposes custom hex input',
        (tester) async {
      await pumpApp(tester, seededBackend(), location: '/projects/p1/brand');

      // Open Custom Color Picker on Primary Color
      await tapVisible(tester, find.text('Primary Color'));
      await settle(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Custom Hex'), '#12AB34');
      await tester.tap(find.widgetWithText(OutlinedButton, 'Apply'));
      await settle(tester);
      expect(find.text('#12AB34'), findsOneWidget);

      // Open Industry sheet, select 3 items (no max limit) + search & add custom item
      await tapVisible(tester, find.byKey(const Key('brand.industryDropdown')));
      await settle(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Search or add industry...'), 'Robotics');
      await settle(tester);
      await tester.tap(find.text('+ Add'));
      await settle(tester);
      await tester.tap(find.text('Tech & AI'));
      await tester.tap(find.text('Fitness & Health'));
      await tester.tap(find.widgetWithText(OutlinedButton, 'Done'));
      await settle(tester);

      expect(find.textContaining('Robotics'), findsWidgets);
      expect(find.textContaining('Tech & AI'), findsWidgets);
    });

    appTest('Trend Lab hosts Generate from Identity card and opens guided generator', (tester) async {
      final b = seededBackend()
        ..json('POST', '$sm/brand-voice/:projectId/generate', {
          'success': true,
          'data': {
            'outputType': 'short_video',
            'platform': 'instagram',
            'draft': {
              'format': 'video',
              'title': 'Behind the brew bar',
              'hooks': [
                {'hook': 'Why cafes dial in grind size at 6 AM', 'totalScore': 88},
              ],
              'script': {
                'beats': [
                  {'timecode': '0:00', 'spokenWords': 'Start with fresh beans.'},
                ],
                'teleprompterText': 'Start with fresh beans.',
                'cta': 'Comment BREW',
              },
              'caption': 'Walk viewers through morning espresso calibration step by step.',
              'hashtags': ['#coffee'],
            },
          },
        });

      await pumpApp(tester, b, location: '/home');
      await tester.tap(find.byKey(const Key('home.radialFab')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('home.fab.trendLab')));
      await settle(tester);

      expect(find.byType(TrendLabSheet), findsOneWidget);
      expect(find.text('Generate from Identity'), findsOneWidget);

      await tester.tap(find.text('Generate from Identity'));
      await settle(tester);

      expect(find.text('Video Script (Short or Long)'), findsOneWidget);
      expect(find.text('Carousel Slides'), findsOneWidget);
      await tester.tap(find.text('Video Script (Short or Long)'));
      await settle(tester);
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Generate from Identity'));
      await tester.tap(find.widgetWithText(FilledButton, 'Generate from Identity'));
      await settle(tester);

      expect(find.text('Why cafes dial in grind size at 6 AM'), findsOneWidget);
      expect(find.text('Start with fresh beans.'), findsOneWidget);
      expect(b.last('POST', '$sm/brand-voice/p1/generate'), isNotNull);
    });

    test('BrandVoice.copyWith(logoUrl: null) clears existing profile picture URL', () {
      final voice = BrandVoice(projectId: 'p1', logoUrl: 'https://cdn.example.com/avatar.png');
      final cleared = voice.copyWith(logoUrl: null);
      expect(cleared.logoUrl, isNull);
      final kept = voice.copyWith(tone: 'Bold');
      expect(kept.logoUrl, 'https://cdn.example.com/avatar.png');
    });

    appTest('Library handles VaultItemType.audio filtering and type-aware actions without Instagram Edits', (tester) async {
      final h = await pumpApp(tester, seededBackend(), location: '/library');
      await h.container.read(vaultItemsProvider.notifier).addItem(
            name: 'Voiceover Take.m4a',
            type: VaultItemType.audio,
            localPath: '/tmp/voiceover.m4a',
            fileSizeBytes: 8192,
          );
      await h.container.read(vaultItemsProvider.notifier).addItem(
            name: 'B-Roll.mp4',
            type: VaultItemType.video,
            localPath: '/tmp/broll.mp4',
            fileSizeBytes: 16384,
          );
      await settle(tester);

      final filterDropdown = find.byKey(const Key('library.filterDropdown'));
      await tester.ensureVisible(filterDropdown);
      await tester.tap(filterDropdown);
      await settle(tester);
      await tester.tap(find.text('Audio').last);
      await settle(tester);
      expect(find.text('Voiceover Take.m4a'), findsOneWidget);
      expect(find.text('B-Roll.mp4'), findsNothing);

      await tester.tap(find.text('Voiceover Take.m4a'));
      await settle(tester);
      expect(find.text('Edit in Studio'), findsOneWidget);
      expect(find.text('Move to Another Folder'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      expect(find.text('Open in Instagram Edits'), findsNothing);
    });
  });
}
