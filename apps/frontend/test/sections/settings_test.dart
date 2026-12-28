import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:social_studio_mobile/core/services/push_notifications.dart';
import 'package:social_studio_mobile/core/theme/theme_provider.dart';
import 'package:social_studio_mobile/data/models/social_post.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

void main() {
  appTest('Profile bottom sheet: icon-free compact corporate UI with text controls, plan card, workspace actions, inline Sync & Sign out', (tester) async {
    final b = seededBackend();
    final h = await pumpApp(tester, b, location: '/home');

    await tester.tap(find.byTooltip('Profile & Accounts'));
    await settle(tester);

    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.byType(Icon)),
      findsNothing,
      reason: 'Profile bottom sheet must be compact, text-based, and completely icon-free',
    );
    expect(find.text('Riya Agent'), findsOneWidget);
    expect(find.text('Northwind Agency'), findsNothing, reason: 'studio badge must not appear beside user name');
    expect(find.text('Connected Channels'), findsNothing);
    expect(find.byKey(const Key('profile.moreInfo')), findsOneWidget);
    expect(find.text('Guide'), findsOneWidget);
    expect(find.byKey(const Key('profile.planTile')), findsOneWidget);
    expect(find.text('SUBSCRIPTION'), findsOneWidget);
    expect(find.text('WORKSPACE'), findsOneWidget);
    expect(find.text('SYSTEM'), findsOneWidget);
    expect(find.text('Settings'), findsNothing);
    expect(find.text('Social Accounts'), findsOneWidget);
    expect(find.text('Identity'), findsOneWidget);
    expect(find.text('Configure CLI Agents'), findsOneWidget);
    expect(find.text('Recent Activity'), findsOneWidget);
    expect(find.text('1'), findsWidgets);
    expect(find.textContaining('Sync status'), findsOneWidget);
    expect(find.text('Everything is synced.'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);

    await tester.tap(find.byKey(const Key('profile.theme.toggle')));
    await settle(tester);
    expect(h.container.read(themeModeProvider), ThemeMode.light);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('user_theme_mode'), 'light');

    await tester.tap(find.byKey(const Key('profile.theme.toggle')));
    await settle(tester);
    expect(h.container.read(themeModeProvider), ThemeMode.dark);
  });

  appTest('Profile bottom sheet guide icon opens More Info', (tester) async {
    final b = seededBackend();
    final h = await pumpApp(tester, b, location: '/home');

    await tester.tap(find.byTooltip('Profile & Accounts'));
    await settle(tester);

    await tester.tap(find.byKey(const Key('profile.moreInfo')));
    await settle(tester);
    expect(h.router.state.uri.path, '/more-info');
  });

  test('push tap -> post location (data.link or postId)', () {
    expect(PushNotificationService.locationFor({'link': 'workspace180://posts/p42'}), '/posts/p42');
    expect(PushNotificationService.locationFor({'postId': 'p7'}), '/posts/p7');
    expect(PushNotificationService.locationFor({'kind': 'test'}), isNull);
  });

  test('simulated variants are detected from the server markers', () {
    final sim = PostVariant.fromJson({'platform': 'instagram', 'publishStatus': 'published', 'externalId': 'sim_threads_1', 'externalUrl': 'https://www.threads.net/@x/post/1'});
    final real = PostVariant.fromJson({'platform': 'instagram', 'publishStatus': 'published', 'externalId': '1789', 'lastError': 'Posted, but the first comment failed'});
    expect(sim.isSimulated, isTrue);
    expect(real.isSimulated, isFalse);
    expect(real.isFailed, isFalse);
  });

  appTest('Profile bottom sheet shows active plan and removes cache/notification controls', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/billing/status', {
        'success': true,
        'canAccess': true,
        'isTrial': false,
        'hasActiveSubscription': true,
        'hasActivePass': false,
        'passDaysRemaining': 30,
        'subscriptionEndDate': '2027-02-17T07:50:21.729Z',
      });
    await pumpApp(tester, b, location: '/home');
    await tester.tap(find.byTooltip('Profile & Accounts'));
    await settle(tester);
    expect(find.byKey(const Key('profile.planTile')), findsOneWidget);
    expect(find.text('Monthly Plan'), findsOneWidget);
    expect(find.text('Media & Storage Cache'), findsNothing);
    expect(find.text('Enable notifications'), findsNothing);
  });
}
