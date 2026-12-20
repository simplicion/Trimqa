import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Unified AI mark used consistently across 180 Manager AI, Inbox Auto-DM/AI,
/// AI Director, and all AI actions in the app. Distinct from [BrandLogoIcon],
/// which is reserved exclusively for the 180 app logo, launcher icon, and notifications.
class AiBrandIcon extends StatelessWidget {
  const AiBrandIcon({
    super.key,
    this.size = 24,
    this.withBadge = true,
    this.borderRadius = 8,
    this.color,
    this.backgroundColor,
    this.borderColor,
  });

  final double size;
  final bool withBadge;
  final double borderRadius;
  final Color? color;
  final Color? backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? AppTheme.primary;
    if (!withBadge) {
      return Icon(Icons.auto_awesome_rounded, size: size, color: fg);
    }

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: backgroundColor ?? fg.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: borderColor ?? fg.withValues(alpha: 0.34),
          width: 1,
        ),
      ),
      child: Icon(
        Icons.auto_awesome_rounded,
        size: size * 0.60,
        color: fg,
      ),
    );
  }
}
