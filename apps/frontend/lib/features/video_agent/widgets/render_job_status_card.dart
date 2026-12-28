import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/optimistic_ui.dart';
import '../../../core/services/install_referrer_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/util/audit_timestamps.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import 'video_job_actions.dart';
import 'video_render_player_screen.dart';

/// Displays live progress with exact percentage, checkpoint resume, or completed R2 playback actions.
class RenderJobStatusCard extends ConsumerWidget {
  const RenderJobStatusCard({
    super.key,
    required this.job,
    this.onRevise,
    this.onCancel,
    this.onDismiss,
    this.onDeleteHistory,
    this.onDeleteCheckpoint,
  });

  final VideoRenderJob job;
  final VoidCallback? onRevise;
  final VoidCallback? onCancel;
  final VoidCallback? onDismiss;
  final VoidCallback? onDeleteHistory;
  final VoidCallback? onDeleteCheckpoint;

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

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: job.isActive ? statusColor.withValues(alpha: 0.5) : border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                job.isCompleted
                    ? Icons.check_circle_rounded
                    : job.isFailed
                        ? Icons.error_outline_rounded
                        : Icons.hourglass_top_rounded,
                color: statusColor,
                size: 19,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        job.stageLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                    if (job.isRevision) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'Revised',
                          style: TextStyle(color: AppTheme.primary, fontSize: 10, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (job.isActive) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$pct%',
                    style: TextStyle(color: statusColor, fontSize: 11.5, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
              Text(
                job.provider.displayName,
                style: TextStyle(color: textSecondary, fontSize: 11),
              ),
              if (onDismiss != null && job.isFailed)
                IconButton(
                  tooltip: 'Dismiss',
                  icon: Icon(Icons.close_rounded, size: 17, color: textSecondary),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  onPressed: onDismiss,
                ),
              if (onDeleteCheckpoint != null || onDeleteHistory != null)
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert_rounded, size: 18, color: textSecondary),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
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
                        child: Text('Delete history entry', style: TextStyle(color: AppTheme.error)),
                      ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            job.prompt,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: textPrimary, fontSize: 13),
          ),
          AuditMicroLine(
            padding: const EdgeInsets.only(top: 5),
            fontSize: 10,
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
          if (job.isActive) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: pct > 0 ? pct / 100.0 : null,
                backgroundColor: border,
                color: statusColor,
                minHeight: 6,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    job.progressMessage != null && job.progressMessage!.trim().isNotEmpty
                        ? humanizeTechnicalText(job.progressMessage!)
                        : 'Creating your video...',
                    style: TextStyle(color: textSecondary, fontSize: 11.5),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (onCancel != null)
                  TextButton(
                    onPressed: isCancelling ? null : onCancel,
                    style: TextButton.styleFrom(
                      foregroundColor: textSecondary,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(isCancelling ? 'Cancelling...' : 'Cancel', style: const TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ],
          if (job.isFailed && job.errorMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              job.isQuotaExhausted
                  ? (job.progressMessage ?? 'AI credits exhausted. Switch account or wait until your limit refreshes.')
                  : errorText(job.errorMessage!),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: job.isQuotaExhausted ? AppTheme.warning : AppTheme.error,
                fontSize: 12,
              ),
            ),
          ],
          if (job.canContinue) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (job.hasSourceBundle)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.success.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Progress Saved',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(color: AppTheme.success, fontSize: 10.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                ElevatedButton.icon(
                  onPressed: isResuming ? null : () => resumeOrSwitchAccountForJob(context, ref, job),
                  icon: isResuming
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : Icon(
                          job.isQuotaExhausted ? Icons.swap_horiz_rounded : Icons.play_arrow_rounded,
                          size: 16,
                        ),
                  label: Text(
                    isResuming
                        ? 'Resuming...'
                        : (job.isQuotaExhausted ? 'Switch ID & Continue' : 'Continue Video'),
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: job.isQuotaExhausted ? AppTheme.warning : AppTheme.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  ),
                ),
              ],
            ),
          ],
          if (job.isCompleted && job.outputVideoUrl != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => VideoRenderPlayerScreen.open(context, job),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Watch Video', maxLines: 1, softWrap: false),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.success,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                  ),
                ),
                if (onRevise != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: onRevise,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    icon: const Icon(Icons.edit_rounded, size: 16),
                    label: const Text('Revise', maxLines: 1, softWrap: false),
                  ),
                ],
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Share smart video link',
                  icon: const Icon(Icons.share_rounded),
                  onPressed: () => ShareLinkHelper.shareTarget(
                    context: context,
                    ref: ref,
                    targetType: 'video_render',
                    targetId: job.id,
                    projectId: job.projectId,
                    title: job.socialTitle ?? job.socialCaption ?? '2D Animation made with Trimqa',
                    subtitle: job.socialCaption,
                    previewImageUrl: job.outputThumbnailUrl,
                    mediaUrl: job.outputVideoUrl,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
