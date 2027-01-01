import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/network/api_exception.dart';
import 'package:social_studio_mobile/core/providers.dart';
import 'package:social_studio_mobile/core/services/active_tasks_service.dart';
import 'package:social_studio_mobile/features/auth/auth_provider.dart';
import 'package:social_studio_mobile/features/auth/auth_repository.dart';
import 'package:social_studio_mobile/features/common/feature_lock_view.dart';
import 'package:social_studio_mobile/features/dashboard/studio_dashboard_screen.dart';
import 'package:social_studio_mobile/features/projects/create_project_screen.dart';
import 'package:social_studio_mobile/features/projects/projects_list_screen.dart';

import '../support/app_harness.dart';
import '../support/fake_backend.dart';
import '../support/fixtures.dart';

/// `moduleGuard` 403 body (system-configs/middleware/auth/module-guard.ts).
Map<String, dynamic> appDisabled(String app) =>
    {'error': 'App Disabled', 'message': 'The $app application is currently disabled for your workspace.', 'code': 'APP_DISABLED'};

Future<ApiException> _mediaGuardError(WidgetTester tester, AppHarness h) async {
  try {
    await drive(tester, h.container.read(apiClientProvider).get('/api/v1/media-editor/stock/unified', query: {'query': 'beach'}));
  } on ApiException catch (e) {
    return e;
  }
  fail('the media-editor call should have thrown');
}

