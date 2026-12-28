import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/widgets/universal_skeleton.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/dashboard/home_upcoming_calendar.dart';
import 'package:social_studio_mobile/features/dashboard/studio_dashboard_screen.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/posts/post_composer_screen.dart';
import 'package:social_studio_mobile/features/posts/post_detail_screen.dart';
import 'package:social_studio_mobile/features/workspace/project_workspace_screen.dart';

import '../support/app_harness.dart';
import '../support/fake_backend.dart';
import '../support/fixtures.dart';

void main() {
  appTest('Home: skeleton while projects load, then the project overview', (
    tester,
  ) async {
    final b = seededBackend();
    final gate = b.hold('GET', '$sm/projects', {
      'success': true,
      'projects': [projectJson()],
    });
    await pumpApp(tester, b);
    expect(find.byType(StudioDashboardScreen), findsOneWidget);
    expect(find.byType(UniversalSkeleton), findsWidgets);
    gate.complete();
    await settle(tester);
    expect(find.byType(UniversalSkeleton), findsNothing);
    expect(find.text('Acme Launch'), findsOneWidget);
    expect(find.text('Posted this month'), findsNothing, reason: 'Redundant KPI box removed');
    expect(find.text('Scheduled & Runway'), findsNothing, reason: 'Redundant KPI box removed');
    expect(find.byKey(const Key('home.cadenceStrip')), findsOneWidget);
    expect(find.byKey(const Key('home.platformUsageSection')), findsNothing);
    expect(find.text('Platform Activity & Usage'), findsNothing);
    expect(find.textContaining('This week: 2'), findsOneWidget);
    expect(find.textContaining('AI engines'), findsOneWidget);
    expect(find.text('Overview'), findsNothing);
    expect(find.text('In progress'), findsNothing);
    expect(find.textContaining('days left'), findsNothing);
    expect(find.text('Created (30-Day)'), findsNothing);
    expect(b.last('GET', '$sm/projects/p1/dashboard'), isNotNull);
  });

  appTest('Home: no projects shows the empty state with a "New project" action', (tester) async {
    final b = seededBackend()..json('GET', '$sm/projects', {'success': true, 'projects': []});
    await pumpApp(tester, b);
    expect(find.text('Create your first project'), findsOneWidget);
    await tester.tap(find.text('New project'));
    await settle(tester);
    expect(find.text('Create New Project'), findsOneWidget);
    expect(find.byKey(const Key('newProject.nameField')), findsOneWidget);
  });

  appTest('Home: load error offers retry and a second recovery path, retry recovers', (tester) async {
    final b = seededBackend()..fail('GET', '$sm/projects', 500, 'Database unavailable');
    await pumpApp(tester, b);
    expect(find.text('Database unavailable'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    // Second path out of the error: the account menu (Sync status / Sign out).
    await tester.tap(find.byKey(const Key('header.profileAvatar')));
    await settle(tester);
    expect(find.textContaining('Sync status'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);
    Navigator.of(tester.element(find.text('Sign out').last)).pop(); // dismiss the bottom sheet
    await settle(tester);

      b.json('GET', '$sm/projects', {
        'success': true,
        'projects': [projectJson()],
      });
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(find.text('Acme Launch'), findsOneWidget);
    },
  );

  appTest('Home: dashboard section error is contained and retryable', (
    tester,
  ) async {
    final b = seededBackend()
      ..fail('GET', '$sm/projects/:id/dashboard', 400, 'Project not found');
    await pumpApp(tester, b);
    expect(find.text('Project not found'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.byKey(const Key('home.radialFab')), findsOneWidget); // rest of Home still usable
    expect(find.byKey(const Key('workspace-tiles')), findsNothing);
    expect(find.text('Leads Captured'), findsNothing);
    expect(find.text('Workspace'.toUpperCase()), findsNothing);
  });

  appTest('Home: radial FAB opens Content page with "Create content"', (
    tester,
  ) async {
    await pumpApp(tester, seededBackend());
    expect(find.byKey(const Key('workspace-tiles')), findsNothing);
    expect(find.byKey(const Key('home.milestoneCard')), findsNothing);

    await tester.tap(find.byKey(const Key('home.radialFab')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('home.fab.content')));
    await settle(tester);
    expect(find.byType(ProjectWorkspaceScreen), findsOneWidget);
    expect(find.text('Create content'), findsOneWidget);
    await tester.tap(find.widgetWithText(FloatingActionButton, 'Create content'));
    await settle(tester);
    expect(find.byType(PostComposerScreen), findsOneWidget);
    expect(find.text('Acme Launch'), findsWidgets);
  });

  appTest('Home: bottom navigation bar updates surface luminance on Dark <-> Light theme switch', (
    tester,
  ) async {
    await pumpApp(tester, seededBackend());
    final darkBar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect((darkBar.backgroundColor ?? Colors.transparent).computeLuminance(), lessThan(0.1));

    await tester.tap(find.byKey(const Key('header.profileAvatar')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('profile.theme.toggle')));
    await settle(tester);
    Navigator.of(tester.element(find.byKey(const Key('profile.theme.toggle')).last)).pop();
    await settle(tester);

    final lightBar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect((lightBar.backgroundColor ?? Colors.black).computeLuminance(), greaterThan(0.8));
  });

  appTest(
    'Home: project switcher selects another project and reloads its dashboard',
    (tester) async {
      final b = seededBackend()
        ..json('GET', '$sm/projects', {
          'success': true,
          'projects': [
            projectJson(),
            projectJson(id: 'p2', name: 'Beta Brand'),
          ],
        });
      await pumpApp(tester, b);
      await tester.tap(find.byKey(const Key('projectSwitcher')));
      await settle(tester);
      await tester.tap(find.text('Beta Brand'));
      await settle(tester);
      expect(b.last('GET', '$sm/projects/p2/dashboard'), isNotNull);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Beta Brand'),
        ),
        findsOneWidget,
      );
    },
  );

  appTest('Home: sign out from the account menu revokes and returns to login', (
    tester,
  ) async {
    final b = seededBackend()
      ..json('DELETE', '/api/desktop/devices/:id', {'success': true});
    final h = await pumpApp(tester, b);
    await tester.tap(find.byKey(const Key('header.profileAvatar')));
    await settle(tester);
    await tester.drag(
      find.byType(SingleChildScrollView).last,
      const Offset(0, -200),
    );
    await settle(tester);
    await tester.tap(find.text('Sign out').last);
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Sign out'));
    await settle(tester);
    expect(
      b.last('POST', '/api/auth/logout')!.json['refreshToken'],
      'refresh-1',
    );
    expect(b.calls('DELETE', '/api/desktop/devices/dev1'), hasLength(1));
    expect(await h.store.read('auth.accessToken'), isNull);
    expect(h.router.routerDelegate.currentConfiguration.uri.path, '/login');
  });

  test('fixtures are shaped like the backend (sanity)', () {
    expect(projectJson()['socialSettings'], isA<Map>());
    expect(FakeResponse.error(400, 'x').body, {'success': false, 'error': 'x'});
  });

  appTest('Home: tapping calendar date opens bottom sheet with posts & Library items that navigate to exact location', (
    tester,
  ) async {
    final now = DateTime.now();
    final targetDay = DateTime(now.year, now.month, 15, 14, 30);
    final b = seededBackend()
      ..json('GET', '$sm/posts', {
        'success': true,
        'posts': [
          {
            'id': 'post_cal_15',
            'projectId': 'p1',
            'title': 'Day 15 Launch Reel',
            'content': 'Day 15 Launch Reel',
            'status': 'scheduled',
            'scheduledFor': targetDay.toIso8601String(),
            'variants': [
              {'id': 'v1', 'platform': 'instagram'},
            ],
          },
        ],
      })
      ..json('GET', '$sm/posts/:id', {
        'success': true,
        'post': {
          'id': 'post_cal_15',
          'projectId': 'p1',
          'title': 'Day 15 Launch Reel',
          'content': 'Day 15 Launch Reel',
          'status': 'scheduled',
          'scheduledFor': targetDay.toIso8601String(),
          'variants': [],
        },
      });

    final h = await pumpApp(tester, b, location: '/home');
    await settle(tester);

    final todayFolder = await drive(
      tester,
      h.container.read(vaultFoldersProvider.notifier).createFolder(name: 'Shoot Clips'),
    );
    await drive(
      tester,
      h.container.read(vaultItemsProvider.notifier).addItem(
            folderId: todayFolder.id,
            name: 'Clip Today.mp4',
            type: VaultItemType.video,
          ),
    );
    await settle(tester);

    await tester.scrollUntilVisible(find.byType(HomeUpcomingCalendar), 300, scrollable: find.byType(Scrollable).first);
    await settle(tester);

    // 1. Tap day 15 -> Bottom Sheet opens with scheduled post -> tap opens /posts/post_cal_15
    await tapVisible(tester, find.byKey(const Key('calendarDay.15')));
    await settle(tester);
    expect(find.byKey(const Key('calendarDaySheet.addPost')), findsOneWidget);
    expect(find.text('Day 15 Launch Reel'), findsWidgets);

    await tester.tap(find.text('Day 15 Launch Reel').last);
    await settle(tester);
    expect(find.byType(PostDetailScreen), findsOneWidget);

    h.router.pop();
    await settle(tester);

    // 2. Tap today's date -> Bottom Sheet shows Library item with exact folder -> tap opens that folder in Library
    await tapVisible(tester, find.byKey(Key('calendarDay.${now.day}')));
    await settle(tester);
    expect(find.text('Clip Today.mp4'), findsOneWidget);
    expect(find.textContaining('Library · Shoot Clips'), findsOneWidget);

    await tester.tap(find.text('Clip Today.mp4'));
    await settle(tester);
    expect(find.text('Shoot Clips'), findsOneWidget);
    expect(find.text('Clip Today.mp4'), findsOneWidget);
  });

  appTest('Home removes Recent activity inline; Profile sheet Recent Activity opens dedicated screen with search, filters & navigation', (
    tester,
  ) async {
    final ts1 = DateTime(2026, 12, 26, 14, 15).toUtc().toIso8601String();
    final ts2 = DateTime(2026, 12, 25, 9, 5).toUtc().toIso8601String();
    final b = seededBackend()
      ..json('GET', '$sm/projects/:id/activity', {
        'success': true,
        'activity': [
          {
            'id': 'post-p_act_1-1',
            'type': 'post',
            'targetId': 'p_act_1',
            'status': 'partially_published',
            'route': '/posts/p_act_1',
            'title': 'Retention Hook Breakdown',
            'action': 'updated',
            'description': 'Post is now in partially published (v1)',
            'timestamp': ts1,
          },
          {
            'id': 'vid-v1-2',
            'type': 'video',
            'targetId': 'v1',
            'status': 'completed',
            'route': '/studio',
            'title': '2D SaaS Explainer Render',
            'action': 'published',
            'description': '2D video ready',
            'timestamp': ts2,
          },
        ],
      })
      ..json('GET', '$sm/posts/:id', {
        'success': true,
        'post': {
          'id': 'p_act_1',
          'projectId': 'p1',
          'title': 'Retention Hook Breakdown',
          'content': 'Retention Hook Breakdown',
          'status': 'partially_published',
          'variants': [],
        },
      });

    await pumpApp(tester, b, location: '/home');
    expect(find.byKey(const Key('activity.searchInput')), findsNothing);
    expect(find.text('RECENT ACTIVITY'), findsNothing);

    await tester.tap(find.byTooltip('Profile & Accounts').first);
    await settle(tester);
    await tapVisible(tester, find.text('Recent Activity'));
    await settle(tester);

    expect(find.byKey(const Key('activity.searchInput')), findsOneWidget);
    expect(find.text('Retention Hook Breakdown'), findsOneWidget);
    expect(find.text('2D SaaS Explainer Render'), findsOneWidget);
    expect(find.text('Partially published · v1'), findsOneWidget);
    expect(find.byIcon(Icons.published_with_changes_rounded), findsOneWidget);
    expect(find.byIcon(Icons.movie_creation_outlined), findsOneWidget);

    // Filter by Media -> only video render remains
    await tapVisible(tester, find.byKey(const Key('activity.filter.media')));
    await settle(tester);
    expect(find.text('2D SaaS Explainer Render'), findsOneWidget);
    expect(find.text('Retention Hook Breakdown'), findsNothing);

    // Reset filter + search -> only matching post remains -> tap opens PostDetailScreen
    await tapVisible(tester, find.byKey(const Key('activity.filter.all')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('activity.searchInput')), 'Retention');
    await settle(tester);
    expect(find.text('Retention Hook Breakdown'), findsOneWidget);
    expect(find.text('2D SaaS Explainer Render'), findsNothing);

    await tapVisible(tester, find.text('Retention Hook Breakdown'));
    await settle(tester);
    expect(find.byType(PostDetailScreen), findsOneWidget);
  });

  appTest('Home shows real Trimqa Platform Activity & Usage cards and syncs timeframe changes to /dashboard', (
    tester,
  ) async {
    final b = seededBackend()
      ..json('GET', '$sm/projects/:id/dashboard', {
        'success': true,
        'dashboard': {
          'range': 'current_month',
          'metrics': {
            'postsScheduledThisWeek': 3,
            'postsScheduledThisMonth': 6,
            'postsPublishedThisMonth': 4,
            'postsDraftCount': 2,
            'publishingFailures': 0,
            'unreadInboxCount': 5,
            'autoPostedCount': 3,
            'manualPostsCount': 1,
          },
          'platformUsage': {
            'range': 'current_month',
            'aiProduction': {
              'videosRendered': 7,
              'activeRenders': 1,
              'failedRenders': 0,
              'calendarTotalPieces': 20,
              'calendarReadyPieces': 14,
              'calendarReelsCount': 8,
              'calendarCarouselsCount': 6,
              'calendarTextCount': 6,
              'autoPostActiveCount': 5,
              'autoPostReadyCount': 3,
              'autoPostReviewCount': 0,
              'autoPostFailedCount': 0,
            },
            'engagement': {
              'activeRules': 4,
              'dmsSent': 19,
              'publicRepliesSent': 12,
              'commentsLiked': 31,
              'failedOrSkipped': 0,
            },
            'leadsAndInbox': {
              'leadsCaptured': 9,
              'leadsQualifiedOrConverted': 4,
              'unreadConversations': 5,
            },
            'library': {
              'projectFiles': 11,
              'projectUsedBytes': 262144000,
              'projectVideos': 4,
              'projectImages': 3,
              'projectAudio': 2,
              'projectNotesScripts': 2,
              'indexedEntries': 18,
              'accountUsedBytes': 524288000,
              'accountQuotaBytes': 2147483648,
            },
            'aiEngines': {
              'totalProviders': 9,
              'connectedCount': 3,
              'cooldownCount': 0,
            },
            'intelligence': {
              'brandRulesLearned': 6,
              'trendReportsCompleted': 2,
              'sharedLinksWaiting': 4,
            },
          },
          'attentionItems': [],
          'upcomingContent': [],
        },
      });

    await pumpApp(tester, b, location: '/home');
    await settle(tester);

    expect(find.byKey(const Key('home.cadenceStrip')), findsOneWidget);
    expect(find.byKey(const Key('home.platformUsageSection')), findsNothing);
    expect(find.text('Platform Activity & Usage'), findsNothing);
    expect(find.textContaining('4 delivered · 6 in queue'), findsOneWidget);
    expect(find.textContaining('7 AI videos (1 rendering)'), findsOneWidget);
    expect(find.textContaining('4 engage rules (19 DMs, 12 replies)'), findsOneWidget);
    expect(find.textContaining('9 leads · 5 unread DMs'), findsOneWidget);
    expect(find.textContaining('11 library files'), findsOneWidget);
    expect(find.textContaining('3/9 AI engines'), findsOneWidget);

    await tester.tap(find.byKey(const Key('home.analyticsRangeFilter')));
    await settle(tester);
    await tester.tap(find.text('All Time').last);
    await settle(tester);

    final dashCalls = b.calls('GET', '$sm/projects/p1/dashboard');
    expect(dashCalls.any((r) => r.query['range'] == 'all'), isTrue);
  });

  appTest('Home compact strip fits narrow 320px width without RenderFlex overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final b = seededBackend()
      ..json('GET', '$sm/projects/:id/dashboard', {
        'success': true,
        'dashboard': {
          'range': 'current_month',
          'metrics': {
            'postsScheduledThisWeek': 4,
            'postsScheduledThisMonth': 12,
            'postsPublishedThisMonth': 18,
            'postsDraftCount': 3,
            'publishingFailures': 1,
            'unreadInboxCount': 7,
            'autoPostedCount': 14,
            'manualPostsCount': 4,
          },
          'platformUsage': {
            'range': 'current_month',
            'aiProduction': {
              'videosRendered': 12,
              'activeRenders': 0,
              'failedRenders': 2,
              'calendarTotalPieces': 30,
              'calendarReadyPieces': 24,
              'calendarReelsCount': 12,
              'calendarCarouselsCount': 10,
              'calendarTextCount': 8,
              'calendarCoverageEndIso': '2027-01-20T10:00:00.000Z',
              'autoPostActiveCount': 9,
            },
            'engagement': {
              'activeRules': 6,
              'dmsSent': 42,
              'publicRepliesSent': 28,
              'commentsLiked': 105,
              'failedOrSkipped': 2,
            },
            'leadsAndInbox': {
              'leadsCaptured': 15,
              'leadsQualifiedOrConverted': 6,
              'unreadConversations': 7,
            },
            'library': {
              'projectFiles': 34,
              'projectUsedBytes': 940000000,
              'projectVideos': 10,
              'projectImages': 14,
              'projectAudio': 4,
              'projectNotesScripts': 6,
              'indexedEntries': 22,
              'accountUsedBytes': 1610612736,
              'accountQuotaBytes': 2147483648,
            },
            'aiEngines': {
              'totalProviders': 9,
              'connectedCount': 4,
              'cooldownCount': 1,
            },
            'intelligence': {
              'brandRulesLearned': 11,
              'trendReportsCompleted': 3,
              'sharedLinksWaiting': 5,
            },
          },
          'attentionItems': [],
          'upcomingContent': [],
        },
      });

    await pumpApp(tester, b, location: '/home');
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('home.cadenceStrip')), findsOneWidget);
    expect(find.byKey(const Key('home.platformUsageSection')), findsNothing);
    expect(find.textContaining('12 AI videos'), findsOneWidget);
    expect(find.textContaining('4/9 AI engines'), findsOneWidget);
  });

  appTest('Home renders 4 scrollable showcase platform cards with fl_chart, YouTube subscribers/videos terms, and tappable breakdown sheet', (
    tester,
  ) async {
    final b = seededBackend()
      ..json('GET', '$sm/projects', {
        'success': true,
        'projects': [
          projectJson(
            accounts: [
              accountJson(id: 'a_ig', platform: 'instagram', name: 'Acme IG'),
              accountJson(id: 'a_yt', platform: 'youtube', name: 'Acme YT'),
              accountJson(id: 'a_li', platform: 'linkedin', name: 'Acme LI'),
              accountJson(id: 'a_fb', platform: 'facebook', name: 'Acme FB'),
            ],
          ),
        ],
      })
      ..json('GET', '$sm/projects/:id/platform-summaries', {
        'success': true,
        'summaries': [
          {
            'platform': 'instagram',
            'connected': true,
            'audienceTerm': 'followers',
            'contentTerm': 'posts',
            'totalViews': 58,
            'followersCount': 2,
            'totalVideosUploaded': 5,
            'growthRatePct': 3.4,
            'viewsSeries': [4, 12, 9, 14, 7, 12, 20],
          },
          {
            'platform': 'youtube',
            'connected': true,
            'audienceTerm': 'subscribers',
            'contentTerm': 'videos',
            'totalViews': 2,
            'followersCount': 140,
            'totalVideosUploaded': 3,
            'growthRatePct': 0,
            'viewsSeries': [0, 0, 1, 0, 1, 0, 0],
          },
          {
            'platform': 'linkedin',
            'connected': true,
            'audienceTerm': 'followers',
            'contentTerm': 'posts',
            'totalViews': 320,
            'followersCount': 85,
            'totalVideosUploaded': 4,
            'growthRatePct': 12.5,
            'viewsSeries': [20, 40, 35, 60, 50, 55, 60],
          },
          {
            'platform': 'facebook',
            'connected': true,
            'audienceTerm': 'followers',
            'contentTerm': 'posts',
            'totalViews': 95,
            'followersCount': 19,
            'totalVideosUploaded': 2,
            'growthRatePct': null,
            'viewsSeries': [10, 15, 20, 10, 15, 15, 10],
          },
        ],
      });

    await pumpApp(tester, b, location: '/home');
    await settle(tester);

    expect(find.text('Performance Overview'), findsOneWidget);
    expect(find.text('Your social media at a glance'), findsOneWidget);
    expect(find.byKey(const Key('home.connectedPlatformRow')), findsOneWidget);
    expect(find.byKey(const Key('home.platformCard.instagram')), findsOneWidget);
    expect(find.byKey(const Key('home.platformCard.youtube')), findsOneWidget);

    // Authentic platform terminology & metrics
    expect(find.text('2 followers'), findsOneWidget);
    expect(find.text('5 posts'), findsOneWidget);
    expect(find.text('140 subscribers'), findsOneWidget);
    expect(find.text('3 videos'), findsOneWidget);
    expect(find.text('↑ 3.4%'), findsOneWidget);
    expect(find.text('— 0%'), findsOneWidget);

    // Horizontal scroll reveals LinkedIn & Facebook in the same row
    final rowScrollable = find.descendant(
      of: find.byKey(const Key('home.connectedPlatformRow')),
      matching: find.byType(Scrollable),
    );
    await tester.drag(rowScrollable, const Offset(-380, 0));
    await settle(tester);
    expect(find.byKey(const Key('home.platformCard.linkedin')), findsOneWidget);
    expect(find.byKey(const Key('home.platformCard.facebook')), findsOneWidget);

    // Tapping bottom cadence strip opens full breakdown bottom sheet without any close 'X' icon
    await tester.tap(find.byKey(const Key('home.cadenceStrip')));
    await settle(tester);
    expect(find.byKey(const Key('home.platformBreakdownSheet')), findsOneWidget);
    expect(find.text('Workspace Activity & Delivery'), findsOneWidget);
    expect(find.text('Publishing & Queue'), findsOneWidget);
    expect(find.text('AI Studio & Engines'), findsOneWidget);
    final sheetScroll = find.descendant(
      of: find.byKey(const Key('home.platformBreakdownSheet')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(find.text('Engage Rules & Leads'), 200, scrollable: sheetScroll);
    expect(find.text('Engage Rules & Leads'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Cloud Library & Intelligence'), 200, scrollable: sheetScroll);
    expect(find.text('Cloud Library & Intelligence'), findsOneWidget);
    expect(find.byIcon(Icons.close), findsNothing);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
  });
}
