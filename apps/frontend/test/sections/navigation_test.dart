import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/features/auth/login_screen.dart';
import 'package:social_studio_mobile/features/common/feature_lock_view.dart';
import 'package:social_studio_mobile/features/dashboard/studio_dashboard_screen.dart';
import 'package:social_studio_mobile/features/library/library_screen.dart';
import 'package:social_studio_mobile/features/shell/extra_routes.dart';
import 'package:social_studio_mobile/features/auto_clipper/auto_clipper_sheet.dart';
import 'package:social_studio_mobile/features/studio/studio_screen.dart';
import 'package:social_studio_mobile/features/workspace/project_workspace_screen.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

void main() {
  appTest('signed-in session with social entitlement lands on Home', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b);
    expect(find.byType(StudioDashboardScreen), findsOneWidget);
    expect(find.text('Acme Launch'), findsWidgets);
    expect(b.last('GET', '/api/auth/me')!.authorization, 'Bearer access-1');
    expectNoRoutingError();
  });

  appTest('every bottom tab opens its real screen across the 4-tab bar', (tester) async {
    final h = await pumpApp(tester, seededBackend());
    final screens = {
      'Engage': EngagementNavScreen,
      'Library': LibraryScreen,
      'Studio': StudioScreen,
      'Home': StudioDashboardScreen,
    };
    final navBar = find.byKey(const Key('appShell.floatingNavBar'));
    expect(find.descendant(of: navBar, matching: find.byTooltip('Calendar')), findsNothing);
    expect(find.descendant(of: navBar, matching: find.byType(Tooltip)), findsNWidgets(4));

    for (final e in screens.entries) {
      await tester.tap(find.descendant(of: navBar, matching: find.byTooltip(e.key)));
      await settle(tester);
      expect(find.byType(e.value), findsOneWidget, reason: '${e.key} tab');
      expectNoRoutingError();
    }

    h.router.go('/planner');
    await settle(tester);
    expect(find.byType(StudioDashboardScreen), findsOneWidget);
  });

  appTest('Home radial FAB menu opens Content, Trend Lab, and Shared Content cleanly', (tester) async {
    final h = await pumpApp(tester, seededBackend());
    expect(find.byKey(const Key('workspace-tiles')), findsNothing);

    final destinations = <(Key, String)>[
      (const Key('home.fab.content'), 'Content'),
      (const Key('home.fab.sharedContent'), 'Shared Content'),
    ];
    for (final (key, title) in destinations) {
      await tester.tap(find.byKey(const Key('home.radialFab')));
      await settle(tester);
      await tester.tap(find.byKey(key));
      await settle(tester);
      expect(find.byType(ProjectWorkspaceScreen), findsOneWidget, reason: title);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text(title)), findsOneWidget, reason: title);
      expectNoRoutingError();
      expect(tester.takeException(), isNull, reason: title);
      h.router.pop();
      await settle(tester);
    }
  });

  appTest('the Trend Lab radial action opens Create from Trends / Check My Content', (tester) async {
    await pumpApp(tester, seededBackend());
    await tester.tap(find.byKey(const Key('home.radialFab')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('home.fab.trendLab')));
    await settle(tester);
    expect(find.text('Create from Trends'), findsOneWidget);
    expect(find.text('Check My Content'), findsOneWidget);
    expect(find.text('Draft from Idea'), findsOneWidget);
    await tester.tap(find.text('Check My Content'));
    await settle(tester);
    expect(find.text('Score your hook'), findsOneWidget);
    expectNoRoutingError();
  });

  appTest('Studio tab radial + FAB reveals icon-only tools & auto-collapses when switching tabs', (tester) async {
    await pumpApp(tester, seededBackend());
    await tester.tap(find.descendant(of: find.byKey(const Key('appShell.floatingNavBar')), matching: find.byTooltip('Studio')));
    await settle(tester);
    expect(find.byType(StudioScreen), findsOneWidget);
    expect(find.byKey(const Key('studio.fabPlus')), findsOneWidget);
    await tester.tap(find.byKey(const Key('studio.fabPlus')));
    await settle(tester);
    expect(find.byKey(const Key('studio.fab.shoot')), findsOneWidget);
    expect(find.byKey(const Key('studio.fab.ai2d')), findsOneWidget);
    expect(find.byKey(const Key('studio.fab.shortsCaptions')), findsOneWidget);
    expect(find.byKey(const Key('studio.fab.videoEditor')), findsNothing);
    expect(find.byKey(const Key('studio.fab.autoClipper')), findsOneWidget);
    expect(find.text('Shoot'), findsNothing);
    expect(find.text('AI Studio'), findsNothing);
    expect(find.text('Captions'), findsNothing);
    expect(find.text('Editor'), findsNothing);
    expect(find.text('Clipper'), findsNothing);
    expect(find.text('Coming Soon'), findsNWidgets(2));

    await tester.tap(find.byKey(const Key('studio.fab.autoClipper')));
    await settle(tester);
    expect(find.text('Auto-Clipper is coming soon.'), findsOneWidget);

    ScaffoldMessenger.of(tester.element(find.byType(StudioScreen))).hideCurrentSnackBar();
    await settle(tester);
    await tester.tap(find.byKey(const Key('studio.fabPlus')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('studio.fab.shortsCaptions')));
    await settle(tester);
    expect(find.text('Shorts Captions is coming soon.'), findsOneWidget);

    // Switching away to Library and back to Studio automatically collapses Studio radial FAB
    await tester.tap(find.descendant(of: find.byKey(const Key('appShell.floatingNavBar')), matching: find.byTooltip('Library')));
    await settle(tester);
    await tester.tap(find.descendant(of: find.byKey(const Key('appShell.floatingNavBar')), matching: find.byTooltip('Studio')));
    await settle(tester);
    expect(find.byKey(const Key('studio.fab.ai2d')), findsNothing);
  });

  appTest('an expired access token is refreshed once and the request retried', (tester) async {
    final b = seededBackend()..validAccessToken = 'access-9';
    await pumpApp(tester, b);
    expect(b.calls('POST', '/api/auth/refresh'), hasLength(1));
    expect(b.last('POST', '/api/auth/refresh')!.json['refreshToken'], 'refresh-1');
    final me = b.requests.where((r) => r.method == 'GET' && (r.path == '/api/auth/me' || r.path == '$sm/auth/me')).toList();


    expect(me.first.authorization, 'Bearer access-1');
    expect(me.last.authorization, 'Bearer ${b.validAccessToken}');
    expect(find.byType(StudioDashboardScreen), findsOneWidget);
  });

  appTest('a rejected refresh signs the user out to the login screen', (tester) async {
    final b = seededBackend()
      ..validAccessToken = 'access-9'
      ..refreshRejected = true;
    final h = await pumpApp(tester, b);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(await h.store.read('auth.refreshToken'), isNull);
  });

  appTest('no social entitlement shows the lock screen', (tester) async {
    final b = seededBackend()..json('GET', '/api/auth/me', meJson(availableApps: const ['crm']));
    await pumpApp(tester, b);
    expect(find.byType(FeatureLockView), findsOneWidget);
  });

  appTest('entitlement falls back to /api/billing + /api/feature-flags when /me has none', (tester) async {
    final b = seededBackend()
      ..json('GET', '/api/auth/me', {...meJson()}..remove('entitlements'))
      ..json('GET', '/api/billing', {'isPaidPlan': false, 'enabledApps': ['social-media'], 'isExpired': false})
      ..json('GET', '/api/feature-flags', {'disabledApps': [], 'flags': {}});
    await pumpApp(tester, b);
    expect(b.calls('GET', '/api/billing'), hasLength(1));
    expect(find.byType(StudioDashboardScreen), findsOneWidget);
  });

  appTest('offline at launch restores the cached profile instead of signing out', (tester) async {
    final b = seededBackend();
    final store = {...signedInStore(), 'auth.cachedProfile': '{"user":{"id":"u1","name":"Riya"},"company":{"_id":"co1"}}'};
    b.networkError('GET', '/api/auth/me');
    b.networkError('GET', '$sm/projects');
    await pumpApp(tester, b, store: store);
    expect(find.byType(StudioDashboardScreen), findsOneWidget);
    expect(find.text('You are offline'), findsOneWidget);
  });

  appTest('unknown workspace section explains itself instead of crashing', (tester) async {
    await pumpApp(tester, seededBackend(), location: '/projects/p1/nope');
    expect(find.textContaining('Unknown section'), findsOneWidget);
  });

  appTest('bottom navigation shows Engage tab (with Auto-DM & Leads) and no unread Inbox badge', (tester) async {
    final b = seededBackend();
    b.json('GET', '$sm/projects/:id/dashboard', {
      'success': true,
      'dashboard': {
        'metrics': {
          'postsScheduledThisWeek': 2,
          'postsAwaitingApproval': 3,
          'editingTasksInProgress': 0,
          'postsPublishedThisMonth': 4,
          'overdueTasks': 0,
          'publishingFailures': 0,
          'unreadInboxCount': 26,
        },
        'attentionItems': [],
        'upcomingContent': [],
      },
    });

    await pumpApp(tester, b);
    expect(find.byType(StudioDashboardScreen), findsOneWidget);

    final navBar = find.byKey(const Key('appShell.floatingNavBar'));
    expect(find.descendant(of: navBar, matching: find.text('26')), findsNothing);
    expect(find.descendant(of: navBar, matching: find.byTooltip('Inbox')), findsNothing);
    expect(find.descendant(of: navBar, matching: find.byTooltip('Engage')), findsOneWidget);

    await tester.tap(find.descendant(of: navBar, matching: find.byTooltip('Engage')));
    await settle(tester);
    expect(find.byType(EngagementNavScreen), findsOneWidget);
    expect(find.byKey(const Key('engagement.autoDmCard')), findsNothing);
    expect(find.byKey(const Key('engagement.viewLeads')), findsOneWidget);
  });

  appTest('Auto Clipper section unlocks on Creator/Pro and locks on Starter', (tester) async {
    final creatorBackend = seededBackend()
      ..json('GET', '$sm/billing/status', {
        'success': true,
        'canAccess': true,
        'isTrial': false,
        'planId': 'creator_1000',
        'hasActiveSubscription': true,
        'entitlements': {
          'planId': 'creator_1000',
          'includedProjects': 1,
          'allowedFeatures': ['auto_clipper', 'video_2d', 'video_3d'],
        },
      });
    await pumpApp(tester, creatorBackend, location: '/projects/p1/auto_clipper');
    expect(find.byType(AutoClipperStudioSheet), findsOneWidget);

    final starterBackend = seededBackend()
      ..json('GET', '$sm/billing/status', {
        'success': true,
        'canAccess': true,
        'isTrial': false,
        'planId': 'starter_500',
        'hasActiveSubscription': true,
        'entitlements': {
          'planId': 'starter_500',
          'includedProjects': 1,
          'allowedFeatures': ['video_2d', 'shorts_caption_editing'],
        },
      });
    await pumpApp(tester, starterBackend, location: '/projects/p1/auto_clipper');
    expect(find.byType(AutoClipperStudioSheet), findsNothing);
    expect(find.text('Auto-Clipper Locked'), findsOneWidget);
    expect(find.text('Upgrade Plan'), findsOneWidget);
  });

  appTest('bottom navigation bar is floating, icons-only, rounded capsule with full-slot sliding active pill', (tester) async {
    await pumpApp(tester, seededBackend());

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
    expect(scaffold.extendBody, isTrue);

    final pillContainer = tester.widget<Container>(find.byKey(const Key('appShell.floatingNavBar')));
    expect(pillContainer.margin, const EdgeInsets.fromLTRB(20, 4, 20, 10));
    final deco = pillContainer.decoration as BoxDecoration;
    expect(deco.borderRadius, BorderRadius.circular(999));
    expect(deco.border, isNotNull);
    expect(deco.boxShadow, isNotEmpty);

    final barSize = tester.getSize(find.byKey(const Key('appShell.floatingNavBar')));
    expect(barSize.width, greaterThanOrEqualTo(320));
    final barSurfaceSize = tester.getSize(find.byKey(const Key('appShell.floatingNavBarSurface')));

    // Active pill covers full slot breadth (~1/4 of bar inner width) and full inner height (top-to-bottom),
    // and slides smoothly horizontally as tabs change.
    final activePillFinder = find.byKey(const Key('appShell.navActivePill'));
    expect(activePillFinder, findsOneWidget);
    final homePillRect = tester.getRect(activePillFinder);
    expect(homePillRect.height, closeTo(barSurfaceSize.height - 8, 2.5));
    expect(homePillRect.width, closeTo((barSurfaceSize.width - 8) / 4, 2.5));

    await tester.tap(find.descendant(of: find.byKey(const Key('appShell.floatingNavBar')), matching: find.byTooltip('Engage')));
    await settle(tester);
    final engagePillRect = tester.getRect(activePillFinder);
    expect(engagePillRect.left, greaterThan(homePillRect.left + homePillRect.width - 2));
    expect(engagePillRect.height, closeTo(homePillRect.height, 0.5));
  });
}
