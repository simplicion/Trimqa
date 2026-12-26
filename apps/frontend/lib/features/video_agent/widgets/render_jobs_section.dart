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
    final asyncAccounts = ref.watch(videoAgentAccountsProvider);
    final accountsSnap = asyncAccounts.valueOrNull;
    final asyncJobs = ref.watch(optimisticVideoRenderJobsProvider);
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
        ] else if (asyncAccounts.hasError) ...[
          const SizedBox(height: 10),
          InkWell(
            onTap: () => ref.invalidate(videoAgentAccountsProvider),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.isLightOf(context) ? const Color(0xFFFFFFFF) : const Color(0xFF121214),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppTheme.isLightOf(context) ? const Color(0xFFE4E4E7) : const Color(0xFF27272A),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.cloud_off_rounded, size: 16, color: AppTheme.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Claude & Antigravity · Tap to reload status',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                    ),
                  ),
                  Icon(Icons.refresh_rounded, size: 16, color: AppTheme.primary),
                ],
              ),
            ),
          ),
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
              onCancel: job.isActive ? () => confirmAndCancelVideoJobOptimistically(context, ref, job) : null,
              onRevise: job.isCompleted
                  ? () => VideoRenderPlayerScreen.open(context, job)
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

    final ordered = [
      VideoAgentProvider.antigravity,
      VideoAgentProvider.claudeCode,
      VideoAgentProvider.devin,
    ]..sort((a, b) {
        final accA = snapshot.accountFor(a);
        final accB = snapshot.accountFor(b);
        if (accA.connected != accB.connected) {
          return accA.connected ? -1 : 1; // Connected first, disconnected last
        }
        if (accA.isDefault != accB.isDefault) {
          return accA.isDefault ? -1 : 1;
        }
        return 0;
      });

    return SingleChildScrollView(
      key: const Key('studio.providerStrip'),
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < ordered.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              SizedBox(
                width: 176,
                child: _CentralProviderCard(
                  label: ordered[i].shortLabel,
                  account: snapshot.accountFor(ordered[i]),
                  accent: ordered[i].accentColor,
                  surface: surface,
                  border: border,
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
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
    final accountId = account.accountLabel?.trim();
    final showAccountId = isConnected && accountId != null && accountId.isNotEmpty;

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
            if (showAccountId) ...[
              const SizedBox(height: 2),
              Text(
                accountId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.5, color: textSecondary),
              ),
            ],
            if (!isConnected) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () async {
                    final ok = await AgentConnectFlowSheet.show(context, provider: account.provider);
                    if (ok == true) ref.invalidate(videoAgentAccountsProvider);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  child: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Connect',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
