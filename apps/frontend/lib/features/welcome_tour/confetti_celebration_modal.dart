import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Festive first-time login card celebrating the newly unlocked 3-Day Free Trial.
class ConfettiCelebrationModal extends StatefulWidget {
  const ConfettiCelebrationModal({
    super.key,
    required this.trialDaysRemaining,
    required this.onClaimAndTour,
    required this.onClaimOnly,
  });

  final int trialDaysRemaining;
  final VoidCallback onClaimAndTour;
  final VoidCallback onClaimOnly;

  @override
  State<ConfettiCelebrationModal> createState() => _ConfettiCelebrationModalState();
}

class _ConfettiCelebrationModalState extends State<ConfettiCelebrationModal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final cardBg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF141418);
    final borderColor = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final chipBg = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF1F1F26);

    return Material(
      color: Colors.black.withValues(alpha: 0.72),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (_, _) => CustomPaint(
                  painter: _ConfettiBurstPainter(progress: _controller.value),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 390),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: AppTheme.primary.withValues(alpha: 0.45), width: 1.4),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.38),
                          blurRadius: 30,
                          offset: const Offset(0, 14),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              colors: [AppTheme.primary, AppTheme.accent],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                          ),
                          child: const Icon(Icons.celebration_rounded, color: Colors.white, size: 30),
                        ),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppTheme.success.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: AppTheme.success.withValues(alpha: 0.35)),
                          ),
                          child: Text(
                            'WELCOME GIFT · NO CARD NEEDED',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                              color: AppTheme.success,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'You got ${widget.trialDaysRemaining} Days of Free Trial!',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Full access to AI 2D videos, smart content calendars, auto-DMs & direct publishing across all your channels.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: AppTheme.textSecondary,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          alignment: WrapAlignment.center,
                          children: [
                            for (final tag in const [
                              '2D AI Studio',
                              'AI Calendar',
                              'Auto-DM',
                              'Cloud Library',
                            ])
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: chipBg,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: borderColor),
                                ),
                                child: Text(
                                  tag,
                                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            key: const Key('welcome.claimTrialBtn'),
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                            onPressed: widget.onClaimAndTour,
                            child: const Text(
                              'Claim Free Trial',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextButton(
                          key: const Key('welcome.claimOnlyBtn'),
                          onPressed: widget.onClaimOnly,
                          child: Text(
                            'Skip quick tour',
                            style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConfettiBurstPainter extends CustomPainter {
  _ConfettiBurstPainter({required this.progress});
  final double progress;

  static const _colors = [
    Color(0xFF6366F1),
    Color(0xFF22C55E),
    Color(0xFFF59E0B),
    Color(0xFFEC4899),
    Color(0xFF38BDF8),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(42);
    final paint = Paint()..style = PaintingStyle.fill;
    for (var i = 0; i < 42; i++) {
      final startX = rnd.nextDouble() * size.width;
      final phase = (progress + rnd.nextDouble()) % 1.0;
      final drift = math.sin(phase * math.pi * 4 + i) * 18;
      final x = startX + drift;
      final y = (phase * (size.height + 60)) - 30;
      final angle = phase * math.pi * 3 * (i.isEven ? 1 : -1);
      final w = 6.0 + rnd.nextDouble() * 5.0;
      final h = 4.0 + rnd.nextDouble() * 4.0;
      paint.color = _colors[i % _colors.length].withValues(alpha: 0.85 * (1.0 - (phase * 0.25)));

      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(angle);
      if (i % 3 == 0) {
        canvas.drawCircle(Offset.zero, w * 0.45, paint);
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: w, height: h), const Radius.circular(2)),
          paint,
        );
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiBurstPainter oldDelegate) => oldDelegate.progress != progress;
}
