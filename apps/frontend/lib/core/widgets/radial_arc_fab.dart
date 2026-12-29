import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../theme/app_theme.dart';

/// Descriptor for one circular button on a [RadialArcFab].
class RadialArcFabItem {
  const RadialArcFabItem({
    required this.key,
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onTap,
    this.label,
    this.iconColor = Colors.white,
    this.badgeCount = 0,
    this.muted = false,
  });

  final Key key;
  final IconData icon;
  final Color color;
  final Color iconColor;
  final String tooltip;
  final String? label;
  final int badgeCount;
  final bool muted;
  final VoidCallback onTap;
}

/// Shared curved-arc expandable floating action button matching the Dashboard radial menu.
/// Hugs tightly around the main `+` button (`×` when open), fans out with a staggered
/// spring pop, and auto-collapses whenever navigating away, switching tabs, or backgrounding.
class RadialArcFab extends StatefulWidget {
  const RadialArcFab({
    super.key,
    required this.items,
    this.mainButtonKey,
    this.heroTag = 'radial.arc.fab',
    this.open,
    this.onToggle,
    this.onClose,
    this.closedIcon = Icons.add_rounded,
    this.closedTooltip = 'Add',
    this.openTooltip = 'Close',
    this.mainBackgroundColor,
    this.mainForegroundColor = Colors.white,
    this.badgeCount = 0,
    this.showLabels = false,
  });

  final List<RadialArcFabItem> items;
  final Key? mainButtonKey;
  final String heroTag;
  final bool? open;
  final VoidCallback? onToggle;
  final VoidCallback? onClose;
  final IconData closedIcon;
  final String closedTooltip;
  final String openTooltip;
  final Color? mainBackgroundColor;
  final Color mainForegroundColor;
  final int badgeCount;
  final bool showLabels;

  @override
  State<RadialArcFab> createState() => _RadialArcFabState();
}

