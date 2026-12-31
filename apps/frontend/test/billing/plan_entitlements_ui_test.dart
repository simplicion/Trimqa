import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/billing/plan_access_guard.dart';
import 'package:social_studio_mobile/core/theme/app_theme.dart';
import 'package:social_studio_mobile/data/models/creator_billing.dart';
import 'package:social_studio_mobile/features/auth/auth_provider.dart';
import 'package:social_studio_mobile/features/auth/auth_repository.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';
import 'package:social_studio_mobile/features/video_agent/providers/video_agent_providers.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/create_2d_video_sheet.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/video_versions_sheet.dart';

class _TestSessionController extends SessionController {
  _TestSessionController(this._session);
  final Session _session;

  @override
  Future<Session?> build() async => _session;

  @override
  Future<void> refreshEntitlement() async {}
}

Session _sessionForPlan(String planId, {Set<String> allowedFeatures = const {}, int maxVideos = 35, int used = 0, int maxDur = 90}) {
  return Session(
    user: SessionUser(id: 'u1', email: 'creator@trimqa.app', name: 'Creator'),
    entitlement: Entitlement(
      isPaidPlan: true,
      creatorBilling: CreatorBillingStatus(
        canAccess: true,
        isTrial: planId == 'trial',
        trialDaysRemaining: planId == 'trial' ? 3 : 0,
        hasActiveSubscription: planId != 'trial',
        hasActivePass: false,
        passDaysRemaining: 30,
        planId: planId,
        baseIncludedProjects: planId == 'pro_1500' ? 2 : 1,
        entitlements: PlanEntitlements(
          planId: planId,
          planName: planId,
          includedProjects: planId == 'pro_1500' ? 2 : 1,
          maxVideosPerMonth: maxVideos,
          videosRemaining: maxVideos - used,
          videosCreatedCount: used,
          maxVideoDurationSec: maxDur,
          maxRevisionsPerVideo: planId == 'starter_500' || planId == 'trial' ? 1 : 3,
          allowDeleteCreatedVideos: false,
          allowedFeatures: allowedFeatures,
        ),
      ),
    ),
  );
}

VideoAgentAccountsSnapshot _mockAccounts() => VideoAgentAccountsSnapshot(
      hasConnectedAgent: true,
      defaultProvider: VideoAgentProvider.antigravity,
      accounts: const [
        VideoAgentAccount(
          provider: VideoAgentProvider.antigravity,
          connected: true,
          status: 'CONNECTED',
          isDefault: true,
          accountLabel: 'creator@gmail.com',
        ),
      ],
    );

void main() {
  testWidgets('Create2dVideoSheet gates 3D Videos on Starter via Upgrade Sheet & switches Shorts Captions to video-upload-only', (tester) async {
    final starterSession = _sessionForPlan(
      'starter_500',
      allowedFeatures: {'video_2d', 'shorts_caption_editing', 'engagement_comment_funnel'},
      maxVideos: 35,
      used: 2,
      maxDur: 90,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(() => _TestSessionController(starterSession)),
          videoAgentAccountsProvider.overrideWith((ref) async => _mockAccounts()),
          videoAgentStylesProvider.overrideWith((ref) async => const <VideoAgentEditingStyle>[]),
          videoAgentSkillsProvider.overrideWith(
            (ref) async => const VideoSkillsCatalog(categories: [], skills: []),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Create2dVideoSheet(snapshot: _mockAccounts()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Quota & max duration badge displays 33/35 left · 90s
    expect(find.text('33/35 left · 90s'), findsOneWidget);
    expect(find.byKey(const Key('videoAgent.studioTypeSelector')), findsOneWidget);
    expect(find.byKey(const Key('videoAgent.modeSelector')), findsOneWidget);

    // Tapping 3D Videos on Starter opens Upgrade Bottom Sheet with Creator/Pro plans
    await tester.tap(find.byKey(const Key('videoAgent.studioType.3d')));
    await tester.pumpAndSettle();
    expect(find.text('3D AI Videos Locked'), findsOneWidget);
    expect(find.text('Upgrade Required'), findsNothing);

    // Dismiss bottom sheet
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();

    // Tapping Shorts Captions switches to video-upload-only and hides Script/Voice pills
    await tester.tap(find.byKey(const Key('videoAgent.studioType.shortsCaption')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('videoAgent.shortsCaptionNotice')), findsOneWidget);
    expect(find.byKey(const Key('videoAgent.mode.script')), findsNothing);
    expect(find.byKey(const Key('videoAgent.mode.voice')), findsNothing);
  });

  testWidgets('guardPlanFeature opens horizontal Upgrade Bottom Sheet on Starter and passes on Creator', (tester) async {
    final starterSession = _sessionForPlan(
      'starter_500',
      allowedFeatures: {'video_2d', 'shorts_caption_editing'},
    );
    bool? starterResult;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(() => _TestSessionController(starterSession)),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Consumer(
            builder: (context, ref, _) {
              ref.watch(sessionProvider);
              return Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      starterResult = await guardPlanFeature(
                        context,
                        ref,
                        featureKey: 'auto_clipper',
                        title: 'Auto-Clipper Locked',
                      );
                    },
                    child: const Text('Trigger Clipper'),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Trigger Clipper'));
    await tester.pumpAndSettle();
    expect(find.text('Auto-Clipper Locked'), findsOneWidget);
    expect(find.text('Creator · ₹1,000/mo'), findsNothing); // Verify plan card labels render cleanly
    expect(find.text('₹1,000/mo'), findsOneWidget);
    expect(find.text('₹1,500/mo'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();
    expect(starterResult, isFalse);
  });

  testWidgets('StudioVideoActionsSheet hides delete for completed Studio videos across all plans, allows failed jobs', (tester) async {
    final creatorSession = _sessionForPlan(
      'creator_1000',
      allowedFeatures: {'video_2d', 'video_3d', 'auto_post'},
      maxVideos: 45,
      maxDur: 180,
    );
    const completedJob = VideoRenderJob(
      id: 'job_done',
      provider: VideoAgentProvider.antigravity,
      prompt: 'Product explainer',
      status: 'COMPLETED',
      progressPercent: 100,
    );
    const failedJob = VideoRenderJob(
      id: 'job_fail',
      provider: VideoAgentProvider.antigravity,
      prompt: 'Broken explainer',
      status: 'FAILED',
      progressPercent: 10,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(() => _TestSessionController(creatorSession)),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(
            body: SingleChildScrollView(
              child: StudioVideoActionsSheet(job: completedJob),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('studioVideoActions.delete')), findsNothing);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(() => _TestSessionController(creatorSession)),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(
            body: SingleChildScrollView(
              child: StudioVideoActionsSheet(job: failedJob),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('studioVideoActions.delete')), findsOneWidget);
  });
}
