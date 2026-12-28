import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../data/models/platform.dart';
import '../../data/models/project.dart';

/// Platform-authentic audience label (YouTube has subscribers; Instagram/LinkedIn/Facebook have followers).
String platformAudienceLabel(SocialPlatform platform, num count) {
  final singular = count == 1;
  return switch (platform) {
    SocialPlatform.youtube => singular ? 'subscriber' : 'subscribers',
    _ => singular ? 'follower' : 'followers',
  };
}

/// Platform-authentic content unit label (YouTube has videos; Instagram/LinkedIn/Facebook have posts).
String platformContentLabel(SocialPlatform platform, num count) {
  final singular = count == 1;
  return switch (platform) {
    SocialPlatform.youtube => singular ? 'video' : 'videos',
    _ => singular ? 'post' : 'posts',
  };
}

String formatCompactMetric(num number) {
  if (number >= 1000000) {
    final v = number / 1000000;
    return '${v.toStringAsFixed(v >= 10 ? 0 : 1)}M';
  }
  if (number >= 1000) {
    final v = number / 1000;
    return '${v.toStringAsFixed(v >= 10 ? 0 : 1)}K';
  }
  return NumberFormat.decimalPattern().format(number);
}

class _PlatformCardPalette {
  const _PlatformCardPalette({
    required this.glowPrimary,
    required this.glowSecondary,
    required this.waveColors,
    required this.borderColor,
    required this.audienceAccent,
  });

  final Color glowPrimary;
  final Color glowSecondary;
  final List<Color> waveColors;
  final Color borderColor;
  final Color audienceAccent;

  static _PlatformCardPalette of(SocialPlatform platform) => switch (platform) {
    SocialPlatform.instagram => const _PlatformCardPalette(
      glowPrimary: Color(0xFFDD2A7B),
      glowSecondary: Color(0xFF8134AF),
      waveColors: [Color(0xFFC026D3), Color(0xFFEC4899), Color(0xFFF58529)],
      borderColor: Color(0xFF9D2BB0),
      audienceAccent: Color(0xFF60A5FA),
    ),
    SocialPlatform.youtube => const _PlatformCardPalette(
      glowPrimary: Color(0xFFFF0000),
      glowSecondary: Color(0xFF991B1B),
      waveColors: [Color(0xFFDC2626), Color(0xFFEF4444), Color(0xFFF87171)],
      borderColor: Color(0xFFDC2626),
      audienceAccent: Color(0xFFEF4444),
    ),
    SocialPlatform.linkedin => const _PlatformCardPalette(
      glowPrimary: Color(0xFF0A66C2),
      glowSecondary: Color(0xFF0369A1),
      waveColors: [Color(0xFF0284C7), Color(0xFF38BDF8)],
      borderColor: Color(0xFF0A66C2),
      audienceAccent: Color(0xFF38BDF8),
    ),
    SocialPlatform.facebook => const _PlatformCardPalette(
      glowPrimary: Color(0xFF1877F2),
      glowSecondary: Color(0xFF1D4ED8),
      waveColors: [Color(0xFF2563EB), Color(0xFF60A5FA)],
      borderColor: Color(0xFF1877F2),
      audienceAccent: Color(0xFF60A5FA),
    ),
    SocialPlatform.unknown => const _PlatformCardPalette(
      glowPrimary: Color(0xFF6366F1),
      glowSecondary: Color(0xFF3B82F6),
      waveColors: [Color(0xFF6366F1), Color(0xFF38BDF8)],
      borderColor: Color(0xFF4F46E5),
      audienceAccent: Color(0xFF818CF8),
    ),
  };
}

/// Glassmorphic animated platform card matching the reference glow + animated fl_chart wave graph
/// and authentic platform terminology (subscribers/videos for YouTube, followers/posts elsewhere).
class HomeShowcasePlatformCard extends StatelessWidget {
  const HomeShowcasePlatformCard({
    super.key,
    required this.platform,
    required this.views,
    required this.audienceCount,
    required this.contentCount,
    required this.growthRatePct,
    required this.viewsSeries,
    required this.loading,
    required this.onTap,
    this.animationIndex = 0,
  });

