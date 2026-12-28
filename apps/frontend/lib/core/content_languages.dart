import 'package:flutter/material.dart';

import 'content_languages_data.dart';
import 'theme/app_theme.dart';
import 'util/json.dart';

export 'content_languages_data.dart';

class ContentLanguageSpec {
  const ContentLanguageSpec({
    this.code = 'en',
    this.customName,
    this.scriptMode = 'native', // 'native' | 'roman_mix' | 'roman_only'
    this.englishMixLevel = 'balanced', // 'light' | 'balanced' | 'heavy'
    this.customStyle,
  });

  final String code;
  final String? customName;
  final String scriptMode;
  final String englishMixLevel;
  final String? customStyle;

  static const english = ContentLanguageSpec();

  factory ContentLanguageSpec.fromJson(Object? raw) {
    if (raw is! Map) return english;
    final m = jMap(raw);
    final sm = jStr(m['scriptMode']) ?? 'native';
    final em = jStr(m['englishMixLevel']) ?? 'balanced';
    return ContentLanguageSpec(
      code: jStr(m['code']) ?? 'en',
      customName: jStr(m['customName']),
      scriptMode: const ['native', 'roman_mix', 'roman_only'].contains(sm) ? sm : 'native',
      englishMixLevel: const ['light', 'balanced', 'heavy'].contains(em) ? em : 'balanced',
      customStyle: jStr(m['customStyle']),
    );
  }

  Json toJson() => {
        'code': code,
        if (customName != null && customName!.trim().isNotEmpty) 'customName': customName!.trim(),
        'scriptMode': scriptMode,
        'englishMixLevel': englishMixLevel,
        if (customStyle != null && customStyle!.trim().isNotEmpty) 'customStyle': customStyle!.trim(),
      };

  ContentLanguageOption? get option => findContentLanguageOption(code);

  bool get isRtl => scriptMode == 'native' && (option?.rtl ?? false);

  String get displayLabel {
    if (code == 'custom' && (customName?.trim().isNotEmpty ?? false)) {
      return scriptMode == 'roman_mix' ? '${customName!.trim()} (Roman Mix)' : customName!.trim();
    }
    final opt = option;
    if (opt == null) return customName?.trim().isNotEmpty == true ? customName!.trim() : code;
    if (opt.code == 'en') return 'English';
    if (scriptMode == 'roman_mix') return opt.mixLabel ?? '${opt.name} + English';
    if (scriptMode == 'roman_only') return '${opt.name} (Roman)';
    return opt.nativeName.isNotEmpty && opt.nativeName != opt.name ? '${opt.name} (${opt.nativeName})' : opt.name;
  }

  int get spokenWpm {
    final opt = option;
    if (opt == null) return 130;
    if (scriptMode == 'roman_mix') return ((opt.spokenWpm + 150) / 2).round();
    return opt.spokenWpm;
  }
}

class ProjectContentLanguages {
  const ProjectContentLanguages({
    this.video = ContentLanguageSpec.english,
    this.carousel = ContentLanguageSpec.english,
    this.textPost = ContentLanguageSpec.english,
  });

  final ContentLanguageSpec video;
  final ContentLanguageSpec carousel;
  final ContentLanguageSpec textPost;

  static const defaults = ProjectContentLanguages();

  factory ProjectContentLanguages.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final m = jMap(raw);
    return ProjectContentLanguages(
      video: ContentLanguageSpec.fromJson(m['video']),
      carousel: ContentLanguageSpec.fromJson(m['carousel']),
      textPost: ContentLanguageSpec.fromJson(m['textPost']),
    );
  }

  Json toJson() => {
        'video': video.toJson(),
        'carousel': carousel.toJson(),
        'textPost': textPost.toJson(),
      };

  ProjectContentLanguages copyWith({
    ContentLanguageSpec? video,
    ContentLanguageSpec? carousel,
    ContentLanguageSpec? textPost,
  }) =>
      ProjectContentLanguages(
        video: video ?? this.video,
        carousel: carousel ?? this.carousel,
        textPost: textPost ?? this.textPost,
      );
}

