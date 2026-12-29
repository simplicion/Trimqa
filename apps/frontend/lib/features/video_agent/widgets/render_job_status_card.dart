import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/optimistic_ui.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/util/audit_timestamps.dart';
import '../../../core/widgets/brand_logo.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import 'video_job_actions.dart';
import 'video_render_player_screen.dart';
import 'video_versions_sheet.dart';

String _formatDurationChip(int? ms) {
  if (ms == null || ms <= 0) return '';
  final sec = (ms / 1000).round();
  final m = sec ~/ 60;
  final s = sec % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Visual thumbnail preview card for AI 2D Studio videos & renders.
/// Tap -> Action Bottom Sheet | Long-Press -> Video Versions History Bottom Sheet.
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

  void _openActionsSheet(BuildContext context) {
    StudioVideoActionsSheet.show(
      context,
      job: job,
      onRevise: onRevise,
      onCancel: onCancel,
      onDismiss: onDismiss,
      onDeleteHistory: onDeleteHistory,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLight = AppTheme.isLightOf(context);
    final surface = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    final isResuming = ref.watch(isActionInFlightProvider(jobResumeActionKey(job.id)));
    final isCancelling = ref.watch(isActionInFlightProvider(jobCancelActionKey(job.id)));
    final statusColor = job.isCompleted
        ? AppTheme.success
        : job.isFailed
            ? (job.isQuotaExhausted ? AppTheme.warning : AppTheme.error)
            : AppTheme.primary;

    final pct = job.progressPercent.clamp(0, 100);
    final thumbUrl = job.outputThumbnailUrl?.trim() ?? '';
    final durChip = _formatDurationChip(job.durationMs);
    final liveStep = (job.progressMessage != null && job.progressMessage!.trim().isNotEmpty)
        ? humanizeTechnicalText(job.progressMessage!)
        : 'Creating your video...';

    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: Key('studio.renderCard.${job.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => _openActionsSheet(context),
        onLongPress: () => VideoVersionsSheet.show(context, job: job),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: job.isActive ? statusColor.withValues(alpha: 0.55) : border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // ── Visual Preview Thumbnail / Active Trimqa Render Stage ──
              SizedBox(
                height: compactGrid ? 116 : 148,
                child: Stack(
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

                    // Subtle dark scrim for crisp readability of corner badges
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.52),
                            Colors.black.withValues(alpha: job.isActive ? 0.62 : 0.14),
                            Colors.black.withValues(alpha: 0.76),
                          ],
                          stops: const [0.0, 0.48, 1.0],
                        ),
                      ),
                    ),

                    // Top badges row: status left, version / count right
                    Positioned(
                      top: 7,
                      left: 7,
                      right: 7,
                      child: Row(
                        children: [
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.68),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: statusColor.withValues(alpha: 0.55)),
                              ),
                              child: Text(
                                job.isActive ? '$pct%' : job.stageLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          const Spacer(),
                          if (job.isRevision || job.versionCount > 1)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppTheme.primary.withValues(alpha: 0.88),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'v${job.versionNumber}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          if (onDeleteCheckpoint != null || onDeleteHistory != null)
                            PopupMenuButton<String>(
                              icon: const Icon(Icons.more_vert_rounded, size: 16, color: Colors.white),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                              onSelected: (v) {
                                if (v == 'delete_checkpoint') onDeleteCheckpoint?.call();
                                if (v == 'delete_history') onDeleteHistory?.call();
                              },
                              itemBuilder: (_) => [
                                if (onDeleteCheckpoint != null)
                                  const PopupMenuItem(
                                    value: 'delete_checkpoint',
                                    child: Text('Delete checkpoint'),
                                  ),
                                if (onDeleteHistory != null)
                                  PopupMenuItem(
                                    value: 'delete_history',
                                    child: Text(
                                      'Delete history entry',
                                      style: TextStyle(color: AppTheme.error),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),

                    // Center stage overlay: Trimqa logo during active render or Play icon when ready
                    if (job.isActive)
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const BrandLogoIcon(
                              size: 32,
                              padding: 4,
                              circular: true,
                              backgroundColor: Colors.white,
                            ),
                            const SizedBox(height: 5),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: Text(
                                job.stageLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else if (job.isCompleted && job.outputVideoUrl != null)
                      Center(
                        child: InkWell(
                          onTap: () => VideoRenderPlayerScreen.open(context, job),
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.62),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white30),
                            ),
                            child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                          ),
                        ),
                      )
                    else if (job.isFailed)
                      Center(
                        child: Icon(Icons.error_outline_rounded, color: statusColor, size: 28),
                      ),

                    // Bottom thumbnail bar: live progress or duration badge
                    if (job.isActive)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: pct > 0 ? pct / 100.0 : null,
                          backgroundColor: Colors.black38,
                          color: statusColor,
                          minHeight: 4,
                        ),
                      )
                    else if (durChip.isNotEmpty)
                      Positioned(
                        right: 7,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            durChip,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              // ── Card Metadata & Compact Controls ──
              Padding(
                padding: EdgeInsets.fromLTRB(compactGrid ? 9 : 12, 9, compactGrid ? 9 : 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      job.cleanFirstLineTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: compactGrid ? 12 : 13,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            job.isActive ? liveStep : job.provider.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: job.isActive ? statusColor : textSecondary,
                              fontSize: 10.5,
                              fontWeight: job.isActive ? FontWeight.w600 : FontWeight.w500,
                            ),
                          ),
                        ),
                        if (job.versionCount > 1) ...[
                          const SizedBox(width: 4),
                          Text(
                            '${job.versionCount} ver',
                            style: TextStyle(color: AppTheme.primary, fontSize: 10, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ],
                    ),
                    AuditMicroLine(
                      padding: const EdgeInsets.only(top: 3),
                      fontSize: 9.5,
                      color: textSecondary.withValues(alpha: 0.85),
                      text: buildAuditSummary(
                        createdAt: job.queuedAt,
                        completedAt: job.completedAt,
                        updatedAt: job.updatedAt,
                        createdVerb: 'Created',
                        updatedVerb: 'Updated',
                        isRevised: job.isRevision,
                        revisionCount: job.revisionCount,
                        showOriginBadgeForVideo: true,
                      ),
                    ),
                    if (job.isFailed && job.errorMessage != null) ...[
                      const SizedBox(height: 5),
                      Text(
                        job.isQuotaExhausted
                            ? (job.progressMessage ??
                                'AI credits exhausted. Switch account or wait until your limit refreshes.')
                            : errorText(job.errorMessage!),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: job.isQuotaExhausted ? AppTheme.warning : AppTheme.error,
                          fontSize: 10.5,
                        ),
                      ),
                    ],
                    if (job.isActive && onCancel != null) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: isCancelling ? null : onCancel,
                          style: TextButton.styleFrom(
                            foregroundColor: textSecondary,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            minimumSize: const Size(0, 28),
                          ),
                          child: Text(
                            isCancelling ? 'Cancelling...' : 'Cancel',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                      ),
                    ] else if (job.canContinue) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: isResuming ? null : () => resumeOrSwitchAccountForJob(context, ref, job),
                              icon: isResuming
                                  ? const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                    )
                                  : Icon(
                                      job.isQuotaExhausted ? Icons.swap_horiz_rounded : Icons.play_arrow_rounded,
                                      size: 14,
                                    ),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  isResuming
                                      ? 'Resuming...'
                                      : (job.isQuotaExhausted ? 'Switch ID & Continue' : 'Continue Video'),
                                  maxLines: 1,
                                  softWrap: false,
                                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: job.isQuotaExhausted ? AppTheme.warning : AppTheme.primary,
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              ),
                            ),
                          ),
                          if (onDismiss != null && job.isFailed) ...[
                            const SizedBox(width: 4),
                            IconButton(
                              tooltip: 'Dismiss',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                              padding: EdgeInsets.zero,
                              icon: Icon(Icons.close_rounded, size: 17, color: textSecondary),
                              onPressed: onDismiss,
                            ),
                          ],
                        ],
                      ),
                    ] else if (job.isCompleted && job.outputVideoUrl != null) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () => VideoRenderPlayerScreen.open(context, job),
                              icon: const Icon(Icons.play_arrow_rounded, size: 16),
                              label: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text('Watch Video', maxLines: 1, softWrap: false),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.success,
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            key: Key('studio.renderCardMore.${job.id}'),
                            tooltip: 'Actions & Versions',
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                            padding: EdgeInsets.zero,
                            icon: Icon(Icons.more_horiz_rounded, color: textSecondary, size: 19),
                            onPressed: () => _openActionsSheet(context),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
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
