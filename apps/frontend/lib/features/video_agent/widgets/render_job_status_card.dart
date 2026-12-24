import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/video_agent_models.dart';
import 'video_job_actions.dart';
import 'video_render_player_screen.dart';

/// Displays live progress, checkpoint resume, or completed R2 playback actions for a 2D render job.
class RenderJobStatusCard extends ConsumerWidget {
  const RenderJobStatusCard({
    super.key,
    required this.job,
    this.onRevise,
    this.onCancel,
  });

  final VideoRenderJob job;
  final VoidCallback? onRevise;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statusColor = job.isCompleted
        ? const Color(0xFF10B981)
        : job.isFailed
            ? const Color(0xFFEF4444)
            : const Color(0xFF38BDF8);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: statusColor.withValues(alpha: 0.45)),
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
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  job.stageLabel,
                  style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
              Text(
                job.provider.displayName,
                style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            job.prompt,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
          if (job.isActive) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: job.progressPercent > 0 ? job.progressPercent / 100.0 : null,
                backgroundColor: Colors.white12,
                color: statusColor,
                minHeight: 5,
              ),
            ),
            if (job.progressMessage != null) ...[
              const SizedBox(height: 6),
              Text(job.progressMessage!, style: TextStyle(color: Colors.grey.shade400, fontSize: 11.5)),
            ],
            if (onCancel != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: onCancel,
                  style: TextButton.styleFrom(foregroundColor: Colors.grey.shade400),
                  child: const Text('Cancel'),
                ),
              ),
            ],
          ],
          if (job.isFailed && job.errorMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              job.isQuotaExhausted
                  ? (job.progressMessage ?? 'AI credits exhausted. Switch account or wait until quota refreshes.')
                  : job.errorMessage!,
              style: TextStyle(
                color: job.isQuotaExhausted ? const Color(0xFFFBBF24) : const Color(0xFFF87171),
                fontSize: 12,
              ),
            ),
          ],
          if (job.canContinue) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                if (job.hasSourceBundle)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      'Checkpoint Saved',
                      style: TextStyle(color: Color(0xFF34D399), fontSize: 10.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                const Spacer(),
                ElevatedButton.icon(
                  onPressed: () => resumeOrSwitchAccountForJob(context, ref, job),
                  icon: Icon(
                    job.isQuotaExhausted ? Icons.swap_horiz_rounded : Icons.play_arrow_rounded,
                    size: 16,
                  ),
                  label: Text(
                    job.isQuotaExhausted ? 'Switch ID & Continue' : 'Continue Video',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: job.isQuotaExhausted ? const Color(0xFFF59E0B) : const Color(0xFF2563EB),
                    foregroundColor: job.isQuotaExhausted ? Colors.black : Colors.white,
                    visualDensity: VisualDensity.compact,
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
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => VideoRenderPlayerScreen(job: job)),
                      );
                    },
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Watch Video'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.black,
                    ),
                  ),
                ),
                if (onRevise != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: onRevise,
                    icon: const Icon(Icons.edit_rounded, size: 16),
                    label: const Text('Revise'),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}
