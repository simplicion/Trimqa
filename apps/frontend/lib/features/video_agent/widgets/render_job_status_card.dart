import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/util/audit_timestamps.dart';
import '../../../core/widgets/brand_logo.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import 'video_versions_sheet.dart';

String _formatDurationChip(int? ms) {
  if (ms == null || ms <= 0) return '';
  final sec = (ms / 1000).round();
  final m = sec ~/ 60;
  final s = sec % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Clean 9:16 visual thumbnail preview card for AI Studio videos & renders.
/// Tap -> [StudioVideoActionsSheet] (Watch, Revise, Versions, Share, Continue, Delete)
/// Long-Press -> [VideoVersionsSheet] directly.
class RenderJobStatusCard extends ConsumerWidget {
  const RenderJobStatusCard({
    super.key,
    required this.job,
    this.onRevise,
    this.onCancel,
    this.onDismiss,
    this.onDeleteHistory,
    this.onDeleteCheckpoint,
    this.compactGrid = false,
  });

  final VideoRenderJob job;
  final VoidCallback? onRevise;
  final VoidCallback? onCancel;
  final VoidCallback? onDismiss;
  final VoidCallback? onDeleteHistory;
  final VoidCallback? onDeleteCheckpoint;
  final bool compactGrid;

  void _openActionsSheet(BuildContext context, WidgetRef ref) {
    StudioVideoActionsSheet.show(
      context,
      job: job,
      parentContext: context,
      parentRef: ref,
      onRevise: onRevise,
      onCancel: onCancel,
      onDismiss: onDismiss,
      onDeleteHistory: onDeleteHistory,
      onDeleteCheckpoint: onDeleteCheckpoint,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLight = AppTheme.isLightOf(context);
    final surface = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    final statusColor = job.isCompleted
        ? AppTheme.success
        : job.isFailed
            ? (job.isQuotaExhausted ? AppTheme.warning : AppTheme.error)
            : AppTheme.primary;

    final pct = job.progressPercent.clamp(0, 100);
    final thumbUrl = job.outputThumbnailUrl?.trim() ?? '';
    final durChip = _formatDurationChip(job.durationMs);
    final liveStep = (job.status == 'QUEUED' && job.queueLabel != null && job.queueLabel!.trim().isNotEmpty)
        ? job.queueLabel!.trim()
        : (job.progressMessage != null && job.progressMessage!.trim().isNotEmpty)
            ? humanizeTechnicalText(job.progressMessage!)
            : 'Creating...';
    final createdLine = buildAuditSummary(
      createdAt: job.queuedAt,
      completedAt: job.completedAt,
      updatedAt: job.updatedAt,
      createdVerb: 'Created',
      updatedVerb: 'Updated',
      isRevised: job.isRevision,
      revisionCount: job.revisionCount,
      showOriginBadgeForVideo: true,
    );

    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: Key('studio.renderCard.${job.id}'),
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openActionsSheet(context, ref),
        onLongPress: () => VideoVersionsSheet.show(context, job: job),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: job.isActive
                  ? statusColor.withValues(alpha: 0.6)
                  : (job.isFailed ? statusColor.withValues(alpha: 0.45) : border),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: compactGrid
              ? AspectRatio(
                  aspectRatio: 9 / 16,
                  child: _PreviewStage(
                    job: job,
                    thumbUrl: thumbUrl,
                    durChip: durChip,
                    pct: pct,
                    statusColor: statusColor,
                    liveStep: liveStep,
                    compactGrid: true,
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 60,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: AspectRatio(
                            aspectRatio: 9 / 16,
                            child: _PreviewStage(
                              job: job,
                              thumbUrl: thumbUrl,
                              durChip: durChip,
                              pct: pct,
                              statusColor: statusColor,
                              liveStep: liveStep,
                              compactGrid: false,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _CardMetaColumn(
                          job: job,
                          compactGrid: false,
                          liveStep: liveStep,
                          createdLine: createdLine,
                          statusColor: statusColor,
                          textPrimary: textPrimary,
                          textSecondary: textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _PreviewStage extends StatelessWidget {
  const _PreviewStage({
    required this.job,
    required this.thumbUrl,
    required this.durChip,
    required this.pct,
    required this.statusColor,
    required this.liveStep,
    required this.compactGrid,
  });

  final VideoRenderJob job;
  final String thumbUrl;
  final String durChip;
  final int pct;
  final Color statusColor;
  final String liveStep;
  final bool compactGrid;

  static const _textShadow = [
    Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(0, 1)),
  ];

  @override
  Widget build(BuildContext context) {
    final compactCreated = job.queuedAt != null ? fmtCompactDateTimePipe(job.queuedAt!) : null;
    final showTopRightPill = job.isActive || job.isFailed || job.isRevision || job.versionCount > 1;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (thumbUrl.isNotEmpty)
          Image.network(
            thumbUrl,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _PlaceholderBackdrop(
              statusColor: statusColor,
              isActive: job.isActive,
              isFailed: job.isFailed,
            ),
          )
        else
          _PlaceholderBackdrop(
            statusColor: statusColor,
            isActive: job.isActive,
            isFailed: job.isFailed,
          ),

        // Soft top scrim + deep bottom shadow for overlaid text readability
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: compactGrid
                  ? [
                      Colors.black.withValues(alpha: job.isActive ? 0.54 : 0.46),
                      Colors.black.withValues(alpha: job.isActive ? 0.34 : 0.0),
                      Colors.black.withValues(alpha: 0.48),
                      Colors.black.withValues(alpha: 0.88),
                    ]
                  : [
                      Colors.black.withValues(alpha: job.isActive ? 0.35 : 0.08),
                      Colors.black.withValues(alpha: job.isActive ? 0.55 : 0.05),
                      Colors.black.withValues(alpha: 0.12),
                      Colors.black.withValues(alpha: 0.58),
                    ],
              stops: const [0.0, 0.30, 0.64, 1.0],
            ),
          ),
        ),

        if (compactGrid) ...[
          // Very small readable date | time + AI provider at very top-left corner
          Positioned(
            top: 6,
            left: 6,
            right: 6,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (compactCreated != null)
                        Text(
                          compactCreated,
                          key: Key('studio.renderCard.created.${job.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.94),
                            fontSize: 8.5,
                            fontWeight: FontWeight.w700,
                            height: 1.15,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            shadows: _textShadow,
                          ),
                        ),
                      Text(
                        job.provider.displayName,
                        key: Key('studio.renderCard.provider.${job.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.82),
                          fontSize: 8.0,
                          fontWeight: FontWeight.w600,
                          height: 1.15,
                          shadows: _textShadow,
                        ),
                      ),
                    ],
                  ),
                ),
                if (showTopRightPill) ...[
                  const SizedBox(width: 4),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (job.isActive || job.isFailed)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: statusColor.withValues(alpha: 0.7)),
                          ),
                          child: Text(
                            job.isActive ? '$pct%' : job.stageLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 8.0,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      if (job.isRevision || job.versionCount > 1) ...[
                        if (job.isActive || job.isFailed) const SizedBox(height: 3),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: AppTheme.primary.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'v${job.versionNumber}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 8.0,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        ] else if (showTopRightPill)
          Positioned(
            top: 6,
            left: 6,
            right: 6,
            child: Row(
              children: [
                if (job.isActive || job.isFailed)
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: statusColor.withValues(alpha: 0.65)),
                      ),
                      child: Text(
                        job.isActive ? '$pct%' : job.stageLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                const Spacer(),
                if (job.isRevision || job.versionCount > 1)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'v${job.versionNumber}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
              ],
            ),
          ),

        // Active render center logo or failed indicator (NO Play/Pause circle overlay on completed cards)
        if (job.isActive)
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const BrandLogoIcon(
                  size: 26,
                  padding: 3,
                  circular: true,
                  backgroundColor: Colors.white,
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    job.stageLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          )
        else if (job.isFailed)
          Center(
            child: Icon(Icons.error_outline_rounded, color: statusColor, size: 22),
          ),

        // Duration pill just above bottom single-line title on compact grid cards
        if (compactGrid && !job.isActive && durChip.isNotEmpty)
          Positioned(
            right: 6,
            bottom: 24,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.68),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                durChip,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 8,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),

        // Single-line title (...) overlaid on the bottom dark shadow
        if (compactGrid)
          Positioned(
            left: 6,
            right: 6,
            bottom: job.isActive ? 7 : 6,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (job.isActive)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      liveStep,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: 8.5,
                        fontWeight: FontWeight.w600,
                        shadows: _textShadow,
                      ),
                    ),
                  ),
                Text(
                  job.cleanFirstLineTitle,
                  key: Key('studio.renderCard.title.${job.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    height: 1.15,
                    shadows: _textShadow,
                  ),
                ),
              ],
            ),
          ),

        // Bottom thumbnail bar: live progress or non-compact duration badge
        if (job.isActive)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: LinearProgressIndicator(
              value: pct > 0 ? pct / 100.0 : null,
              backgroundColor: Colors.black38,
              color: statusColor,
              minHeight: 3,
            ),
          )
        else if (!compactGrid && durChip.isNotEmpty)
          Positioned(
            right: 6,
            bottom: 5,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                durChip,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 8.5,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _CardMetaColumn extends StatelessWidget {
  const _CardMetaColumn({
    required this.job,
    required this.compactGrid,
    required this.liveStep,
    required this.createdLine,
    required this.statusColor,
    required this.textPrimary,
    required this.textSecondary,
  });

  final VideoRenderJob job;
  final bool compactGrid;
  final String liveStep;
  final String? createdLine;
  final Color statusColor;
  final Color textPrimary;
  final Color textSecondary;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          job.cleanFirstLineTitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: textPrimary,
            fontSize: compactGrid ? 11 : 13,
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          job.isActive ? liveStep : job.provider.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: job.isActive ? statusColor : textSecondary,
            fontSize: compactGrid ? 9.5 : 11,
            fontWeight: job.isActive ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
        AuditMicroLine(
          padding: const EdgeInsets.only(top: 3),
          fontSize: compactGrid ? 8.5 : 10,
          maxLines: 2,
          color: textSecondary.withValues(alpha: 0.85),
          text: createdLine,
        ),
      ],
    );
  }
}

class _PlaceholderBackdrop extends StatelessWidget {
  const _PlaceholderBackdrop({
    required this.statusColor,
    required this.isActive,
    required this.isFailed,
  });

  final Color statusColor;
  final bool isActive;
  final bool isFailed;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFF0F172A),
            statusColor.withValues(alpha: isActive ? 0.34 : isFailed ? 0.24 : 0.22),
            const Color(0xFF09090B),
          ],
        ),
      ),
    );
  }
}
