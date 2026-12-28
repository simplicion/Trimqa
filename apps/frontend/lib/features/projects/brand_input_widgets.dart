import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';

/// Unified, corporate-minimal searchable multi-select field backed by a clean modal sheet.
/// Used across Industry, Primary Goal, Tone of Voice, Content Pillars, and Restricted Words.
class SearchableMultiSelectField extends StatelessWidget {
  const SearchableMultiSelectField({
    super.key,
    required this.label,
    required this.sheetTitle,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.hint = 'Tap to search & select',
    this.customHint = 'Search or type custom entry...',
    this.sheetIcon = Icons.tune_rounded,
    this.fieldKey,
    this.maxSelections,
    this.errorText,
  });

  final Key? fieldKey;
  final String label;
  final String sheetTitle;
  final String hint;
  final String customHint;
  final IconData sheetIcon;
  final List<String> options;
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;
  final int? maxSelections;
  final String? errorText;

  Future<void> _openPicker(BuildContext context) async {
    final current = List<String>.from(selected);

    final picked = await AppBottomSheet.show<List<String>>(
      context: context,
      title: sheetTitle,
      icon: Icon(sheetIcon, color: AppTheme.textPrimary, size: 20),
      builder: (ctx) => DialogControllers(
        count: 1,
        builder: (ctx, ctls) {
          final searchCtl = ctls[0];
          return StatefulBuilder(
            builder: (ctx, setSheet) {
          final rawQuery = searchCtl.text.trim();
          final queryLower = rawQuery.toLowerCase();

          void toggle(String item) {
            final idx = current.indexWhere((e) => e.toLowerCase() == item.toLowerCase());
            if (idx >= 0) {
              current.removeAt(idx);
            } else {
              if (maxSelections != null && current.length >= maxSelections!) {
                current.removeAt(0);
              }
              current.add(item);
            }
            setSheet(() {});
          }

          void addCustom() {
            final v = searchCtl.text.trim();
            if (v.isEmpty) return;
            searchCtl.clear();
            if (!current.any((e) => e.toLowerCase() == v.toLowerCase())) {
              if (maxSelections != null && current.length >= maxSelections!) {
                current.removeAt(0);
              }
              current.add(v);
            }
            setSheet(() {});
          }

          final mergedOptions = <String>[
            ...options,
            for (final s in current)
              if (!options.any((o) => o.toLowerCase() == s.toLowerCase())) s,
          ];

          final visibleOptions = queryLower.isEmpty
              ? mergedOptions
              : mergedOptions.where((o) => o.toLowerCase().contains(queryLower)).toList();

          final exactMatchExists = rawQuery.isNotEmpty &&
              mergedOptions.any((o) => o.toLowerCase() == queryLower);

          return Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
              // Clean minimal search box with subtle inline + action
              TextField(
                controller: searchCtl,
                autofocus: false,
                textInputAction: TextInputAction.done,
                onChanged: (_) => setSheet(() {}),
                onSubmitted: (_) {
                  if (rawQuery.isNotEmpty && !exactMatchExists) addCustom();
                },
                decoration: InputDecoration(
                  hintText: customHint,
                  prefixIcon: Icon(Icons.search_rounded, size: 18, color: AppTheme.textMuted),
                  suffixIcon: rawQuery.isEmpty
                      ? null
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!exactMatchExists)
                              TextButton(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(horizontal: 10),
                                  minimumSize: const Size(0, 32),
                                ),
                                onPressed: addCustom,
                                child: Text(
                                  '+ Add',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.primary,
                                  ),
                                ),
                              ),
                            IconButton(
                              tooltip: 'Clear search',
                              icon: Icon(Icons.close_rounded, size: 16, color: AppTheme.textMuted),
                              onPressed: () {
                                searchCtl.clear();
                                setSheet(() {});
                              },
                            ),
                          ],
                        ),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  filled: true,
                  fillColor: AppTheme.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: AppTheme.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: AppTheme.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: AppTheme.primary),
                  ),
                ),
              ),
              if (rawQuery.isNotEmpty && !exactMatchExists) ...[
                const SizedBox(height: 8),
                InkWell(
                  onTap: addCustom,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(
                      color: AppTheme.surface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.border),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.add_rounded, size: 16, color: AppTheme.textSecondary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Add "$rawQuery"',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.42,
                ),
                child: visibleOptions.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Center(
                          child: Text(
                            'No matching options. Tap "+ Add" above to include it.',
                            style: TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
                          ),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: visibleOptions.length,
                        itemBuilder: (_, idx) {
                          final item = visibleOptions[idx];
                          final isChecked = current
                              .any((e) => e.toLowerCase() == item.toLowerCase());
                          return CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: isChecked,
                            title: Text(item, style: const TextStyle(fontSize: 13.5)),
                            onChanged: (_) => toggle(item),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    current.isEmpty
                        ? 'None selected'
                        : '${current.length} selected',
                    style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                  ),
                  const Spacer(),
                  if (current.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        current.clear();
                        setSheet(() {});
                      },
                      child: const Text('Clear'),
                    ),
                  const SizedBox(width: 4),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: AppTheme.border),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () => Navigator.of(ctx).pop(current),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ],
            ),
          );
        },
          );
        },
      ),
    );

    if (picked != null) {
      onChanged(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasError = errorText != null && errorText!.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: fieldKey,
          borderRadius: BorderRadius.circular(12),
          onTap: () => _openPicker(context),
          child: InputDecorator(
            decoration: fieldDecoration(
              label,
              suffix: const Icon(Icons.keyboard_arrow_down_rounded),
            ).copyWith(
              errorText: errorText,
              enabledBorder: hasError
                  ? OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: AppTheme.error, width: 1.4),
                    )
                  : null,
            ),
            child: Text(
              selected.isEmpty ? hint : '${selected.length} selected · Tap to edit',
              style: TextStyle(
                fontSize: 13.5,
                color: selected.isEmpty ? AppTheme.textMuted : AppTheme.textSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        if (selected.isNotEmpty) ...[
          const SizedBox(height: 6),
          _SingleLineSelectedChips(
            selected: selected,
            onRemove: (item) {
              final next = List<String>.from(selected)..remove(item);
              onChanged(next);
            },
            onOpenMore: () => _openPicker(context),
          ),
        ],
      ],
    );
  }
}

