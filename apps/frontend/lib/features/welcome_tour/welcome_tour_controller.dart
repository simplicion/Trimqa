import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/providers.dart';
import '../auth/auth_provider.dart';

/// Per-ProviderScope GlobalKeys anchoring real UI widgets for the first-time guided tour.
class TourAnchors {
  final GlobalKey connectPlatformsKey = GlobalKey(debugLabel: 'tour.connectPlatforms');
  final GlobalKey homeCalendarKey = GlobalKey(debugLabel: 'tour.homeCalendar');
  final GlobalKey engageNavKey = GlobalKey(debugLabel: 'tour.engageNav');
  final GlobalKey libraryNavKey = GlobalKey(debugLabel: 'tour.libraryNav');
  final GlobalKey studioNavKey = GlobalKey(debugLabel: 'tour.studioNav');
  final GlobalKey profileSettingsKey = GlobalKey(debugLabel: 'tour.profileSettings');

  /// Resolves global screen bounds for a keyed widget when mounted and laid out.
  static Rect? rectFor(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return null;
    final ro = ctx.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize || !ro.attached) return null;
    final offset = ro.localToGlobal(Offset.zero);
    final size = ro.size;
    if (size.width <= 0 || size.height <= 0) return null;
    return offset & size;
  }
}

final tourAnchorsProvider = Provider<TourAnchors>((_) => TourAnchors());

class WelcomeTourStep {
  const WelcomeTourStep({
    required this.id,
    required this.title,
    required this.description,
    required this.targetKey,
    this.fallbackKey,
  });

  final String id;
  final String title;
  final String description;
  final GlobalKey targetKey;
  final GlobalKey? fallbackKey;

  Rect? resolveTargetRect() =>
      TourAnchors.rectFor(targetKey) ??
      (fallbackKey != null ? TourAnchors.rectFor(fallbackKey!) : null);
}

List<WelcomeTourStep> buildWelcomeTourSteps(TourAnchors anchors) => [
      WelcomeTourStep(
        id: 'connect_platforms',
        title: 'Connect Social Platforms',
        description: 'From here, connect Instagram, YouTube, Facebook & LinkedIn to publish and track live analytics.',
        targetKey: anchors.connectPlatformsKey,
        fallbackKey: anchors.profileSettingsKey,
      ),
      WelcomeTourStep(
        id: 'content_calendar',
        title: 'AI Content Calendar',
        description: 'View scheduled drops, plan 7–30 day AI calendars & set Auto Post right from Home.',
        targetKey: anchors.homeCalendarKey,
        fallbackKey: anchors.profileSettingsKey,
      ),
      WelcomeTourStep(
        id: 'automations_engage',
        title: 'Automations & Leads',
        description: 'Set up Auto-DM rules, smart comment replies & capture hot leads automatically from here.',
        targetKey: anchors.engageNavKey,
      ),
      WelcomeTourStep(
        id: 'manage_library',
        title: 'Manage Files & Links',
        description: 'Upload videos & photos, paste any post URL to import carousels, or save scripts & notes here.',
        targetKey: anchors.libraryNavKey,
      ),
      WelcomeTourStep(
        id: 'video_studio',
        title: 'Create & Edit Videos',
        description: 'Shoot with the teleprompter, edit timeline clips, or render AI 2D animated videos here.',
        targetKey: anchors.studioNavKey,
      ),
      WelcomeTourStep(
        id: 'profile_engines',
        title: 'Projects, AI Engines & Plan',
        description: 'Tap here to switch brands, connect up to 9 free AI engines, invite friends, or manage billing.',
        targetKey: anchors.profileSettingsKey,
      ),
    ];

enum WelcomeTourPhase { hidden, celebration, guided }

class WelcomeTourState {
  const WelcomeTourState({
    this.phase = WelcomeTourPhase.hidden,
    this.stepIndex = 0,
    this.trialDaysRemaining = 3,
  });

  final WelcomeTourPhase phase;
  final int stepIndex;
  final int trialDaysRemaining;

  bool get isVisible => phase != WelcomeTourPhase.hidden;

