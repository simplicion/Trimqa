import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Unified exposed AI sparkle mark used consistently across Trimqa Manager AI,
/// Auto-DM, AI Director, and all AI actions across the platform.
class AiBrandIcon extends StatelessWidget {
  const AiBrandIcon({
    super.key,
    this.size = 24,
    this.withBadge = false,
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
    return Icon(Icons.auto_awesome_rounded, size: size, color: fg);
  }
}
