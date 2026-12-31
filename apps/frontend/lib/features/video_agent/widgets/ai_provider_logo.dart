import 'package:flutter/material.dart';

import '../models/video_agent_models.dart';

/// Displays the official PNG logo for a [VideoAgentProvider] inside an app-icon rounded square,
/// falling back cleanly to the provider's vector icon in headless test environments.
class AiProviderLogo extends StatelessWidget {
  const AiProviderLogo({
    super.key,
    required this.provider,
    this.size = 44,
    this.borderRadius = 12,
    this.dimmed = false,
  });

  final VideoAgentProvider provider;
  final double size;
  final double borderRadius;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final tileBg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF1F1F24);
    final child = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tileBg,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.all(size * 0.14),
        child: ClipRRect(
          borderRadius: BorderRadius.circular((borderRadius - 4).clamp(4, 20)),
          child: Image.asset(
            provider.logoAssetPath,
            width: size * 0.72,
            height: size * 0.72,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => Container(
              color: provider.accentColor.withValues(alpha: 0.14),
              alignment: Alignment.center,
              child: Icon(
                provider.icon,
                size: size * 0.5,
                color: provider.accentColor,
              ),
            ),
          ),
        ),
      ),
    );

    if (!dimmed) return child;
    return Opacity(opacity: 0.55, child: child);
  }
}
