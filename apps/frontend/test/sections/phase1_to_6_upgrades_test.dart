import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/widgets/ai_brand_icon.dart';
import 'package:social_studio_mobile/core/widgets/platform_brand_icon.dart';
import 'package:social_studio_mobile/features/library/save_to_folder_sheet.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/manager/manager_copilot_sheet.dart';
import 'package:social_studio_mobile/features/studio/studio_session_screen.dart';
import 'package:social_studio_mobile/features/trend_lab/draft_post_sheet.dart';
import 'package:social_studio_mobile/features/trend_lab/trend_lab_sheet.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

void main() {
  test('Phase 4: VaultFoldersNotifier enforces max 64 characters for folder names', () {
    final longName = 'V' * 70;
    expect(VaultFoldersNotifier.normalizeFolderName(longName), 'V' * 64);
    expect(VaultFoldersNotifier.normalizeFolderName('VeryLongFolderName12345'), 'VeryLongFolderName12345');
    expect(VaultFoldersNotifier.normalizeFolderName('  Short  '), 'Short');
    expect(VaultFoldersNotifier.normalizeFolderName('   '), 'Folder');
  });

  appTest('Phase 1 & 3: Manager AI uses unified AiBrandIcon and global header omits Analytics button', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b);

    // Analytics removed from global header; 180 Manager AI uses unified AiBrandIcon
    expect(find.byTooltip('Analytics'), findsNothing);
    expect(find.byType(AiBrandIcon), findsWidgets);
    expect(find.byIcon(Icons.psychology_rounded), findsNothing);

    await tester.tap(find.byTooltip('Trimqa Manager AI'));
    await settle(tester);
    expect(find.byType(ManagerCopilotSheet), findsOneWidget);
    expect(find.byIcon(Icons.psychology_rounded), findsNothing);
  });

  appTest('V3 Phase 2: Auto Clipper section shows Coming Soon', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b, location: '/projects/p1/auto_clipper');

    expect(find.text('Auto Clipper'), findsWidgets);
    expect(find.text('COMING SOON'), findsOneWidget);
  });

  appTest('Phase 3: Engagement replaces Inbox Reply All & Conversation deep-link shows AI toggle beside input', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/inbox/conversations/c1', {
        'success': true,
        'conversation': {
          'id': 'c1',
          'platform': 'instagram',
          'participantName': 'Jamie Doe',
          'participantHandle': 'jamiedoe',
          'isRead': false,
          'aiAgentActive': false,
          'isHumanTakeover': false,
          'lastMessageAt': '2026-12-20T00:00:00Z',
          'messages': [
            {'id': 'm1', 'senderType': 'participant', 'content': 'Pricing details?', 'createdAt': '2026-12-20T00:00:00Z'},
          ],
        },
      });

    await pumpApp(tester, b, location: '/engagement');
    expect(find.byKey(const Key('engagement.autoDmCard')), findsNothing);
    expect(find.byKey(const Key('engagement.viewLeads')), findsOneWidget);
    expect(find.text('Reply All'), findsNothing);

    // Navigate directly to conversation deep link and check clean unboxed AI toggle in AppBar & reply field
    await pumpApp(tester, b, location: '/inbox/c1');
    expect(find.byTooltip('Enable AI for this chat'), findsOneWidget);
    expect(find.text('Take over'), findsNothing);
    expect(find.widgetWithText(TextField, 'Reply'), findsOneWidget);
  });

  appTest('Phase 4: StudioSessionScreen empty state offers Pro Video Editor gallery picker without teleprompter', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: StudioSessionScreen(autoPickGallery: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Choose a video to edit'), findsOneWidget);
    expect(find.text('Open Gallery'), findsOneWidget);
    expect(find.text('Record with teleprompter'), findsNothing);
  });

  appTest('Phase 6: Trend Lab Draft from Idea opens bottom sheets with Platform Picker, 1-10m slider & Check Hook Before/After', (tester) async {
    final b = seededBackend()
      ..json('POST', '$sm/platform-team/:platform/hooks/score', {
        'success': true,
        'data': {
          'spoken': true,
          'ranked': [
            {'hook': 'Weak opener', 'totalScore': 45, 'grade': 'WEAK', 'recommendations': ['Add specifics']},
          ],
        },
      })
      ..json('POST', '$sm/platform-team/:platform/hooks/improve', {
        'success': true,
        'data': {
          'before': {'hook': 'Weak opener', 'totalScore': 45},
          'after': {'hook': '3 shortcuts cutting video edits in half', 'totalScore': 88},
          'delta': 43,
          'whatChanged': ['Added concrete number and benefit'],
        },
      });

    await pumpApp(tester, b);
    await tester.tap(find.byKey(const Key('home.radialFab')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('home.fab.trendLab')));
    await settle(tester);
    expect(find.byType(TrendLabSheet), findsOneWidget);

    // 1. Draft from Idea -> Choice Bottom Sheet -> Draft a Post -> Platform Picker + Duration 1-10m
    await tester.tap(find.text('Draft from Idea'));
    await settle(tester);
    expect(find.text('Draft a Post'), findsOneWidget);
    expect(find.text('Repurpose Long Content'), findsOneWidget);

    await tester.tap(find.text('Draft a Post'));
    await settle(tester);
    expect(find.byType(DraftPostSheet), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);

    await tester.tap(find.text('Change'));
    await settle(tester);
    expect(find.text('All Platforms'), findsOneWidget);
    await tester.tap(find.text('All Platforms'));
    await settle(tester);
    await tester.tap(find.text('Apply (4)'));
    await settle(tester);

    // Close DraftPostSheet by dragging down
    await tester.drag(find.byType(DraftPostSheet), const Offset(0, 600));
    await settle(tester);

    // 2. Check My Content -> Bottom Sheet -> Score & Improve Hook Before/After
    await tester.tap(find.byKey(const Key('home.radialFab')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('home.fab.trendLab')));
    await settle(tester);
    await tester.tap(find.text('Check My Content'));
    await settle(tester);
    expect(find.text('Score your hook'), findsOneWidget);
    await tester.tap(find.text('Score your hook'));
    await settle(tester);

    await tester.enterText(find.byType(TextField).first, 'Weak opener');
    await tester.tap(find.text('Score Hook'));
    await settle(tester);
    expect(find.textContaining('45/100'), findsWidgets);

    await tester.tap(find.text('Improve'));
    await settle(tester);
    expect(find.text('Before & After'), findsOneWidget);
    expect(find.text('3 shortcuts cutting video edits in half'), findsOneWidget);

    // Scroll down inside the Hook Scorer sheet -> Centralized SaveToFolderSheet opens
    await tester.ensureVisible(find.text('Save'));
    await settle(tester);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.byType(SaveToFolderSheet), findsOneWidget);
  });

  appTest('DraftPostSheet uses clean 1m-10m video slider (no duplicate chip boxes) and Text Post sliders', (tester) async {
    await pumpApp(tester, seededBackend());
    await tester.tap(find.byKey(const Key('home.radialFab')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('home.fab.trendLab')));
    await settle(tester);
    await tester.tap(find.text('Draft from Idea'));
    await settle(tester);
    await tester.tap(find.text('Draft a Post'));
    await settle(tester);

    expect(find.text('10m'), findsNothing);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('1 min'), findsOneWidget);

    await tester.tap(find.text('Text Post'));
    await settle(tester);
    expect(find.text('Max Characters'), findsOneWidget);
    expect(find.text('Max Paragraphs'), findsOneWidget);
    expect(find.text('Max Lines'), findsOneWidget);
  });

  appTest('StudioSessionScreen compact header fits at 320dp width with zero overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: StudioSessionScreen(autoPickGallery: false),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
    expect(find.text('Pro Video Editor'), findsOneWidget);
    expect(find.text('Open Gallery'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  appTest('V2 Phase 3: Home hides Workspace header/Leads box & shows single featured Milestone with sheet manager', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/projects/:id/milestones', {
        'success': true,
        'milestones': [
          {
            'id': 'ms1',
            'title': '30 Videos in 30 Days',
            'targetCount': 30,
            'currentCount': 6,
            'unit': 'videos',
            'cadence': '1 video per day',
            'isPinned': true,
            'isCompleted': false,
          },
          {
            'id': 'ms2',
            'title': 'Reach 10K Followers',
            'targetCount': 10000,
            'currentCount': 1200,
            'unit': 'followers',
            'isPinned': false,
            'isCompleted': false,
          },
        ],
      });

    await pumpApp(tester, b);
    expect(find.text('Workspace'), findsNothing);
    expect(find.text('Leads Captured'), findsNothing);
    expect(find.byKey(const Key('home.milestoneCard')), findsOneWidget);
    expect(find.text('30 Videos in 30 Days'), findsOneWidget);
    expect(find.text('Reach 10K Followers'), findsNothing);
    expect(find.textContaining('/3'), findsNothing);
    expect(find.textContaining('/10'), findsNothing);

    await tapVisible(tester, find.byKey(const Key('home.milestoneCard')));
    await settle(tester);
    expect(find.text('Project Milestones (2)'), findsOneWidget);
    expect(find.text('30 Videos in 30 Days'), findsWidgets);
    expect(find.text('Reach 10K Followers'), findsOneWidget);
  });

  appTest('V3 Phase 5: Analytics page is completely deleted & Home shows adaptive connected platform cards', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/projects', {
        'success': true,
        'projects': [
          projectJson(accounts: [
            accountJson(id: 'a_fb', platform: 'facebook', name: 'Acme FB'),
            accountJson(id: 'a_ig', platform: 'instagram', name: 'Acme IG'),
            accountJson(id: 'a_li', platform: 'linkedin', name: 'Acme LI'),
            accountJson(id: 'a_yt', platform: 'youtube', name: 'Acme YT'),
          ]),
        ],
      });
    await pumpApp(tester, b, location: '/home');

    expect(find.text('Analytics'), findsNothing);
    expect(find.text('Instagram'), findsOneWidget);
    expect(find.text('YouTube'), findsOneWidget);
    final rowScroll = find.descendant(
      of: find.byKey(const Key('home.connectedPlatformRow')),
      matching: find.byType(Scrollable),
    );
    await tester.drag(rowScroll, const Offset(-380, 0));
    await settle(tester);
    expect(find.text('LinkedIn'), findsOneWidget);
    expect(find.text('Facebook'), findsOneWidget);
  });

  appTest('V3 Phase 3: Composer is single-screen, shows connected-only channels, and Next opens Schedule & Auto-DM Bottom Sheet', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b, location: '/posts/new?projectId=p1');

    expect(find.text('1. Content'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Caption *'), 'Test post launch');
    await tester.scrollUntilVisible(find.text('Instagram'), 250, scrollable: find.byType(Scrollable).first);
    await settle(tester);
    expect(find.byType(PlatformBrandIcon), findsOneWidget);
    await tapVisible(tester, find.text('Instagram'));
    if (find.text('Save Instagram Settings').evaluate().isNotEmpty) {
      await tapVisible(tester, find.text('Save Instagram Settings'));
    }

    await tapVisible(tester, find.text('Next'));
    await settle(tester);
    expect(find.text('Finalize & Schedule'), findsOneWidget);
    expect(find.text('Enable Auto-DM & Comment'), findsOneWidget);
    expect(find.textContaining('Visibility'), findsNothing);
  });

  appTest('V2 Phase 5: Engage omits Auto-DM, puts Leads icon beside Search & count beside Automations; form omits Quick Templates', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/engagement/stats', {
        'success': true,
        'stats': {'totalRules': 2, 'totalAutomations': 2, 'totalDmsSent': 14, 'totalLiked': 8, 'totalLeadsGenerated': 3},
      })
      ..json('GET', '$sm/engagement/rules', {'success': true, 'rules': []});

    await pumpApp(tester, b, location: '/projects/p1/engagement');
    expect(find.byKey(const Key('engagement.autoDmCard')), findsNothing);
    expect(find.byKey(const Key('engagement.autoDmSwitch')), findsNothing);
    expect(find.text('AI Inbox Reply'), findsNothing);
    expect(find.byKey(const Key('engagement.searchInput')), findsOneWidget);
    expect(find.byKey(const Key('engagement.viewLeads')), findsOneWidget);
    expect(find.byKey(const Key('engagement.automationCount')), findsOneWidget);
    expect(find.text('AUTOMATIONS'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('engagement.automationCount')),
        matching: find.text('0'),
      ),
      findsOneWidget,
    );
    expect(find.text('Network metrics'), findsNothing);

    await tester.tap(find.byKey(const Key('engagement.fab.main')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('engagement.fab.commentFunnel')));
    await settle(tester);
    expect(find.text('QUICK TEMPLATES'), findsNothing);
    expect(find.text('Enable AI Multi-Turn Agent'), findsNothing);
    expect(find.text('Universal'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('engagement.sendDmSwitch')));
    expect(find.text('Required Follow'), findsOneWidget);
  });
}
