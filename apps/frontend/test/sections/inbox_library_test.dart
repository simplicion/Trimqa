import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/providers.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/shell/extra_routes.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

void main() {
  group('Engagement & Deep-Link Threads', () {
    appTest('/inbox redirects cleanly to Engagement tab with Leads icon & Search', (tester) async {
      final b = seededBackend();
      final h = await pumpApp(tester, b);
      h.router.go('/inbox');
      await settle(tester);
      expect(find.byType(EngagementNavScreen), findsOneWidget);
      expect(find.byKey(const Key('engagement.autoDmCard')), findsNothing);
      expect(find.byKey(const Key('engagement.searchInput')), findsOneWidget);
      expect(find.byKey(const Key('engagement.viewLeads')), findsOneWidget);
    });

    appTest('reply posts {content, senderType:agent} and reloads the thread', (tester) async {
      final b = seededBackend()
        ..json('POST', '$sm/inbox/conversations/:id/messages', {'success': true, 'message': {'id': 'm2', 'senderType': 'agent', 'content': 'Yes we do!'}}, status: 201);
      await pumpApp(tester, b, location: '/inbox/conv1');
      await tester.enterText(find.widgetWithText(TextField, 'Reply'), 'Yes we do!');
      await tester.tap(find.byTooltip('Send'));
      await settle(tester);
      expect(b.last('POST', '$sm/inbox/conversations/conv1/messages')!.json, {'content': 'Yes we do!', 'senderType': 'agent'});
      expect(b.calls('GET', '$sm/inbox/conversations/conv1'), hasLength(2));
    });

    appTest('AI suggestions fill the reply box', (tester) async {
      final b = seededBackend()
        ..json('GET', '$sm/inbox/conversations/:id/ai-suggestions', {
          'success': true,
          'suggestions': [
            {'tone': 'friendly', 'text': 'We ship to Canada in 3-5 days!'},
          ],
          'brandToneApplied': 'Friendly & conversational',
        });
      await pumpApp(tester, b, location: '/inbox/conv1');
      await tester.tap(find.byTooltip('Suggest replies in brand voice'));
      await settle(tester);
      await tester.tap(find.text('We ship to Canada in 3-5 days!'));
      await settle(tester);
      final field = tester.widget<TextField>(find.widgetWithText(TextField, 'Reply'));
      expect(field.controller!.text, 'We ship to Canada in 3-5 days!');
    });

    appTest('offline reply is queued and shown as waiting to send', (tester) async {
      final b = seededBackend()..networkError('POST', '$sm/inbox/conversations/:id/messages');
      final h = await pumpApp(tester, b, location: '/inbox/conv1');
      await tester.enterText(find.widgetWithText(TextField, 'Reply'), 'Back soon');
      await tester.tap(find.byTooltip('Send'));
      await settle(tester);
      expect(find.text('Waiting to send'), findsOneWidget);
      expect(h.outboxStorage.rows.single['label'], 'Send inbox reply');
      // Going offline must not reload every screen (regression: SocialApi watched the outbox).
      expect(b.calls('GET', '$sm/inbox/conversations/conv1'), hasLength(1));
      expect(b.calls('POST', '$sm/inbox/conversations/conv1/messages'), hasLength(1));
    });
  });

  group('Library Vault', () {
    appTest('vault is clean and empty when no items or folders are created', (tester) async {
      await pumpApp(tester, seededBackend(), location: '/library');
      expect(find.text('Library is empty'), findsOneWidget);
      expect(find.text('Viral Reels & Shorts'), findsNothing);
      expect(find.text('High-Converting Hooks'), findsNothing);
      expect(find.text('B-Roll & Product Takes'), findsNothing);
      expect(find.text('3-Sec Curiosity Pattern Interrupt'), findsNothing);
      expect(find.text('Add'), findsWidgets);
    });

    appTest('tapping a folder opens full-screen folder view without Vault Root', (tester) async {
      final h = await pumpApp(tester, seededBackend(), location: '/library');
      final folder = await h.container.read(vaultFoldersProvider.notifier).createFolder(name: 'Reels Library');
      await h.container.read(vaultItemsProvider.notifier).addItem(
            folderId: folder.id,
            name: 'Product Teaser Script',
            type: VaultItemType.note,
            noteCategory: VaultNoteCategory.script,
            noteContent: 'HOOK: High converting teaser',
          );
      await settle(tester);
      expect(find.text('Reels Library'), findsOneWidget);
      await tester.tap(find.text('Reels Library'));
      await settle(tester);
      expect(find.text('Vault Root'), findsNothing);
      expect(find.text('Product Teaser Script'), findsOneWidget);
    });

    appTest('filtering by notes shows only notes', (tester) async {
      final h = await pumpApp(tester, seededBackend(), location: '/library');
      await h.container.read(vaultItemsProvider.notifier).addItem(
            name: 'Curiosity Pattern Interrupt',
            type: VaultItemType.note,
            noteCategory: VaultNoteCategory.hook,
            noteContent: 'Stop scrolling...',
          );
      await h.container.read(vaultItemsProvider.notifier).addItem(
            name: 'B-Roll Clip 1',
            type: VaultItemType.video,
          );
      await settle(tester);
      expect(find.text('Curiosity Pattern Interrupt'), findsOneWidget);
      expect(find.text('B-Roll Clip 1'), findsOneWidget);

      expect(find.text('Device Library · Stored offline on phone'), findsNothing);
      final searchField = find.byType(TextField).first;
      final filterDropdown = find.byKey(const Key('library.filterDropdown'));
      expect((tester.getCenter(filterDropdown).dy - tester.getCenter(searchField).dy).abs(), lessThan(20));
      await tester.ensureVisible(filterDropdown);
      await tester.tap(filterDropdown);
      await settle(tester);
      await tester.tap(find.text('Scripts').last);
      await settle(tester);
      expect(find.text('Curiosity Pattern Interrupt'), findsOneWidget);
      expect(find.text('B-Roll Clip 1'), findsNothing);
    });

    appTest('tapping a note opens note sheet and copies its content', (tester) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      final h = await pumpApp(tester, seededBackend(), location: '/library');
      await h.container.read(vaultItemsProvider.notifier).addItem(
            name: 'Viral Hook Note',
            type: VaultItemType.note,
            noteCategory: VaultNoteCategory.hook,
            noteContent: 'High converting copy hook',
          );
      await settle(tester);
      // Clean rows do not display inline Copy or Edit in Studio icons.
      expect(find.byTooltip('Copy'), findsNothing);
      expect(find.byTooltip('Edit in Studio'), findsNothing);

      await tester.tap(find.text('Viral Hook Note'));
      await settle(tester);
      await tester.tap(find.text('Copy Text'));
      await settle(tester);
      expect(copiedText, 'High converting copy hook');
    });

    appTest('folders display content counts for Videos, Scripts, Notes, Audios, and Images', (tester) async {
      final h = await pumpApp(tester, seededBackend(), location: '/library');
      final folder = await h.container.read(vaultFoldersProvider.notifier).createFolder(name: 'Creator Pack');
      final items = h.container.read(vaultItemsProvider.notifier);
      await items.addItem(folderId: folder.id, name: 'Clip 1.mp4', type: VaultItemType.video);
      await items.addItem(folderId: folder.id, name: 'Clip 2.mp4', type: VaultItemType.video);
      await items.addItem(
        folderId: folder.id,
        name: 'Opening Script',
        type: VaultItemType.note,
        noteCategory: VaultNoteCategory.script,
        noteContent: 'Hook line',
      );
      await items.addItem(
        folderId: folder.id,
        name: 'Idea Note',
        type: VaultItemType.note,
        noteCategory: VaultNoteCategory.general,
        noteContent: 'Reminder',
      );
      await items.addItem(
        folderId: folder.id,
        name: 'Hook Note',
        type: VaultItemType.note,
        noteCategory: VaultNoteCategory.hook,
        noteContent: 'Stop scrolling',
      );
      await items.addItem(folderId: folder.id, name: 'Voiceover.m4a', type: VaultItemType.audio);
      await settle(tester);

      expect(find.text('Creator Pack'), findsOneWidget);
      expect(find.text('2 Videos'), findsOneWidget);
      expect(find.text('1 Scripts'), findsOneWidget);
      expect(find.text('2 Notes'), findsOneWidget);
      expect(find.text('1 Audios'), findsOneWidget);
      expect(find.text('0 Images'), findsOneWidget);
    });

    appTest('creating a folder via New Folder sheet and opening it keeps shell intact even offline', (tester) async {
      final h = await pumpApp(tester, seededBackend(), location: '/library');
      h.container.read(outboxProvider).reportReachable(false);
      await settle(tester);

      expect(find.textContaining('Offline mode'), findsOneWidget);
      await tester.tap(find.text('Add').first);
      await settle(tester);
      await tester.tap(find.text('New Folder'));
      await settle(tester);

      await tester.enterText(find.widgetWithText(TextField, 'Folder Name'), 'Offline Pack');
      await tester.tap(find.text('Create'));
      await settle(tester);

      // Library screen remains mounted (not popped to a blank black navigator) and displays the new folder.
      expect(find.text('Offline Pack'), findsOneWidget);
      await tester.tap(find.text('Offline Pack'));
      await settle(tester);

      expect(find.byType(BackButton), findsOneWidget);
      expect(find.text('Offline Pack'), findsWidgets);
    });

    appTest('offline mode reports error when AI 2D Studio is unreachable and Retry clears offline banner on recovery', (tester) async {
      final b = seededBackend()
        ..json('GET', '/health', {'status': 'healthy'})
        ..networkError('GET', '/api/v1/video-agent/accounts');
      final h = await pumpApp(tester, b, location: '/studio');
      h.container.read(outboxProvider).reportReachable(false);
      await settle(tester);
      expect(find.textContaining('Offline mode'), findsOneWidget);

      await tester.tap(find.byKey(const Key('studio.fabPlus')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('studio.fab.ai2d')));
      await settle(tester);
      expect(
        find.textContaining('You appear to be offline'),
        findsOneWidget,
      );

      // Connection returns: tapping Retry on the Offline banner probes /health and recovers cleanly.
      b.json('GET', '/api/v1/video-agent/accounts', {
        'accounts': [
          {
            'provider': 'ANTIGRAVITY',
            'displayName': 'Google Antigravity',
            'connected': true,
            'status': 'CONNECTED',
            'isDefault': true,
          }
        ],
        'hasConnectedAgent': true,
        'defaultProvider': 'ANTIGRAVITY',
        'vaultConfigured': true,
      });
      await tester.tap(find.text('Retry'));
      await settle(tester);
      expect(find.textContaining('Offline mode'), findsNothing);
      expect(h.container.read(outboxProvider).online, isTrue);
    });
  });
}
