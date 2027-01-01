import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/features/auth/auth_provider.dart';
import 'package:social_studio_mobile/features/auth/onboarding_screen.dart';
import 'package:social_studio_mobile/features/common/feature_lock_view.dart';
import 'package:social_studio_mobile/features/dashboard/studio_dashboard_screen.dart';

import '../support/app_harness.dart';
import '../support/fake_backend.dart';
import '../support/fixtures.dart';

void main() {
  appTest('End-to-End Post-Project Paywall: pending_plan user creates 1st project -> routes to Trimqa Paywall -> renders PAST_DUE failure cleanly on 360px phone', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    var needsOnboarding = true;
    var projectCreated = false;
    var billingState = <String, dynamic>{
      'canAccess': false,
      'isTrial': false,
      'trialDaysRemaining': 0,
      'hasActiveSubscription': false,
      'hasActivePass': false,
      'passDaysRemaining': 0,
      'hasUsedTrial': false,
      'lockReason': 'planSelectionRequired',
      'subscriptionStatus': 'PENDING_PLAN',
      'message': 'Choose Starter (₹499), Creator (₹999), or Pro (₹1,499) to start your 1-day trial for ₹1.',
    };

    final b = seededBackend()
      ..on('GET', '/api/auth/me', (_) {
        final me = meJson();
        final user = Map<String, dynamic>.from(me['user'] as Map<String, dynamic>);
        user['needsOnboarding'] = needsOnboarding;
        user['needsPasswordSetup'] = false;
        user['onboardingCompleted'] = !needsOnboarding;
        return FakeResponse.json({
          ...me,
          'user': user,
          'needsOnboarding': needsOnboarding,
          'needsPasswordSetup': false,
          'onboardingCompleted': !needsOnboarding,
          'billingStatus': billingState,
        });
      })
      ..on('PUT', '/api/auth/profile', (req) {
        if (req.json['onboardingCompleted'] == true) {
          needsOnboarding = false;
        }
        return FakeResponse.json({
          'success': true,
          'user': {
            'id': 'u1',
            'name': req.json['name'] ?? 'Riya Agent',
            'email': 'riya@agency.test',
            'role': 'user',
            'needsPasswordSetup': false,
            'needsOnboarding': needsOnboarding,
          },
        });
      })
      ..on('POST', '/api/auth/onboarding/project', (req) {
        needsOnboarding = false;
        projectCreated = true;
        return FakeResponse.json({
          'success': true,
          'project': projectJson(id: 'proj_onboard_1', name: req.json['name']?.toString() ?? 'Trimqa Studio'),
        }, status: 201);
      })
      ..on('GET', '$sm/projects', (_) {
        return FakeResponse.json({
          'projects': projectCreated ? [projectJson(id: 'proj_onboard_1', name: 'Trimqa Studio')] : <Map<String, dynamic>>[],
        });
      })
      ..on('GET', '$sm/billing/status', (_) => FakeResponse.json(billingState));

    final h = await pumpApp(tester, b);
    await settle(tester);

    // 1. User with pending_plan & no onboarding project starts at OnboardingScreen (NOT Paywall yet)
    expect(find.byType(OnboardingScreen), findsOneWidget);
    expect(find.byType(FeatureLockView), findsNothing);

    // 2. Complete profile step -> step 2 project setup + mandatory Brand DNA -> Finish Setup -> hits Paywall (/locked)
    await tapVisible(tester, find.byKey(const Key('onboarding.continueProfile')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('onboarding.projectName')), 'My Creator Brand');
    await settle(tester);

    // Industry picker
    await tapVisible(tester, find.byType(InkWell).first);
    await settle(tester);
    if (find.byType(CheckboxListTile).evaluate().isEmpty) {
      // Industry dropdown might be slightly lower after name field
      await tester.tap(find.textContaining('Industry').first);
      await settle(tester);
    }
    if (find.byType(CheckboxListTile).evaluate().isNotEmpty) {
      await tester.tap(find.byType(CheckboxListTile).first);
      await settle(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Done'));
      await settle(tester);
    }

    await tester.enterText(
      find.byKey(const Key('brand.positioningField')),
      'We help solo SaaS founders turn customer conversations into high-retention educational videos every week consistently.',
    );
    await settle(tester);

    await tapVisible(tester, find.byKey(const Key('brand.goalField')));
    await settle(tester);
    await tester.tap(find.byType(CheckboxListTile).first);
    await settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Done'));
    await settle(tester);

    await tapVisible(tester, find.byKey(const Key('brand.toneField')));
    await settle(tester);
    await tester.tap(find.byType(CheckboxListTile).first);
    await settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Done'));
    await settle(tester);

    await tester.enterText(
      find.byKey(const Key('brand.audienceField')),
      'Bootstrapped SaaS founders, creator-led marketers, and tech educators growing repeatable organic audiences daily.',
    );
    await settle(tester);

    await tapVisible(tester, find.byKey(const Key('brand.pillarsField')));
    await settle(tester);
    await tester.tap(find.byType(CheckboxListTile).first);
    await settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Done'));
    await settle(tester);

    await tester.enterText(
      find.byKey(const Key('brand.restrictedField')),
      'No misleading claims or fake countdown timers',
    );
    await settle(tester);

    await tapVisible(tester, find.byKey(const Key('onboarding.finishProject')));
    await settle(tester);

    expect(projectCreated, isTrue);
    expect(find.byType(FeatureLockView), findsOneWidget);
    expect(find.text('Trimqa'), findsOneWidget);
    expect(find.text('1-Day Trial · ₹1'), findsNWidgets(3));
    expect(find.textContaining('automatically deducted'), findsNothing);

    // 3. Simulate AutoPay verified (TRIALING) -> refreshes into Home Dashboard
    billingState = {
      'canAccess': true,
      'isTrial': true,
      'trialDaysRemaining': 1,
      'hasActiveSubscription': false,
      'hasActivePass': false,
      'passDaysRemaining': 1,
      'planId': 'creator_1000',
      'autoPayEnabled': true,
      'subscriptionStatus': 'TRIALING',
      'nextBillingDate': DateTime.now().add(const Duration(days: 1)).toUtc().toIso8601String(),
      'nextBillingAmountInr': 999,
      'hasUsedTrial': true,
    };
    await drive(tester, h.container.read(sessionProvider.notifier).refreshEntitlement());
    await settle(tester);

    expect(find.byType(StudioDashboardScreen), findsOneWidget);
    expect(find.byType(FeatureLockView), findsNothing);

    // 4. Simulate AutoPay PAST_DUE renewal failure -> locks back to Paywall with non-trial pricing & zero overflow
    billingState = {
      'canAccess': false,
      'isTrial': false,
      'trialDaysRemaining': 0,
      'hasActiveSubscription': false,
      'hasActivePass': false,
      'passDaysRemaining': 0,
      'hasUsedTrial': true,
      'autoPayEnabled': false,
      'subscriptionStatus': 'PAST_DUE',
      'lockReason': 'paymentFailed',
      'message': 'AutoPay renewal failed. Choose a plan below to update your AutoPay method and restore access.',
    };
    await drive(tester, h.container.read(sessionProvider.notifier).refreshEntitlement());
    await settle(tester);

    expect(find.byType(FeatureLockView), findsOneWidget);
    expect(find.text('AutoPay Renewal Failed'), findsOneWidget);
    expect(find.text('1-Day Trial · ₹1'), findsNothing);
    expect(find.text('Choose Creator · ₹999'), findsOneWidget);
  });
}
