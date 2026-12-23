import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/theme/app_theme.dart';
import 'caption_fonts.dart';
import 'custom_font_store.dart';
import 'text_motion.dart';

/// Compact dropdown-style selector row that opens a dedicated bottom sheet.
class StylePickerRow extends StatelessWidget {
  const StylePickerRow({
    super.key,
    required this.label,
    required this.valueLabel,
    this.leading,
    required this.onTap,
  });

  final String label;
  final String valueLabel;
  final Widget? leading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      valueLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: cs.onSurface),
                    ),
                  ],
                ),
              ),
              Icon(Icons.keyboard_arrow_down_rounded, color: cs.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared searchable Google Fonts + Custom Fonts bottom sheet (used by BOTH Add Text & Caption Customize).
Future<String?> showFontPickerSheet(
  BuildContext context, {
  required String selectedFont,
  List<CustomFontEntry> customFonts = const [],
  Future<CustomFontEntry?> Function()? onImportFont,
}) async {
  final allGoogle = GoogleFonts.asMap().keys.toList()..sort();
  final featured = CaptionFonts.licences.keys.toList()..sort();
  final customNames = customFonts.map((f) => f.family).toList()..sort();

  return showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final searchCtl = TextEditingController();
      return StatefulBuilder(
        builder: (sheetCtx, setSheet) {
          final q = searchCtl.text.trim().toLowerCase();
          final customHits = q.isEmpty
              ? customNames
              : customNames.where((f) => f.toLowerCase().contains(q)).toList();
          final baseList = q.isEmpty ? featured : allGoogle;
          final hits = q.isEmpty
              ? baseList
              : baseList.where((f) => f.toLowerCase().contains(q)).take(120).toList();
          final cs = Theme.of(sheetCtx).colorScheme;
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.78,
            minChildSize: 0.5,
            maxChildSize: 0.94,
            builder: (_, scroll) => Material(
              color: cs.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
              child: SafeArea(
                top: false,
                child: Column(
                  children: [
                    const SizedBox(height: 10),
                    const AppSheetGrabHandle(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Choose Font',
                              style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (onImportFont != null)
                            TextButton.icon(
                              onPressed: () async {
                                final imported = await onImportFont();
                                if (imported != null && sheetCtx.mounted) {
                                  Navigator.of(sheetCtx).pop(imported.family);
                                }
                              },
                              icon: const Icon(Icons.upload_file_rounded, size: 16),
                              label: const Text('Upload'),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: TextField(
                        controller: searchCtl,
                        autofocus: false,
                        onChanged: (_) => setSheet(() {}),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: 'Search all ${allGoogle.length}+ Google Fonts…',
                          prefixIcon: const Icon(Icons.search_rounded, size: 18),
                          suffixIcon: q.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close_rounded, size: 16),
                                  onPressed: () {
                                    searchCtl.clear();
                                    setSheet(() {});
                                  },
                                )
                              : null,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView(
                        controller: scroll,
                        children: [
                          if (customHits.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                              child: Text('Custom Fonts', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
                            ),
                            for (final f in customHits)
                              ListTile(
                                dense: true,
                                title: Text(f, style: TextStyle(fontFamily: f, fontSize: 16, fontWeight: FontWeight.w600)),
                                trailing: f == selectedFont ? Icon(Icons.check_rounded, color: AppTheme.primary) : null,
                                onTap: () => Navigator.of(sheetCtx).pop(f),
                              ),
                          ],
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                            child: Text(
                              q.isEmpty ? 'Popular Creator Fonts (search for all ${allGoogle.length}+)' : 'Google Fonts (${hits.length}${hits.length == 120 ? '+' : ''})',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
                            ),
                          ),
                          for (final f in hits)
                            ListTile(
                              dense: true,
                              title: Text(
                                f,
                                style: _safeGoogleFont(f, fontSize: 16),
                              ),
                              trailing: f == selectedFont ? Icon(Icons.check_rounded, color: AppTheme.primary) : null,
                              onTap: () => Navigator.of(sheetCtx).pop(f),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

TextStyle _safeGoogleFont(String family, {double fontSize = 15}) {
  try {
    return GoogleFonts.getFont(family, fontSize: fontSize);
  } catch (_) {
    return TextStyle(fontSize: fontSize);
  }
}

Color hexToColorSafe(String? hex, {Color fallback = Colors.white}) {
  if (hex == null || hex.isEmpty) return fallback;
  final h = hex.replaceFirst('#', '');
  if (h.length == 6) {
    final v = int.tryParse('FF$h', radix: 16);
    return v == null ? fallback : Color(v);
  }
  if (h.length == 8) {
    final v = int.tryParse(h.substring(6) + h.substring(0, 6), radix: 16);
    return v == null ? fallback : Color(v);
  }
  return fallback;
}

/// Color picker bottom sheet.
Future<String?> showColorPickerSheet(
  BuildContext context, {
  required String title,
  required String selectedHex,
  required List<(String, String)> options,
}) {
  return showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return Material(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(child: AppSheetGrabHandle()),
                const SizedBox(height: 12),
                Text(title, style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final (hex, label) in options)
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => Navigator.of(ctx).pop(hex),
                        child: Container(
                          width: 72,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selectedHex.toUpperCase() == hex.toUpperCase() ? AppTheme.primary : cs.outlineVariant,
                              width: selectedHex.toUpperCase() == hex.toUpperCase() ? 2 : 1,
                            ),
                          ),
                          child: Column(
                            children: [
                              Container(
                                width: 30,
                                height: 30,
                                decoration: BoxDecoration(
                                  color: hexToColorSafe(hex),
                                  shape: BoxShape.circle,
                                  border: Border.all(color: cs.outlineVariant),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(label, style: const TextStyle(fontSize: 11), overflow: TextOverflow.ellipsis),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Option picker bottom sheet (Highlight Box, Word Highlight, etc.).
Future<T?> showOptionPickerSheet<T>(
  BuildContext context, {
  required String title,
  required T selected,
  required List<(T, String)> options,
}) {
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return Material(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(child: AppSheetGrabHandle()),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(title, style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 8),
                for (final (value, label) in options)
                  ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    title: Text(label, style: TextStyle(fontWeight: value == selected ? FontWeight.w700 : FontWeight.w500)),
                    trailing: value == selected ? Icon(Icons.check_rounded, color: AppTheme.primary) : null,
                    onTap: () => Navigator.of(ctx).pop(value),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Single 3-tab bottom sheet for In / Loop / Out animations.
Future<({String? enter, String? loop, String? exit})?> showAnimationTabsSheet(
  BuildContext context, {
  required String? initialEnter,
  required String? initialLoop,
  required String? initialExit,
}) {
  var enter = initialEnter;
  var loop = initialLoop;
  var exit = initialExit;
  return showModalBottomSheet<({String? enter, String? loop, String? exit})>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return DefaultTabController(
        length: 3,
        child: StatefulBuilder(
          builder: (sheetCtx, setSheet) {
            Widget buildList(List<String> types, String? current, ValueChanged<String?> pick) => ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    ListTile(
                      dense: true,
                      title: const Text('None'),
                      trailing: current == null ? Icon(Icons.check_rounded, color: AppTheme.primary) : null,
                      onTap: () => setSheet(() => pick(null)),
                    ),
                    for (final t in types)
                      ListTile(
                        dense: true,
                        title: Text(textMotionLabels[t] ?? t),
                        trailing: current == t ? Icon(Icons.check_rounded, color: AppTheme.primary) : null,
                        onTap: () => setSheet(() => pick(t)),
                      ),
                  ],
                );
            return SizedBox(
              height: MediaQuery.of(sheetCtx).size.height * 0.62,
              child: Material(
                color: cs.surface,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                child: SafeArea(
                  top: false,
                  child: Column(
                    children: [
                      const SizedBox(height: 10),
                      const AppSheetGrabHandle(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 12, 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text('Animation', style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.of(sheetCtx).pop((enter: enter, loop: loop, exit: exit)),
                              child: const Text('Done'),
                            ),
                          ],
                        ),
                      ),
                      const TabBar(
                        tabs: [
                          Tab(text: 'In'),
                          Tab(text: 'Loop'),
                          Tab(text: 'Out'),
                        ],
                      ),
                      Expanded(
                        child: TabBarView(
                          children: [
                            buildList(textEnterTypes, enter, (v) => enter = v),
                            buildList(textLoopTypes, loop, (v) => loop = v),
                            buildList(textExitTypes, exit, (v) => exit = v),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    },
  );
}

/// Bottom sheet for Effects & Styling (Drop Shadow, Neon Glow, Outline stroke).
Future<({bool shadow, bool glow, int strokeWidth})?> showEffectsStylingSheet(
  BuildContext context, {
  required bool initialShadow,
  required bool initialGlow,
  required int initialStrokeWidth,
}) {
  var shadow = initialShadow;
  var glow = initialGlow;
  var stroke = initialStrokeWidth;
  return showModalBottomSheet<({bool shadow, bool glow, int strokeWidth})>(
    context: context,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return StatefulBuilder(
        builder: (sheetCtx, setSheet) => Material(
          color: cs.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: AppSheetGrabHandle()),
                  const SizedBox(height: 12),
                  Text('Effects & Styling', style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Drop Shadow'),
                    value: shadow,
                    onChanged: (v) => setSheet(() => shadow = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Neon Glow'),
                    value: glow,
                    onChanged: (v) => setSheet(() => glow = v),
                  ),
                  const SizedBox(height: 8),
                  Text('Outline', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final (w, label) in const [(0, 'None'), (6, 'Outline'), (10, 'Thick')])
                        ChoiceChip(
                          label: Text(label),
                          selected: stroke == w,
                          onSelected: (_) => setSheet(() => stroke = w),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => Navigator.of(sheetCtx).pop((shadow: shadow, glow: glow, strokeWidth: stroke)),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Format bottom sheet for Caption Customize (Case, Underline, Max Words, Letter Spacing, Line Height, Outline Width, Pill Opacity).
Future<
    ({
      String? textCase,
      bool underline,
      int? maxWords,
      double? letterSpacingEm,
      double? lineHeight,
      double? strokeWidthPx,
      double? bgOpacity,
    })?> showCaptionFormatSheet(
  BuildContext context, {
  required String? initialCase,
  required bool initialUnderline,
  required int? initialMaxWords,
  required double? initialLetterSpacingEm,
  required double defaultLetterSpacingEm,
  required double? initialLineHeight,
  required double defaultLineHeight,
  required double? initialStrokeWidthPx,
  required double defaultStrokeWidthPx,
  required bool hasBackground,
  required double? initialBgOpacity,
  required double defaultBgOpacity,
}) {
  var textCase = initialCase;
  var underline = initialUnderline;
  var maxWords = initialMaxWords;
  var letterSpacing = initialLetterSpacingEm;
  var lineHeight = initialLineHeight;
  var strokeWidth = initialStrokeWidthPx;
  var bgOpacity = initialBgOpacity;

  return showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return StatefulBuilder(
        builder: (sheetCtx, setSheet) => Material(
          color: cs.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: AppSheetGrabHandle()),
                  const SizedBox(height: 12),
                  Text('Caption Format', style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  Text('Case & Underline', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
                  const SizedBox(height: 6),
                  Wrap(
                    key: const ValueKey('customize-case'),
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(label: const Text('Tt'), selected: textCase == 'title', onSelected: (_) => setSheet(() => textCase = 'title')),
                      ChoiceChip(label: const Text('T'), selected: textCase == 'upper', onSelected: (_) => setSheet(() => textCase = 'upper')),
                      ChoiceChip(label: const Text('t'), selected: textCase == 'none', onSelected: (_) => setSheet(() => textCase = 'none')),
                      FilterChip(
                        label: const Text('U', style: TextStyle(decoration: TextDecoration.underline)),
                        selected: underline,
                        onSelected: (v) => setSheet(() => underline = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text('Words per line: ${maxWords ?? 3}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
                  Slider(
                    value: (maxWords ?? 3).clamp(1, 6).toDouble(),
                    min: 1,
                    max: 6,
                    divisions: 5,
                    onChanged: (v) => setSheet(() => maxWords = v.round()),
                  ),
                  Row(
                    children: [
                      Expanded(child: Text('Letter Spacing: ${(((letterSpacing ?? defaultLetterSpacingEm) * 100)).round()}%', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant))),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.restart_alt_rounded, size: 16),
                        onPressed: () => setSheet(() => letterSpacing = null),
                      ),
                    ],
                  ),
                  Slider(
                    key: const ValueKey('customize-letter-spacing'),
                    value: (letterSpacing ?? defaultLetterSpacingEm).clamp(-0.06, 0.25),
                    min: -0.06,
                    max: 0.25,
                    onChanged: (v) => setSheet(() => letterSpacing = v),
                  ),
                  Row(
                    children: [
                      Expanded(child: Text('Line Height: ${(lineHeight ?? defaultLineHeight).toStringAsFixed(2)}×', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant))),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.restart_alt_rounded, size: 16),
                        onPressed: () => setSheet(() => lineHeight = null),
                      ),
                    ],
                  ),
                  Slider(
                    key: const ValueKey('customize-line-height'),
                    value: (lineHeight ?? defaultLineHeight).clamp(0.90, 1.65),
                    min: 0.90,
                    max: 1.65,
                    onChanged: (v) => setSheet(() => lineHeight = v),
                  ),
                  Row(
                    children: [
                      Expanded(child: Text('Outline Width: ${(strokeWidth ?? defaultStrokeWidthPx).toStringAsFixed(1)} px', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant))),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.restart_alt_rounded, size: 16),
                        onPressed: () => setSheet(() => strokeWidth = null),
                      ),
                    ],
                  ),
                  Slider(
                    key: const ValueKey('customize-stroke-width'),
                    value: (strokeWidth ?? defaultStrokeWidthPx).clamp(0.0, 12.0),
                    min: 0.0,
                    max: 12.0,
                    onChanged: (v) => setSheet(() => strokeWidth = v),
                  ),
                  if (hasBackground) ...[
                    Row(
                      children: [
                        Expanded(child: Text('Pill Opacity: ${(((bgOpacity ?? defaultBgOpacity) * 100)).round()}%', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant))),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.restart_alt_rounded, size: 16),
                          onPressed: () => setSheet(() => bgOpacity = null),
                        ),
                      ],
                    ),
                    Slider(
                      value: (bgOpacity ?? defaultBgOpacity).clamp(0.0, 1.0),
                      min: 0.0,
                      max: 1.0,
                      onChanged: (v) => setSheet(() => bgOpacity = v),
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => Navigator.of(sheetCtx).pop((
                      textCase: textCase,
                      underline: underline,
                      maxWords: maxWords,
                      letterSpacingEm: letterSpacing,
                      lineHeight: lineHeight,
                      strokeWidthPx: strokeWidth,
                      bgOpacity: bgOpacity,
                    )),
                    child: const Text('Apply Format'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
