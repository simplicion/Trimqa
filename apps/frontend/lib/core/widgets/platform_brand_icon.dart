import 'package:flutter/material.dart';

import '../../data/models/platform.dart';

/// Official brand emblem using real platform logos for all social channels.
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
    final asset = switch (platform) {
      SocialPlatform.instagram => 'assets/icons/instagram.png',
      SocialPlatform.youtube => 'assets/icons/youtube.png',
      SocialPlatform.linkedin => 'assets/icons/linkedin.png',
      SocialPlatform.facebook => 'assets/icons/facebook.png',
      SocialPlatform.unknown => null,
    };
    if (asset == null) {
      return Icon(
        Icons.public_rounded,
        size: size,
        color: selected ? Colors.white : platform.color,
      );
    }
    final radius = switch (platform) {
      SocialPlatform.facebook => BorderRadius.circular(size),
      SocialPlatform.youtube => BorderRadius.circular(size * 0.2),
      _ => BorderRadius.circular(size * 0.26),
    };
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: ClipRRect(
          borderRadius: radius,
          child: Image.asset(
            asset,
            width: size,
            height: platform == SocialPlatform.youtube ? size * 0.72 : size,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, _, _) => Icon(
              platform.icon,
              size: size,
              color: selected ? Colors.white : platform.color,
            ),
          ),
        ),
      ),
    );
  }
}
