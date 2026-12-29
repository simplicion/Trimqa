import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/offline/outbox.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_provider.dart';
import '../projects/new_project_sheets.dart';
import '../projects/project_provider.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../welcome_tour/cloud_callout_tour_overlay.dart';
import '../welcome_tour/confetti_celebration_modal.dart';
import '../welcome_tour/welcome_tour_controller.dart';

/// Bottom navigation: Home (with unified Content Calendar), Engage (Auto-DM & Automations), Library, Studio.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const _destinations = [
    (Icons.home_outlined, Icons.home_rounded, 'Home'),
    (Icons.bolt_outlined, Icons.bolt_rounded, 'Engage'),
    (Icons.folder_outlined, Icons.folder_rounded, 'Library'),
    (Icons.smart_display_outlined, Icons.smart_display_rounded, 'Studio'),
  ];

  @override
  Widget build(BuildContext context) {
    final shell = widget.shell;
    ref.watch(themeModeProvider);
    final isLight = Theme.of(context).brightness == Brightness.light;
    final barSurface = isLight
        ? const Color(0xFFFFFFFF).withValues(alpha: 0.88)
        : const Color(0xFF14151B).withValues(alpha: 0.82);
    final barBorder = isLight
        ? const Color(0xFFE4E4E7)
        : Colors.white.withValues(alpha: 0.10);
    final inactiveColor = isLight
        ? const Color(0xFF52525B)
        : Colors.white.withValues(alpha: 0.85);
    final selectedIconColor = isLight ? AppTheme.primary : Colors.white;
    final selectedPill = isLight
        ? AppTheme.primary.withValues(alpha: 0.13)
        : const Color(0xFF282A34);
    final outbox = ref.watch(outboxProvider);
    final tour = ref.watch(welcomeTourProvider);
    final anchors = ref.watch(tourAnchorsProvider);
    final isOffline = !outbox.online || outbox.state == SyncState.offline;
    final pendingSync = outbox.pendingCount;
    final allProjects = ref.watch(allProjectsProvider);
    final activeState = ref.watch(activeProjectProvider);
    final projectsList = allProjects.valueOrNull;
    final incompleteProject = (!allProjects.isLoading && projectsList != null)
        ? projectsList.where((p) => p.needsSetupCompletion).firstOrNull
        : null;
    final guardTarget = incompleteProject ??
        ((!activeState.isLoading && (activeState.valueOrNull?.needsSetupCompletion ?? false))
            ? activeState.valueOrNull
            : null);
    if (guardTarget != null && !tour.isVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final isTourShowing = ref.read(welcomeTourProvider).isVisible;
        if (isTourShowing) return;
        if (incompleteProject != null &&
            ref.read(activeProjectIdProvider) != incompleteProject.id) {
          ref.read(activeProjectIdProvider.notifier).select(incompleteProject.id);
        }
        unawaited(
          ProjectSetupCompletionSheet.ensureShownIfNeeded(
            context,
            ref,
            guardTarget,
            tourActive: isTourShowing,
          ),
        );
      });
    }

    GlobalKey? keyForNavIndex(int idx) => !tour.isVisible
        ? null
        : switch (idx) {
            1 => anchors.engageNavKey,
            2 => anchors.libraryNavKey,
            3 => anchors.studioNavKey,
            _ => null,
          };

    return Stack(
      children: [
        Scaffold(
      extendBody: true,
      body: Column(
        children: [
          if (isOffline)
            Material(
              color: isLight ? const Color(0xFFFEF3C7) : const Color(0xFF271F0A),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Row(
                    children: [
                      Icon(
                        Icons.wifi_off_rounded,
                        size: 15,
                        color: isLight ? const Color(0xFFB45309) : AppTheme.warning,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          pendingSync > 0
                              ? 'Offline mode · $pendingSync pending sync'
                              : 'Offline mode · Saved Library & Teleprompter ready',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: isLight ? const Color(0xFF92400E) : AppTheme.warning,
                          ),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () async {
                          final ok = await ref.read(outboxProvider).checkConnectivity();
                          if (ok) {
                            ref.invalidate(allProjectsProvider);
                            ref.invalidate(activeProjectProvider);
                            ref.invalidate(videoAgentAccountsProvider);
                            ref.invalidate(videoRenderJobsProvider);
                          }
                        },
                        child: Text(
                          'Retry',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: isLight ? const Color(0xFFB45309) : AppTheme.warning,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(child: shell),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: _FloatingSlidingNavBar(
          currentIndex: shell.currentIndex,
          destinations: _destinations,
          tourKeys: [
            for (var i = 0; i < _destinations.length; i++)
              shell.currentIndex == 0 ? keyForNavIndex(i) : null,
          ],
          barSurface: barSurface,
          barBorder: barBorder,
          selectedPill: selectedPill,
          selectedIconColor: selectedIconColor,
          inactiveColor: inactiveColor,
          isLight: isLight,
          onSelect: (i) =>
              shell.goBranch(i, initialLocation: i == shell.currentIndex),
        ),
      ),
        ),
        if (tour.phase == WelcomeTourPhase.celebration && shell.currentIndex == 0)
          Positioned.fill(
            child: ConfettiCelebrationModal(
              trialDaysRemaining: tour.trialDaysRemaining,
              onClaimAndTour: () => ref.read(welcomeTourProvider.notifier).claimAndStartTour(),
              onClaimOnly: () => ref.read(welcomeTourProvider.notifier).claimWithoutTour(),
            ),
          ),
        if (tour.phase == WelcomeTourPhase.guided && shell.currentIndex == 0)
          Positioned.fill(
            child: CloudCalloutTourOverlay(
              stepIndex: tour.stepIndex,
              steps: buildWelcomeTourSteps(anchors),
              onNext: () => ref.read(welcomeTourProvider.notifier).nextStep(),
              onPrev: () => ref.read(welcomeTourProvider.notifier).prevStep(),
              onSkip: () => ref.read(welcomeTourProvider.notifier).skipTour(),
            ),
          ),
      ],
    );
  }
}

class _FloatingSlidingNavBar extends StatelessWidget {
  const _FloatingSlidingNavBar({
    required this.currentIndex,
    required this.destinations,
    required this.tourKeys,
    required this.barSurface,
    required this.barBorder,
    required this.selectedPill,
    required this.selectedIconColor,
    required this.inactiveColor,
    required this.isLight,
    required this.onSelect,
  });

  final int currentIndex;
  final List<(IconData, IconData, String)> destinations;
  final List<GlobalKey?> tourKeys;
  final Color barSurface;
  final Color barBorder;
  final Color selectedPill;
  final Color selectedIconColor;
  final Color inactiveColor;
  final bool isLight;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final safeIndex = currentIndex.clamp(0, destinations.length - 1);
    final pillBorderColor = isLight
        ? AppTheme.primary.withValues(alpha: 0.18)
        : Colors.white.withValues(alpha: 0.10);

    return Container(
      key: const Key('appShell.floatingNavBar'),
      height: 54,
      margin: const EdgeInsets.fromLTRB(20, 4, 20, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: barBorder, width: 0.9),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isLight ? 0.10 : 0.42),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Material(
            key: const Key('appShell.floatingNavBarSurface'),
            color: barSurface,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final count = destinations.length;
                  final slotWidth = constraints.maxWidth / count;
                  return Stack(
                    children: [
                      AnimatedPositioned(
                        key: const Key('appShell.navActivePill'),
                        duration: const Duration(milliseconds: 280),
                        curve: Curves.easeOutCubic,
                        left: safeIndex * slotWidth,
                        top: 0,
                        bottom: 0,
                        width: slotWidth,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: selectedPill,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: pillBorderColor, width: 0.75),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          for (var i = 0; i < count; i++)
                            () {
                              final (icon, activeIcon, label) = destinations[i];
                              final tourKey = i < tourKeys.length ? tourKeys[i] : null;
                              final isSelected = safeIndex == i;
                              Widget iconChild = AnimatedScale(
                                scale: isSelected ? 1.12 : 1.0,
                                duration: const Duration(milliseconds: 240),
                                curve: Curves.easeOutBack,
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 180),
                                  switchInCurve: Curves.easeOut,
                                  switchOutCurve: Curves.easeIn,
                                  transitionBuilder: (child, anim) => ScaleTransition(
                                    scale: Tween<double>(begin: 0.85, end: 1.0).animate(anim),
                                    child: FadeTransition(opacity: anim, child: child),
                                  ),
                                  child: Icon(
                                    isSelected ? activeIcon : icon,
                                    key: ValueKey('${label}_$isSelected'),
                                    size: isSelected ? 25 : 23,
                                    color: isSelected ? selectedIconColor : inactiveColor,
                                  ),
                                ),
                              );
                              if (tourKey != null) {
                                iconChild = KeyedSubtree(key: tourKey, child: iconChild);
                              }
                              return Expanded(
                                child: Tooltip(
                                  message: label,
                                  child: Semantics(
                                    selected: isSelected,
                                    button: true,
                                    label: label,
                                    child: Material(
                                      type: MaterialType.transparency,
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(999),
                                        splashColor: AppTheme.primary.withValues(alpha: 0.10),
                                        highlightColor: Colors.transparent,
                                        onTap: () {
                                          HapticFeedback.selectionClick();
                                          onSelect(i);
                                        },
                                        child: Center(child: iconChild),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }(),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
