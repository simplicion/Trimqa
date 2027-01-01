import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/vault_item.dart';
import '../../caption_editor/caption_editor_sheet.dart';
import '../providers/video_agent_providers.dart';
import 'create_2d_video_sheet.dart' show Create2dInputMode;

/// Shared choice sheet shown after shooting a clip or tapping "Edit Video"
/// in Studio / Library so users can route to either:
/// 1) Shorts Caption & Template Editor, OR
/// 2) AI 2D Motion Studio (Claude Code & Antigravity).
Future<void> showEditDestinationSheet(
  BuildContext context,
  WidgetRef ref, {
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
            icon: Icons.closed_caption_rounded,
            accent: AppTheme.primary,
            surfaceColor: cardBg,
            borderColor: border,
            textPrimary: textPrimary,
            textSecondary: textSecondary,
            title: 'Shorts Caption & Template Editor',
            subtitle: '52 Kalakar styles, word-synced captions, color sliders & instant local export',
            comingSoon: false,
            onTap: () => Navigator.of(ctx).pop('shorts_caption'),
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

  if (choice == 'shorts_caption') {
    await CaptionEditorSheet.show(
      context,
      ref: ref,
      initialLibraryItems: initialLibraryItems,
      localVideoPath: localVideoPath,
      projectId: projectId,
    );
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
    this.comingSoon = false,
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
  final bool comingSoon;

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
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: textPrimary),
                          ),
                        ),
                        if (comingSoon) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.warning.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Coming Soon',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.warning,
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
              Icon(Icons.chevron_right_rounded, color: textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
