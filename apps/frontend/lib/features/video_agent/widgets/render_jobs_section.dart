import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';
import 'render_job_status_card.dart';
import 'video_agent_settings_screen.dart';
import 'video_render_player_screen.dart';

/// Shows centralized Antigravity & Claude connection management + live progress cards on Studio.
class RenderJobsSection extends ConsumerStatefulWidget {
  const RenderJobsSection({super.key});

  @override
  ConsumerState<RenderJobsSection> createState() => _RenderJobsSectionState();
}

class _RenderJobsSectionState extends ConsumerState<RenderJobsSection> {
  Timer? _pollTimer;

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  void _syncPolling(List<VideoRenderJob> jobs) {
    final hasActive = jobs.any((j) => j.isActive);
    if (hasActive && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        if (!mounted) return;
        ref.invalidate(videoRenderJobsProvider);
      });
    } else if (!hasActive && _pollTimer != null) {
      _pollTimer?.cancel();
      _pollTimer = null;
      ref.invalidate(videoAgentAccountsProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accountsSnap = ref.watch(videoAgentAccountsProvider).valueOrNull;
    final asyncJobs = ref.watch(videoRenderJobsProvider);
    final jobs = asyncJobs.valueOrNull ?? const <VideoRenderJob>[];

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncPolling(jobs);
    });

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
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const VideoAgentSettingsScreen()),
                ),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const Text('AI 2D Studio', style: TextStyle(fontSize: 12)),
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
          child: _CentralProviderCard(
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
          child: _CentralProviderCard(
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

class _CentralProviderCard extends ConsumerWidget {
  const _CentralProviderCard({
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isConnected = account.connected;
    final isExhausted = isConnected && account.isQuotaActivelyExhausted;

    final statusColor = !isConnected
        ? textSecondary
        : (isExhausted ? AppTheme.warning : AppTheme.success);

    final statusText = !isConnected
        ? 'Disconnected'
        : isExhausted
            ? (account.quotaResetLabel != null ? 'Reset ${account.quotaResetLabel}' : 'Credits exhausted')
            : '${account.usage.jobsCompleted} videos · Connected';

    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => VideoAgentSettingsScreen(focusProvider: account.provider),
        ),
      ),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isExhausted
                ? AppTheme.warning.withValues(alpha: 0.5)
                : (account.isDefault && isConnected ? accent.withValues(alpha: 0.5) : border),
          ),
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
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textPrimary),
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 16, color: textSecondary),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              statusText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: statusColor),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 30,
              child: isConnected
                  ? OutlinedButton(
                      onPressed: () async {
                        final ok = await confirm(
                          context,
                          title: 'Disconnect $label?',
                          message: 'Stops future cloud renders using this account until reconnected.',
                          action: 'Disconnect',
                          destructive: true,
                        );
                        if (!ok) return;
                        await ref.read(videoAgentApiProvider).disconnect(account.provider);
                        ref.invalidate(videoAgentAccountsProvider);
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.error,
                        side: BorderSide(color: AppTheme.error.withValues(alpha: 0.4)),
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('Disconnect', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                    )
                  : ElevatedButton(
                      onPressed: () async {
                        final ok = await AgentConnectFlowSheet.show(context, provider: account.provider);
                        if (ok == true) ref.invalidate(videoAgentAccountsProvider);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('Connect', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
