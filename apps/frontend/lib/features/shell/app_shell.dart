import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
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
        child: Center(
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 268),
            child: Container(
              key: const Key('appShell.floatingNavBar'),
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
                  child: NavigationBarTheme(
                    data: NavigationBarThemeData(
                      height: 52,
                      elevation: 0,
                      backgroundColor: barSurface,
                      surfaceTintColor: Colors.transparent,
                      indicatorColor: selectedPill,
                      indicatorShape: const StadiumBorder(),
                      overlayColor: WidgetStateProperty.all(Colors.transparent),
                      labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
                      iconTheme: WidgetStateProperty.resolveWith((states) {
                        final selected = states.contains(WidgetState.selected);
                        return IconThemeData(
                          size: selected ? 26 : 24,
                          color: selected ? selectedIconColor : inactiveColor,
                        );
                      }),
                    ),
                    child: NavigationBar(
                      selectedIndex: shell.currentIndex,
                      backgroundColor: barSurface,
                      surfaceTintColor: Colors.transparent,
                      elevation: 0,
                      animationDuration: const Duration(milliseconds: 220),
                      labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
                      indicatorColor: selectedPill,
                      onDestinationSelected: (i) =>
                          shell.goBranch(i, initialLocation: i == shell.currentIndex),
                      destinations: [
                        for (var i = 0; i < _destinations.length; i++)
                          () {
                            final (icon, activeIcon, label) = _destinations[i];
                            final tourKey = shell.currentIndex == 0 ? keyForNavIndex(i) : null;
                            final isSelected = shell.currentIndex == i;
                            return NavigationDestination(
                              tooltip: label,
                              icon: !isSelected && tourKey != null
                                  ? KeyedSubtree(key: tourKey, child: Icon(icon))
                                  : Icon(icon),
                              selectedIcon: isSelected && tourKey != null
                                  ? KeyedSubtree(key: tourKey, child: Icon(activeIcon))
                                  : Icon(activeIcon),
                              label: label,
                            );
                          }(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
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