class _RadialArcFabState extends State<RadialArcFab>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  bool _internalOpen = false;
  late final AnimationController _ctl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: (widget.open ?? false) ? 1.0 : 0.0,
  );

  GoRouterDelegate? _routerDelegate;
  String? _lastRouteUri;

  bool get _isOpen => widget.open ?? _internalOpen;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.maybeOf(context);
    final nextDelegate = router?.routerDelegate;
    if (!identical(_routerDelegate, nextDelegate)) {
      _routerDelegate?.removeListener(_handleRouterChanged);
      _routerDelegate = nextDelegate;
      _routerDelegate?.addListener(_handleRouterChanged);
      _lastRouteUri = _routerDelegate?.currentConfiguration.uri.toString();
    }

    // Switching tabs in StatefulNavigationShell sets TickerMode(enabled: false) on inactive branches.
    final tickerActive = TickerMode.valuesOf(context).enabled;
    final routeIsCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    if (_isOpen && (!tickerActive || !routeIsCurrent)) {
      _scheduleAutoCollapse();
    }
  }

  void _handleRouterChanged() {
    if (!mounted) return;
    final nextUri = _routerDelegate?.currentConfiguration.uri.toString();
    if (_lastRouteUri != null && nextUri != _lastRouteUri) {
      _lastRouteUri = nextUri;
      if (_isOpen) {
        _scheduleAutoCollapse();
      }
    } else {
      _lastRouteUri = nextUri;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isOpen &&
        (state == AppLifecycleState.inactive ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden)) {
      _scheduleAutoCollapse();
    }
  }

  void _scheduleAutoCollapse() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isOpen) return;
      _collapse();
    });
  }

  void _collapse() {
    if (widget.open != null) {
      if (widget.onClose != null) {
        widget.onClose!();
      } else {
        widget.onToggle?.call();
      }
    } else if (_internalOpen) {
      setState(() => _internalOpen = false);
      _ctl.reverse();
      widget.onClose?.call();
    }
  }

  @override
  void didUpdateWidget(covariant RadialArcFab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open != null && widget.open != oldWidget.open) {
      if (widget.open!) {
        _ctl.forward();
      } else {
        _ctl.reverse();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _routerDelegate?.removeListener(_handleRouterChanged);
    _ctl.dispose();
    super.dispose();
  }

  void _toggle() {
    if (widget.onToggle != null) {
      widget.onToggle!();
      return;
    }
    setState(() {
      _internalOpen = !_internalOpen;
      if (_internalOpen) {
        _ctl.forward();
      } else {
        _ctl.reverse();
      }
    });
  }

  void _runAndClose(VoidCallback fn) {
    if (_isOpen) {
      _collapse();
    }
    fn();
  }

  List<Offset> _computeOffsets(int count) {
    if (count <= 0) return const [];
    if (count == 1) return const [Offset(0, -70)];
    if (count == 2) {
      return const [Offset(-4, -72), Offset(-72, -4)];
    }
    if (count == 3) {
      return const [Offset(0, -76), Offset(-54, -54), Offset(-76, 0)];
    }
    // 4 circular icons hugging the `+` FAB along a compact 98° radial arc.
    final radius = widget.showLabels ? 114.0 : 82.0;
    final startDeg = widget.showLabels ? 92.0 : 95.0;
    final endDeg = widget.showLabels ? -2.0 : -3.0;
    return List.generate(count, (i) {
      final frac = count == 1 ? 0.5 : i / (count - 1);
      final rad = (startDeg + (endDeg - startDeg) * frac) * (math.pi / 180.0);
      return Offset(-radius * math.cos(rad), -radius * math.sin(rad));
    });
  }

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final labelBg = isLight ? const Color(0xF2FFFFFF) : const Color(0xEB18181B);
    final labelBorder = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final labelText = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);

    final offsets = _computeOffsets(widget.items.length);
    final maxReach = widget.items.length >= 4
        ? (widget.showLabels ? 176.0 : 138.0)
        : 128.0;

    return AnimatedBuilder(
      animation: _ctl,
      builder: (_, _) {
        final expandedBox = _isOpen || _ctl.value > 0.01;
        final boxSize = expandedBox ? maxReach : 56.0;
        final count = widget.items.length;

        return SizedBox(
          width: boxSize,
          height: boxSize,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomRight,
            children: [
              if (expandedBox)
                for (int i = 0; i < count; i++)
                  Builder(
                    builder: (_) {
                      final start = (count <= 1 ? 0.0 : (i / count) * 0.24).clamp(0.0, 0.35);
                      final itemCurve = CurvedAnimation(
                        parent: _ctl,
                        curve: Interval(start, 1.0, curve: Curves.easeOutBack),
                        reverseCurve: Curves.easeInCubic,
                      );
                      final t = itemCurve.value.clamp(0.0, 1.15);
                      final opacity = itemCurve.value.clamp(0.0, 1.0);
                      return Positioned(
                        right: (widget.showLabels ? 2 : 6) + (-offsets[i].dx) * t,
                        bottom: 6 + (-offsets[i].dy) * t,
                        child: IgnorePointer(
                          ignoring: !_isOpen,
                          child: Opacity(
                            opacity: opacity,
                            child: Transform.scale(
                              scale: 0.45 + 0.55 * opacity,
                              child: _RadialBubble(
                                item: widget.items[i],
                                showLabel: widget.showLabels,
                                labelBg: labelBg,
                                labelBorder: labelBorder,
                                labelText: labelText,
                                onTap: () => _runAndClose(widget.items[i].onTap),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              Stack(
                clipBehavior: Clip.none,
                children: [
                  FloatingActionButton(
                    key: widget.mainButtonKey,
                    heroTag: widget.heroTag,
                    backgroundColor: widget.mainBackgroundColor ?? AppTheme.primary,
                    foregroundColor: widget.mainForegroundColor,
                    tooltip: _isOpen ? widget.openTooltip : widget.closedTooltip,
                    onPressed: _toggle,
                    child: AnimatedRotation(
                      turns: _isOpen ? 0.125 : 0.0,
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        _isOpen && widget.closedIcon != Icons.add_rounded
                            ? Icons.close_rounded
                            : widget.closedIcon,
                      ),
                    ),
                  ),
                  if (!_isOpen && widget.badgeCount > 0)
                    Positioned(
                      right: 0,
                      top: 0,
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: AppTheme.success,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RadialBubble extends StatelessWidget {
  const _RadialBubble({
    required this.item,
    required this.showLabel,
    required this.labelBg,
    required this.labelBorder,
    required this.labelText,
    required this.onTap,
  });

  final RadialArcFabItem item;
  final bool showLabel;
  final Color labelBg;
  final Color labelBorder;
  final Color labelText;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bubbleSize = showLabel ? 42.0 : 42.0;
    final bubble = Stack(
      clipBehavior: Clip.none,
      children: [
        Tooltip(
          message: item.tooltip,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: item.color.withValues(alpha: item.muted ? 0.18 : 0.42),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Material(
              color: item.color,
              elevation: 0,
              shape: CircleBorder(
                side: BorderSide(
                  color: Colors.white.withValues(alpha: item.muted ? 0.14 : 0.28),
                  width: 1.1,
                ),
              ),
              child: InkWell(
                key: item.key,
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: SizedBox(
                  width: bubbleSize,
                  height: bubbleSize,
                  child: Icon(item.icon, color: item.iconColor, size: 20),
                ),
              ),
            ),
          ),
        ),
        if (item.badgeCount > 0)
          Positioned(
            right: -2,
            top: -2,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
              decoration: BoxDecoration(
                color: AppTheme.error,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                item.badgeCount > 99 ? '99+' : '${item.badgeCount}',
                style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w800),
              ),
            ),
          ),
      ],
    );

    if (!showLabel || item.label == null || item.label!.isEmpty) {
      return bubble;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        bubble,
        const SizedBox(height: 3),
        GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
            decoration: BoxDecoration(
              color: labelBg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: labelBorder),
            ),
            child: Text(
              item.label!,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                color: item.muted ? AppTheme.textSecondary : labelText,
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