ContentLanguageOption? findContentLanguageOption(String? code) {
  final c = (code ?? '').trim().toLowerCase();
  if (c.isEmpty) return null;
  final alias = switch (c) {
    'hinglish' || 'hi-latn' => 'hi',
    'tenglish' || 'te-latn' => 'te',
    'tanglish' || 'ta-latn' => 'ta',
    'marathilish' || 'mr-latn' => 'mr',
    'manglish' || 'ml-latn' => 'ml',
    'kanglish' || 'kn-latn' => 'kn',
    'benglish' || 'bn-latn' => 'bn',
    'gujlish' || 'gu-latn' => 'gu',
    'punglish' || 'pa-latn' => 'pa',
    'urdish' || 'ur-latn' => 'ur',
    'zh' => 'zh-hans',
    'tl' => 'fil',
    _ => c,
  };
  for (final l in contentLanguageCatalog) {
    if (l.code.toLowerCase() == alias) return l;
  }
  return null;
}

/// Interactive searchable picker for any of the 70+ global & Indian languages, plus
/// `Native Script` / `Romanized "-lish" Mix` / `Roman Only` and free-text custom language/dialect.
Future<ContentLanguageSpec?> showContentLanguagePickerSheet(
  BuildContext context, {
  required String title,
  required ContentLanguageSpec initial,
}) {
  return showModalBottomSheet<ContentLanguageSpec>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _ContentLanguagePickerSheet(title: title, initial: initial),
  );
}

class _ContentLanguagePickerSheet extends StatefulWidget {
  const _ContentLanguagePickerSheet({required this.title, required this.initial});
  final String title;
  final ContentLanguageSpec initial;

  @override
  State<_ContentLanguagePickerSheet> createState() => _ContentLanguagePickerSheetState();
}

class _ContentLanguagePickerSheetState extends State<_ContentLanguagePickerSheet> {
  final _searchCtl = TextEditingController();
  late final _customNameCtl = TextEditingController(text: widget.initial.customName ?? '');
  late final _customStyleCtl = TextEditingController(text: widget.initial.customStyle ?? '');

  late String _code = widget.initial.code;
  late String _scriptMode = widget.initial.scriptMode;
  late String _mixLevel = widget.initial.englishMixLevel;
  String _query = '';
  String _regionFilter = 'all'; // all | popular | indian | global

  @override
  void dispose() {
    _searchCtl.dispose();
    _customNameCtl.dispose();
    _customStyleCtl.dispose();
    super.dispose();
  }

