import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';
import 'editing_style_sheet.dart';
import 'render_job_status_card.dart';
import 'video_render_player_screen.dart';

/// Settings screen to manage, switch, reconnect, or disconnect
/// isolated Claude Code / Google Antigravity accounts, inspect AI credits & usage,
/// and review/resume past render jobs and checkpoints.
class VideoAgentSettingsScreen extends ConsumerWidget {
  const VideoAgentSettingsScreen({super.key});

  String _formatSeconds(int sec) {
    if (sec <= 0) return '0s';
    final mins = sec ~/ 60;
    final rem = sec % 60;
    if (mins == 0) return '${rem}s';
    return rem == 0 ? '${mins}m' : '${mins}m ${rem}s';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncSnap = ref.watch(videoAgentAccountsProvider);
    final jobs = ref.watch(videoRenderJobsProvider).valueOrNull ?? const <VideoRenderJob>[];
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFF8FAFC) : const Color(0xFF09090B);
    final surface = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surfaceElevated = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        foregroundColor: textPrimary,
        title: const Text('2D Video Engine & Credits'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh usage & quota',
            onPressed: () {
              ref.invalidate(videoAgentAccountsProvider);
              ref.invalidate(videoRenderJobsProvider);
            },
          ),
        ],
      ),
      body: asyncSnap.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Failed to load engines: $err', style: TextStyle(color: textSecondary)),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: () => ref.invalidate(videoAgentAccountsProvider),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
        data: (snapshot) {
          final summary = snapshot.usageSummary;
          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(videoAgentAccountsProvider);
              ref.invalidate(videoRenderJobsProvider);
            },
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: border),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.shield_outlined, color: AppTheme.success),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Each linked account is AES-256-GCM encrypted and isolated strictly to your own video render jobs.',
                          style: TextStyle(fontSize: 12.5, color: textSecondary, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: surfaceElevated,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.bar_chart_rounded, color: AppTheme.primary, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            'Your AI Credits & Render Usage',
                            style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 14.5),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          _UsageMetricTile(label: 'Videos Ready', value: '${summary.jobsCompleted}', textPrimary: textPrimary, textSecondary: textSecondary),
                          _UsageMetricTile(label: 'Total Runs', value: '${summary.jobsTotal}', textPrimary: textPrimary, textSecondary: textSecondary),
                          _UsageMetricTile(
                            label: 'Output Length',
                            value: _formatSeconds(summary.renderDurationSec),
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                          _UsageMetricTile(
                            label: 'Server Time',
                            value: _formatSeconds(summary.computeDurationSec),
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                InkWell(
                  onTap: () => EditingStylesManagerSheet.show(context),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: border),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.palette_rounded, color: AppTheme.primary),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'My Editing Styles & Reference Videos',
                                style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 14),
                              ),
                              Text(
                                'Create unlimited custom styles with MP4 references & AI style memory',
                                style: TextStyle(color: textSecondary, fontSize: 11.5),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: textSecondary),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                for (final provider in VideoAgentProvider.values) ...[
                  _AccountTile(
                    account: snapshot.accountFor(provider),
                    formatSeconds: _formatSeconds,
                    surface: surface,
                    border: border,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                  ),
                  const SizedBox(height: 12),
                ],
                if (jobs.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Render History & Checkpoints',
                    style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  const SizedBox(height: 10),
                  for (final job in jobs.take(10)) ...[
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
            ),
          );
        },
      ),
    );
  }
}

class _UsageMetricTile extends StatelessWidget {
  const _UsageMetricTile({
    required this.label,
    required this.value,
    required this.textPrimary,
    required this.textSecondary,
  });
  final String label;
  final String value;
  final Color textPrimary;
  final Color textSecondary;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: textSecondary, fontSize: 11)),
        ],
      ),
    );
  }
}

class _AccountTile extends ConsumerWidget {
  const _AccountTile({
    required this.account,
    required this.formatSeconds,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
  });

