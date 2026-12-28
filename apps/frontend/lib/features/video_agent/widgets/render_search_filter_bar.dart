import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';

enum RenderDatePreset {
  all('All dates'),
  today('Today'),
  yesterday('Yesterday'),
  last7Days('Last 7 days'),
  last30Days('Last 30 days'),
  custom('Custom date');

  const RenderDatePreset(this.label);
  final String label;
}

class RenderDateFilter {
  const RenderDateFilter({
    this.preset = RenderDatePreset.all,
    this.customDate,
  });

  final RenderDatePreset preset;
  final DateTime? customDate;

  bool get isActive => preset != RenderDatePreset.all;

  String get chipLabel {
    if (preset == RenderDatePreset.custom && customDate != null) {
      return DateFormat('d MMM').format(customDate!);
    }
    return preset.label;
  }

  bool matches(DateTime? dt) {
    if (preset == RenderDatePreset.all) return true;
    if (dt == null) return false;
    final local = dt.toLocal();
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    return switch (preset) {
      RenderDatePreset.all => true,
      RenderDatePreset.today => DateUtils.isSameDay(local, now),
      RenderDatePreset.yesterday => DateUtils.isSameDay(local, todayStart.subtract(const Duration(days: 1))),
      RenderDatePreset.last7Days => !local.isBefore(todayStart.subtract(const Duration(days: 6))),
      RenderDatePreset.last30Days => !local.isBefore(todayStart.subtract(const Duration(days: 29))),
      RenderDatePreset.custom => customDate != null && DateUtils.isSameDay(local, customDate!),
    };
  }
}

bool matchesRenderSearchAndDate(
  VideoRenderJob job,
  String searchQuery,
  RenderDateFilter dateFilter,
) {
  final q = searchQuery.trim().toLowerCase();
  if (q.isNotEmpty) {
    final hay = [
      job.prompt,
      job.socialTitle ?? '',
      job.socialCaption ?? '',
      job.provider.displayName,
      job.status,
    ].join(' ').toLowerCase();
    if (!hay.contains(q)) return false;
  }
  final refDate = job.updatedAt ?? job.completedAt ?? job.startedAt ?? job.queuedAt;
  return dateFilter.matches(refDate);
}

Future<RenderDateFilter?> showRenderDateFilterSheet(
  BuildContext context, {
  required RenderDateFilter current,
}) {
  return showModalBottomSheet<RenderDateFilter>(
    context: context,
    useRootNavigator: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(child: AppSheetGrabHandle()),
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(Icons.date_range_rounded, color: AppTheme.primary, size: 19),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Filter Renders by Date',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                if (current.isActive)
                  TextButton(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: () => Navigator.of(ctx).pop(const RenderDateFilter()),
                    child: const Text('Reset'),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in [
                  RenderDatePreset.all,
                  RenderDatePreset.today,
                  RenderDatePreset.yesterday,
                  RenderDatePreset.last7Days,
                  RenderDatePreset.last30Days,
                ])
                  ChoiceChip(
                    key: Key('renderFilter.preset.${p.name}'),
                    label: Text(p.label, style: const TextStyle(fontSize: 12.5)),
                    selected: current.preset == p,
                    onSelected: (_) => Navigator.of(ctx).pop(RenderDateFilter(preset: p)),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('renderFilter.pickDateBtn'),
              icon: const Icon(Icons.calendar_month_rounded, size: 18),
              label: Text(
                current.preset == RenderDatePreset.custom && current.customDate != null
                    ? 'Picked: ${DateFormat('EEE, d MMM yyyy').format(current.customDate!)}'
                    : 'Choose Specific Date…',
              ),
              onPressed: () async {
                final picked = await showDatePicker(
                  context: ctx,
                  initialDate: current.customDate ?? DateTime.now(),
                  firstDate: DateTime(2024),
                  lastDate: DateTime.now().add(const Duration(days: 1)),
                );
                if (picked != null && ctx.mounted) {
                  Navigator.of(ctx).pop(
                    RenderDateFilter(preset: RenderDatePreset.custom, customDate: picked),
                  );
                }
              },
            ),
          ],
        ),
      ),
    ),
  );
}

class RenderSearchFilterBar extends StatelessWidget {
  const RenderSearchFilterBar({
    super.key,
    required this.controller,
    required this.searchQuery,
    required this.dateFilter,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.onDateFilterChanged,
    this.searchKey,
    this.filterKey,
  });

  final TextEditingController controller;
  final String searchQuery;
  final RenderDateFilter dateFilter;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final ValueChanged<RenderDateFilter> onDateFilterChanged;
  final Key? searchKey;
  final Key? filterKey;

  @override
  Widget build(BuildContext context) {
    final active = dateFilter.isActive;
    return Row(
      children: [
        Expanded(
          child: TextField(
            key: searchKey,
            controller: controller,
            style: const TextStyle(fontSize: 13),
            onChanged: onSearchChanged,
            decoration: searchFieldDecoration(
              'Search renders…',
              showClear: searchQuery.isNotEmpty,
              onClear: onClearSearch,
            ).copyWith(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
          ),
        ),
        const SizedBox(width: 8),
        InkWell(
          key: filterKey,
          borderRadius: BorderRadius.circular(11),
          onTap: () async {
            final res = await showRenderDateFilterSheet(context, current: dateFilter);
            if (res != null) onDateFilterChanged(res);
          },
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: active ? AppTheme.primary.withValues(alpha: 0.14) : AppTheme.surface,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: active ? AppTheme.primary : AppTheme.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.tune_rounded,
                  size: 17,
                  color: active ? AppTheme.primary : AppTheme.textSecondary,
                ),
                if (active) ...[
                  const SizedBox(width: 5),
                  Text(
                    dateFilter.chipLabel,
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.primary),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
