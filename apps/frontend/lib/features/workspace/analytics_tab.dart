import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../data/models/project.dart';
import '../command_center/all_channels_overview.dart';
import '../command_center/channel_analytics_sheet.dart';

final analyticsRangeProvider = StateProvider<String>((ref) => '30d');

final projectAnalyticsProvider = FutureProvider.autoDispose.family<Json, (String, String)>(
    (ref, key) => ref.watch(socialApiProvider).projectAnalytics(key.$1, range: key.$2));

/// Compact date-range filter button placed beside the 180 Manager AI icon in the Analytics header.
class AnalyticsFilterButton extends ConsumerWidget {
  const AnalyticsFilterButton({super.key, this.projectId});
  final String? projectId;

  static const _ranges = [
    ('7d', 'Last 7 Days'),
    ('30d', 'Last 30 Days'),
    ('90d', 'Last 90 Days'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final range = ref.watch(analyticsRangeProvider);
    return PopupMenuButton<String>(
      tooltip: 'Filter date range',
      initialValue: range,
      color: AppTheme.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppTheme.border),
      ),
      onSelected: (next) {
        ref.read(analyticsRangeProvider.notifier).state = next;
        if (projectId != null) {
          ref.invalidate(projectAnalyticsProvider((projectId!, next)));
        }
      },
      itemBuilder: (_) => [
        for (final (value, label) in _ranges)
          PopupMenuItem<String>(
            value: value,
            child: Row(
              children: [
                Icon(
                  range == value ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                  size: 16,
                  color: range == value ? AppTheme.primary : AppTheme.textMuted,
                ),
                const SizedBox(width: 10),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: range == value ? FontWeight.w700 : FontWeight.w500,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppTheme.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.filter_list_rounded, size: 16, color: AppTheme.accent),
            const SizedBox(width: 4),
            Text(
              range.toUpperCase(),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Centralized Analytics screen consolidating cross-channel metrics & interactive channel sheets.
class AnalyticsTab extends StatelessWidget {
  const AnalyticsTab({super.key, required this.project});
  final Project project;

  @override
  Widget build(BuildContext context) {
    return AllChannelsOverview(
      project: project,
      onSelectPlatform: (platformId) => showChannelAnalyticsSheet(
        context,
        platform: platformId,
        projectId: project.id,
        projectName: project.name,
      ),
    );
  }
}