  WelcomeTourState copyWith({
    WelcomeTourPhase? phase,
    int? stepIndex,
    int? trialDaysRemaining,
  }) =>
      WelcomeTourState(
        phase: phase ?? this.phase,
        stepIndex: stepIndex ?? this.stepIndex,
        trialDaysRemaining: trialDaysRemaining ?? this.trialDaysRemaining,
      );
}

class WelcomeTourController extends StateNotifier<WelcomeTourState> {
  WelcomeTourController(this._ref) : super(const WelcomeTourState());

  final Ref _ref;
  final Set<String> _evaluatedUsers = {};
  bool _checking = false;

  static String prefsKeyForUser(String userId) => 'trimqa_welcome_tour_seen_v1_$userId';

  /// Evaluates once per user session whether to launch the first-time 3-day trial celebration & tour.
  Future<void> maybeTriggerOnHomeEntry(
    Session? session, {
    bool hasPendingDeepLink = false,
  }) async {
    if (_checking || session == null) return;
    if (hasPendingDeepLink || session.needsOnboarding || session.needsPasswordSetup || !session.entitlement.hasSocial) {
      return;
    }

    final billing = session.entitlement.creatorBilling;
    if (billing == null || !billing.isTrial || billing.welcomeTourSeen) {
      return;
    }

    final userId = session.user.id.trim();
    if (userId.isEmpty || _evaluatedUsers.contains(userId)) return;

    _checking = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final alreadySeenLocal = prefs.getBool(prefsKeyForUser(userId)) == true;
      _evaluatedUsers.add(userId);
      if (alreadySeenLocal) {
        return;
      }
      if (mounted) {
        state = WelcomeTourState(
          phase: WelcomeTourPhase.celebration,
          stepIndex: 0,
          trialDaysRemaining: billing.trialDaysRemaining > 0 ? billing.trialDaysRemaining : 1,
        );
      }
    } finally {
      _checking = false;
    }
  }

  Future<void> claimAndStartTour() async {
    HapticFeedback.mediumImpact();
    state = state.copyWith(phase: WelcomeTourPhase.guided, stepIndex: 0);
    await _persistRemote('claimed');
  }

  Future<void> claimWithoutTour() async {
    HapticFeedback.selectionClick();
    await _finishAndPersist('skipped');
  }

  void nextStep() {
    HapticFeedback.selectionClick();
    if (state.stepIndex + 1 >= 6) {
      unawaited(completeTour());
      return;
    }
    state = state.copyWith(stepIndex: state.stepIndex + 1);
  }

  void prevStep() {
    if (state.stepIndex <= 0) return;
    HapticFeedback.selectionClick();
    state = state.copyWith(stepIndex: state.stepIndex - 1);
  }

  Future<void> skipTour() async {
    HapticFeedback.selectionClick();
    await _finishAndPersist('skipped');
  }

  Future<void> completeTour() async {
    HapticFeedback.mediumImpact();
    await _finishAndPersist('completed');
  }

  Future<void> _finishAndPersist(String action) async {
    final userId = _ref.read(sessionProvider).valueOrNull?.user.id.trim() ?? '';
    state = state.copyWith(phase: WelcomeTourPhase.hidden);
    if (userId.isNotEmpty) {
      _evaluatedUsers.add(userId);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(prefsKeyForUser(userId), true);
      } catch (_) {}
    }
    await _persistRemote(action);
  }

  Future<void> _persistRemote(String action) async {
    try {
      await _ref.read(socialApiProvider).markWelcomeTourSeen(action);
      if (action == 'completed' || action == 'skipped') {
        final current = _ref.read(sessionProvider).valueOrNull;
        final cb = current?.entitlement.creatorBilling;
        if (current != null && cb != null && !cb.welcomeTourSeen) {
          unawaited(_ref.read(sessionProvider.notifier).refreshEntitlement());
        }
      }
    } catch (_) {
      // Local SharedPreferences keeps the UX single-shot even when offline.
    }
  }
}

final welcomeTourProvider = StateNotifierProvider<WelcomeTourController, WelcomeTourState>(
  (ref) => WelcomeTourController(ref),
);
