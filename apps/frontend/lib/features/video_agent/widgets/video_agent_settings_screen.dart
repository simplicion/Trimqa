import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';

/// Settings screen to manage, switch, reconnect, or disconnect
/// the user's isolated Claude Code and Google Antigravity accounts.
class VideoAgentSettingsScreen extends ConsumerWidget {
  const VideoAgentSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncSnap = ref.watch(videoAgentAccountsProvider);

    return Scaffold(
      backgroundColor: const Color(0xFF020617),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        title: const Text('2D Video Engine'),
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
        data: (snapshot) => ListView(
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
            const SizedBox(height: 16),
            for (final provider in VideoAgentProvider.values) ...[
              _AccountTile(account: snapshot.accountFor(provider)),
              const SizedBox(height: 12),
            ],
          ],
        ),
      ),
    );
  }
}

class _AccountTile extends ConsumerWidget {
  const _AccountTile({required this.account});

  final VideoAgentAccount account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isClaude = account.provider == VideoAgentProvider.claudeCode;
    final accent = isClaude ? const Color(0xFFD97757) : const Color(0xFF38BDF8);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: account.isDefault ? accent : Colors.white12,
          width: account.isDefault ? 1.5 : 1,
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
              if (account.isDefault)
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
