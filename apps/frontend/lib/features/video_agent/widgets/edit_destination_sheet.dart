import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/vault_item.dart';
import '../../studio/studio_feature_flags.dart';
import '../providers/video_agent_providers.dart';
import 'create_2d_video_sheet.dart' show Create2dInputMode;

/// Shared choice sheet shown after shooting a clip or tapping "Edit Video"
/// in Studio / Library so users can route to either:
/// 1) The on-device Timeline Editor, OR
/// 2) The AI 2D Motion Studio (Claude Code & Antigravity).
Future<void> showEditDestinationSheet(
  BuildContext context,
  WidgetRef ref, {
  required VoidCallback onOpenTimelineEditor,
  String? localVideoPath,
  List<VaultItem>? initialLibraryItems,
  String? projectId,
  String? pieceId,
  String? initialPrompt,
  int? initialDurationSec,
}) async {
  final isLight = AppTheme.isLightOf(context);
  final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
  final cardBg = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
  final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
  final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
  final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

  final choice = await showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (ctx) => Container(
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.of(ctx).padding.bottom + 24,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Choose Video Editor',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            localVideoPath != null
                ? 'Edit this clip locally or enhance it with AI motion studio.'
                : 'Pick a clip from your device or start a new cloud AI video.',
            style: TextStyle(fontSize: 12.5, color: textSecondary),
          ),
          const SizedBox(height: 16),
          _EditorChoiceCard(
            icon: Icons.movie_edit,
            accent: StudioFeatureFlags.timelineEditor ? AppTheme.success : AppTheme.textMuted,
            surfaceColor: cardBg,
            borderColor: border,
            textPrimary: textPrimary,
            textSecondary: textSecondary,
            title: 'Video Editor',
            subtitle: StudioFeatureFlags.timelineEditor
                ? 'Trim clips, split cuts, color filters & fast device export.'
                : 'Multi-track cuts & device export are coming soon.',
            badgeText: StudioFeatureFlags.timelineEditor ? null : 'Coming Soon',
            onTap: () {
              if (StudioFeatureFlags.timelineEditor) {
                Navigator.of(ctx).pop('timeline');
              } else {
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Video Editor is coming soon. Use AI 2D Studio instead.'),
                  ),
                );
              }
            },
          ),
          const SizedBox(height: 10),
          _EditorChoiceCard(
            icon: Icons.auto_awesome_motion_rounded,
            accent: AppTheme.primary,
            surfaceColor: cardBg,
            borderColor: border,
            textPrimary: textPrimary,
            textSecondary: textSecondary,
            title: 'AI 2D Studio',
            subtitle: 'Claude Code, Antigravity & Devin',
            onTap: () => Navigator.of(ctx).pop('ai_cli'),
          ),
          if (localVideoPath == null || localVideoPath.isEmpty) ...[
            const SizedBox(height: 10),
            Center(
              child: TextButton.icon(
                onPressed: () => Navigator.of(ctx).pop('ai_scratch'),
                icon: Icon(Icons.edit_note_rounded, size: 18, color: textSecondary),
                label: Text(
                  'Or create AI video from prompt (no clip)',
                  style: TextStyle(fontSize: 12.5, color: textSecondary, fontWeight: FontWeight.w500),
                ),
              ),
            ),
          ],
        ],
      ),
    ),
  );

  if (!context.mounted || choice == null) return;

  if (choice == 'timeline') {
    onOpenTimelineEditor();
    return;
  }

  if (choice == 'ai_scratch') {
    await open2dAnimationFlow(
      context,
      ref,
      projectId: projectId,
      calendarPieceId: pieceId,
      initialPrompt: initialPrompt,
      initialDurationSec: initialDurationSec ?? 60,
      initialInputMode: Create2dInputMode.script,
    );
    return;
  }

  final clipPath = localVideoPath;
  if ((clipPath == null || clipPath.isEmpty) &&
      (initialLibraryItems == null || initialLibraryItems.isEmpty)) {
    await open2dAnimationFlow(
      context,
      ref,
      projectId: projectId,
      calendarPieceId: pieceId,
      initialPrompt: initialPrompt,
      initialVoiceMode: 'original_audio',
      initialInputMode: Create2dInputMode.video,
    );
    return;
  }

  await open2dAnimationFlow(
    context,
    ref,
    projectId: projectId,
    calendarPieceId: pieceId,
    initialPrompt: initialPrompt ??
        'Enhance my attached video clip with crisp 2D motion graphics, dynamic hook framing, animated visual callout cards, synchronized high-contrast captions, and subtle background pulse while keeping my spoken voice clear.',
    initialAttachmentPaths: clipPath != null && clipPath.isNotEmpty ? [clipPath] : null,
    initialLibraryItems: initialLibraryItems,
    initialVoiceMode: 'original_audio',
    initialDurationSec: initialDurationSec,
    initialInputMode: Create2dInputMode.video,
  );
}

class _EditorChoiceCard extends StatelessWidget {
  const _EditorChoiceCard({
    required this.icon,
    required this.accent,
    required this.surfaceColor,
    required this.borderColor,
    required this.textPrimary,
    required this.textSecondary,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badgeText,
  });

  final IconData icon;
  final Color accent;
  final Color surfaceColor;
  final Color borderColor;
  final Color textPrimary;
  final Color textSecondary;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? badgeText;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: surfaceColor,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: accent, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: textPrimary),
                          ),
                        ),
                        if (badgeText != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.warning.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: AppTheme.warning.withValues(alpha: 0.55)),
                            ),
                            child: Text(
                              badgeText!,
                              maxLines: 1,
                              softWrap: false,
                              style: TextStyle(
                                color: AppTheme.warning,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(subtitle, style: TextStyle(fontSize: 12, color: textSecondary)),
                  ],
                ),
              ),
              if (badgeText == null) Icon(Icons.chevron_right_rounded, color: textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
