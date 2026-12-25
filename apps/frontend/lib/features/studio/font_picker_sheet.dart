import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/theme/app_theme.dart';
import 'caption_fonts.dart';
import 'custom_font_store.dart';

/// Compact picker row widget used across caption styling controls.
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 8)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
                  const SizedBox(height: 2),
                  Text(valueLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant, size: 20),
          ],
        ),
      ),
    );
  }
}

class CaptionFormatResult {
  const CaptionFormatResult({
    required this.textCase,
    required this.underline,
    this.maxWords,
    this.letterSpacingEm,
    this.lineHeight,
    this.strokeWidthPx,
    this.bgOpacity,
  });

  final String textCase;
  final bool underline;
  final int? maxWords;
  final double? letterSpacingEm;
  final double? lineHeight;
  final double? strokeWidthPx;
  final double? bgOpacity;
}

Future<CaptionFormatResult?> showCaptionFormatSheet(
  BuildContext context, {
  required String initialCase,
  required bool initialUnderline,
  int? initialMaxWords,
  double? initialLetterSpacingEm,
  required double defaultLetterSpacingEm,
  double? initialLineHeight,
  required double defaultLineHeight,
  double? initialStrokeWidthPx,
  required double defaultStrokeWidthPx,
  required bool hasBackground,
  double? initialBgOpacity,
  required double defaultBgOpacity,
}) {
  String textCase = initialCase;
  bool underline = initialUnderline;
  int? maxWords = initialMaxWords;
  double letterSpacingEm = initialLetterSpacingEm ?? defaultLetterSpacingEm;
  double lineHeight = initialLineHeight ?? defaultLineHeight;
  double strokeWidthPx = initialStrokeWidthPx ?? defaultStrokeWidthPx;
  double bgOpacity = initialBgOpacity ?? defaultBgOpacity;

  return showModalBottomSheet<CaptionFormatResult>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF121214),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Caption Format', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white)),
                const SizedBox(height: 12),
                Wrap(
                  key: const ValueKey('customize-case'),
                  spacing: 8,
                  children: [
                    for (final c in const [('none', 'Ab'), ('title', 'Aa'), ('upper', 'T')])
                      ChoiceChip(
                        label: Text(c.$2),
                        selected: textCase == c.$1,
                        onSelected: (_) => setSheet(() => textCase = c.$1),
                      ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Underline', style: TextStyle(color: Colors.white)),
                  value: underline,
                  onChanged: (v) => setSheet(() => underline = v),
                ),
                Text('Letter spacing: ${(letterSpacingEm * 100).round()}%', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                Slider(min: -0.05, max: 0.30, value: letterSpacingEm.clamp(-0.05, 0.30), onChanged: (v) => setSheet(() => letterSpacingEm = v)),
                Text('Line height: ${lineHeight.toStringAsFixed(2)}×', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                Slider(min: 0.85, max: 1.70, value: lineHeight.clamp(0.85, 1.70), onChanged: (v) => setSheet(() => lineHeight = v)),
                Text('Stroke width: ${strokeWidthPx.toStringAsFixed(1)} px', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                Slider(min: 0.0, max: 14.0, value: strokeWidthPx.clamp(0.0, 14.0), onChanged: (v) => setSheet(() => strokeWidthPx = v)),
                if (hasBackground) ...[
                  Text('Background opacity: ${(bgOpacity * 100).round()}%', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                  Slider(min: 0.0, max: 1.0, value: bgOpacity.clamp(0.0, 1.0), onChanged: (v) => setSheet(() => bgOpacity = v)),
                ],
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(CaptionFormatResult(
                    textCase: textCase,
                    underline: underline,
                    maxWords: maxWords,
                    letterSpacingEm: letterSpacingEm,
                    lineHeight: lineHeight,
                    strokeWidthPx: strokeWidthPx,
                    bgOpacity: hasBackground ? bgOpacity : null,
                  )),
                  child: const Text('Apply Format'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Shared searchable Google Fonts + Custom Fonts bottom sheet for Caption Customize.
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
                    Container(width: 36, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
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