  final SocialPlatform platform;
  final num views;
  final num audienceCount;
  final int contentCount;
  final double? growthRatePct;
  final List<double> viewsSeries;
  final bool loading;
  final VoidCallback onTap;
  final int animationIndex;

  String get _title => switch (platform) {
    SocialPlatform.youtube => 'YouTube',
    SocialPlatform.instagram => 'Instagram',
    SocialPlatform.linkedin => 'LinkedIn',
    SocialPlatform.facebook => 'Facebook',
    SocialPlatform.unknown => platform.label,
  };

  List<FlSpot> _buildSpots() {
    if (viewsSeries.isNotEmpty) {
      final hasPositive = viewsSeries.any((v) => v > 0);
      if (hasPositive) {
        return [
          for (var i = 0; i < viewsSeries.length; i++)
            FlSpot(i.toDouble(), viewsSeries[i].clamp(0, double.infinity)),
        ];
      }
    }
    if (views > 0) {
      final v = views.toDouble();
      return [
        FlSpot(0, v * 0.12),
        FlSpot(1, v * 0.28),
        FlSpot(2, v * 0.22),
        FlSpot(3, v * 0.56),
        FlSpot(4, v * 0.72),
        FlSpot(5, v),
      ];
    }
    return const [
      FlSpot(0, 0),
      FlSpot(1, 0),
      FlSpot(2, 0),
      FlSpot(3, 0),
      FlSpot(4, 0),
      FlSpot(5, 0),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = _PlatformCardPalette.of(platform);
    final spots = _buildSpots();
    final maxYVal = spots.fold<double>(0.0, (m, s) => math.max(m, s.y));
    final chartMaxY = maxYVal <= 0 ? 10.0 : maxYVal * 1.28;
    final chartMinY = maxYVal <= 0 ? -1.2 : -(maxYVal * 0.08);

    final growth = growthRatePct;
    final bool isPositive = growth != null && growth > 0;
    final bool isNegative = growth != null && growth < 0;
    final String deltaText = growth == null || growth == 0
        ? '— 0%'
        : '${isPositive ? '↑' : '↓'} ${growth.abs().toStringAsFixed(1)}%';
    final Color deltaBg = isPositive
        ? const Color(0xFF064E3B).withValues(alpha: isDark ? 0.65 : 0.16)
        : isNegative
            ? const Color(0xFF7F1D1D).withValues(alpha: isDark ? 0.55 : 0.16)
            : (isDark ? const Color(0xFF1A1D29) : const Color(0xFFE2E8F0));
    final Color deltaFg = isPositive
        ? const Color(0xFF34D399)
        : isNegative
            ? const Color(0xFFFB7185)
            : AppTheme.textSecondary;

    final cardBase = isDark ? const Color(0xFF0A0B12) : AppTheme.surfaceElevated;
    final audienceText =
        '${loading ? '…' : formatCompactMetric(audienceCount)} ${platformAudienceLabel(platform, audienceCount)}';
    final contentText =
        '$contentCount ${platformContentLabel(platform, contentCount)}';

    final card = Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('home.platformCard.${platform.id}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Ink(
          padding: const EdgeInsets.fromLTRB(13, 12, 13, 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: cardBase,
            border: Border.all(
              color: palette.borderColor.withValues(alpha: isDark ? 0.42 : 0.32),
              width: 1.0,
            ),
            gradient: RadialGradient(
              center: const Alignment(-0.75, -0.85),
              radius: 1.35,
              colors: [
                palette.glowPrimary.withValues(alpha: isDark ? 0.34 : 0.16),
                palette.glowSecondary.withValues(alpha: isDark ? 0.16 : 0.08),
                cardBase,
              ],
              stops: const [0.0, 0.48, 1.0],
            ),
            boxShadow: [
              BoxShadow(
                color: palette.glowPrimary.withValues(alpha: isDark ? 0.14 : 0.07),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Top bar: Real Internet icon + Platform Title + circular '>' pill
              Row(
                children: [
                  PlatformBrandIcon(platform: platform, size: 28),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      _title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                        color: AppTheme.textPrimary,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.09)
                          : Colors.black.withValues(alpha: 0.06),
                    ),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 10),

              // Middle KPI row: Views count + growth pill
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            loading ? '…' : formatCompactMetric(views),
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 21,
                              color: AppTheme.textPrimary,
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'views',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: deltaBg,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: deltaFg.withValues(alpha: 0.25),
                        width: 0.7,
                      ),
                    ),
                    child: Text(
                      deltaText,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: deltaFg,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 6),

              // Animated glowing spline area graph via fl_chart + horizontal wipe entrance
              SizedBox(
                height: 44,
                child: TweenAnimationBuilder<double>(
                  key: ValueKey('wave_${platform.id}_${views}_${viewsSeries.length}'),
                  tween: Tween<double>(begin: 0.15, end: 1.0),
                  duration: const Duration(milliseconds: 780),
                  curve: Curves.easeOutCubic,
                  builder: (context, progress, child) => ClipRect(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      widthFactor: progress.clamp(0.0, 1.0),
                      child: child,
                    ),
                  ),
                  child: LineChart(
                    LineChartData(
                      minX: 0,
                      maxX: (spots.length - 1).toDouble(),
                      minY: chartMinY,
                      maxY: chartMaxY,
                      gridData: const FlGridData(show: false),
                      borderData: FlBorderData(show: false),
                      titlesData: const FlTitlesData(show: false),
                      lineTouchData: const LineTouchData(enabled: false),
                      lineBarsData: [
                        LineChartBarData(
                          spots: spots,
                          isCurved: true,
                          curveSmoothness: 0.42,
                          preventCurveOverShooting: true,
                          isStrokeCapRound: true,
                          barWidth: 2.2,
                          gradient: LinearGradient(colors: palette.waveColors),
                          shadow: Shadow(
                            color: palette.waveColors.last.withValues(alpha: 0.65),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                          dotData: const FlDotData(show: false),
                          belowBarData: BarAreaData(
                            show: true,
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                palette.waveColors.first.withValues(alpha: 0.34),
                                palette.waveColors.last.withValues(alpha: 0.08),
                                Colors.transparent,
                              ],
                              stops: const [0.0, 0.65, 1.0],
                            ),
                          ),
                        ),
                      ],
                    ),
                    duration: const Duration(milliseconds: 750),
                    curve: Curves.easeOutCubic,
                  ),
                ),
              ),

              const SizedBox(height: 6),

              // Bottom Footer Row: Audience (subscribers vs followers) | Content (videos vs posts)
              Row(
                children: [
                  Expanded(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          platform == SocialPlatform.youtube
                              ? Icons.subscriptions_rounded
                              : Icons.people_alt_rounded,
                          size: 13,
                          color: palette.audienceAccent,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              audienceText,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: palette.audienceAccent,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    width: 1,
                    height: 12,
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    color: isDark ? Colors.white12 : Colors.black12,
                  ),
                  Expanded(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Icon(
                          platform == SocialPlatform.youtube
                              ? Icons.ondemand_video_rounded
                              : Icons.article_outlined,
                          size: 12.5,
                          color: AppTheme.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              contentText,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    return card
        .animate(delay: (animationIndex * 65).ms)
        .fadeIn(duration: 380.ms, curve: Curves.easeOut)
        .slideY(begin: 0.05, end: 0, duration: 380.ms, curve: Curves.easeOutCubic)
        .shimmer(
          delay: (220 + animationIndex * 65).ms,
          duration: 750.ms,
          color: palette.glowPrimary.withValues(alpha: 0.12),
        );
  }
}

/// Interactive bottom sheet opened when tapping the compact Trimqa activity/delivery strip.
/// Drag-to-close only (no close 'X' icon).
Future<void> showHomePlatformBreakdownSheet(
  BuildContext context, {
  required Project project,
  required ProjectDashboard dashboard,
  required int postedThisMonth,
  required int scheduledThisMonth,
  required int scheduledThisWeek,
  required int draftsCount,
  required int failuresCount,
  required int deliveredPct,
}) {
  final u = dashboard.platformUsage;
  final unreadInbox = u.unreadConversations > 0
      ? u.unreadConversations
      : dashboard.metric('unreadInboxCount');
  final usedMb = (u.accountUsedBytes / (1024 * 1024)).toStringAsFixed(0);
  final quotaGb = (u.accountQuotaBytes / (1024 * 1024 * 1024)).toStringAsFixed(1);

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (sheetCtx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.42,
      maxChildSize: 0.92,
      builder: (_, scrollCtl) => Padding(
        key: const Key('home.platformBreakdownSheet'),
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
        child: ListView(
          controller: scrollCtl,
          children: [
            Text(
              'Workspace Activity & Delivery',
              style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
            ),
            const SizedBox(height: 2),
            Text(
              'Live breakdown for ${project.name}',
              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 14),

            _SheetSectionCard(
              icon: Icons.trending_up_rounded,
              accent: AppTheme.accent,
              title: 'Publishing & Queue',
              badge: '$deliveredPct% delivered',
              rows: [
                ('Delivered this period', '$postedThisMonth'),
                ('Scheduled in queue', '$scheduledThisMonth'),
                ('Scheduled this week', '$scheduledThisWeek'),
                ('Saved drafts', '$draftsCount'),
                if (failuresCount > 0) ('Failed publishes', '$failuresCount'),
              ],
              actionLabel: 'Back to Home Calendar',
              onAction: () {
                Navigator.of(sheetCtx).pop();
                context.go('/home');
              },
            ),
            const SizedBox(height: 10),

            _SheetSectionCard(
              icon: Icons.movie_creation_rounded,
              accent: AppTheme.primary,
              title: 'AI Studio & Engines',
              badge: '${u.connectedEngines}/${u.totalProviders} connected',
              rows: [
                ('AI videos created', '${u.videosRendered}'),
                ('Currently rendering', '${u.activeRenders}'),
                if (u.failedRenders > 0) ('Failed renders', '${u.failedRenders}'),
                ('Calendar pieces ready', '${u.calendarReadyPieces} / ${u.calendarTotalPieces}'),
                ('AI engines on cooldown', '${u.cooldownEngines}'),
              ],
              actionLabel: 'Open Studio',
              onAction: () {
                Navigator.of(sheetCtx).pop();
                context.go('/studio');
              },
            ),
            const SizedBox(height: 10),

            _SheetSectionCard(
              icon: Icons.bolt_rounded,
              accent: AppTheme.success,
              title: 'Engage Rules & Leads',
              badge: '${u.activeRules} active',
              rows: [
                ('Active automation rules', '${u.activeRules}'),
                ('Automated DMs delivered', '${u.dmsSent}'),
                ('Public comment replies', '${u.publicRepliesSent}'),
                ('Comments auto-liked', '${u.commentsLiked}'),
                ('Leads captured', '${u.leadsCaptured}'),
                ('Unread inbox DMs', '$unreadInbox'),
              ],
              actionLabel: 'Open Engage',
              onAction: () {
                Navigator.of(sheetCtx).pop();
                context.go('/engagement');
              },
            ),
            const SizedBox(height: 10),

            _SheetSectionCard(
              icon: Icons.folder_copy_rounded,
              accent: AppTheme.accentBlue,
              title: 'Cloud Library & Intelligence',
              badge: '$usedMb MB / $quotaGb GB',
              rows: [
                ('Project library files', '${u.projectFiles}'),
                ('Videos / Images / Audio', '${u.projectVideos}v · ${u.projectImages}i · ${u.projectAudio}a'),
                ('Notes & scripts', '${u.projectNotesScripts}'),
                ('Brand rules learned', '${u.brandRulesLearned}'),
                ('Trend reports completed', '${u.trendReportsCompleted}'),
                ('Saved links waiting', '${u.sharedLinksWaiting}'),
              ],
              actionLabel: 'Open Library',
              onAction: () {
                Navigator.of(sheetCtx).pop();
                context.go('/library');
              },
            ),
          ],
        ),
      ),
    ),
  );
}

class _SheetSectionCard extends StatelessWidget {
  const _SheetSectionCard({
    required this.icon,
    required this.accent,
    required this.title,
    required this.badge,
    required this.rows,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final String badge;
  final List<(String label, String value)> rows;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: AppDecorations.card(
        color: AppTheme.surfaceElevated,
        borderColor: accent.withValues(alpha: 0.25),
        radius: 14,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.withValues(alpha: 0.16),
                ),
                child: Icon(icon, size: 15, color: accent),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final (lbl, val) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3.5),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      lbl,
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ),
                  Text(
                    val,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              ),
              child: Text('$actionLabel →', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }
}
