import 'package:flutter/material.dart';

import '../../data/models/platform.dart';

/// Official brand emblem for social platforms (zero generic/emoji icons).
class PlatformBrandIcon extends StatelessWidget {
  const PlatformBrandIcon({
    super.key,
    required this.platform,
    this.size = 20,
    this.selected = false,
  });

  final SocialPlatform platform;
  final double size;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.28);
    return switch (platform) {
      SocialPlatform.instagram => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: const LinearGradient(
              begin: Alignment.bottomLeft,
              end: Alignment.topRight,
              colors: [
                Color(0xFFF58529),
                Color(0xFFDD2A7B),
                Color(0xFF8134AF),
                Color(0xFF515BD4),
              ],
            ),
          ),
          child: Center(
            child: Container(
              width: size * 0.56,
              height: size * 0.56,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(size * 0.16),
                border: Border.all(color: Colors.white, width: (size * 0.085).clamp(1.2, 2.5)),
              ),
              child: Center(
                child: Container(
                  width: size * 0.22,
                  height: size * 0.22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: (size * 0.075).clamp(1.0, 2.0)),
                  ),
                ),
              ),
            ),
          ),
        ),
      SocialPlatform.youtube => Container(
          width: size,
          height: size * 0.72,
          decoration: BoxDecoration(
            color: const Color(0xFFFF0000),
            borderRadius: BorderRadius.circular(size * 0.22),
          ),
          child: Center(
            child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: size * 0.56),
          ),
        ),
      SocialPlatform.facebook => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: const Color(0xFF1877F2),
            borderRadius: radius,
          ),
          child: Center(
            child: Text(
              'f',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: size * 0.72,
                height: 1.0,
              ),
            ),
          ),
        ),
      SocialPlatform.linkedin => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: const Color(0xFF0A66C2),
            borderRadius: radius,
          ),
          child: Center(
            child: Text(
              'in',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: size * 0.48,
                letterSpacing: -0.4,
                height: 1.0,
              ),
            ),
          ),
        ),
      SocialPlatform.unknown => Icon(Icons.public_rounded, size: size, color: selected ? Colors.white : platform.color),
    };
  }
}
