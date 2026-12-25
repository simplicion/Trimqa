import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';

/// Bottom navigation: Home (active project), Calendar (AI calendars), Engage (Auto-DM & Automations), Library, Studio.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const _destinations = [
    (Icons.dashboard_rounded, 'Home'),
    (Icons.calendar_month_rounded, 'Calendar'),
    (Icons.bolt_rounded, 'Engage'),
    (Icons.perm_media_rounded, 'Library'),
    (Icons.videocam_rounded, 'Studio'),
  ];

  @override
  Widget build(BuildContext context) {
    final shell = widget.shell;

    int getBadgeCount(String label) {
      return 0;
    }

    Color getBadgeColor(String label) {
      return AppTheme.primary;
    }

    Widget buildNavIcon(IconData icon, Color color, int count, Color badgeColor) {
      final baseIcon = Icon(icon, color: color);
      if (count <= 0) return baseIcon;
      return Badge.count(
        count: count,
        backgroundColor: badgeColor,
        textColor: Colors.white,
        child: baseIcon,
      );
    }

    return Scaffold(
      body: shell,
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: AppTheme.surface,
          border: Border(top: BorderSide(color: AppTheme.border)),
        ),
        child: NavigationBar(
          selectedIndex: shell.currentIndex,
          backgroundColor: Colors.transparent,
          indicatorColor: AppTheme.primary.withValues(alpha: 0.25),
          onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
          destinations: [
            for (final (icon, label) in _destinations)
              NavigationDestination(
                icon: buildNavIcon(
                  icon,
                  AppTheme.textSecondary,
                  getBadgeCount(label),
                  getBadgeColor(label),
                ),
                selectedIcon: buildNavIcon(
                  icon,
                  AppTheme.primary,
                  getBadgeCount(label),
                  getBadgeColor(label),
                ),
                label: label,
              ),
          ],
        ),
      ),
    );
  }
}
