import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/widgets/universal_skeleton.dart';
import 'package:social_studio_mobile/features/dashboard/home_upcoming_calendar.dart';
import 'package:social_studio_mobile/features/dashboard/studio_dashboard_screen.dart';
import 'package:social_studio_mobile/features/library/library_screen.dart';
import 'package:social_studio_mobile/features/posts/post_composer_screen.dart';
import 'package:social_studio_mobile/features/workspace/project_workspace_screen.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

void main() {
  appTest('Workspace: skeleton while the project loads; error offers retry and Go to Home', (tester) async {
    final b = seededBackend();
    final gate = b.hold('GET', '$sm/projects/p1', {'success': true, 'project': projectDetailJson()});
    final h = await pumpApp(tester, b);
    h.router.push('/projects/p1/content');
    await settle(tester);
    expect(find.byType(UniversalSkeleton), findsWidgets);
    gate.complete();
    await settle(tester);
    expect(find.text('Launch teaser'), findsOneWidget);

    b.fail('GET', '$sm/projects/p2', 404, 'Project not found');
    h.router.push('/projects/p2/brand');
    await settle(tester);
    expect(find.text('Project not found'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Go to Home'));
    await settle(tester);
    expect(h.router.routerDelegate.currentConfiguration.uri.path, '/home');
  });

  appTest('Content: empty list offers "Create content" which opens the composer', (tester) async {
    final b = seededBackend()..json('GET', '$sm/posts', {'success': true, 'posts': []});
    await pumpApp(tester, b, location: '/projects/p1/content');
    expect(find.text('No content yet'), findsOneWidget);
    await tester.tap(find.widgetWithText(FloatingActionButton, 'Create content'));
    await settle(tester);
    expect(find.byType(PostComposerScreen), findsOneWidget);
    expect(b.last('GET', '$sm/posts')!.query['projectId'], 'p1');
  });

  appTest('Content: a list error keeps the section and offers retry', (tester) async {
    final b = seededBackend()..fail('GET', '$sm/posts', 400, 'Invalid status filter');
    await pumpApp(tester, b, location: '/projects/p1/content');
    expect(find.text('Invalid status filter'), findsOneWidget);
    b.json('GET', '$sm/posts', {'success': true, 'posts': [postJson()]});
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('Launch teaser'), findsOneWidget);
  });

  appTest('Calendar: embedded on Home (no list view), shows range and caps upcoming to 2 posts', (tester) async {
    final now = DateTime.now();
    final futurePosts = [
      for (var i = 1; i <= 5; i++)
        postJson(
          id: 'up$i',
          title: 'Upcoming Drop $i',
          status: 'scheduled',
          scheduledFor: now.add(Duration(days: i)).toUtc().toIso8601String(),
        ),
    ];
    final b = seededBackend()
      ..json('GET', '$sm/posts', {'success': true, 'posts': futurePosts})
      ..json('GET', '$sm/projects/:id/dashboard', {
        'success': true,
        'dashboard': {
          'metrics': {'postsScheduledThisWeek': 5, 'postsAwaitingApproval': 0, 'editingTasksInProgress': 0, 'postsPublishedThisMonth': 4, 'overdueTasks': 0, 'publishingFailures': 0},
          'attentionItems': [],
          'upcomingContent': futurePosts,
        },
      });
    await pumpApp(tester, b, location: '/projects/p1/calendar');
    await settle(tester);
    expect(find.byType(StudioDashboardScreen), findsOneWidget, reason: 'legacy /calendar redirects to /home');
    await tester.scrollUntilVisible(find.byType(HomeUpcomingCalendar), 300, scrollable: find.byType(Scrollable).first);
    await settle(tester);
    expect(find.byTooltip('List view'), findsNothing, reason: 'list view removed');
    expect(find.byTooltip('Month view'), findsNothing, reason: 'list view toggle removed');
    expect(find.byKey(const Key('calendarDay.15')), findsOneWidget);
    final q = b.last('GET', '$sm/posts')!.query;
    expect(q['from'], isNotNull);
    expect(q['to'], isNotNull);

    await tester.scrollUntilVisible(find.text('Upcoming Drop 2'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Upcoming Drop 1'), findsOneWidget);
    expect(find.text('Upcoming Drop 2'), findsOneWidget);
    expect(find.text('Upcoming Drop 3'), findsNothing, reason: 'capped at 2 upcoming posts');
    expect(find.text('Upcoming Drop 4'), findsNothing, reason: 'capped at 2 upcoming posts');
    expect(find.text('Upcoming Drop 5'), findsNothing, reason: 'capped at 2 upcoming posts');
  });

  appTest('Media: legacy /projects/:id/media redirects to dedicated Library screen', (tester) async {
    await pumpApp(tester, seededBackend(), location: '/projects/p1/media');
    await settle(tester);
    expect(find.byType(LibraryScreen), findsOneWidget);
  });

  appTest('Content: unified view (no Publishing segment or checklist icon), status filter & long-press Select All delete', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/posts', {
        'success': true,
        'posts': [
          postJson(id: 'post_1', title: 'Launch teaser', status: 'draft'),
          postJson(id: 'post_2', title: 'Product reveal', status: 'published'),
        ],
      })
      ..json('POST', '$sm/posts/bulk-delete', {
        'success': true,
        'deletedCount': 2,
        'deletedIds': ['post_1', 'post_2'],
      });
    await pumpApp(tester, b, location: '/projects/p1/publishing');
    await settle(tester);

    expect(find.byKey(const Key('content.selectModeBtn')), findsNothing);
    expect(find.byIcon(Icons.checklist_rounded), findsNothing);
    expect(find.byKey(const Key('content.searchInput')), findsOneWidget);
    expect(find.text('Publishing (0)'), findsNothing);
    expect(find.text('All (2)'), findsOneWidget);
    expect(find.byKey(const Key('content.filter.draft')), findsOneWidget);

    await tester.tap(find.byKey(const Key('content.filter.all')));
    await settle(tester);
    expect(find.text('Launch teaser'), findsOneWidget);
    expect(find.text('Product reveal'), findsOneWidget);

    // Long press selects item and reveals Select All (2) + Bulk Delete controls
    await tester.longPress(find.text('Launch teaser'));
    await settle(tester);
    expect(find.byKey(const Key('content.selectionBar')), findsOneWidget);
    expect(find.text('Select All (2)'), findsOneWidget);
    expect(find.text('Delete (1)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('content.selectAllBtn')));
    await settle(tester);
    expect(find.text('Delete (2)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('content.bulkDeleteBtn')));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Delete (2)'));
    await settle(tester);
    expect(b.last('POST', '$sm/posts/bulk-delete')?.json['ids'], containsAll(['post_1', 'post_2']));
  });

  appTest('Home renders 4 Connect buttons when 0 connected and adaptive cards when 4 connected', (tester) async {
    final bEmpty = seededBackend()
      ..json('GET', '$sm/projects', {
        'success': true,
        'projects': [projectJson(accounts: const [])],
      })
      ..json('GET', '$sm/projects/:id/platform-summaries', {
        'success': true,
        'summaries': [
          {'platform': 'facebook', 'connected': false, 'totalViews': 0, 'followersCount': 0, 'totalVideosUploaded': 0, 'latestVideo': null},
          {'platform': 'instagram', 'connected': false, 'totalViews': 0, 'followersCount': 0, 'totalVideosUploaded': 0, 'latestVideo': null},
          {'platform': 'linkedin', 'connected': false, 'totalViews': 0, 'followersCount': 0, 'totalVideosUploaded': 0, 'latestVideo': null},
          {'platform': 'youtube', 'connected': false, 'totalViews': 0, 'followersCount': 0, 'totalVideosUploaded': 0, 'latestVideo': null},
        ],
      });
    await pumpApp(tester, bEmpty, location: '/home');
    expect(find.byKey(const Key('home.emptyConnectGrid')), findsOneWidget);
    expect(find.byKey(const Key('home.connect.facebook')), findsOneWidget);
    expect(find.byKey(const Key('home.connect.instagram')), findsOneWidget);
    expect(find.byKey(const Key('home.connect.linkedin')), findsOneWidget);
    expect(find.byKey(const Key('home.connect.youtube')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('home.emptyConnectGrid')), matching: find.text('Facebook')), findsNothing);
    expect(find.descendant(of: find.byKey(const Key('home.emptyConnectGrid')), matching: find.text('Instagram')), findsNothing);

    final bFull = seededBackend()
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
      })
      ..json('GET', '$sm/projects/:id/platform-summaries', {
        'success': true,
        'summaries': [
          {'platform': 'facebook', 'connected': true, 'totalViews': 100, 'followersCount': 500, 'totalVideosUploaded': 1, 'latestVideo': null},
          {'platform': 'instagram', 'connected': true, 'totalViews': 200, 'followersCount': 900, 'totalVideosUploaded': 2, 'latestVideo': null},
          {'platform': 'linkedin', 'connected': true, 'totalViews': 300, 'followersCount': 400, 'totalVideosUploaded': 1, 'latestVideo': null},
          {'platform': 'youtube', 'connected': true, 'totalViews': 400, 'followersCount': 1200, 'totalVideosUploaded': 3, 'latestVideo': null},
        ],
      });
    await pumpApp(tester, bFull, location: '/home');
    expect(find.byKey(const Key('home.connectMorePlatforms')), findsNothing);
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
    expect(find.text('Analytics'), findsNothing);
  });

  appTest('Brand: edit and save posts the brand voice via searchable bottom sheets', (tester) async {
    final b = seededBackend()..json('POST', '$sm/brand-voice/:projectId', {'success': true, 'profile': {'id': 'bv1', 'projectId': 'p1'}});
    await pumpApp(tester, b, location: '/projects/p1/brand');
    await tapVisible(tester, find.byKey(const Key('brand.toneField')));
    await tester.tap(find.text('Bold & energetic'));
    await settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Done'));
    await settle(tester);
    await tapVisible(tester, find.widgetWithText(ElevatedButton, 'Save brand identity'));
    final body = b.last('POST', '$sm/brand-voice/p1')!.json;
    expect('${body['tone']}', contains('Bold & energetic'));
    expect(body['targetAudience'], 'Small business owners');
    expect(body['forbiddenWords'], ['cheap']);
    expect((body['metadata'] as Map)['contentPillars'], ['Education']);
    expect(find.text('Brand identity saved'), findsOneWidget);
    expect(b.calls('GET', '$sm/brand-voice/p1').length, 2); // reloaded after save
  });

  appTest('Brand Identity: removes Brand consciousness section and edits Project Name, Website URL & Tagline', (tester) async {
    final b = seededBackend()
      ..json('PUT', '$sm/projects/:id', {'success': true, 'project': {'id': 'p1', 'name': 'Acme Studio Renamed'}})
      ..json('POST', '$sm/brand-voice/:projectId', {'success': true, 'profile': {'id': 'bv1', 'projectId': 'p1'}});
    await pumpApp(tester, b, location: '/projects/p1/brand');
    expect(find.text('Brand consciousness'), findsNothing);
    expect(find.byKey(const Key('brand.projectNameField')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('brand.projectNameField')), 'Acme Studio Renamed');
    await tester.pump();
    final list = find.byType(Scrollable).first;
    final website = find.byKey(const Key('brand.websiteField'));
    await tester.scrollUntilVisible(website, 220, scrollable: list);
    await tester.enterText(website, 'https://acme.studio');
    final tagline = find.byKey(const Key('brand.taglineField'));
    await tester.scrollUntilVisible(tagline, 180, scrollable: list);
    await tester.enterText(tagline, 'Cafe quality at home');
    await tester.pump();

    await tapVisible(tester, find.widgetWithText(ElevatedButton, 'Save brand identity'));
    await settle(tester);

    final renameBody = b.last('PUT', '$sm/projects/p1')!.json;
    expect(renameBody['name'], 'Acme Studio Renamed');
    final bvBody = b.last('POST', '$sm/brand-voice/p1')!.json;
    expect((bvBody['metadata'] as Map)['website'], 'https://acme.studio');
    expect((bvBody['metadata'] as Map)['tagline'], 'Cafe quality at home');
  });

  appTest('Brand: offline save is queued in the outbox', (tester) async {
    final b = seededBackend()..networkError('POST', '$sm/brand-voice/:projectId');
    final h = await pumpApp(tester, b, location: '/projects/p1/brand');
    await tapVisible(tester, find.byKey(const Key('brand.toneField')));
    await tester.tap(find.text('Bold & energetic'));
    await settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Done'));
    await settle(tester);
    await tapVisible(tester, find.widgetWithText(ElevatedButton, 'Save brand identity'));
    expect(find.text('Saved offline. It will sync when you are back online.'), findsOneWidget);
    expect(h.outboxStorage.rows.single['path'], '$sm/brand-voice/p1');
    expect(find.byTooltip('Sync status'), findsOneWidget);
  });

  appTest('Channels: accounts of other projects are never offered here (project isolation)', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b, location: '/projects/p1/accounts');
    expect(find.text('Acme LinkedIn'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Link'), findsNothing);
    expect(b.calls('POST', '$sm/projects/p1/accounts'), isEmpty);
  });

  appTest('Workspace: Evergreen queue section is completely removed', (tester) async {
    await pumpApp(tester, seededBackend(), location: '/projects/p1/evergreen');
    expect(find.text('Unknown section "evergreen"'), findsOneWidget);
  });

  appTest('ProjectSwitcher: rename icon renames project with PUT {name}', (tester) async {
    final b = seededBackend()..json('PUT', '$sm/projects/:id', {'success': true, 'project': projectJson(name: 'Acme Relaunch')});
    await pumpApp(tester, b, location: '/home');
    await tester.tap(find.byKey(const Key('projectSwitcher')));
    await settle(tester);
    await tester.tap(find.byTooltip('Rename project').first);
    await settle(tester);
    await tester.enterText(find.byType(TextField).last, 'Acme Relaunch');
    await tester.tap(find.widgetWithText(TextButton, 'Save').last);
    await settle(tester);
    final body = b.last('PUT', '$sm/projects/p1')!.json;
    expect(body, {'name': 'Acme Relaunch'});
    expect(find.text('Project renamed'), findsOneWidget);
  });

  appTest('Inbox tab inside a project filters conversations by project', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b, location: '/projects/p1/inbox');
    expect(find.byType(ProjectWorkspaceScreen), findsOneWidget);
    expect(find.text('Jordan Fan'), findsOneWidget);
    expect(b.last('GET', '$sm/inbox/conversations')!.query['projectId'], 'p1');
  });

  appTest('Home removes top tile strip and Profile sheet removes AI 2D Studio', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b, location: '/home');
    expect(find.byKey(const Key('workspace-tiles')), findsNothing);
    expect(find.text('Leads Captured'), findsNothing);
    expect(find.byKey(const Key('home.radialFab')), findsOneWidget);

    await tester.tap(find.byKey(const Key('header.profileAvatar')));
    await settle(tester);
    expect(find.text('AI 2D Studio'), findsNothing);
  });

  appTest('Engage tab replaces Automation Summary with count + Auto-DM + Leads and per-rule stats', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/engagement/rules', {
        'rules': [
          {
            'id': 'r1',
            'userId': 'u1',
            'projectId': 'p1',
            'name': 'Reel Guide Reply',
            'status': 'active',
            'triggerType': 'comment_keyword',
            'triggerKeywords': ['guide'],
            'actionAutoLike': true,
            'actionSendDm': true,
            'actionDmTemplate': 'Sent you the guide!',
            'totalTriggered': 12,
            'totalDmsSent': 9,
            'totalLiked': 11,
            'totalCommentReplies': 7,
            'totalFollowVerified': 2,
            'createdAt': '2026-12-20T10:00:00.000Z',
            'updatedAt': '2026-12-20T12:30:00.000Z',
          },
        ],
      })
      ..json('DELETE', '$sm/engagement/rules/:id', {'success': true})
      ..json('GET', '$sm/engagement/stats', {
        'stats': {
          'totalAutomations': 1,
          'activeAutomations': 1,
          'totalDmsSent': 9,
          'totalLiked': 11,
          'totalCommentReplies': 7,
          'totalLeadsGenerated': 3,
        },
      });
    await pumpApp(tester, b, location: '/projects/p1/engagement');
    expect(find.text('Automation Summary'), findsNothing);
    expect(find.byKey(const Key('engagement.automationCount')), findsOneWidget);
    expect(find.byKey(const Key('engagement.autoDmCard')), findsNothing);
    expect(find.byKey(const Key('engagement.autoDmSwitch')), findsNothing);
    expect(find.byKey(const Key('engagement.viewLeads')), findsOneWidget);
    expect(find.text('Reel Guide Reply'), findsOneWidget);
    expect(find.text('9 DMs'), findsOneWidget);
    expect(find.text('7 replies'), findsOneWidget);
    expect(find.text('11 likes'), findsOneWidget);
    expect(find.textContaining('Created Dec 20'), findsOneWidget);
    expect(find.textContaining('Updated Dec 20'), findsOneWidget);
    expect(find.byKey(const Key('engagement.searchInput')), findsOneWidget);

    // Search filters rules cleanly
    await tester.enterText(find.byKey(const Key('engagement.searchInput')), 'NonExistentRuleXYZ');
    await settle(tester);
    expect(find.text('Reel Guide Reply'), findsNothing);
    expect(find.text('No Matching Automations'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('engagement.searchInput')), 'Reel Guide');
    await settle(tester);
    expect(find.text('Reel Guide Reply'), findsOneWidget);
    // Edit/Delete buttons live inside the detail bottom sheet, not inline on cards.
    expect(find.byTooltip('Edit automation'), findsNothing);
    expect(find.byTooltip('Delete automation'), findsNothing);

    await tester.tap(find.text('Reel Guide Reply'));
    await settle(tester);
    expect(find.byTooltip('Edit automation'), findsOneWidget);
    expect(find.byTooltip('Delete automation'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete automation'));
    await settle(tester);
    await tester.tap(find.text('Delete'));
    await settle(tester);
    expect(b.calls('DELETE', '$sm/engagement/rules/r1'), hasLength(1));
  });

  appTest('Deleting a project requires account password and sends DELETE with password', (tester) async {
    final b = seededBackend()
      ..json('DELETE', '$sm/projects/:id', {'success': true});
    await pumpApp(tester, b, location: '/projects');

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await settle(tester);
    await tester.tap(find.text('Delete project'));
    await settle(tester);

    expect(find.byKey(const Key('projectDelete.passwordInput')), findsOneWidget);
    // Empty submit stays open with validation message
    await tester.tap(find.byKey(const Key('projectDelete.confirmBtn')));
    await settle(tester);
    expect(find.text('Password is required'), findsOneWidget);
    expect(b.calls('DELETE', '$sm/projects/p1'), isEmpty);

    await tester.enterText(find.byKey(const Key('projectDelete.passwordInput')), 'CreatorPass123!');
    await tester.tap(find.byKey(const Key('projectDelete.confirmBtn')));
    await settle(tester);
    expect(b.calls('DELETE', '$sm/projects/p1'), hasLength(1));
    expect(b.last('DELETE', '$sm/projects/p1')?.json['password'], 'CreatorPass123!');
    expect(b.calls('GET', '$sm/billing/status'), isNotEmpty);
  });

  appTest('ProjectsList shows paid unclaimed extra slot banner and allows new project without extra payment', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/projects', {
        'success': true,
        'projects': [
          projectJson(id: 'p1', name: 'Base 1'),
          projectJson(id: 'p2', name: 'Base 2'),
        ],
        'total': 2,
      })
      ..json('GET', '$sm/billing/status', {
        'canAccess': true,
        'isTrial': false,
        'hasActivePlan': true,
        'unclaimedExtraSlotsCount': 1,
      });

    await pumpApp(tester, b, location: '/projects');
    await settle(tester);
    expect(find.byKey(const Key('projects.unclaimedSlotBanner')), findsOneWidget);
    expect(find.text('New project (1 slot ready)'), findsOneWidget);
    expect(find.textContaining('Add Extra Project (₹650)'), findsNothing);
  });

  appTest('SharedContent: search input, Platform & Status dropdowns, and long-press multi-select Select All delete', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/shared-content', {
        'success': true,
        'items': [
          {
            'id': 'sh_1',
            'projectId': 'p1',
            'sourcePlatform': 'youtube',
            'sourceFormat': 'video',
            'status': 'ready',
            'stage': 'done',
            'progress': 100,
            'title': 'YouTube Hook Breakdown',
            'outputs': [],
          },
          {
            'id': 'sh_2',
            'projectId': 'p1',
            'sourcePlatform': 'instagram',
            'sourceFormat': 'reel',
            'status': 'failed',
            'stage': 'failed',
            'progress': 0,
            'title': 'Instagram Carousel Link',
            'outputs': [],
          },
        ],
      })
      ..json('POST', '$sm/shared-content/bulk-delete', {
        'success': true,
        'deletedCount': 2,
        'deletedIds': ['sh_1', 'sh_2'],
      });

    await pumpApp(tester, b, location: '/projects/p1/shared_content');
    await settle(tester);

    expect(find.byKey(const Key('shared.searchInput')), findsOneWidget);
    expect(find.byKey(const Key('shared.platformDropdown')), findsOneWidget);
    expect(find.byKey(const Key('shared.statusDropdown')), findsOneWidget);
    expect(find.text('YouTube Hook Breakdown'), findsOneWidget);
    expect(find.text('Instagram Carousel Link'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('shared.searchInput')), 'YouTube');
    await settle(tester);
    expect(find.text('YouTube Hook Breakdown'), findsOneWidget);
    expect(find.text('Instagram Carousel Link'), findsNothing);

    await tester.enterText(find.byKey(const Key('shared.searchInput')), '');
    await settle(tester);

    await tester.tap(find.byKey(const Key('shared.platformDropdown')));
    await settle(tester);
    await tester.tap(find.text('Instagram').last);
    await settle(tester);
    expect(find.text('Instagram Carousel Link'), findsOneWidget);
    expect(find.text('YouTube Hook Breakdown'), findsNothing);

    await tester.tap(find.byKey(const Key('shared.platformDropdown')));
    await settle(tester);
    await tester.tap(find.text('All Platforms').last);
    await settle(tester);

    await tester.longPress(find.text('YouTube Hook Breakdown'));
    await settle(tester);
    expect(find.byKey(const Key('shared.selectionBar')), findsOneWidget);
    await tester.tap(find.byKey(const Key('shared.selectAllBtn')));
    await settle(tester);
    expect(find.text('Delete (2)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('shared.bulkDeleteBtn')));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Delete (2)'));
    await settle(tester);

    final delReq = b.last('POST', '$sm/shared-content/bulk-delete');
    expect(delReq, isNotNull);
    expect(delReq!.json['ids'], containsAll(['sh_1', 'sh_2']));
  });

  appTest('PostComposerScreen preserves carouselPdfUrl and carouselSessionId metadata from prefill on save', (tester) async {
    final b = seededBackend()
      ..json('POST', '$sm/projects/p1/posts', {'success': true, 'post': postJson(id: 'post_car_1', title: 'Carousel Title')})
      ..json('POST', '$sm/posts', {'success': true, 'post': postJson(id: 'post_car_1', title: 'Carousel Title')});
    final h = await pumpApp(tester, b, location: '/projects/p1/content');
    h.router.push(
      '/posts/new?projectId=p1',
      extra: const {
        'title': 'Carousel Title',
        'content': 'Carousel Caption Body',
        'mediaType': 'carousel',
        'mediaUrls': ['https://cdn.example.com/s1.png', 'https://cdn.example.com/s2.png'],
        'carouselPdfUrl': 'https://cdn.example.com/deck.pdf',
        'carouselSessionId': 'sess_car_1',
      },
    );
    await settle(tester);

    expect(find.byType(PostComposerScreen), findsOneWidget);
    await tapVisible(tester, find.text('Instagram'));
    if (find.text('Save Instagram Settings').evaluate().isNotEmpty) {
      await tapVisible(tester, find.text('Save Instagram Settings'));
    }
    await tapVisible(tester, find.widgetWithText(ElevatedButton, 'Next'));
    await tapVisible(tester, find.text('Create Post'));

    final req = b.last('POST', '$sm/projects/p1/posts') ?? b.last('POST', '$sm/posts');
    expect(req, isNotNull);
    final meta = (req!.json['metadata'] as Map?)?.cast<String, dynamic>();
    expect(meta, isNotNull);
    expect(meta!['carouselPdfUrl'], 'https://cdn.example.com/deck.pdf');
    expect(meta['carouselSessionId'], 'sess_car_1');
  });
}
