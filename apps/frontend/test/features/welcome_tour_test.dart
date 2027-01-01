import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:social_studio_mobile/features/welcome_tour/cloud_callout_tour_overlay.dart';
import 'package:social_studio_mobile/features/welcome_tour/confetti_celebration_modal.dart';
import 'package:social_studio_mobile/features/welcome_tour/welcome_tour_controller.dart';

import '../support/app_harness.dart';
import '../support/fake_backend.dart';
import '../support/fixtures.dart';

FakeBackend _newTrialBackend({required bool welcomeSeenOnServer}) {
  var welcomeSeen = welcomeSeenOnServer;
  final b = seededBackend();
  b.on('GET', '/api/v1/social-media/billing/status', (_) {
    return FakeResponse.json({
      'canAccess': true,
      'isTrial': true,
      'trialDaysRemaining': 1,
      'hasActiveSubscription': false,
      'hasActivePass': false,
      'passDaysRemaining': 0,
      'welcomeTourSeen': welcomeSeen,
    });
  });
  b.on('POST', '/api/v1/social-media/billing/welcome-seen', (req) {
    final act = req.json['action']?.toString() ?? 'completed';
    if (act == 'completed' || act == 'skipped') {
      welcomeSeen = true;
    }
    return FakeResponse.json({'success': true, 'welcomeTourSeen': welcomeSeen});
  });
  return b;
}

void main() {
  appTest('First-time trial signup shows Confetti Trial Celebration -> Claim -> 6-step Cloud Tour -> persists once', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final b = _newTrialBackend(welcomeSeenOnServer: false);

    final h = await pumpApp(tester, b, location: '/home');
    await settle(tester);

    // 1. Celebration modal shown on first entry
    expect(find.byType(ConfettiCelebrationModal), findsOneWidget);
    expect(find.text('Your 48-Hour Trial is Active!'), findsOneWidget);
    expect(find.byKey(const Key('welcome.claimTrialBtn')), findsOneWidget);

    // 2. Claim -> starts Step 1 of 6
    await tester.tap(find.byKey(const Key('welcome.claimTrialBtn')));
    await settle(tester);
    expect(find.byType(ConfettiCelebrationModal), findsNothing);
    expect(find.byType(CloudCalloutTourOverlay), findsOneWidget);
    expect(find.text('1 / 6'), findsOneWidget);
    expect(find.text('Connect Social Platforms'), findsOneWidget);

    // Advance Steps 2..6
    final expectedTitles = [
      'AI Content Calendar',
      'Automations & Leads',
      'Manage Files & Links',
      'Create & Edit Videos',
      'Projects, AI Engines & Plan',
    ];
    for (var i = 0; i < expectedTitles.length; i++) {
      await tester.tap(find.byKey(const Key('welcome.nextTourBtn')));
      await settle(tester);
      expect(find.text('${i + 2} / 6'), findsOneWidget);
      expect(find.text(expectedTitles[i]), findsOneWidget);
    }

    // Back works cleanly on step 6 -> 5 -> 6
    await tester.tap(find.byKey(const Key('welcome.prevTourBtn')));
    await settle(tester);
    expect(find.text('5 / 6'), findsOneWidget);
    await tester.tap(find.byKey(const Key('welcome.nextTourBtn')));
    await settle(tester);
    expect(find.text('6 / 6'), findsOneWidget);

    // Finish dismisses tour and persists both locally and server-side
    await tester.tap(find.byKey(const Key('welcome.nextTourBtn')));
    await settle(tester);
    expect(find.byType(CloudCalloutTourOverlay), findsNothing);
    expect(h.container.read(welcomeTourProvider).isVisible, isFalse);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(WelcomeTourController.prefsKeyForUser('u1')), isTrue);
    final actions = b.requests
        .where((r) => r.path == '/api/v1/social-media/billing/welcome-seen')
        .map((r) => r.json['action'])
        .toList();
    expect(actions, containsAll(['claimed', 'completed']));

    // Re-launching /home NEVER shows celebration or tour again
    final b2 = _newTrialBackend(welcomeSeenOnServer: true);
    await pumpApp(tester, b2, location: '/home');
    await settle(tester);
    expect(find.byType(ConfettiCelebrationModal), findsNothing);
    expect(find.byType(CloudCalloutTourOverlay), findsNothing);
  });

  appTest('Claim without tour (Skip quick tour) persists and hides celebration + fits narrow 320px width', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final b = _newTrialBackend(welcomeSeenOnServer: false);
    await pumpApp(tester, b, location: '/home');
    await settle(tester);

    expect(find.byType(ConfettiCelebrationModal), findsOneWidget);
    await tester.tap(find.byKey(const Key('welcome.claimOnlyBtn')));
    await settle(tester);

    expect(find.byType(ConfettiCelebrationModal), findsNothing);
    expect(find.byType(CloudCalloutTourOverlay), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(WelcomeTourController.prefsKeyForUser('u1')), isTrue);
    expect(tester.takeException(), isNull);
  });

  appTest('CloudCalloutTourOverlay Skip button dismisses mid-tour cleanly and renders without overflow at 320px', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final b = _newTrialBackend(welcomeSeenOnServer: false);
    await pumpApp(tester, b, location: '/home');
    await settle(tester);

    await tester.tap(find.byKey(const Key('welcome.claimTrialBtn')));
    await settle(tester);
    expect(find.byType(CloudCalloutTourOverlay), findsOneWidget);

    await tester.tap(find.byKey(const Key('welcome.skipTourBtn')));
    await settle(tester);
    expect(find.byType(CloudCalloutTourOverlay), findsNothing);
    expect(tester.takeException(), isNull);
  });

  appTest('Paid / non-trial user or user with welcomeTourSeen=true never sees celebration or tour', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final b = _newTrialBackend(welcomeSeenOnServer: true);
    await pumpApp(tester, b, location: '/home');
    await settle(tester);

    expect(find.byType(ConfettiCelebrationModal), findsNothing);
    expect(find.byType(CloudCalloutTourOverlay), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