/// Strictly renders selected dropdown tags in ONE single horizontal row below the dropdown
/// with an automatic `+N` overflow badge (e.g., `+2`, `+3`) whenever items exceed row width.
class _SingleLineSelectedChips extends StatelessWidget {
  const _SingleLineSelectedChips({
    required this.selected,
    required this.onRemove,
    required this.onOpenMore,
  });

  final List<String> selected;
  final ValueChanged<String> onRemove;
  final VoidCallback onOpenMore;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 300.0;
        const style = TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500);
        const overflowBadgeReserve = 46.0;
        const chipChromeWidth = 34.0; // horizontal padding + delete icon + spacing
        const gap = 6.0;

        var used = 0.0;
        var visibleCount = 0;

        for (var i = 0; i < selected.length; i++) {
          final tp = TextPainter(
            text: TextSpan(text: selected[i], style: style),
            maxLines: 1,
            textDirection: TextDirection.ltr,
          )..layout();
          final estWidth = (tp.width + chipChromeWidth).clamp(56.0, maxW - overflowBadgeReserve);
          final hasMoreAfter = i < selected.length - 1;
          final reserve = hasMoreAfter ? overflowBadgeReserve + gap : 0.0;
          final nextUsed = used + (visibleCount > 0 ? gap : 0.0) + estWidth;
          if (visibleCount == 0 || nextUsed + reserve <= maxW) {
            used = nextUsed;
            visibleCount++;
          } else {
            break;
          }
        }

        final hiddenCount = selected.length - visibleCount;
        final visibleItems = selected.take(visibleCount).toList();

        return SizedBox(
          height: 30,
          child: Row(
            children: [
              for (var i = 0; i < visibleItems.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Flexible(
                  fit: FlexFit.loose,
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.only(left: 10, right: 6),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppTheme.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            visibleItems[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style.copyWith(color: AppTheme.textPrimary),
                          ),
                        ),
                        const SizedBox(width: 4),
                        InkWell(
                          onTap: () => onRemove(visibleItems[i]),
                          borderRadius: BorderRadius.circular(99),
                          child: Icon(Icons.close_rounded, size: 13, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (hiddenCount > 0) ...[
                const SizedBox(width: 6),
                InkWell(
                  key: const Key('dropdown.overflowBadge'),
                  onTap: onOpenMore,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppTheme.primary.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      '+$hiddenCount',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primary,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Alias maintained for Industry selection with unlimited choices.
class MultiSelectIndustryDropdown extends StatelessWidget {
  const MultiSelectIndustryDropdown({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.fieldKey,
    this.errorText,
  });

  final List<String> options;
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;
  final Key? fieldKey;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    return SearchableMultiSelectField(
      fieldKey: fieldKey ?? const Key('brand.industryDropdown'),
      label: 'Industry *',
      sheetTitle: 'Select Industry',
      hint: 'Tap to search & select industries',
      customHint: 'Search or add industry...',
      sheetIcon: Icons.category_outlined,
      options: options,
      selected: selected,
      onChanged: onChanged,
      errorText: errorText,
    );
  }
}
