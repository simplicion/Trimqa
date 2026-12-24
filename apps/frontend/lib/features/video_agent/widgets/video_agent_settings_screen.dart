import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';
import 'editing_style_sheet.dart';

/// Settings screen to manage, switch, reconnect, or disconnect
/// isolated Claude Code / Google Antigravity accounts and inspect live AI credit/usage telemetry.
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

    return Scaffold(
      backgroundColor: const Color(0xFF020617),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        title: const Text('2D Video Engine & Credits'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh usage & quota',
            onPressed: () => ref.invalidate(videoAgentAccountsProvider),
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
                Text('Failed to load engines: $err', style: const TextStyle(color: Colors.white70)),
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
            onRefresh: () async => ref.invalidate(videoAgentAccountsProvider),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.shield_outlined, color: Color(0xFF10B981)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Each linked account is AES-256-GCM encrypted and isolated strictly to your own video render jobs.',
                          style: TextStyle(fontSize: 12.5, color: Colors.grey.shade300, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0F172A), Color(0xFF172554)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF38BDF8).withValues(alpha: 0.3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.bar_chart_rounded, color: Color(0xFF38BDF8), size: 18),
                          SizedBox(width: 8),
                          Text(
                            'Your AI Credits & Render Usage',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14.5),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          _UsageMetricTile(label: 'Videos Ready', value: '${summary.jobsCompleted}'),
                          _UsageMetricTile(label: 'Total Runs', value: '${summary.jobsTotal}'),
                          _UsageMetricTile(
                            label: 'Output Length',
                            value: _formatSeconds(summary.renderDurationSec),
                          ),
                          _UsageMetricTile(
                            label: 'Server Time',
                            value: _formatSeconds(summary.computeDurationSec),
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
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.palette_rounded, color: Color(0xFF38BDF8)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'My Editing Styles & Reference Videos',
                                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                              ),
                              Text(
                                'Create unlimited custom styles with MP4 references & AI style memory',
                                style: TextStyle(color: Colors.grey.shade400, fontSize: 11.5),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded, color: Colors.white54),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                for (final provider in VideoAgentProvider.values) ...[
                  _AccountTile(
                    account: snapshot.accountFor(provider),
                    formatSeconds: _formatSeconds,
                  ),
                  const SizedBox(height: 12),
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
  const _UsageMetricTile({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: Colors.grey.shade400, fontSize: 11)),
        ],
      ),
    );
  }
}

class _AccountTile extends ConsumerWidget {
  const _AccountTile({required this.account, required this.formatSeconds});

  final VideoAgentAccount account;
  final String Function(int) formatSeconds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isClaude = account.provider == VideoAgentProvider.claudeCode;
    final accent = isClaude ? const Color(0xFFD97757) : const Color(0xFF38BDF8);
    final isExhausted = account.connected && account.isQuotaActivelyExhausted;
    final resetLabel = account.quotaResetLabel;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isExhausted
              ? const Color(0xFFF59E0B)
              : (account.isDefault ? accent : Colors.white12),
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
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    Text(
                      account.connected
                          ? (account.accountLabel ?? 'Connected (${account.authMode ?? "session"})')
                          : account.status,
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                    ),
                  ],
                ),
              ),
              if (isExhausted)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    resetLabel != null ? 'Resets in $resetLabel' : 'Credits Out',
                    style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                )
              else if (account.isDefault)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.2),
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
                color: const Color(0xFF451A03),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                resetLabel != null
                    ? 'This ID hit its AI usage limit. You can resume cleanly once credits refresh in $resetLabel, or sign in with another ID right now.'
                    : 'This ID hit its AI usage limit. Sign in with another ID right now or wait for credits to refresh.',
                style: TextStyle(color: Colors.amber.shade100, fontSize: 12, height: 1.35),
              ),
            ),
          ],
          if (account.usage.jobsTotal > 0) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                _UsageMetricTile(label: 'Ready', value: '${account.usage.jobsCompleted}/${account.usage.jobsTotal}'),
                _UsageMetricTile(label: 'Quota Hits', value: '${account.usage.jobsQuotaPaused}'),
                _UsageMetricTile(label: 'Video Out', value: formatSeconds(account.usage.renderDurationSec)),
                _UsageMetricTile(label: 'Compute', value: formatSeconds(account.usage.computeDurationSec)),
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
                  style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.black),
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
                      backgroundColor: const Color(0xFFF59E0B),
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
                  style: TextButton.styleFrom(foregroundColor: const Color(0xFFF87171)),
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