void main() {
  appTest('APP_DISABLED from a media-editor route is thrown to the caller and does not lock the app', (tester) async {
    final b = seededBackend()..json('GET', '/api/v1/media-editor/stock/unified', appDisabled('video-editor'), status: 403);
    final h = await pumpApp(tester, b);
    final e = await _mediaGuardError(tester, h);
    await settle(tester);
    expect(e.kind, ApiErrorKind.appDisabled);
    expect(e.message, contains('video-editor'));
    expect(h.container.read(sessionProvider).value!.entitlement.hasSocial, isTrue);
    expect(find.byType(StudioDashboardScreen), findsOneWidget);
    expect(find.byType(FeatureLockView), findsNothing);
  });

  appTest('APP_DISABLED from a social-media route locks the session', (tester) async {
    final b = seededBackend();
    final h = await pumpApp(tester, b);
    b.json('GET', '$sm/projects', appDisabled('social-media'), status: 403);
    expect(await driveError(tester, h.container.read(socialApiProvider).listProjects()), isA<ApiException>());
    await settle(tester);
    final ent = h.container.read(sessionProvider).value!.entitlement;
    expect(ent.hasSocial, isFalse);
    expect(ent.lockReason, LockReason.appNotEnabled);
    expect(find.byType(FeatureLockView), findsOneWidget);
  });

  appTest('subscription-expired on a media-editor route still locks the app', (tester) async {
    final b = seededBackend()
      ..json('GET', '/api/v1/media-editor/stock/unified',
          {'subscriptionExpired': true, 'status': 'expired', 'message': 'Your subscription has expired. Please upgrade to continue.'},
          status: 403);
    final h = await pumpApp(tester, b);
    final e = await _mediaGuardError(tester, h);
    await settle(tester);
    expect(e.kind, ApiErrorKind.subscriptionExpired);
    expect(h.container.read(sessionProvider).value!.entitlement.lockReason, LockReason.subscriptionExpired);
    expect(find.byType(FeatureLockView), findsOneWidget);
  });

  appTest('account-suspended on a media-editor route still locks the app', (tester) async {
    final b = seededBackend()
      ..json('GET', '/api/v1/media-editor/stock/unified',
          {'accountSuspended': true, 'status': 'suspended', 'message': 'Your account has been suspended.'},
          status: 403);
    final h = await pumpApp(tester, b);
    await _mediaGuardError(tester, h);
    await settle(tester);
    expect(h.container.read(sessionProvider).value!.entitlement.lockReason, LockReason.accountSuspended);
    expect(find.byType(FeatureLockView), findsOneWidget);
  });

  test('guard bodies map to the right error kinds', () {
    expect(ApiException.fromResponse(403, appDisabled('x')).kind, ApiErrorKind.appDisabled);
    expect(ApiException.fromResponse(403, {'subscriptionExpired': true}).kind, ApiErrorKind.subscriptionExpired);
    expect(ApiException.fromResponse(403, {'code': 'SUBSCRIPTION_EXPIRED', 'lockReason': 'subscriptionExpired'}).kind, ApiErrorKind.subscriptionExpired);
    expect(ApiException.fromResponse(403, {'accountSuspended': true}).kind, ApiErrorKind.accountSuspended);
    expect(ApiException.fromResponse(403, {'companySuspended': true}).kind, ApiErrorKind.accountSuspended);
    expect(FakeResponse.error(403, 'Forbidden').status, 403);
  });

  appTest('paywall renders clean Trimqa header + equal-height Starter ₹499, Creator ₹999, Pro ₹1,499 cards with 1-Day Trial CTA', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/billing/status', {
        'canAccess': false,
        'isTrial': false,
        'trialDaysRemaining': 0,
        'hasActiveSubscription': false,
        'hasActivePass': false,
        'passDaysRemaining': 0,
        'hasUsedTrial': false,
        'lockReason': 'planSelectionRequired',
        'message': 'Choose Starter (₹499), Creator (₹999), or Pro (₹1,499) to start your 1-day trial for ₹1.',
      });
    final h = await pumpApp(tester, b);
    await settle(tester);

    expect(find.byType(FeatureLockView), findsOneWidget);
    expect(find.byKey(const Key('lock.brandName')), findsOneWidget);
    expect(find.text('Trimqa'), findsOneWidget);
    expect(find.byKey(const Key('lock.daysSlider')), findsNothing);
    expect(find.textContaining('Monthly Plans (Swipe to Compare)'), findsNothing);
    expect(find.textContaining('Extra Project ₹650/mo'), findsNothing);
    expect(find.textContaining('automatically deducted'), findsNothing);
    expect(find.textContaining('No 3D Videos'), findsNothing);
    expect(find.byKey(const Key('lock.plansRow')), findsOneWidget);
    expect(find.byKey(const Key('lock.planCard.starter_500')), findsOneWidget);
    expect(find.byKey(const Key('lock.planCard.creator_1000')), findsOneWidget);
    expect(find.byKey(const Key('lock.planCard.pro_1500')), findsOneWidget);
    expect(find.text('₹499'), findsOneWidget);
    expect(find.text('₹999'), findsOneWidget);
    expect(find.text('₹1,499'), findsOneWidget);
    expect(find.text('1-Day Trial · ₹1'), findsNWidgets(3));
    expect(find.textContaining('👉'), findsNothing);

    // Equal card heights across all 3 horizontal plan cards
    final hStarter = tester.getSize(find.byKey(const Key('lock.planCard.starter_500'))).height;
    final hCreator = tester.getSize(find.byKey(const Key('lock.planCard.creator_1000'))).height;
    final hPro = tester.getSize(find.byKey(const Key('lock.planCard.pro_1500'))).height;
    expect(hStarter, hCreator);
    expect(hCreator, hPro);
    expect(h.container.read(sessionProvider).value!.entitlement.hasSocial, isFalse);
  });

  appTest('active plan shows current tier, compare/upgrade row, and Cancel requires explicit no-refund checkbox', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/billing/status', {
        'success': true,
        'canAccess': true,
        'isTrial': false,
        'planId': 'pro_1500',
        'hasActiveSubscription': true,
        'hasActivePass': false,
        'passDaysRemaining': 30,
        'subscriptionEndDate': '2027-02-17T07:50:21.729Z',
      })
      ..json('POST', '$sm/billing/cancel', {
        'success': true,
        'cancelled': true,
        'refundIssued': false,
      });
    await pumpApp(tester, b, location: '/home');
    await tester.tap(find.byTooltip('Profile & Accounts'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('profile.planTile')));
    await settle(tester);

    expect(find.byKey(const ValueKey('active_plan_card')), findsOneWidget);
    expect(find.byKey(const Key('lock.plansRow')), findsOneWidget);
    expect(find.byKey(const Key('lock.daysSlider')), findsNothing);
    expect(find.textContaining('Next billing:'), findsWidgets);

    await tester.tap(find.byKey(const Key('billing.cancel.openSheetButton')));
    await settle(tester);

    final confirmBtn = tester.widget<FilledButton>(find.byKey(const Key('billing.cancel.confirmButton')));
    expect(confirmBtn.onPressed, isNull, reason: 'Cancel must stay disabled until no-refund checkbox is checked');

    await tester.tap(find.byKey(const Key('billing.cancel.noRefundCheckbox')));
    await settle(tester);
    final enabledBtn = tester.widget<FilledButton>(find.byKey(const Key('billing.cancel.confirmButton')));
    expect(enabledBtn.onPressed, isNotNull);

    await tester.tap(find.byKey(const Key('billing.cancel.confirmButton')));
    await settle(tester);
    expect(b.requests.where((r) => r.method == 'POST' && r.path == '$sm/billing/cancel'), hasLength(1));
  });

  appTest('transient 503 on billing status refresh does NOT falsely lock an active paid session', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/billing/status', {
        'success': true,
        'canAccess': true,
        'isTrial': false,
        'hasActiveSubscription': true,
        'hasActivePass': false,
        'passDaysRemaining': 28,
      });
    final h = await pumpApp(tester, b);
    expect(h.container.read(sessionProvider).value!.entitlement.hasSocial, isTrue);

    b.json('GET', '$sm/billing/status', {'error': 'Service unavailable'}, status: 503);
    await drive(tester, h.container.read(sessionProvider.notifier).refreshEntitlement());
    await settle(tester);

    expect(h.container.read(sessionProvider).value!.entitlement.hasSocial, isTrue);
    expect(find.byType(FeatureLockView), findsNothing);
  });

  appTest('transient 503 on token refresh keeps session signed in without logging out', (tester) async {
    final b = seededBackend();
    final h = await pumpApp(tester, b);
    expect(h.container.read(sessionProvider).value, isNotNull);

    // Simulating a transient 503 on refresh must keep session alive instead of calling logout
    b.json('POST', '/api/auth/refresh', {'code': 'IDENTITY_UNAVAILABLE'}, status: 503);
    b.json('GET', '$sm/projects', {'error': 'expired'}, status: 401);
    expect(await driveError(tester, h.container.read(socialApiProvider).listProjects()), isA<ApiException>());
    await settle(tester);

    expect(h.container.read(sessionProvider).value, isNotNull);
  });

  appTest('valid refresh token recovers seamlessly from 401 without logging out', (tester) async {
    final b = seededBackend();
    final h = await pumpApp(tester, b);
    expect(h.container.read(sessionProvider).value, isNotNull);

    // Simulate expired access token on the next request while refresh succeeds
    b.validAccessToken = 'access-refreshed-2';
    final projects = await drive(tester, h.container.read(socialApiProvider).listProjects());
    await settle(tester);

    expect(projects, isNotEmpty);
    expect(h.container.read(sessionProvider).value, isNotNull);
    expect(b.calls('POST', '/api/auth/refresh'), hasLength(1));
  });

  appTest('Active 1-day AutoPay trial unlocks features, shows notification, and locks to billing on expiry', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/billing/status', {
        'success': true,
        'canAccess': true,
        'isTrial': true,
        'trialDaysRemaining': 1,
        'hasActiveSubscription': false,
        'hasActivePass': false,
        'passDaysRemaining': 1,
        'planId': 'creator_1000',
        'autoPayEnabled': true,
        'subscriptionStatus': 'TRIALING',
        'nextBillingAmountInr': 999,
        'message': '1-Day Free Trial Active on Creator (₹999/mo).',
      })
      ..json('GET', '$sm/notifications', {
        'success': true,
        'items': [
          {
            'id': 'n_trial_1',
            'type': 'trial_active',
            'title': '1-Day Free Trial Active',
            'message': '1-Day Free Trial Active on Creator (₹999/mo).',
            'isRead': false,
            'link': '/billing',
            'createdAt': DateTime.now().toIso8601String(),
          }
        ],
        'unreadCount': 1,
      });
    final h = await pumpApp(tester, b);
    await settle(tester);

    // Unlocked on Home during 1-day AutoPay trial and trial notification appears in Notification Center
    expect(find.byType(StudioDashboardScreen), findsOneWidget);
    expect(find.byType(FeatureLockView), findsNothing);
    expect(h.container.read(serverNotificationsProvider).any((n) => n.title.contains('1-Day Free Trial Active')), isTrue);

    // Server expires trial -> refreshEntitlement locks immediately into Billing screen
    b.json('GET', '$sm/billing/status', {
      'success': true,
      'canAccess': false,
      'isTrial': false,
      'trialDaysRemaining': 0,
      'hasActiveSubscription': false,
      'hasActivePass': false,
      'passDaysRemaining': 0,
      'hasUsedTrial': true,
      'lockReason': 'subscriptionExpired',
      'message': 'Your trial has ended.',
    });
    await drive(tester, h.container.read(sessionProvider.notifier).refreshEntitlement());
    await settle(tester);

    expect(find.byType(FeatureLockView), findsOneWidget);
    expect(find.byKey(const Key('lock.plansRow')), findsOneWidget);
  });

  appTest('ProjectsListScreen and CreateProjectScreen enforce Pro 2 included projects + paid extra slot option', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/billing/status', {
        'success': true,
        'canAccess': true,
        'isTrial': false,
        'planId': 'pro_1500',
        'hasActiveSubscription': true,
        'hasActivePass': false,
        'passDaysRemaining': 30,
        'entitlements': {
          'planId': 'pro_1500',
          'includedProjects': 2,
          'allowedFeatures': ['extra_projects', 'video_3d', 'auto_clipper', 'auto_post', 'autopilot', 'shared_content'],
        },
      })
      ..json('GET', '$sm/projects', {
        'projects': [
          projectJson(id: 'p1', name: 'First Brand'),
          projectJson(id: 'p2', name: 'Second Brand'),
        ],
      });
    final h = await pumpApp(tester, b);
    await settle(tester);

    h.router.go('/projects');
    await settle(tester);
    expect(find.byType(ProjectsListScreen), findsOneWidget);
    expect(find.text('Projects (2)'), findsOneWidget);
    expect(find.textContaining('Add Extra Project'), findsOneWidget);

    h.router.push('/projects/new');
    await settle(tester);
    expect(find.byType(CreateProjectScreen), findsOneWidget);
    expect(find.textContaining('Creating Project #3 prompts for ₹650/month'), findsOneWidget);
  });

  appTest('Starter plan locks extra project creation to Upgrade Sheet instead of ₹650 slot purchase', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/billing/status', {
        'success': true,
        'canAccess': true,
        'isTrial': false,
        'planId': 'starter_500',
        'hasActiveSubscription': true,
        'hasActivePass': false,
        'passDaysRemaining': 30,
        'entitlements': {
          'planId': 'starter_500',
          'includedProjects': 1,
          'allowedFeatures': ['video_2d', 'shorts_caption_editing'],
        },
      })
      ..json('GET', '$sm/projects', {
        'projects': [
          projectJson(id: 'p1', name: 'Solo Brand'),
        ],
      });
    final h = await pumpApp(tester, b);
    await settle(tester);

    h.router.go('/projects');
    await settle(tester);
    expect(find.byType(ProjectsListScreen), findsOneWidget);
    expect(find.textContaining('Upgrade for More Projects'), findsOneWidget);
  });

  appTest('Trial screen displays 1-Day Free Trial Active + Next billing and locks out back navigation on expiry', (tester) async {
    final now = DateTime.now().toUtc();
    final trialEnd = now.add(const Duration(hours: 18, minutes: 30, seconds: 15));
    final b = seededBackend()
      ..json('GET', '$sm/billing/status', {
        'success': true,
        'canAccess': true,
        'isTrial': true,
        'trialDaysRemaining': 1,
        'trialSecondsRemaining': 18 * 3600 + 30 * 60 + 15,
        'remainingLabel': '18h 30m left',
        'serverNow': now.toIso8601String(),
        'trialEndDate': trialEnd.toIso8601String(),
        'nextBillingDate': trialEnd.toIso8601String(),
        'nextBillingAmountInr': 999,
        'autoPayEnabled': true,
        'subscriptionStatus': 'TRIALING',
        'planId': 'creator_1000',
        'hasActiveSubscription': false,
        'hasActivePass': false,
        'passDaysRemaining': 1,
        'welcomeTourSeen': true,
      });
    final h = await pumpApp(tester, b);
    await settle(tester);

    // Open Subscription screen from active Profile drawer -> shows 1-Day Free Trial Active + Next billing + back button
    await tester.tap(find.byTooltip('Profile & Accounts'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('profile.planTile')));
    await settle(tester);

    expect(find.byType(FeatureLockView), findsOneWidget);
    expect(find.text('1-Day Free Trial Active'), findsOneWidget);
    expect(find.byKey(const Key('lock.nextBillingText')), findsOneWidget);
    expect(find.textContaining('Next billing:'), findsWidgets);
    expect(find.textContaining('₹999'), findsWidgets);
    expect(find.textContaining('automatically deducted'), findsNothing);
    expect(find.byKey(const Key('lock.backButton')), findsOneWidget);

    // Mid-session server expiry via 403 SUBSCRIPTION_EXPIRED -> redirects to /locked, hides back button, blocks back & all routes
    b.json('GET', '$sm/billing/status', {
      'success': true,
      'canAccess': false,
      'isTrial': false,
      'trialDaysRemaining': 0,
      'trialSecondsRemaining': 0,
      'remainingLabel': '0s left',
      'hasUsedTrial': true,
      'lockReason': 'subscriptionExpired',
      'message': 'Choose a plan to continue.',
    });
    b.json('GET', '$sm/projects', {
      'success': false,
      'code': 'SUBSCRIPTION_EXPIRED',
      'subscriptionExpired': true,
      'lockReason': 'subscriptionExpired',
      'message': 'Choose a plan to continue.',
    }, status: 403);

    expect(await driveError(tester, h.container.read(socialApiProvider).listProjects()), isA<ApiException>());
    await settle(tester);

    expect(find.byType(FeatureLockView), findsOneWidget);
    expect(find.byKey(const Key('lock.backButton')), findsNothing);
    expect(find.byKey(const Key('lock.signOutButton')), findsOneWidget);
    expect(find.text('Trimqa'), findsOneWidget);
    expect(find.byKey(const Key('lock.planCard.starter_500')), findsOneWidget);

    // Hardware/system back press & attempts to open other screens stay stuck on FeatureLockView
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(FeatureLockView), findsOneWidget);

    h.router.go('/home');
    await settle(tester);
    expect(find.byType(FeatureLockView), findsOneWidget);
    expect(find.byType(StudioDashboardScreen), findsNothing);

    h.router.go('/projects');
    await settle(tester);
    expect(find.byType(FeatureLockView), findsOneWidget);
    expect(find.byKey(const Key('lock.backButton')), findsNothing);
  });
}
