import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/content_languages.dart';
import '../../core/native_engine/edit_ir.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'caption_catalog.dart';
import 'caption_formatting.dart';

/// Pure-Dart SubRip (`.srt`) parser producing word-timed [EditIrCaption] entries.
List<EditIrCaption> parseSrtToCaptions(String rawSrt, {Map<String, dynamic> style = const {}}) {
  final cleaned = rawSrt.replaceFirst('\uFEFF', '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final blocks = cleaned.split(RegExp(r'\n{2,}'));
  final tsRe = RegExp(r'(\d{2}):(\d{2}):(\d{2})[,.](\d{3})\s*-->\s*(\d{2}):(\d{2}):(\d{2})[,.](\d{3})');
  final out = <EditIrCaption>[];

  int toMs(String h, String m, String s, String ms) =>
      int.parse(h) * 3600000 + int.parse(m) * 60000 + int.parse(s) * 1000 + int.parse(ms);

  for (final block in blocks) {
    final lines = block.trim().split('\n').where((l) => l.trim().isNotEmpty).toList();
    if (lines.length < 2) continue;
    final tsIdx = lines.indexWhere((l) => tsRe.hasMatch(l));
    if (tsIdx < 0 || tsIdx + 1 >= lines.length) continue;
    final m = tsRe.firstMatch(lines[tsIdx])!;
    final startMs = toMs(m.group(1)!, m.group(2)!, m.group(3)!, m.group(4)!);
    final endMs = toMs(m.group(5)!, m.group(6)!, m.group(7)!, m.group(8)!);
    if (endMs <= startMs) continue;
    final text = lines.sublist(tsIdx + 1).join(' ').replaceAll(RegExp(r'<[^>]+>'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) continue;
    final tokens = text.split(' ').where((w) => w.isNotEmpty).toList();
    final span = endMs - startMs;
    final totalChars = tokens.fold<int>(0, (sum, w) => sum + w.length).clamp(1, 100000);
    var cursor = startMs;
    final words = <EditIrWord>[];
    for (var i = 0; i < tokens.length; i++) {
      final w = tokens[i];
      final wDur = i == tokens.length - 1 ? endMs - cursor : ((span * w.length) / totalChars).round().clamp(1, endMs - cursor);
      final wEnd = i == tokens.length - 1 ? endMs : (cursor + wDur).clamp(cursor + 1, endMs);
      words.add(EditIrWord(text: w, startMs: cursor, endMs: wEnd));
      cursor = wEnd;
    }
    out.add(EditIrCaption(
      id: 'srt_${out.length + 1}_$startMs',
      kind: 'caption',
      startMs: startMs,
      endMs: endMs,
      text: text,
      words: words,
      style: Map<String, dynamic>.from(style),
    ));
  }
  return out;
}

class CaptionSetupResult {
  const CaptionSetupResult({
    required this.languageCode,
    required this.scriptMode,
    required this.enhanceAudio,
    required this.autoEmojis,
    required this.templateId,
    required this.punctuation,
    required this.titleCase,
    required this.showCurseWords,
    this.importedCaptions,
    this.openTemplatesFirst = false,
  });

  final String languageCode;
  final String scriptMode;
  final bool enhanceAudio;
  final bool autoEmojis;
  final String templateId;
  final bool punctuation;
  final bool titleCase;
  final bool showCurseWords;
  final List<EditIrCaption>? importedCaptions;
  final bool openTemplatesFirst;

  TranscriptionPreferences get formattingPrefs => TranscriptionPreferences(
        punctuation: punctuation,
        titleCase: titleCase,
        showCurseWords: showCurseWords,
      );
}

/// Pro Video Editor Grounded Generate Captions Bottom Sheet.
/// Manual-trigger only (no auto-generation on open). Lets creators pick Caption Style
/// (templates + customize), Spoken Language, Transcription Controls (Punctuation,
/// Title Case, Show Curse Words checked by default), and generate in 1 tap.
class CaptionSetupSheet extends StatefulWidget {
  const CaptionSetupSheet({
    super.key,
    required this.initialLanguage,
    this.initialTemplateId,
    this.initialEnhanceAudio = true,
    this.initialAutoEmojis = false,
    this.initialPunctuation = true,
    this.initialTitleCase = true,
    this.initialShowCurseWords = true,
    this.onOpenTemplates,
  });

  final String initialLanguage;
  final String? initialTemplateId;
  final bool initialEnhanceAudio;
  final bool initialAutoEmojis;
  final bool initialPunctuation;
  final bool initialTitleCase;
  final bool initialShowCurseWords;

  /// Optional callback allowing the creator to pick/customize from the 52-template
  /// gallery before returning to this Generate sheet.
  final Future<String?> Function(String currentTemplateId)? onOpenTemplates;

  @override
  State<CaptionSetupSheet> createState() => _CaptionSetupSheetState();
}

class _CaptionSetupSheetState extends State<CaptionSetupSheet> {
  late String _langCode = widget.initialLanguage.isEmpty ? 'hi' : widget.initialLanguage;
  late String _scriptMode = widget.initialLanguage == 'en' ? 'native' : 'roman_mix';
  late String _templateId =
      widget.initialTemplateId ?? CaptionCatalog.templates.first.id;
  late bool _enhanceAudio = widget.initialEnhanceAudio;
  late bool _autoEmojis = widget.initialAutoEmojis;
  late bool _punctuation = widget.initialPunctuation;
  late bool _titleCase = widget.initialTitleCase;
  late bool _showCurseWords = widget.initialShowCurseWords;

  static const _quickLangs = [
    ('en', 'English', 'native'),
    ('hi', 'Hinglish', 'roman_mix'),
    ('hi', 'Hindi (हिन्दी)', 'native'),
    ('te', 'Tenglish', 'roman_mix'),
    ('te', 'Telugu (తెలుగు)', 'native'),
    ('mr', 'Marathi', 'native'),
    ('ta', 'Tanglish', 'roman_mix'),
    ('ta', 'Tamil (தமிழ்)', 'native'),
    ('bn', 'Bengali', 'native'),
    ('ur', 'Urdu / Roman', 'roman_mix'),
  ];

  String get _displayLanguage {
    for (final q in _quickLangs) {
      if (q.$1 == _langCode && q.$3 == _scriptMode) return q.$2;
    }
    final found = findContentLanguageOption(_langCode);
    if (found != null) {
      return _scriptMode == 'roman_mix'
          ? '${found.name} (Roman mix)'
          : '${found.name} (${found.nativeName})';
    }
    return _langCode;
  }

  CaptionTemplate get _selectedTemplate =>
      CaptionCatalog.byId(_templateId) ?? CaptionCatalog.templates.first;

  Future<void> _pickLanguage() async {
    final picked = await showContentLanguagePickerSheet(
      context,
      initial: ContentLanguageSpec(code: _langCode, scriptMode: _scriptMode),
      title: 'Spoken language',
    );
    if (picked != null && mounted) {
      setState(() {
        _langCode = picked.code;
        _scriptMode = picked.scriptMode;
      });
    }
  }

  Future<void> _browseTemplates() async {
    if (widget.onOpenTemplates != null) {
      final chosen = await widget.onOpenTemplates!(_templateId);
      if (chosen != null && mounted) {
        setState(() => _templateId = chosen);
      }
      return;
    }
    Navigator.of(context).pop(CaptionSetupResult(
      languageCode: _langCode,
      scriptMode: _scriptMode,
      enhanceAudio: _enhanceAudio,
      autoEmojis: _autoEmojis,
      templateId: _templateId,
      punctuation: _punctuation,
      titleCase: _titleCase,
      showCurseWords: _showCurseWords,
      openTemplatesFirst: true,
    ));
  }

  Future<void> _importSrt() async {
    try {
      final res = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['srt'],
      );
      final path = res.firstOrNull?.path;
      if (path == null) return;
      final content = await File(path).readAsString();
      final rawCaps = parseSrtToCaptions(content);
      if (!mounted) return;
      if (rawCaps.isEmpty) {
        showError(context, 'No valid subtitle cues found in that .srt file.');
        return;
      }
      final formatted = CaptionFormatting.formatCaptions(
        rawCaps,
        TranscriptionPreferences(
          punctuation: _punctuation,
          titleCase: _titleCase,
          showCurseWords: _showCurseWords,
        ),
      );
      Navigator.of(context).pop(CaptionSetupResult(
        languageCode: _langCode,
        scriptMode: _scriptMode,
        enhanceAudio: _enhanceAudio,
        autoEmojis: _autoEmojis,
        templateId: _templateId,
        punctuation: _punctuation,
        titleCase: _titleCase,
        showCurseWords: _showCurseWords,
        importedCaptions: formatted,
      ));
    } catch (e) {
      if (mounted) showError(context, 'Could not read .srt file: $e');
    }
  }

  Widget _controlCheck({
    required Key key,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return CheckboxListTile(
      key: key,
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: EdgeInsets.zero,
      activeColor: AppTheme.primary,
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Colors.white)),
      value: value,
      onChanged: (v) => onChanged(v ?? value),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tpl = _selectedTemplate;
    return Material(
      color: const Color(0xFF121214),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: const Color(0xFF3F3F46), borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Icon(Icons.closed_caption_rounded, color: AppTheme.primary, size: 22),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Generate Captions', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white)),
                        Text('Choose caption template, language & transcription rules', style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 1. Caption Style / Template picker (opens 52 templates & customize)
              const Text('Caption Style & Template', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFA1A1AA))),
              const SizedBox(height: 6),
              InkWell(
                key: const Key('captionSetup.stylePicker'),
                onTap: _browseTemplates,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF18181B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.primary.withValues(alpha: 0.45)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.style_rounded, color: AppTheme.primary, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(tpl.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: Colors.white)),
                            Text(
                              '${tpl.bestFor.isNotEmpty ? tpl.bestFor.first : 'Style'} · Tap to pick or customize templates',
                              style: const TextStyle(fontSize: 11.5, color: Color(0xFFA1A1AA)),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded, color: Colors.white70),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // 2. Spoken Language picker
              const Text('Spoken Language', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFA1A1AA))),
              const SizedBox(height: 6),
              InkWell(
                key: const Key('captionSetup.languagePicker'),
                onTap: _pickLanguage,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  decoration: BoxDecoration(
                    color: const Color(0xFF18181B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF27272A)),
                  ),
                  child: Row(
                    children: [
                      Expanded(child: Text(_displayLanguage, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: Colors.white))),
                      const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white70),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // 3. Transcription Controls (Punctuation, Title Case, Show Curse Words) checked by default
              const Text('Transcription Controls', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFA1A1AA))),
              const SizedBox(height: 6),
              Material(
                color: const Color(0xFF18181B),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: const BorderSide(color: Color(0xFF27272A)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: Column(
                    children: [
                      _controlCheck(
                        key: const Key('captionSetup.punctuation'),
                        label: 'Punctuation',
                        value: _punctuation,
                        onChanged: (v) => setState(() => _punctuation = v),
                      ),
                      const Divider(height: 1, color: Color(0xFF27272A)),
                      _controlCheck(
                        key: const Key('captionSetup.titleCase'),
                        label: 'Title Case',
                        value: _titleCase,
                        onChanged: (v) => setState(() => _titleCase = v),
                      ),
                      const Divider(height: 1, color: Color(0xFF27272A)),
                      _controlCheck(
                        key: const Key('captionSetup.showCurseWords'),
                        label: 'Show Curse Words',
                        value: _showCurseWords,
                        onChanged: (v) => setState(() => _showCurseWords = v),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),

              // 4. Optional SRT import + Audio Enhancement + Emojis
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF18181B),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF27272A)),
                ),
                child: Row(
                  children: [
                    const Expanded(child: Text('Have an .srt subtitle file?', style: TextStyle(fontSize: 13, color: Colors.white70))),
                    OutlinedButton.icon(
                      key: const Key('captionSetup.importSrt'),
                      onPressed: _importSrt,
                      icon: const Icon(Icons.upload_file_rounded, size: 16),
                      label: const Text('Upload .srt'),
                    ),
                  ],
                ),
              ),
              SwitchListTile.adaptive(
                key: const Key('captionSetup.enhanceAudio'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                secondary: const Icon(Icons.graphic_eq_rounded, color: Colors.white70),
                title: const Text('Audio Enhancement', style: TextStyle(fontWeight: FontWeight.w600, color: Colors.white)),
                subtitle: const Text('Clean background noise before transcription', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                value: _enhanceAudio,
                onChanged: (v) => setState(() => _enhanceAudio = v),
              ),
              SwitchListTile.adaptive(
                key: const Key('captionSetup.autoEmojis'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                secondary: const Icon(Icons.sentiment_satisfied_alt_rounded, color: Colors.white70),
                title: const Text('Auto Emojis', style: TextStyle(fontWeight: FontWeight.w600, color: Colors.white)),
                subtitle: const Text('Add engaging emojis to key words', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                value: _autoEmojis,
                onChanged: (v) => setState(() => _autoEmojis = v),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const Key('captionSetup.generate'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: () => Navigator.of(context).pop(CaptionSetupResult(
                  languageCode: _langCode,
                  scriptMode: _scriptMode,
                  enhanceAudio: _enhanceAudio,
                  autoEmojis: _autoEmojis,
                  templateId: _templateId,
                  punctuation: _punctuation,
                  titleCase: _titleCase,
                  showCurseWords: _showCurseWords,
                )),
                icon: const Icon(Icons.auto_awesome_rounded),
                label: const Text('Generate Captions', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<CaptionSetupResult?> showCaptionSetupSheet(
  BuildContext context, {
  String initialLanguage = 'hi',
  String? initialTemplateId,
  bool initialEnhanceAudio = true,
  bool initialAutoEmojis = false,
  bool initialPunctuation = true,
  bool initialTitleCase = true,
  bool initialShowCurseWords = true,
  Future<String?> Function(String currentTemplateId)? onOpenTemplates,
}) =>
    showModalBottomSheet<CaptionSetupResult>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CaptionSetupSheet(
        initialLanguage: initialLanguage,
        initialTemplateId: initialTemplateId,
        initialEnhanceAudio: initialEnhanceAudio,
        initialAutoEmojis: initialAutoEmojis,
        initialPunctuation: initialPunctuation,
        initialTitleCase: initialTitleCase,
        initialShowCurseWords: initialShowCurseWords,
        onOpenTemplates: onOpenTemplates,
      ),
    );
