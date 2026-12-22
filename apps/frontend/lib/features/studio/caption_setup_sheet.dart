import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/content_languages.dart';
import '../../core/native_engine/edit_ir.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';

/// Pure-Dart SubRip (`.srt`) parser producing word-timed [EditIrCaption] entries.
/// Supports CRLF/LF, BOM, multi-line cues, and comma/period millisecond separators.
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
    this.importedCaptions,
  });

  final String languageCode;
  final String scriptMode;
  final bool enhanceAudio;
  final bool autoEmojis;
  final List<EditIrCaption>? importedCaptions;
}

/// Kalakar-grade 1-step Language & Transcription entry modal.
/// Lets creators pick spoken language (including `Hinglish`, `Tenglish`, native scripts),
/// optionally upload `.srt` subtitles, toggle Audio Enhancement & Auto-Emojis, and generate in 1 tap.
class CaptionSetupSheet extends StatefulWidget {
  const CaptionSetupSheet({
    super.key,
    required this.initialLanguage,
    this.initialEnhanceAudio = true,
    this.initialAutoEmojis = false,
  });

  final String initialLanguage;
  final bool initialEnhanceAudio;
  final bool initialAutoEmojis;

  @override
  State<CaptionSetupSheet> createState() => _CaptionSetupSheetState();
}

class _CaptionSetupSheetState extends State<CaptionSetupSheet> {
  late String _langCode = widget.initialLanguage.isEmpty ? 'hi' : widget.initialLanguage;
  late String _scriptMode = widget.initialLanguage == 'en' ? 'native' : 'roman_mix';
  late bool _enhanceAudio = widget.initialEnhanceAudio;
  late bool _autoEmojis = widget.initialAutoEmojis;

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
      return _scriptMode == 'roman_mix' ? '${found.name} (Roman mix)' : '${found.name} (${found.nativeName})';
    }
    return _langCode;
  }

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

  Future<void> _importSrt() async {
    try {
      final res = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['srt'],
      );
      final path = res.firstOrNull?.path;
      if (path == null) return;
      final content = await File(path).readAsString();
      final caps = parseSrtToCaptions(content);
      if (!mounted) return;
      if (caps.isEmpty) {
        showError(context, 'No valid subtitle cues found in that .srt file.');
        return;
      }
      Navigator.of(context).pop(CaptionSetupResult(
        languageCode: _langCode,
        scriptMode: _scriptMode,
        enhanceAudio: _enhanceAudio,
        autoEmojis: _autoEmojis,
        importedCaptions: caps,
      ));
    } catch (e) {
      if (mounted) showError(context, 'Could not read .srt file: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(width: 36, height: 4, decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(2))),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(Icons.translate_rounded, color: AppTheme.primary, size: 22),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Language Settings', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                        Text('Configure spoken language & writing style', style: TextStyle(fontSize: 12, color: Colors.grey)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text('What language is spoken?', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
              const SizedBox(height: 8),
              InkWell(
                key: const Key('captionSetup.languagePicker'),
                onTap: _pickLanguage,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: cs.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      Expanded(child: Text(_displayLanguage, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
                      const Icon(Icons.keyboard_arrow_down_rounded),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const Expanded(child: Text('Already have captions for this video?', style: TextStyle(fontSize: 13))),
                    OutlinedButton.icon(
                      key: const Key('captionSetup.importSrt'),
                      onPressed: _importSrt,
                      icon: const Icon(Icons.upload_file_rounded, size: 16),
                      label: const Text('Upload .srt'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              SwitchListTile.adaptive(
                key: const Key('captionSetup.enhanceAudio'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                secondary: const Icon(Icons.graphic_eq_rounded),
                title: const Text('Audio Enhancement', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('Clean background noise before transcription'),
                value: _enhanceAudio,
                onChanged: (v) => setState(() => _enhanceAudio = v),
              ),
              SwitchListTile.adaptive(
                key: const Key('captionSetup.autoEmojis'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                secondary: const Icon(Icons.sentiment_satisfied_alt_rounded),
                title: const Text('Emojis', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('Add engaging emojis to key words automatically'),
                value: _autoEmojis,
                onChanged: (v) => setState(() => _autoEmojis = v),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                key: const Key('captionSetup.generate'),
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                onPressed: () => Navigator.of(context).pop(CaptionSetupResult(
                  languageCode: _langCode,
                  scriptMode: _scriptMode,
                  enhanceAudio: _enhanceAudio,
                  autoEmojis: _autoEmojis,
                )),
                icon: const Icon(Icons.arrow_forward_rounded),
                label: const Text('Generate Transcription', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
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
  bool initialEnhanceAudio = true,
  bool initialAutoEmojis = false,
}) => showModalBottomSheet<CaptionSetupResult>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  builder: (_) => CaptionSetupSheet(
    initialLanguage: initialLanguage,
    initialEnhanceAudio: initialEnhanceAudio,
    initialAutoEmojis: initialAutoEmojis,
  ),
);
