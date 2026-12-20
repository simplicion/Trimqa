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
            ).copyWith(errorText: errorText),
            child: Text(
              selected.isEmpty ? hint : selected.join(', '),
              style: TextStyle(
                fontSize: 13.5,
                color: selected.isEmpty ? AppTheme.textMuted : AppTheme.textPrimary,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        if (selected.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final item in selected)
                InputChip(
                  visualDensity: VisualDensity.compact,
                  label: Text(item, style: const TextStyle(fontSize: 12)),
                  onDeleted: () {
                    final next = List<String>.from(selected)..remove(item);
                    onChanged(next);
                  },
                ),
            ],
          ),
        ],
      ],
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
    this.errorText,
  });

  final List<String> options;
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    return SearchableMultiSelectField(
      fieldKey: const Key('brand.industryDropdown'),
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
