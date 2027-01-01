import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:social_studio_mobile/core/config/app_config.dart';
import 'package:social_studio_mobile/core/providers.dart';
import 'package:social_studio_mobile/features/auth/auth_provider.dart';
import 'package:social_studio_mobile/features/auth/google_auth_helper.dart';
import 'package:social_studio_mobile/features/auth/forgot_password_screen.dart';
import 'package:social_studio_mobile/features/auth/login_screen.dart';
import 'package:social_studio_mobile/features/auth/onboarding_screen.dart';
import 'package:social_studio_mobile/features/auth/setup_password_screen.dart';
import 'package:social_studio_mobile/features/auth/signup_screen.dart';
import 'package:social_studio_mobile/features/dashboard/studio_dashboard_screen.dart';

import '../support/app_harness.dart';
import '../support/fake_backend.dart';
import '../support/fixtures.dart';

void main() {
  appTest('LoginScreen shows Google + Email/Password + Forgot Password + Create Account without 180 Core SSO', (tester) async {
    final b = seededBackend();
    await pumpApp(tester, b, store: const {});

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byKey(const Key('login.google')), findsOneWidget);
    expect(find.byKey(const Key('login.email')), findsOneWidget);
    expect(find.byKey(const Key('login.password')), findsOneWidget);
    expect(find.byKey(const Key('login.forgotPassword')), findsOneWidget);
    expect(find.byKey(const Key('login.createAccount')), findsOneWidget);
    expect(find.textContaining('Sovereign'), findsNothing);
    expect(find.textContaining('180 Core'), findsNothing);
  });

  appTest('Email Sign-Up flow: Email -> 6-digit OTP -> Guided Password -> Basic Onboarding -> Home', (tester) async {
    var needsOnboarding = true;
    late final FakeBackend b;
    b = seededBackend()
      ..json('POST', '/api/auth/signup/send-otp', {'success': true, 'expiresInSec': 600})
      ..json('POST', '/api/auth/signup/verify-otp', {'success': true, 'signupToken': 'sig_tok_1'})
      ..on('POST', '/api/auth/signup/complete', (_) {
        b.validAccessToken = 'acc_new_1';
        return FakeResponse.json({
          'token': 'acc_new_1',
          'refreshToken': 'ref_new_1',
          'needsPasswordSetup': false,
          'needsOnboarding': true,
        });
      })
      ..on('GET', '/api/auth/me', (_) {
        return FakeResponse.json({
          ...meJson(),
          'user': {
            'id': 'u_email_1',
            'name': 'Creator',
            'email': 'creator@trimqa.app',
            'role': 'user',
            'needsPasswordSetup': false,
            'needsOnboarding': needsOnboarding,
          },
          'needsPasswordSetup': false,
          'needsOnboarding': needsOnboarding,
        });
      })
      ..on('PUT', '/api/auth/profile', (req) {
        if (req.json['onboardingCompleted'] == true) {
          needsOnboarding = false;
        }
        return FakeResponse.json({
          'success': true,
          'user': {
            'id': 'u_email_1',
            'name': req.json['name'] ?? 'Riya Sharma',
            'email': 'creator@trimqa.app',
            'role': 'user',
            'needsPasswordSetup': false,
            'needsOnboarding': needsOnboarding,
          },
        });
      })
      ..on('POST', '$sm/projects', (req) {
        return FakeResponse.json({
          'success': true,
          'project': projectJson(id: 'proj_email_1', name: req.json['name']?.toString() ?? 'Riya Creator Studio'),
        }, status: 201);
      });

    await pumpApp(tester, b, store: const {});
    await tester.tap(find.byKey(const Key('login.createAccount')));
    await settle(tester);
    expect(find.byType(SignupFlowScreen), findsOneWidget);

    // Step 1: Enter email & send 6-digit OTP
    await tester.enterText(find.byKey(const Key('signup.email')), 'creator@trimqa.app');
    await tester.tap(find.byKey(const Key('signup.sendOtp')));
    await settle(tester);

    // Step 2: Enter 6-digit OTP & verify
    expect(find.byKey(const Key('signup.otp')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('signup.otp')), '482910');
    await tester.tap(find.byKey(const Key('signup.verifyOtp')));
    await settle(tester);

    // Step 3: Guided Password Creation -> logs in & routes automatically to /onboarding
    expect(find.byKey(const Key('auth.guidedPassword')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('auth.guidedPassword')), 'CreatorPass2026');
    await tester.enterText(find.byKey(const Key('auth.guidedPasswordConfirm')), 'CreatorPass2026');
    await tester.ensureVisible(find.byKey(const Key('signup.complete')));
    await tester.tap(find.byKey(const Key('signup.complete')));
    await settle(tester);

    expect(find.byType(OnboardingScreen), findsOneWidget);

    // Onboarding Step 1: Basic Details
    await tester.enterText(find.byKey(const Key('onboarding.name')), 'Riya Sharma');
    await tester.enterText(find.byKey(const Key('onboarding.username')), 'riya_creates');
    await tester.ensureVisible(find.byKey(const Key('onboarding.continueProfile')));
    await tester.tap(find.byKey(const Key('onboarding.continueProfile')));
    await settle(tester);

    // Onboarding Step 2: Mandatory first project (no Skip button) -> lands on Home
    expect(find.byKey(const Key('onboarding.skipProject')), findsNothing);
    await tester.enterText(find.byKey(const Key('onboarding.projectName')), 'Riya Creator Studio');
    await _fillMinimalBrandDna(tester);
    await tapVisible(tester, find.byKey(const Key('onboarding.finishProject')));
    await settle(tester);

    expect(find.byType(StudioDashboardScreen), findsOneWidget);
  });

  appTest('Google Sign-Up routes new user to Create Password -> Onboarding -> Home', (tester) async {
    var needsPw = true;
    var needsOnboarding = true;

    late final FakeBackend b;
    b = seededBackend()
      ..on('POST', '/api/auth/google/exchange', (_) {
        b.validAccessToken = 'g_acc_1';
        return FakeResponse.json({
          'token': 'g_acc_1',
          'refreshToken': 'g_ref_1',
          'needsPasswordSetup': true,
          'needsOnboarding': true,
        });
      })
      ..on('GET', '/api/auth/me', (_) {
        return FakeResponse.json({
          ...meJson(),
          'user': {
            'id': 'google_101',
            'name': 'Google Creator',
            'email': 'google.user@trimqa.app',
            'role': 'user',
            'authProvider': 'google',
            'needsPasswordSetup': needsPw,
            'needsOnboarding': needsOnboarding,
          },
          'needsPasswordSetup': needsPw,
          'needsOnboarding': needsOnboarding,
        });
      })
      ..on('POST', '/api/auth/setup-password', (_) {
        needsPw = false;
        return FakeResponse.json({
          'success': true,
          'user': {
            'id': 'google_101',
            'name': 'Google Creator',
            'email': 'google.user@trimqa.app',
            'role': 'user',
            'needsPasswordSetup': false,
            'needsOnboarding': true,
          },
        });
      })
      ..on('PUT', '/api/auth/profile', (req) {
        if (req.json['onboardingCompleted'] == true) {
          needsOnboarding = false;
        }
        return FakeResponse.json({
          'success': true,
          'user': {
            'id': 'google_101',
            'name': req.json['name'] ?? 'Google Creator',
            'email': 'google.user@trimqa.app',
            'role': 'user',
            'needsPasswordSetup': false,
            'needsOnboarding': needsOnboarding,
          },
        });
      })
      ..on('POST', '$sm/projects', (req) {
        return FakeResponse.json({
          'success': true,
          'project': projectJson(id: 'proj_g_1', name: req.json['name']?.toString() ?? 'Google Studio'),
        }, status: 201);
      });

    // Simulate returning from Google OAuth browser callback via deep link /oauth-callback?googleAuthCode=g_code_1
    await pumpApp(tester, b, store: const {}, location: '/oauth-callback?googleAuthCode=g_code_1');
    expect(find.byType(SetupPasswordScreen), findsOneWidget);
    expect(find.textContaining('Welcome, Google Creator'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('auth.guidedPassword')), 'GooglePass99');
    await tester.enterText(find.byKey(const Key('auth.guidedPasswordConfirm')), 'GooglePass99');
    await tester.ensureVisible(find.byKey(const Key('setupPassword.submit')));
    await tester.tap(find.byKey(const Key('setupPassword.submit')));
    await settle(tester);

    // Next: Onboarding pre-filled with Google name
    expect(find.byType(OnboardingScreen), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Google Creator'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('onboarding.continueProfile')));
    await tester.tap(find.byKey(const Key('onboarding.continueProfile')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('onboarding.projectName')), 'Google Studio');
    await _fillMinimalBrandDna(tester);
    await tapVisible(tester, find.byKey(const Key('onboarding.finishProject')));
    await settle(tester);

    expect(find.byType(StudioDashboardScreen), findsOneWidget);
  });

  appTest('Forgot Password flow sends 6-digit OTP, verifies code, and resets password', (tester) async {
    final b = seededBackend()
      ..json('POST', '/api/auth/forgot-password', {'success': true, 'expiresInSec': 600})
      ..json('POST', '/api/auth/forgot-password/verify-otp', {'success': true, 'resetToken': 'rst_1'})
      ..json('POST', '/api/auth/reset-password', {'success': true});

    await pumpApp(tester, b, store: const {});
    await tester.tap(find.byKey(const Key('login.forgotPassword')));
    await settle(tester);
    expect(find.byType(ForgotPasswordScreen), findsOneWidget);

    await tester.enterText(find.byKey(const Key('forgot.email')), 'creator@trimqa.app');
    await tester.tap(find.byKey(const Key('forgot.sendCode')));
    await settle(tester);

    await tester.enterText(find.byKey(const Key('forgot.otp')), '654321');
    await tester.tap(find.byKey(const Key('forgot.verifyOtp')));
    await settle(tester);

    await tester.enterText(find.byKey(const Key('auth.guidedPassword')), 'FreshPass2026');
    await tester.enterText(find.byKey(const Key('auth.guidedPasswordConfirm')), 'FreshPass2026');
    await tester.ensureVisible(find.byKey(const Key('forgot.savePassword')));
    await tester.tap(find.byKey(const Key('forgot.savePassword')));
    await settle(tester);

    expect(b.last('POST', '/api/auth/reset-password')?.json['resetToken'], 'rst_1');
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  appTest('Unpaid new Google user completes Setup Password & First Project Onboarding BEFORE hitting Paywall', (tester) async {
    var needsPw = true;
    var needsOnboarding = true;

    late final FakeBackend b;
    b = seededBackend()
      ..json('GET', '$sm/billing/status', {
        'canAccess': false,
        'isTrial': false,
        'trialDaysRemaining': 0,
        'hasActiveSubscription': false,
        'hasActivePass': false,
        'passDaysRemaining': 0,
        'lockReason': 'subscriptionExpired',
        'message': 'Choose custom days or subscribe for ₹1,499/mo',
      })
      ..on('POST', '/api/auth/google/exchange', (_) {
        b.validAccessToken = 'g_unpaid_1';
        return FakeResponse.json({
          'token': 'g_unpaid_1',
          'refreshToken': 'g_unpaid_ref',
          'needsPasswordSetup': true,
          'needsOnboarding': true,
        });
      })
      ..on('GET', '/api/auth/me', (_) {
        return FakeResponse.json({
          ...meJson(),
          'user': {
            'id': 'google_unpaid_1',
            'name': 'Unpaid Creator',
            'email': 'unpaid.google@trimqa.app',
            'role': 'user',
            'authProvider': 'google',
            'needsPasswordSetup': needsPw,
            'needsOnboarding': needsOnboarding,
          },
          'needsPasswordSetup': needsPw,
          'needsOnboarding': needsOnboarding,
        });
      })
      ..on('POST', '/api/auth/setup-password', (_) {
        needsPw = false;
        return FakeResponse.json({
          'success': true,
          'user': {
            'id': 'google_unpaid_1',
            'name': 'Unpaid Creator',
            'email': 'unpaid.google@trimqa.app',
            'role': 'user',
            'needsPasswordSetup': false,
            'needsOnboarding': true,
          },
        });
      })
      ..on('PUT', '/api/auth/profile', (req) {
        if (req.json['onboardingCompleted'] == true) {
          needsOnboarding = false;
        }
        return FakeResponse.json({
          'success': true,
          'user': {
            'id': 'google_unpaid_1',
            'name': req.json['name'] ?? 'Unpaid Creator',
            'email': 'unpaid.google@trimqa.app',
            'role': 'user',
            'needsPasswordSetup': false,
            'needsOnboarding': needsOnboarding,
          },
        });
      })
      ..on('POST', '/api/auth/onboarding/project', (req) {
        return FakeResponse.json({'success': true, 'project': projectJson(id: 'p_onb', name: req.json['name'] ?? 'New Studio')}, status: 201);
      });

    await pumpApp(tester, b, store: const {}, location: '/oauth-callback?googleAuthCode=g_code_unpaid');
    expect(find.byType(SetupPasswordScreen), findsOneWidget);

    await tester.enterText(find.byKey(const Key('auth.guidedPassword')), 'CreatorPass99');
    await tester.enterText(find.byKey(const Key('auth.guidedPasswordConfirm')), 'CreatorPass99');
    await tester.ensureVisible(find.byKey(const Key('setupPassword.submit')));
    await tester.tap(find.byKey(const Key('setupPassword.submit')));
    await settle(tester);

    // Must land on Onboarding BEFORE Paywall even though billing is unpaid
    expect(find.byType(OnboardingScreen), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('onboarding.continueProfile')));
    await tester.tap(find.byKey(const Key('onboarding.continueProfile')));
    await settle(tester);

    await tester.enterText(find.byKey(const Key('onboarding.projectName')), 'Launch Brand');
    await _fillMinimalBrandDna(tester);
    await tapVisible(tester, find.byKey(const Key('onboarding.finishProject')));
    await settle(tester);

    // Now that onboarding is done and plan is unpaid, routes cleanly to the 3-plan horizontal Paywall
    expect(find.byKey(const Key('lock.plansRow')), findsOneWidget);
    expect(find.byKey(const Key('lock.planCard.starter_500')), findsOneWidget);
    expect(find.byKey(const Key('lock.planCard.creator_1000')), findsOneWidget);
    expect(find.byKey(const Key('lock.planCard.pro_1500')), findsOneWidget);
    expect(find.byKey(const Key('lock.daysSlider')), findsNothing);
  });

  appTest('workspace180://oauth/callback?googleAuthCode returns /oauth-callback and exchanges once from /signup', (tester) async {
    late final FakeBackend b;
    b = seededBackend()
      ..on('POST', '/api/auth/google/exchange', (_) {
        b.validAccessToken = 'g_acc_deep';
        return FakeResponse.json({
          'token': 'g_acc_deep',
          'refreshToken': 'g_ref_deep',
          'needsPasswordSetup': true,
          'needsOnboarding': true,
        });
      })
      ..on('GET', '/api/auth/me', (_) {
        return FakeResponse.json({
          ...meJson(),
          'user': {
            'id': 'google_deep_1',
            'name': 'Deep Link Creator',
            'email': 'deeplink.google@trimqa.app',
            'role': 'user',
            'authProvider': 'google',
            'needsPasswordSetup': true,
            'needsOnboarding': true,
          },
          'needsPasswordSetup': true,
          'needsOnboarding': true,
        });
      });

    final h = await pumpApp(tester, b, store: const {});
    // User navigates from /login -> push(/signup) so both screens are mounted simultaneously
    await tester.tap(find.byKey(const Key('login.createAccount')));
    await settle(tester);
    expect(find.byType(SignupFlowScreen), findsOneWidget);

    final route = h.container.read(deepLinksProvider).routeFor(
      Uri.parse('workspace180://oauth/callback?googleAuthCode=g_once_123'),
    );
    expect(route, '/oauth-callback?googleAuthCode=g_once_123');

    h.router.go(route!);
    await settle(tester);

    expect(b.calls('POST', '/api/auth/google/exchange'), hasLength(1));
    expect(find.byType(SetupPasswordScreen), findsOneWidget);
    expect(find.textContaining('Welcome, Deep Link Creator'), findsOneWidget);
  });

  appTest('Concurrent exchangeGoogleAuthCode calls deduplicate to single HTTP request', (tester) async {
    late final FakeBackend b;
    b = seededBackend()
      ..on('POST', '/api/auth/google/exchange', (_) {
        b.validAccessToken = 'g_acc_dedup';
        return FakeResponse.json({
          'token': 'g_acc_dedup',
          'refreshToken': 'g_ref_dedup',
          'needsPasswordSetup': true,
          'needsOnboarding': true,
        });
      })
      ..on('GET', '/api/auth/me', (_) {
        return FakeResponse.json({
          ...meJson(),
          'user': {
            'id': 'google_dedup_1',
            'name': 'Dedup User',
            'email': 'dedup@trimqa.app',
            'role': 'user',
            'authProvider': 'google',
            'needsPasswordSetup': true,
            'needsOnboarding': true,
          },
          'needsPasswordSetup': true,
          'needsOnboarding': true,
        });
      });

    final h = await pumpApp(tester, b, store: const {});
    final notifier = h.container.read(sessionProvider.notifier);
    final f1 = notifier.exchangeGoogleAuthCode('same_code_xyz');
    final f2 = notifier.exchangeGoogleAuthCode('same_code_xyz');
    await settle(tester);
    await Future.wait([f1, f2]);
    await settle(tester);

    expect(b.calls('POST', '/api/auth/google/exchange'), hasLength(1));
    expect(find.byType(SetupPasswordScreen), findsOneWidget);
  });

  appTest('Native Google Sign-In defaults to Trimqa 935379430863 project and routes idToken login cleanly', (tester) async {
    expect(AppConfig.googleNativeSignIn, isTrue);
    expect(
      AppConfig.googleServerClientId,
      '935379430863-ptrgeiafr4qctvt82bakbi21c99op3pm.apps.googleusercontent.com',
    );

    final b = seededBackend();
    b.on('POST', '/api/auth/google', (_) {
      b.validAccessToken = 'g_nat_tok';
      return FakeResponse.json({
        'token': 'g_nat_tok',
        'refreshToken': 'g_nat_ref',
        'needsPasswordSetup': true,
        'needsOnboarding': true,
      });
    });
    b.on('GET', '/api/auth/me', (_) {
      return FakeResponse.json({
        ...meJson(),
        'user': {
          'id': 'google_native_1',
          'name': 'Native Creator',
          'email': 'native@trimqa.app',
          'role': 'user',
          'authProvider': 'google',
          'needsPasswordSetup': true,
          'needsOnboarding': true,
        },
        'needsPasswordSetup': true,
        'needsOnboarding': true,
      });
    });

    final h = await pumpApp(tester, b, store: const {});
    final loginFuture = h.container.read(sessionProvider.notifier).loginWithGoogle('native_google_id_token_abc');
    await settle(tester);
    await loginFuture;
    await settle(tester);

    expect(b.calls('POST', '/api/auth/google'), hasLength(1));
    expect(b.last('POST', '/api/auth/google')?.json['idToken'], 'native_google_id_token_abc');
    expect(find.byType(SetupPasswordScreen), findsOneWidget);
    expect(find.textContaining('Welcome, Native Creator'), findsOneWidget);
  });

  test('shouldFallbackFromNativeGoogleException falls back on Play Services [16]/config failures but respects genuine user cancel', () {
    expect(
      shouldFallbackFromNativeGoogleException(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
          description: '[16] Cannot find a matching credential.',
        ),
      ),
      isTrue,
    );
    expect(
      shouldFallbackFromNativeGoogleException(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
          description: 'Account reauth failed.',
        ),
      ),
      isTrue,
    );
    expect(
      shouldFallbackFromNativeGoogleException(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
          description: 'User canceled the sign-in flow',
        ),
      ),
      isFalse,
    );
    expect(
      shouldFallbackFromNativeGoogleException(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
        ),
      ),
      isFalse,
    );
    expect(
      shouldFallbackFromNativeGoogleException(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.clientConfigurationError,
          description: 'missing sha',
        ),
      ),
      isTrue,
    );
  });
}

Future<void> _fillMinimalBrandDna(WidgetTester tester) async {
  final industry = find.byKey(const Key('brand.industryDropdown'));
  await tester.ensureVisible(industry);
  await settle(tester);
  await tester.tap(industry);
  await settle(tester);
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
}
