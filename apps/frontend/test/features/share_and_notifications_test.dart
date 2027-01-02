import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/routing/app_router.dart';
import 'package:social_studio_mobile/core/routing/deep_links.dart';
import 'package:social_studio_mobile/core/services/active_tasks_service.dart';
import 'package:social_studio_mobile/core/services/install_referrer_service.dart';
import 'package:social_studio_mobile/core/services/push_notifications.dart';
import 'package:social_studio_mobile/features/share/shared_showcase_screen.dart';

import '../support/app_harness.dart';
import '../support/fake_backend.dart';
import '../support/fixtures.dart';

void main() {
  test('InstallReferrerService parses valid trimqa_share codes and rejects unsafe strings', () {
    expect(
      InstallReferrerService.parseRouteFromReferrer('utm_source=play&trimqa_share=Vid9X_ab'),
      '/watch/Vid9X_ab',
    );
    expect(
      InstallReferrerService.parseRouteFromReferrer(Uri.encodeComponent('trimqa_share=Ab12Cd34')),
      '/watch/Ab12Cd34',
    );
    expect(InstallReferrerService.parseRouteFromReferrer('trimqa_share=../evil'), isNull);
    expect(InstallReferrerService.parseRouteFromReferrer('utm_source=organic'), isNull);
    expect(InstallReferrerService.parseRouteFromReferrer(''), isNull);
  });

  test('DeepLinkService maps 180workspace.com App Links, trimqa.com, and custom schemes consistently', () {
    final dl = DeepLinkService();
    expect(kTrimqaPublicShareHost, 'https://180workspace.com');
    expect(dl.routeFor(Uri.parse('https://180workspace.com/s/Ab12Cd34')), '/watch/Ab12Cd34');
    expect(dl.routeFor(Uri.parse('https://180workspace.com/watch/Ab12Cd34')), '/watch/Ab12Cd34');
    expect(dl.routeFor(Uri.parse('https://www.180workspace.com/s/Ab12Cd34')), '/watch/Ab12Cd34');
    expect(dl.routeFor(Uri.parse('https://api.180workspace.com/s/Ab12Cd34')), '/watch/Ab12Cd34');
    expect(dl.routeFor(Uri.parse('https://trimqa.com/s/Xy98Zt12')), '/watch/Xy98Zt12');
    expect(dl.routeFor(Uri.parse('workspace180://s/Xy98Zt12')), '/watch/Xy98Zt12');
    expect(dl.routeFor(Uri.parse('workspace180://trend-lab/rep1')), '/trend-lab/reports/rep1');
    expect(dl.routeFor(Uri.parse('workspace180://library')), '/library');
    expect(dl.routeFor(Uri.parse('workspace180://billing')), '/billing');
    expect(dl.routeFor(Uri.parse('https://evil.example.com/s/Ab12Cd34')), isNull);
  });

  test('PushNotificationService.locationFor resolves all 14 notification event types safely', () {
    expect(
      PushNotificationService.locationFor({'type': 'video_render_completed', 'jobId': 'j1'}),
      '/video-agent/j1',
    );
    expect(
      PushNotificationService.locationFor({'type': 'calendar_ready', 'calendarId': 'c1'}),
      '/planner/c1',
    );
    expect(
      PushNotificationService.locationFor({'type': 'trend_ready', 'reportId': 'r1'}),
      '/trend-lab/reports/r1',
    );
    expect(
      PushNotificationService.locationFor({'type': 'shared_content_ready', 'projectId': 'p1'}),
      '/projects/p1/shared_content',
    );
    expect(PushNotificationService.locationFor({'type': 'library_import'}), '/library');
    expect(PushNotificationService.locationFor({'type': 'lead_captured'}), '/leads');
    expect(
      PushNotificationService.locationFor({'type': 'lead_captured', 'projectId': 'p1'}),
      '/projects/p1/leads',
    );
    expect(
      PushNotificationService.locationFor({'type': 'social_lead_qualified', 'conversationId': 'conv1'}),
      '/inbox?conversationId=conv1',
    );
    expect(
      PushNotificationService.locationFor({'type': 'account_reauth', 'projectId': 'p1'}),
      '/projects/p1/accounts',
    );
    expect(PushNotificationService.locationFor({'type': 'trial_expiring'}), '/billing');
    expect(PushNotificationService.locationFor({'type': 'billing_paused'}), '/billing');
    expect(PushNotificationService.locationFor({'type': 'billing_activated'}), '/billing');
    expect(PushNotificationService.locationFor({'type': 'post_outlier', 'postId': 'post9'}), '/posts/post9');
    expect(PushNotificationService.isSafeInAppRoute('//evil.com'), isFalse);
    expect(PushNotificationService.isSafeInAppRoute('/../secret'), isFalse);
  });

  appTest('SharedShowcaseViewerScreen loads public share while logged out and defers remix across signup', (tester) async {
    final b = seededBackend()
      ..on('GET', '/api/v1/share/DemoCode1', (_) => FakeResponse.json({
            'success': true,
            'share': {
              'code': 'DemoCode1',
              'targetType': 'shared_content',
              'targetId': 'sc1',
              'projectId': 'p1',
              'title': 'Viral Hook Breakdown',
              'subtitle': 'Clean 3-second pattern interrupt hook.',
              'mediaUrl': 'https://cdn.example.com/breakdown.jpg',
              'creatorName': 'Riya',
              'canRemix': true,
            },
          }));

    final h = await pumpApp(tester, b, store: const {}, location: '/watch/DemoCode1');
    await settle(tester);

    expect(find.byType(SharedShowcaseViewerScreen), findsOneWidget);
    expect(find.text('Viral Hook Breakdown'), findsOneWidget);
    expect(find.text('Try Trimqa Free — Make Similar'), findsOneWidget);
    expect(find.byKey(const Key('share.showcaseDownloadBtn')), findsOneWidget);

    await tester.tap(find.byKey(const Key('share.showcasePrimaryAction')));
    await settle(tester);
    expect(h.container.read(pendingDeepLinkProvider), '/projects/p1/shared_content');
    expect(h.router.state.uri.path, '/signup');
  });

  appTest('NotificationPreferencesSheet loads and updates notification categories', (tester) async {
    Map<String, dynamic> prefs = {
      'videoRenders': true,
      'calendarAndPosts': true,
      'trendsAndResearch': true,
      'leadsAndEngagement': true,
      'billingAndSecurity': true,
    };
    final b = seededBackend()
      ..on('GET', '/api/v1/social-media/notifications/preferences', (_) => FakeResponse.json({'preferences': prefs}))
      ..on('PUT', '/api/v1/social-media/notifications/preferences', (req) {
        prefs = {...prefs, ...req.json, 'billingAndSecurity': true};
        return FakeResponse.json({'preferences': prefs});
      });

    final h = await pumpApp(tester, b, location: '/home');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showNotificationPreferencesSheet(ctx),
                child: const Text('Open Prefs'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Prefs'));
    await settle(tester);

    expect(find.text('Notification Preferences'), findsOneWidget);
    expect(find.text('AI Studio & Renders'), findsOneWidget);
    await tester.tap(find.text('AI Studio & Renders'));
    await settle(tester);
    expect(prefs['videoRenders'], false);
  });
}