  List<ContentLanguageOption> get _filtered {
    final q = _query.trim().toLowerCase();
    return contentLanguageCatalog.where((l) {
      if (_regionFilter != 'all' && l.region != _regionFilter) return false;
      if (q.isEmpty) return true;
      return l.name.toLowerCase().contains(q) ||
          l.nativeName.toLowerCase().contains(q) ||
          l.code.toLowerCase().contains(q) ||
          (l.mixLabel?.toLowerCase().contains(q) ?? false);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final selectedOpt = findContentLanguageOption(_code);
    final isNonEnglish = _code.toLowerCase() != 'en';

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.96,
      builder: (_, scrollCtl) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(context).viewInsets.bottom + 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              'App UI stays English. Only AI-generated scripts & copy use this setting.',
              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('lang.search'),
              controller: _searchCtl,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'Search Hinglish, Tenglish, Marathi, French...',
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final r in [
                    ('all', 'All (${contentLanguageCatalog.length})'),
                    ('popular', 'Popular'),
                    ('indian', 'Indian'),
                    ('global', 'Global'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(r.$2, style: const TextStyle(fontSize: 12)),
                        selected: _regionFilter == r.$1,
                        onSelected: (_) => setState(() => _regionFilter = r.$1),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                controller: scrollCtl,
                children: [
                  for (final opt in _filtered)
                    ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                      selected: _code.toLowerCase() == opt.code.toLowerCase(),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      title: Text(
                        opt.nativeName != opt.name ? '${opt.name} · ${opt.nativeName}' : opt.name,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                      subtitle: opt.mixLabel != null
                          ? Text('Supports ${opt.mixLabel} (English letters mix)', style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary))
                          : null,
                      trailing: _code.toLowerCase() == opt.code.toLowerCase()
                          ? Icon(Icons.check_circle_rounded, color: AppTheme.primary, size: 20)
                          : null,
                      onTap: () => setState(() {
                        _code = opt.code;
                        final qLower = _query.trim().toLowerCase();
                        final mix = (opt.mixLabel ?? '').toLowerCase();
                        if (opt.code == 'en') {
                          _scriptMode = 'native';
                        } else if (mix.isNotEmpty && qLower.isNotEmpty && mix.contains(qLower)) {
                          // Searching "Hinglish" / "Tenglish" auto-picks the English-letters mix mode.
                          _scriptMode = 'roman_mix';
                        }
                      }),
                    ),
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                    selected: _code == 'custom',
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    title: const Text('Custom language / dialect', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                    subtitle: Text('Type any regional mix or dialect freely', style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
                    trailing: _code == 'custom' ? Icon(Icons.check_circle_rounded, color: AppTheme.primary, size: 20) : null,
                    onTap: () => setState(() => _code = 'custom'),
                  ),
                  if (_code == 'custom') ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: _customNameCtl,
                      decoration: const InputDecoration(
                        labelText: 'Language / dialect name',
                        hintText: 'e.g. Hyderabad Deccani, Formal Quebec French',
                        isDense: true,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: _customStyleCtl,
                    decoration: const InputDecoration(
                      labelText: 'Style / tone hint (optional)',
                      hintText: 'e.g. Keep tech & marketing terms in English',
                      isDense: true,
                    ),
                  ),
                ],
              ),
            ),
            if (isNonEnglish) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Writing Script', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    SegmentedButton<String>(
                      segments: [
                        ButtonSegment(value: 'native', label: Text(selectedOpt != null ? 'Native' : 'Native')),
                        ButtonSegment(
                          value: 'roman_mix',
                          label: Text(selectedOpt?.mixLabel ?? 'Mix (-lish)'),
                        ),
                        const ButtonSegment(value: 'roman_only', label: Text('Roman')),
                      ],
                      selected: {_scriptMode},
                      onSelectionChanged: (s) => setState(() => _scriptMode = s.first),
                    ),
                    if (_scriptMode == 'roman_mix') ...[
                      const SizedBox(height: 8),
                      if (selectedOpt?.romanMixExample != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            'Example: "${selectedOpt!.romanMixExample}"',
                            style: TextStyle(fontSize: 11.5, color: AppTheme.primary, fontStyle: FontStyle.italic),
                          ),
                        ),
                      Text('English Mix Density', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                      const SizedBox(height: 6),
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(value: 'light', label: Text('Light')),
                          ButtonSegment(value: 'balanced', label: Text('Balanced')),
                          ButtonSegment(value: 'heavy', label: Text('Heavy')),
                        ],
                        selected: {_mixLevel},
                        onSelectionChanged: (s) => setState(() => _mixLevel = s.first),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('lang.apply'),
              onPressed: () {
                final spec = ContentLanguageSpec(
                  code: _code,
                  customName: _code == 'custom' ? _customNameCtl.text.trim() : null,
                  scriptMode: isNonEnglish ? _scriptMode : 'native',
                  englishMixLevel: _mixLevel,
                  customStyle: _customStyleCtl.text.trim().isEmpty ? null : _customStyleCtl.text.trim(),
                );
                Navigator.of(context).pop(spec);
              },
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text(
                'Use ${ContentLanguageSpec(code: _code, customName: _code == 'custom' ? _customNameCtl.text.trim() : null, scriptMode: isNonEnglish ? _scriptMode : 'native').displayLabel}',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
