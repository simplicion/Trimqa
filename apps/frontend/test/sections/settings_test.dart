import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:social_studio_mobile/core/services/push_notifications.dart';
import 'package:social_studio_mobile/core/theme/theme_provider.dart';
import 'package:social_studio_mobile/data/models/social_post.dart';

import '../support/app_harness.dart';
import '../support/fake_backend.dart';
import '../support/fixtures.dart';

void main() {
  appTest('Profile bottom sheet: user name only, Dark/Light icon toggles, Social Accounts count, inline Sync & Sign out', (tester) async {
    final b = seededBackend();
    final h = await pumpApp(tester, b, location: '/home');

    await tester.tap(find.byTooltip('Profile & Accounts'));
    await settle(tester);

    expect(find.text('Riya Agent'), findsOneWidget);
    expect(find.text('Northwind Agency'), findsNothing, reason: 'studio badge must not appear beside user name');
    expect(find.text('Connected Channels'), findsNothing);
    expect(find.text('Social Accounts'), findsOneWidget);
    expect(find.text('1'), findsWidgets);
    expect(find.textContaining('Sync status'), findsOneWidget);
    expect(find.text('Everything is synced.'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);

    await tester.tap(find.byKey(const Key('profile.theme.light')));
    await settle(tester);
    expect(h.container.read(themeModeProvider), ThemeMode.light);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('user_theme_mode'), 'light');

    await tester.tap(find.byKey(const Key('profile.theme.dark')));
    await settle(tester);
    expect(h.container.read(themeModeProvider), ThemeMode.dark);
  });

  appTest('Settings: clean Notifications, Cache, More Info & Guide navigation, Sign out; omits Devices/Appearance/Delete Account/Project Settings', (tester) async {
    final b = seededBackend();
    final h = await pumpApp(tester, b, location: '/settings');
    await h.container.read(pushServiceProvider.notifier).enable();
    await settle(tester);

    expect(find.textContaining('Active Mobile Devices'), findsNothing);
    expect(find.text('Appearance'), findsNothing);
    expect(find.text('Project Settings'), findsNothing);
    expect(find.text('Delete Account & Data'), findsNothing);
    expect(find.text('Feature Guide & Updates'), findsNothing);
    expect(find.text('Push not configured on the server'), findsNothing);

    await tester.scrollUntilVisible(find.byKey(const Key('settings.moreInfo')), 200);
    expect(find.text('More Info & Guide'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Sign out'), 200);
    expect(find.text('Sign out'), findsOneWidget);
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

  appTest('Settings -> AI Model: shows read-only managed 180 Cloud AI status (no extra buttons)', (tester) async {
    final b = seededBackend();
    b.on('GET', '/api/v1/social-media/ai/status', (_) => FakeResponse.json({
          'success': true,
          'available': true,
          'mode': 'managed_cloud',
          'status': 'ready',
          'redundancyCount': 2,
        }));
    await pumpApp(tester, b, location: '/settings');
    await tester.scrollUntilVisible(find.byKey(const Key('settings.ai.statusCard')), 200);
    expect(find.byKey(const Key('settings.ai.statusCard')), findsOneWidget);
    expect(find.textContaining('180 Cloud AI'), findsOneWidget);
    expect(find.byKey(const Key('settings.ai.configureByok')), findsNothing);
    expect(find.byKey(const Key('settings.ai.manageLocal')), findsNothing);
    expect(find.text('Manage Local Model'), findsNothing);
    expect(find.text('Connect Cloud AI Model & Key'), findsNothing);
  });
}
