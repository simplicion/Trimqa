import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'welcome_tour_controller.dart';

/// Interactive first-time coach overlay painting a spotlight cutout, a scalloped
/// speech-cloud callout box, and a smooth curved Bezier arrow to each navigation target.
class CloudCalloutTourOverlay extends StatefulWidget {
  const CloudCalloutTourOverlay({
    super.key,
    required this.stepIndex,
    required this.steps,
    required this.onNext,
    required this.onPrev,
    required this.onSkip,
  });

  final int stepIndex;
  final List<WelcomeTourStep> steps;
  final VoidCallback onNext;
  final VoidCallback onPrev;
  final VoidCallback onSkip;

  @override
  State<CloudCalloutTourOverlay> createState() => _CloudCalloutTourOverlayState();
}

class _CloudCalloutTourOverlayState extends State<CloudCalloutTourOverlay> {
  final GlobalKey _cloudKey = GlobalKey();
  Rect? _targetRect;
  Size? _cloudSize;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void didUpdateWidget(covariant CloudCalloutTourOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stepIndex != widget.stepIndex) {
      _cloudSize = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    }
  }

  void _measure() {
    if (!mounted) return;
    final step = widget.steps[widget.stepIndex.clamp(0, widget.steps.length - 1)];
    final measuredTarget = step.resolveTargetRect();
    final cloudBox = _cloudKey.currentContext?.findRenderObject();
    final measuredCloud =
        (cloudBox is RenderBox && cloudBox.hasSize && cloudBox.attached) ? cloudBox.size : null;
    if (measuredTarget != _targetRect || measuredCloud != _cloudSize) {
      setState(() {
        _targetRect = measuredTarget;
        _cloudSize = measuredCloud;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.steps[widget.stepIndex.clamp(0, widget.steps.length - 1)];
    final media = MediaQuery.of(context);
    final screen = media.size;
    final pad = media.padding;
    final isLight = Theme.of(context).brightness == Brightness.light;

    // Schedule lightweight sync check so dynamic dashboard loads or rotations keep arrow flush.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measure();
    });

    final spotlight = _targetRect?.inflate(6);
    final targetCenterY = spotlight?.center.dy ?? (screen.height * 0.5);
    final placeAboveTarget = spotlight != null && targetCenterY > screen.height * 0.52;

    final cloudWidth = (screen.width - 28).clamp(240.0, 340.0).toDouble();
    final targetCenterX = spotlight?.center.dx ?? (screen.width / 2);
    final cloudLeft = (targetCenterX - (cloudWidth / 2))
        .clamp(14.0, math.max(14.0, screen.width - cloudWidth - 14.0))
        .toDouble();

    final realCloudHeight = _cloudSize?.height ?? 195.0;
    const arrowGap = 44.0;
    final minTop = pad.top + 14.0;
    final maxTop = math.max(minTop, screen.height - pad.bottom - realCloudHeight - 14.0);
    final double cloudTop = spotlight == null
        ? ((screen.height - realCloudHeight) / 2).clamp(minTop, maxTop)
        : (placeAboveTarget
            ? (spotlight.top - realCloudHeight - arrowGap).clamp(minTop, maxTop)
            : (spotlight.bottom + arrowGap).clamp(minTop, maxTop));

    final arrowStart = Offset(
      (cloudLeft + cloudWidth * 0.5).clamp(cloudLeft + 36, cloudLeft + cloudWidth - 36),
      placeAboveTarget ? cloudTop + realCloudHeight - 4 : cloudTop + 4,
    );
    final arrowEnd = spotlight == null
        ? null
        : Offset(
            spotlight.center.dx.clamp(18.0, screen.width - 18.0),
            placeAboveTarget ? spotlight.top - 4 : spotlight.bottom + 4,
          );

    return Material(
      color: Colors.transparent,
      child: SizedBox.expand(
        child: Stack(
          children: [
            // Dimmed scrim with rounded target cutout + curved pointer arrow
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                child: CustomPaint(
                  painter: _SpotlightAndArrowPainter(
                    spotlight: spotlight,
                    arrowStart: arrowStart,
                    arrowEnd: arrowEnd,
                    accentColor: AppTheme.primary,
                  ),
                ),
              ),
            ),

            // Scalloped Speech-Cloud Bubble
            Positioned(
              left: cloudLeft,
              top: cloudTop,
              width: cloudWidth,
              child: KeyedSubtree(
                key: _cloudKey,
                child: CustomPaint(
                painter: _SpeechCloudPainter(
                  fillColor: isLight ? const Color(0xFFFFFFFF) : const Color(0xFF15161C),
                  borderColor: AppTheme.primary.withValues(alpha: 0.55),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${widget.stepIndex + 1} / ${widget.steps.length}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primary,
                              ),
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            key: const Key('welcome.skipTourBtn'),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              minimumSize: Size.zero,
                            ),
                            onPressed: widget.onSkip,
                            child: Text(
                              'Skip',
                              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        step.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        step.description,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppTheme.textSecondary,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          if (widget.stepIndex > 0)
                            OutlinedButton(
                              key: const Key('welcome.prevTourBtn'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                minimumSize: Size.zero,
                              ),
                              onPressed: widget.onPrev,
                              child: const Text('Back', style: TextStyle(fontSize: 12.5)),
                            ),
                          const Spacer(),
                          FilledButton(
                            key: const Key('welcome.nextTourBtn'),
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                              minimumSize: Size.zero,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: widget.onNext,
                            child: Text(
                              widget.stepIndex + 1 >= widget.steps.length ? 'Finish' : 'Next',
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpotlightAndArrowPainter extends CustomPainter {
  _SpotlightAndArrowPainter({
    required this.spotlight,
    required this.arrowStart,
    required this.arrowEnd,
    required this.accentColor,
  });

  final Rect? spotlight;
  final Offset arrowStart;
  final Offset? arrowEnd;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Path()..addRect(Offset.zero & size);
    final overlayPaint = Paint()..color = Colors.black.withValues(alpha: 0.72);

    if (spotlight != null) {
      final cutout = Path()
        ..addRRect(RRect.fromRectAndRadius(spotlight!, const Radius.circular(14)));
      final masked = Path.combine(PathOperation.difference, full, cutout);
      canvas.drawPath(masked, overlayPaint);

      final ringPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = accentColor.withValues(alpha: 0.9);
      canvas.drawRRect(RRect.fromRectAndRadius(spotlight!, const Radius.circular(14)), ringPaint);
    } else {
      canvas.drawPath(full, overlayPaint);
    }

    if (arrowEnd != null && (arrowEnd! - arrowStart).distance > 16) {
      final midX = (arrowStart.dx + arrowEnd!.dx) / 2 + ((arrowStart.dx <= arrowEnd!.dx) ? -18.0 : 18.0);
      final midY = (arrowStart.dy + arrowEnd!.dy) / 2;
      final control = Offset(midX, midY);

      final path = Path()
        ..moveTo(arrowStart.dx, arrowStart.dy)
        ..quadraticBezierTo(control.dx, control.dy, arrowEnd!.dx, arrowEnd!.dy);

      final strokePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..color = accentColor;
      canvas.drawPath(path, strokePaint);

      // Arrowhead oriented cleanly along the final tangent (arrowEnd - control)
      final tangent = arrowEnd! - control;
      final angle = math.atan2(tangent.dy, tangent.dx);
      const headLen = 10.5;
      const spread = 0.52;
      final tip = arrowEnd!;
      final leftWing = Offset(
        tip.dx - headLen * math.cos(angle - spread),
        tip.dy - headLen * math.sin(angle - spread),
      );
      final rightWing = Offset(
        tip.dx - headLen * math.cos(angle + spread),
        tip.dy - headLen * math.sin(angle + spread),
      );
      final headPath = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(leftWing.dx, leftWing.dy)
        ..lineTo(rightWing.dx, rightWing.dy)
        ..close();
      canvas.drawPath(headPath, Paint()..color = accentColor);
    }
  }

  @override
  bool shouldRepaint(covariant _SpotlightAndArrowPainter oldDelegate) =>
      oldDelegate.spotlight != spotlight ||
      oldDelegate.arrowStart != arrowStart ||
      oldDelegate.arrowEnd != arrowEnd;
}

/// Paints a soft scalloped cloud speech silhouette around its child content.
class _SpeechCloudPainter extends CustomPainter {
  _SpeechCloudPainter({required this.fillColor, required this.borderColor});

  final Color fillColor;
  final Color borderColor;

  Path _buildCloudPath(Size size) {
    final w = size.width;
    final h = size.height;
    final r = Rect.fromLTWH(4, 6, w - 8, h - 12);
    final base = Path()..addRRect(RRect.fromRectAndRadius(r, const Radius.circular(22)));

    // Add gentle cloud-scallop lobes along top & sides while keeping text bounds crisp
    final lobes = Path()
      ..addOval(Rect.fromCenter(center: Offset(w * 0.24, 14), width: w * 0.30, height: 24))
      ..addOval(Rect.fromCenter(center: Offset(w * 0.54, 11), width: w * 0.34, height: 26))
      ..addOval(Rect.fromCenter(center: Offset(w * 0.80, 16), width: w * 0.24, height: 22))
      ..addOval(Rect.fromCenter(center: Offset(w * 0.26, h - 12), width: w * 0.28, height: 20))
      ..addOval(Rect.fromCenter(center: Offset(w * 0.72, h - 12), width: w * 0.28, height: 20));

    return Path.combine(PathOperation.union, base, lobes);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _buildCloudPath(size);
    canvas.drawShadow(path, Colors.black.withValues(alpha: 0.36), 14, false);
    canvas.drawPath(path, Paint()..color = fillColor);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = borderColor,
    );
  }

  @override
  bool shouldRepaint(covariant _SpeechCloudPainter oldDelegate) =>
      oldDelegate.fillColor != fillColor || oldDelegate.borderColor != borderColor;
}
