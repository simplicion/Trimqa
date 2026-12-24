import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/video_agent_providers.dart';

/// Shared choice sheet shown after shooting a clip or tapping "Edit Video"
/// in Studio / Library so users can route to either:
/// 1) The on-device Timeline Editor, OR
/// 2) The Cloud AI 2D CLI Studio (with their clip automatically attached).
Future<void> showEditDestinationSheet(
  BuildContext context,
  WidgetRef ref, {
  required VoidCallback onOpenTimelineEditor,
  String? localVideoPath,
  String? projectId,
  String? pieceId,
  String? initialPrompt,
  int? initialDurationSec,
}) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: const Color(0xFF0F172A),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Choose Video Editor',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 6),
          Text(
            localVideoPath != null
                ? 'Edit this clip locally on the timeline or enhance it with cloud AI motion graphics.'
                : 'Pick a clip from your phone and choose your editing workflow.',
            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400),
          ),
          const SizedBox(height: 16),
          _EditorChoiceCard(
            icon: Icons.movie_edit,
            accent: const Color(0xFF10B981),
            title: 'Timeline Editor (On-Device)',
            subtitle: 'Trim clips, split cuts, color filters, overlays & fast device export.',
            onTap: () => Navigator.of(ctx).pop('timeline'),
          ),
          const SizedBox(height: 10),
          _EditorChoiceCard(
            icon: Icons.auto_awesome_motion_rounded,
            accent: const Color(0xFF38BDF8),
            title: 'AI 2D Motion Studio (Cloud CLI)',
            subtitle: 'Claude Code / Antigravity adds 2D animations, bilingual captions, B-roll & voice.',
            onTap: () => Navigator.of(ctx).pop('ai_cli'),
          ),
        ],
      ),
    ),
  );

  if (!context.mounted || choice == null) return;

  if (choice == 'timeline') {
    onOpenTimelineEditor();
    return;
  }

  String? clipPath = localVideoPath;
  if (clipPath == null || clipPath.isEmpty) {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['mp4', 'mov', 'webm', 'mkv', 'm4v'],
    );
    if (files.isEmpty || !context.mounted) return;
    clipPath = files.first.path;
  }
  if (!context.mounted || clipPath == null || clipPath.isEmpty) return;

  await open2dAnimationFlow(
    context,
    ref,
    projectId: projectId,
    calendarPieceId: pieceId,
    initialPrompt: initialPrompt ??
        'Enhance my attached video clip with crisp 2D motion graphics, dynamic hook framing, animated visual callout cards, synchronized high-contrast captions, and subtle background pulse while keeping my spoken voice clear.',
    initialAttachmentPaths: [clipPath],
    initialVoiceMode: 'original_audio',
    initialDurationSec: initialDurationSec ?? 60,
  );
}

class _EditorChoiceCard extends StatelessWidget {
  const _EditorChoiceCard({
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF1E293B),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: accent.withValues(alpha: 0.4)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: accent, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: Colors.white)),
                    const SizedBox(height: 3),
                    Text(subtitle, style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white54),
            ],
          ),
        ),
      ),
    );
  }
}
