import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'brand_ideas_sheet.dart';
import 'check_content_sheet.dart';
import 'draft_post_sheet.dart';
import 'trend_topic_sheet.dart';

/// Trend Lab entry (home tile): Create from Trends, or Check My Content.
void showTrendLabSheet(BuildContext context, {required String projectId}) {
  showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => TrendLabSheet(projectId: projectId),
  );
}

class TrendLabSheet extends StatelessWidget {
  const TrendLabSheet({super.key, required this.projectId});
  final String projectId;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: AppSpacing.sheetPadding,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          const AppSheetGrabHandle(),
          const SizedBox(height: 14),
          Row(children: [
            Icon(Icons.local_fire_department_rounded, color: AppTheme.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Trend Lab',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const AppInfoButton(topicId: 'trend_lab_research'),
          ]),
          const SizedBox(height: 14),
          _BigCard(
            icon: Icons.travel_explore_rounded,
            color: AppTheme.accent,
            title: 'Create from Trends',
            topicId: 'trend_lab_research',
            onTap: () {
              final hostCtx = Navigator.of(context, rootNavigator: true).context;
              Navigator.of(context).pop();
              showTrendTopicSheet(hostCtx, projectId: projectId);
            },
          ),
          const SizedBox(height: 10),
          _BigCard(
            icon: Icons.fact_check_rounded,
            color: AppTheme.accentBlue,
            title: 'Check My Content',
            topicId: 'trend_lab_checks',
            onTap: () {
              final hostCtx = Navigator.of(context, rootNavigator: true).context;
              Navigator.of(context).pop();
              showCheckContentSheet(hostCtx, projectId: projectId);
            },
          ),
          const SizedBox(height: 10),
          _BigCard(
            icon: Icons.edit_note_rounded,
            color: AppTheme.success,
            title: 'Draft from Idea',
            topicId: 'draft_from_idea',
            onTap: () {
              final hostCtx = Navigator.of(context, rootNavigator: true).context;
              Navigator.of(context).pop();
              showDraftOrRepurposeChoiceSheet(hostCtx, projectId: projectId);
            },
          ),
          const SizedBox(height: 10),
          _BigCard(
            icon: Icons.badge_outlined,
            color: AppTheme.primary,
            title: 'Generate from Brand Identity',
            topicId: 'brand_identity',
            onTap: () {
              final hostCtx = Navigator.of(context, rootNavigator: true).context;
              Navigator.of(context).pop();
              showBrandIdeasSheet(hostCtx, projectId: projectId);
            },
          ),
        ]),
      ),
    );
  }
}

class _BigCard extends StatelessWidget {
  const _BigCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.topicId,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String topicId;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: color.withValues(alpha: 0.1),
        borderRadius: AppRadius.mdAll,
        child: InkWell(
          borderRadius: AppRadius.mdAll,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: AppDecorations.card(
              color: Colors.transparent,
              borderColor: color.withValues(alpha: 0.4),
              radius: AppRadius.md,
            ),
            child: Row(children: [
              Icon(icon, color: color, size: 26),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              AppInfoButton(topicId: topicId),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, color: AppTheme.textMuted),
            ]),
          ),
        ),
      );
}
