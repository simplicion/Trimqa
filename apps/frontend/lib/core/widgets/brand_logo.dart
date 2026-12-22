import 'package:flutter/material.dart';

/// Unified Trimqa brand mark widget backed by `assets/logo/brand_favicon_transparent.png` (or white-backed card).
/// Used consistently for app branding, 180 Manager AI, inbox AI indicators, and notifications.
class BrandLogoIcon extends StatelessWidget {
  const BrandLogoIcon({
    super.key,
    this.size = 24,
    this.padding = 3,
    this.borderRadius = 8,
    this.circular = false,
    this.backgroundColor = Colors.white,
    this.borderColor,
    this.useTransparentAsset = true,
  });

  final double size;
  final double padding;
  final double borderRadius;
  final bool circular;
  final Color? backgroundColor;
  final Color? borderColor;
  final bool useTransparentAsset;

  @override
  Widget build(BuildContext context) {
    final assetPath = useTransparentAsset
        ? 'assets/logo/brand_favicon_transparent.png'
        : 'assets/logo/brand_favicon.png';

    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        color: backgroundColor,
        shape: circular ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circular ? null : BorderRadius.circular(borderRadius),
        border: borderColor != null ? Border.all(color: borderColor!, width: 1) : null,
      ),
      child: Image.asset(
        assetPath,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
      ),
    );
  }
}