  final VideoAgentAccount account;
  final String Function(int) formatSeconds;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isClaude = account.provider == VideoAgentProvider.claudeCode;
    final accent = isClaude ? const Color(0xFFD97757) : AppTheme.primary;
    final isExhausted = account.connected && account.isQuotaActivelyExhausted;
    final resetLabel = account.quotaResetLabel;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isExhausted ? AppTheme.warning : (account.isDefault ? accent : border),
          width: (isExhausted || account.isDefault) ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(isClaude ? Icons.terminal_rounded : Icons.rocket_launch_rounded, color: accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      account.provider.displayName,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: textPrimary),
                    ),
                    Text(
                      account.connected
                          ? (account.accountLabel ?? 'Connected (${account.authMode ?? "session"})')
                          : account.status,
                      style: TextStyle(fontSize: 12, color: textSecondary),
                    ),
                  ],
                ),
              ),
              if (isExhausted)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.warning.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    resetLabel != null ? 'Resets in $resetLabel' : 'Credits Out',
                    style: TextStyle(color: AppTheme.warning, fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                )
              else if (account.isDefault)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text('Default', style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.bold)),
                ),
            ],
          ),
          if (isExhausted) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.warning.withValues(alpha: 0.35)),
              ),
              child: Text(
                resetLabel != null
                    ? 'This ID hit its AI usage limit. You can resume cleanly once credits refresh in $resetLabel, or sign in with another ID right now.'
                    : 'This ID hit its AI usage limit. Sign in with another ID right now or wait for credits to refresh.',
                style: TextStyle(color: textPrimary, fontSize: 12, height: 1.35),
              ),
            ),
          ],
          if (account.usage.jobsTotal > 0) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                _UsageMetricTile(label: 'Ready', value: '${account.usage.jobsCompleted}/${account.usage.jobsTotal}', textPrimary: textPrimary, textSecondary: textSecondary),
                _UsageMetricTile(label: 'Quota Hits', value: '${account.usage.jobsQuotaPaused}', textPrimary: textPrimary, textSecondary: textSecondary),
                _UsageMetricTile(label: 'Video Out', value: formatSeconds(account.usage.renderDurationSec), textPrimary: textPrimary, textSecondary: textSecondary),
                _UsageMetricTile(label: 'Compute', value: formatSeconds(account.usage.computeDurationSec), textPrimary: textPrimary, textSecondary: textSecondary),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!account.connected)
                ElevatedButton(
                  onPressed: () async {
                    final linked = await AgentConnectFlowSheet.show(context, provider: account.provider);
                    if (linked == true) ref.invalidate(videoAgentAccountsProvider);
                  },
                  style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
                  child: const Text('Connect'),
                )
              else ...[
                if (!account.isDefault)
                  OutlinedButton(
                    onPressed: () async {
                      await ref.read(videoAgentApiProvider).setDefault(account.provider);
                      ref.invalidate(videoAgentAccountsProvider);
                    },
                    child: const Text('Set Default'),
                  ),
                if (isExhausted)
                  ElevatedButton.icon(
                    onPressed: () async {
                      final linked = await AgentConnectFlowSheet.show(context, provider: account.provider);
                      if (linked == true) ref.invalidate(videoAgentAccountsProvider);
                    },
                    icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                    label: const Text('Switch / New ID'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.warning,
                      foregroundColor: Colors.black,
                    ),
                  )
                else
                  OutlinedButton(
                    onPressed: () async {
                      final linked = await AgentConnectFlowSheet.show(context, provider: account.provider);
                      if (linked == true) ref.invalidate(videoAgentAccountsProvider);
                    },
                    child: const Text('Reconnect'),
                  ),
                TextButton(
                  onPressed: () async {
                    await ref.read(videoAgentApiProvider).disconnect(account.provider);
                    ref.invalidate(videoAgentAccountsProvider);
                  },
                  style: TextButton.styleFrom(foregroundColor: AppTheme.error),
                  child: const Text('Disconnect'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
