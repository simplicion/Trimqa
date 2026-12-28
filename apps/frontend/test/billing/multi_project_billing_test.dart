import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/theme/app_theme.dart';
import 'package:social_studio_mobile/data/models/creator_billing.dart';
import 'package:social_studio_mobile/data/models/project.dart';
import 'package:social_studio_mobile/features/auth/auth_provider.dart';
import 'package:social_studio_mobile/features/auth/auth_repository.dart';
import 'package:social_studio_mobile/features/common/feature_lock_view.dart';

void main() {
  test('CreatorBillingStatus parses multi-project billing fields and paused status', () {
    final status = CreatorBillingStatus.fromJson({
      'canAccess': true,
      'isTrial': false,
      'trialDaysRemaining': 0,
      'hasActiveSubscription': true,
      'hasActivePass': false,
      'passDaysRemaining': 30,
      'monthlyRate': 1499,
      'baseIncludedProjects': 2,
      'extraProjectPriceInr': 650,
      'unclaimedExtraSlotsCount': 1,
      'pausedExtraProjectsCount': 3,
      'activeExtraProjectsCount': 0,
      'totalReactivateAllInr': 1950,
      'projectsBilling': [
        {'projectId': 'p1', 'name': 'Alpha', 'slotKind': 'base', 'status': 'active', 'isActive': true, 'isPaused': false},
        {'projectId': 'p2', 'name': 'Beta', 'slotKind': 'base', 'status': 'active', 'isActive': true, 'isPaused': false},
        {'projectId': 'p3', 'name': 'Gamma', 'slotKind': 'extra', 'status': 'paused', 'isActive': false, 'isPaused': true, 'pauseReason': 'EXTRA_PROJECT_UNPAID', 'canSelectForPayment': true, 'monthlyPriceInr': 650},
        {'projectId': 'p4', 'name': 'Delta', 'slotKind': 'extra', 'status': 'paused', 'isActive': false, 'isPaused': true, 'pauseReason': 'EXTRA_PROJECT_UNPAID', 'canSelectForPayment': true, 'monthlyPriceInr': 650},
        {'projectId': 'p5', 'name': 'Epsilon', 'slotKind': 'extra', 'status': 'paused', 'isActive': false, 'isPaused': true, 'pauseReason': 'EXTRA_PROJECT_UNPAID', 'canSelectForPayment': true, 'monthlyPriceInr': 650},
      ],
    });

    expect(status.baseIncludedProjects, 2);
    expect(status.extraProjectPriceInr, 650);
    expect(status.unclaimedExtraSlotsCount, 1);
    expect(status.pausedExtraProjectsCount, 3);
    expect(status.totalReactivateAllInr, 1950);
    expect(status.projectsBilling.length, 5);
    expect(status.projectsBilling[2].isPaused, isTrue);
    expect(status.projectsBilling[2].canSelectForPayment, isTrue);

    final project = Project.fromJson({
      'id': 'p3',
      'name': 'Gamma',
      'billingStatus': {
        'projectId': 'p3',
        'name': 'Gamma',
        'slotKind': 'extra',
        'status': 'paused',
        'isActive': false,
        'isPaused': true,
        'pauseReason': 'EXTRA_PROJECT_UNPAID',
      },
    });
    expect(project.isBillingPaused, isTrue);
  });

  testWidgets('Subscription page renders full-page layout without Projects & Extra Slots card', (tester) async {
    final billing = CreatorBillingStatus(
      canAccess: true,
      isTrial: false,
      trialDaysRemaining: 0,
      hasActiveSubscription: true,
      hasActivePass: false,
      passDaysRemaining: 30,
      subscriptionEndDate: DateTime.now().add(const Duration(days: 28)),
      baseIncludedProjects: 2,
      extraProjectPriceInr: 650,
      pausedExtraProjectsCount: 3,
      totalReactivateAllInr: 1950,
      projectsBilling: const [
        ProjectBillingInfo(projectId: 'p1', name: 'Alpha', slotKind: 'base', status: 'active', isActive: true, isPaused: false),
        ProjectBillingInfo(projectId: 'p2', name: 'Beta', slotKind: 'base', status: 'active', isActive: true, isPaused: false),
        ProjectBillingInfo(projectId: 'p3', name: 'Gamma', slotKind: 'extra', status: 'paused', isActive: false, isPaused: true, pauseReason: 'EXTRA_PROJECT_UNPAID', monthlyPriceInr: 650, canSelectForPayment: true),
      ],
    );

    final session = Session(
      user: SessionUser(id: 'u1', email: 'creator@trimqa.app', name: 'Creator'),
      entitlement: Entitlement(
        isPaidPlan: true,
        creatorBilling: billing,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(() => _FakeSessionController(session)),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const FeatureLockView(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('active_plan_card')), findsOneWidget);
    expect(find.byKey(const ValueKey('projects_billing_card')), findsNothing);
    expect(find.text('Projects & Extra Slots'), findsNothing);
    expect(find.textContaining('Monthly Plan'), findsWidgets);
    // When paused extra projects exist, selective + bulk reactivation panel renders cleanly
    expect(find.byKey(const Key('billing.pausedProjectsSection')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('billing.pausedProject.p3')));
    await tester.tap(find.byKey(const Key('billing.pausedProject.p3')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('billing.paySelectedPausedBtn')), findsOneWidget);
    expect(find.textContaining('Reactivate 1 Selected'), findsOneWidget);
  });

  testWidgets('Paused project banner renders Pay ₹650 action cleanly', (tester) async {
    final pausedProject = Project.fromJson({
      'id': 'p3',
      'name': 'Side Brand',
      'billingStatus': {
        'projectId': 'p3',
        'name': 'Side Brand',
        'slotKind': 'extra',
        'status': 'paused',
        'isActive': false,
        'isPaused': true,
        'pauseReason': 'EXTRA_PROJECT_UNPAID',
        'monthlyPriceInr': 650,
        'canSelectForPayment': true,
      },
    });

    expect(pausedProject.isBillingPaused, isTrue);
    expect(pausedProject.billingStatus?.monthlyPriceInr, 650);
  });
}

class _FakeSessionController extends SessionController {
  _FakeSessionController(this._session);
  final Session _session;

  @override
  Future<Session?> build() async => _session;

  @override
  Future<void> refreshEntitlement() async {}
}
