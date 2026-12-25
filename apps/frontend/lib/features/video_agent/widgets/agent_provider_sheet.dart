import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';

/// First-time bottom sheet shown when a user taps "2D Animation Video"
/// and has not connected Claude Code or Google Antigravity yet.
class AgentProviderSheet extends ConsumerWidget {
  const AgentProviderSheet({super.key, this.projectId});

  final String? projectId;

  static Future<bool?> show(BuildContext context, {String? projectId}) {
    return showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => AgentProviderSheet(projectId: projectId),
    );
  }

  Future<void> _select(BuildContext context, WidgetRef ref, VideoAgentProvider provider) async {
    final linked = await AgentConnectFlowSheet.show(
      context,
      provider: provider,
      projectId: projectId ?? ref.read(activeVideoAgentProjectIdProvider),
    );
    if (linked == true && context.mounted) {
      ref.invalidate(videoAgentAccountsProvider);
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final cardBg = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 24,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: AppTheme.primary, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Choose your 2D Video Engine',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                ),
              ),
              IconButton(
                icon: Icon(Icons.close_rounded, color: textSecondary),
                onPressed: () => Navigator.of(context).pop(false),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'AI motion videos are created securely using your own AI account. Pick one to connect — you can switch anytime.',
            style: TextStyle(fontSize: 13, color: textSecondary, height: 1.4),
          ),
          const SizedBox(height: 18),
          for (final p in [
            VideoAgentProvider.antigravity,
            VideoAgentProvider.claudeCode,
            VideoAgentProvider.devin,
          ]) ...[
            _ProviderCard(
              title: p.displayName,
              subtitle: p.subtitle,
              icon: p.icon,
              accent: p.accentColor,
              surfaceColor: cardBg,
              borderColor: border,
              textPrimary: textPrimary,
              textSecondary: textSecondary,
              onTap: () => _select(context, ref, p),
            ),
            const SizedBox(height: 10),
          ],
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lock_outline_rounded, size: 18, color: AppTheme.success),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Strict account isolation: your session is kept private and used only to create your own videos.',
                    style: TextStyle(fontSize: 12, color: textSecondary, height: 1.35),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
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
    required this.surfaceColor,
    required this.borderColor,
    required this.textPrimary,
    required this.textSecondary,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final Color surfaceColor;
  final Color borderColor;
  final Color textPrimary;
  final Color textSecondary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: surfaceColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: accent, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: textPrimary),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: textSecondary),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios_rounded, size: 15, color: textSecondary),
          ],
        ),
      ),
    );
  }
}
