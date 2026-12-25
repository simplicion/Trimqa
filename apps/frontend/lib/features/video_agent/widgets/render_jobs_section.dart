import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';
import 'render_job_status_card.dart';
import 'video_agent_settings_screen.dart';
import 'video_job_actions.dart';
import 'video_render_player_screen.dart';

/// Displays compact Antigravity & Claude AI credit progress bars directly below
/// Shoot / Edit a video on the Studio screen, plus LIVE active render progress (with exact %).
/// Failed / cancelled render history is kept out of Studio and housed in 2D Video Engine Settings.
class RenderJobsSection extends ConsumerStatefulWidget {
  const RenderJobsSection({super.key});

  @override
  ConsumerState<RenderJobsSection> createState() => _RenderJobsSectionState();
}

class _RenderJobsSectionState extends ConsumerState<RenderJobsSection> {
  Timer? _pollTimer;
  Set<String> _previouslyActiveIds = {};

  void _syncPolling(List<VideoRenderJob> jobs) {
    final activeIds = jobs.where((j) => j.isActive).map((j) => j.id).toSet();
    final newlyFinishedIds = _previouslyActiveIds.difference(activeIds);
    _previouslyActiveIds = activeIds;

    if (newlyFinishedIds.isNotEmpty && mounted) {
      ref.invalidate(videoAgentAccountsProvider);
      ref.invalidate(videoAgentStylesProvider);
      final finished = jobs.where((j) => newlyFinishedIds.contains(j.id)).firstOrNull;
      if (finished != null) {
        final messenger = ScaffoldMessenger.maybeOf(context);
        if (finished.isCompleted && finished.outputVideoUrl != null) {
          messenger?.showSnackBar(
            SnackBar(
              content: const Text('Your 2D video is ready!'),
              action: SnackBarAction(
                label: 'Watch',
                onPressed: () {
                  if (!mounted) return;
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => VideoRenderPlayerScreen(job: finished)),
                  );
                },
              ),
            ),
          );
        } else if (finished.isQuotaExhausted) {
          messenger?.showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF92400E),
              content: Text(
                finished.progressMessage ?? 'AI credits exhausted. Switch account or wait for quota reset.',
              ),
              action: SnackBarAction(
                label: 'Continue',
                textColor: const Color(0xFFFDE68A),
                onPressed: () {
                  if (mounted) resumeOrSwitchAccountForJob(context, ref, finished);
                },
              ),
            ),
          );
        }
      }
    }

    if (activeIds.isNotEmpty && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
        if (mounted) ref.invalidate(videoRenderJobsProvider);
      });
    } else if (activeIds.isEmpty && _pollTimer != null) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final asyncJobs = ref.watch(videoRenderJobsProvider);
    final accountsSnap = ref.watch(videoAgentAccountsProvider).valueOrNull;
    final jobs = asyncJobs.valueOrNull ?? const <VideoRenderJob>[];

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncPolling(jobs);
    });

    // Only surface live active renders + up to 2 most recent ready videos on Studio
    // (never show failed or cancelled clutter cards on the main Studio screen).
    final activeJobs = jobs.where((j) => j.isActive).toList();
    final recentCompleted = jobs.where((j) => j.isCompleted && j.outputVideoUrl != null).take(2).toList();
    final visible = [...activeJobs, ...recentCompleted];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (accountsSnap != null) ...[
          const SizedBox(height: 10),
          _EngineCreditsStrip(snapshot: accountsSnap),
        ],
        if (visible.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                activeJobs.isNotEmpty ? 'Rendering Now' : 'Ready AI Videos',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
              ),
              const Spacer(),
              IconButton(
                icon: Icon(Icons.refresh_rounded, size: 18, color: AppTheme.textSecondary),
                tooltip: 'Refresh',
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  ref.invalidate(videoRenderJobsProvider);
                  ref.invalidate(videoAgentAccountsProvider);
                },
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (final job in visible) ...[
            RenderJobStatusCard(
              job: job,
              onCancel: job.isActive
                  ? () async {
                      await ref.read(videoAgentApiProvider).cancelJob(job.id);
                      ref.invalidate(videoRenderJobsProvider);
                    }
                  : null,
              onRevise: job.isCompleted
                  ? () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => VideoRenderPlayerScreen(job: job)),
                      )
                  : null,
            ),
            const SizedBox(height: 10),
          ],
        ],
      ],
    );
  }
}

class _EngineCreditsStrip extends ConsumerWidget {
  const _EngineCreditsStrip({required this.snapshot});

  final VideoAgentAccountsSnapshot snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLight = AppTheme.isLightOf(context);
    final surface = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    final agy = snapshot.accountFor(VideoAgentProvider.antigravity);
    final claude = snapshot.accountFor(VideoAgentProvider.claudeCode);

    return Row(
      children: [
        Expanded(
          child: _CompactCreditBarCard(
            label: 'Antigravity',
            account: agy,
            accent: AppTheme.primary,
            surface: surface,
            border: border,
            textPrimary: textPrimary,
            textSecondary: textSecondary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _CompactCreditBarCard(
            label: 'Claude',
            account: claude,
            accent: const Color(0xFFD97757),
            surface: surface,
            border: border,
            textPrimary: textPrimary,
            textSecondary: textSecondary,
          ),
        ),
      ],
    );
  }
}

class _CompactCreditBarCard extends ConsumerWidget {
  const _CompactCreditBarCard({
    required this.label,
    required this.account,
    required this.accent,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
  });

  final String label;
  final VideoAgentAccount account;
  final Color accent;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;

  double _creditFraction() {
    if (!account.connected) return 0.0;
    if (!account.isQuotaActivelyExhausted) {
      // Reflect quota health cleanly without clutter
      final hits = account.usage.jobsQuotaPaused;
      return (1.0 - (hits * 0.1).clamp(0.0, 0.35));
    }
    final remSec = account.quotaResetAt != null
        ? account.quotaResetAt!.difference(DateTime.now()).inSeconds
        : (account.quotaRemainingSeconds ?? 0);
    // Longer waits show near-zero left; close resets fill up toward ready
    if (remSec <= 0) return 1.0;
    const maxWindowSec = 5 * 3600;
    return (1.0 - (remSec / maxWindowSec).clamp(0.05, 0.96)).clamp(0.04, 0.95);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isExhausted = account.connected && account.isQuotaActivelyExhausted;
    final barColor = !account.connected
        ? textSecondary.withValues(alpha: 0.3)
        : (isExhausted ? AppTheme.warning : AppTheme.success);
    final statusText = !account.connected
        ? 'Not linked'
        : isExhausted
            ? (account.quotaResetLabel != null ? 'Reset ${account.quotaResetLabel}' : '0% left')
            : 'Ready';

    return InkWell(
      onTap: () async {
        if (!account.connected) {
          final ok = await AgentConnectFlowSheet.show(context, provider: account.provider);
          if (ok == true) ref.invalidate(videoAgentAccountsProvider);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const VideoAgentSettingsScreen()),
          );
        }
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: isExhausted ? AppTheme.warning.withValues(alpha: 0.5) : border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: textPrimary),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    statusText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: !account.connected ? textSecondary : (isExhausted ? AppTheme.warning : AppTheme.success),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: _creditFraction(),
                minHeight: 5,
                backgroundColor: border,
                color: barColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
