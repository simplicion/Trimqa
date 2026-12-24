import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';

/// First-time bottom sheet shown when a user taps "2D Animation Video"
/// and has not connected Claude Code or Google Antigravity yet.
class AgentProviderSheet extends ConsumerWidget {
  const AgentProviderSheet({super.key});

  static Future<bool?> show(BuildContext context) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AgentProviderSheet(),
    );
  }

  Future<void> _select(BuildContext context, WidgetRef ref, VideoAgentProvider provider) async {
    final linked = await AgentConnectFlowSheet.show(context, provider: provider);
    if (linked == true && context.mounted) {
      ref.invalidate(videoAgentAccountsProvider);
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 28,
      ),
      decoration: const BoxDecoration(
        color: Color(0xFF0F172A),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              const Icon(Icons.auto_awesome_rounded, color: Color(0xFF38BDF8), size: 24),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Choose your 2D Video Engine',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: Colors.white),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white54),
                onPressed: () => Navigator.of(context).pop(false),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '2D animation videos are built on our cloud render server using your own AI account. Pick one to get started — you can switch anytime in Settings.',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade400, height: 1.4),
          ),
          const SizedBox(height: 18),
          _ProviderCard(
            title: VideoAgentProvider.claudeCode.displayName,
            subtitle: VideoAgentProvider.claudeCode.subtitle,
            icon: Icons.terminal_rounded,
            accent: const Color(0xFFD97757),
            onTap: () => _select(context, ref, VideoAgentProvider.claudeCode),
          ),
          const SizedBox(height: 12),
          _ProviderCard(
            title: VideoAgentProvider.antigravity.displayName,
            subtitle: VideoAgentProvider.antigravity.subtitle,
            icon: Icons.rocket_launch_rounded,
            accent: const Color(0xFF38BDF8),
            onTap: () => _select(context, ref, VideoAgentProvider.antigravity),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.lock_outline_rounded, size: 18, color: Color(0xFF10B981)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Strict account isolation: your session is encrypted and mounted inside a private container used only to render your own videos.',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade300, height: 1.35),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProviderCard extends StatelessWidget {
  const _ProviderCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: accent.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: accent, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios_rounded, size: 16, color: accent),
          ],
        ),
      ),
    );
  }
}
