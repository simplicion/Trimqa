import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/offline/outbox.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_provider.dart';
import '../projects/project_provider.dart';
import '../video_agent/providers/video_agent_providers.dart';

/// Bottom navigation: Home (active project), Calendar (AI calendars), Engage (Auto-DM & Automations), Library, Studio.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const _destinations = [
    (Icons.dashboard_outlined, Icons.dashboard_rounded, 'Home'),
    (Icons.calendar_today_outlined, Icons.calendar_month_rounded, 'Calendar'),
    (Icons.bolt_outlined, Icons.bolt_rounded, 'Engage'),
    (Icons.folder_outlined, Icons.folder_rounded, 'Library'),
    (Icons.videocam_outlined, Icons.videocam_rounded, 'Studio'),
  ];

  @override
  Widget build(BuildContext context) {
    final shell = widget.shell;
    ref.watch(themeModeProvider);
    final isLight = Theme.of(context).brightness == Brightness.light;
    final barSurface = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF0C0C0E);
    final barBorder = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final inactiveColor = isLight ? const Color(0xFF71717A) : const Color(0xFF71717A);
    final selectedAccent = isLight ? AppTheme.primary : const Color(0xFFFAFAFA);
    final selectedPill = AppTheme.primary.withValues(alpha: isLight ? 0.12 : 0.22);
    final outbox = ref.watch(outboxProvider);
    final isOffline = !outbox.online || outbox.state == SyncState.offline;
    final pendingSync = outbox.pendingCount;

    return Scaffold(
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
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: barSurface,
          border: Border(top: BorderSide(color: barBorder, width: 0.8)),
        ),
        child: SafeArea(
          top: false,
          child: NavigationBarTheme(
            data: NavigationBarThemeData(
              height: 58,
              elevation: 0,
              backgroundColor: barSurface,
              surfaceTintColor: Colors.transparent,
              indicatorColor: selectedPill,
              indicatorShape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              overlayColor: WidgetStateProperty.all(Colors.transparent),
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              labelTextStyle: WidgetStateProperty.resolveWith((states) {
                final selected = states.contains(WidgetState.selected);
                return TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? selectedAccent : inactiveColor,
                  letterSpacing: 0.1,
                );
              }),
              iconTheme: WidgetStateProperty.resolveWith((states) {
                final selected = states.contains(WidgetState.selected);
                return IconThemeData(
                  size: 20,
                  color: selected ? (isLight ? AppTheme.primary : const Color(0xFF60A5FA)) : inactiveColor,
                );
              }),
            ),
            child: NavigationBar(
              selectedIndex: shell.currentIndex,
              backgroundColor: barSurface,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              animationDuration: Duration.zero,
              indicatorColor: selectedPill,
              onDestinationSelected: (i) =>
                  shell.goBranch(i, initialLocation: i == shell.currentIndex),
              destinations: [
                for (final (icon, activeIcon, label) in _destinations)
                  NavigationDestination(
                    icon: Icon(icon),
                    selectedIcon: Icon(activeIcon),
                    label: label,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
