import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_provider.dart';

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
    final outerBg = isLight ? const Color(0xFFF8FAFC) : const Color(0xFF09090B);
    final barSurface = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final barBorder = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final inactiveColor = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);
    final selectedBlue = isLight ? AppTheme.primary : const Color(0xFF60A5FA);
    final selectedPill = AppTheme.primary.withValues(alpha: isLight ? 0.12 : 0.16);

    return Scaffold(
      body: shell,
      bottomNavigationBar: ColoredBox(
        color: outerBg,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
            child: Container(
              decoration: BoxDecoration(
                color: barSurface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: barBorder),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(21),
                child: MediaQuery.removePadding(
                  context: context,
                  removeBottom: true,
                  child: NavigationBarTheme(
                    data: NavigationBarThemeData(
                      height: 62,
                      elevation: 0,
                      backgroundColor: barSurface,
                      surfaceTintColor: Colors.transparent,
                      indicatorColor: selectedPill,
                      indicatorShape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      overlayColor: WidgetStateProperty.all(Colors.transparent),
                      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                      labelTextStyle: WidgetStateProperty.resolveWith((states) {
                        final selected = states.contains(WidgetState.selected);
                        return TextStyle(
                          fontSize: 11,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected ? selectedBlue : inactiveColor,
                          letterSpacing: 0.1,
                        );
                      }),
                      iconTheme: WidgetStateProperty.resolveWith((states) {
                        final selected = states.contains(WidgetState.selected);
                        return IconThemeData(
                          size: 21,
                          color: selected ? selectedBlue : inactiveColor,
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
            ),
          ),
        ),
      ),
    );
  }
}
