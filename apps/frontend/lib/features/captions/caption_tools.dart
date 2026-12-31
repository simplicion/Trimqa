import '../../core/native_engine/edit_ir.dart';
import '../../core/network/audio_transcription_service.dart';

/// Pure caption helpers: subtitle files, key-word picks, and fonts for non-Latin scripts. Captions never
/// get emoji. The key-word and font rules match `packages/video-contracts/src/caption-enhance.ts`
/// (what the AI Director applies), so manual and AI captions look the same.
class CaptionTools {
  CaptionTools._();

  // ── Subtitle files ─────────────────────────────────────────────────────────

  static String _stamp(int ms, String sep) {
    String two(int v) => v.toString().padLeft(2, '0');
    final h = ms ~/ 3600000, m = (ms ~/ 60000) % 60, s = (ms ~/ 1000) % 60;
    return '${two(h)}:${two(m)}:${two(s)}$sep${(ms % 1000).toString().padLeft(3, '0')}';
  }

  static List<EditIrCaption> _speech(MobileEditIr ir) =>
      [for (final c in ir.captions) if (c.kind == 'caption' && c.text.trim().isNotEmpty) c]
        ..sort((a, b) => a.startMs.compareTo(b.startMs));

  /// The speech captions as a SubRip (.srt) file, on the edited timeline.
  static String toSrt(MobileEditIr ir) {
    final b = StringBuffer();
    var n = 1;
    for (final c in _speech(ir)) {
      b
        ..writeln(n++)
        ..writeln('${_stamp(c.startMs, ',')} --> ${_stamp(c.endMs, ',')}')
        ..writeln(c.text.trim())
        ..writeln();
    }
    return b.toString();
  }

  /// The speech captions as a WebVTT (.vtt) file, on the edited timeline.
  static String toVtt(MobileEditIr ir) {
    final b = StringBuffer('WEBVTT\n\n');
    for (final c in _speech(ir)) {
      b
        ..writeln('${_stamp(c.startMs, '.')} --> ${_stamp(c.endMs, '.')}')
        ..writeln(c.text.trim())
        ..writeln();
    }
    return b.toString();
  }

  static String _assStamp(int ms) {
    final clamped = ms < 0 ? 0 : ms;
    final h = clamped ~/ 3600000;
    final m = (clamped ~/ 60000) % 60;
    final s = (clamped ~/ 1000) % 60;
    final cs = (clamped % 1000) ~/ 10;
    String two(int v) => v.toString().padLeft(2, '0');
    return '$h:${two(m)}:${two(s)}.${two(cs)}';
  }

  static String _assColor(String? hex, {String fallback = '&H00FFFFFF'}) {
    if (hex == null || hex.isEmpty) return fallback;
    final clean = hex.replaceFirst('#', '').trim();
    if (clean.length != 6 && clean.length != 8) return fallback;
    final r = clean.substring(0, 2).toUpperCase();
    final g = clean.substring(2, 4).toUpperCase();
    final bl = clean.substring(4, 6).toUpperCase();
    // ASS uses &HAABBGGRR (00 = opaque, FF = transparent)
    final a = clean.length == 8
        ? (255 - int.parse(clean.substring(6, 8), radix: 16)).toRadixString(16).padLeft(2, '0').toUpperCase()
        : '00';
    return '&H$a$bl$g$r';
  }

  static String _assEscape(String s) => s.replaceAll('\r', '').replaceAll('\n', r'\N').replaceAll('{', '(').replaceAll('}', ')');

  /// The speech captions as an Advanced SubStation Alpha (.ass) file with karaoke word tags (`\kf`).
  static String toAss(MobileEditIr ir, {String title = 'Trimqa Captions'}) {
    final speech = _speech(ir);
    final refStyle = speech.firstOrNull?.style ?? const <String, dynamic>{};
    final fontFamily = (refStyle['fontFamily'] as String?) ?? 'Inter';
    final fontSize = ((refStyle['fontSizePx'] as num?)?.toDouble() ?? 56).round().clamp(16, 220);
    final primary = _assColor(refStyle['highlightColor'] as String?, fallback: '&H0000E6FF');
    final secondary = _assColor(refStyle['textColor'] as String?, fallback: '&H00FFFFFF');
    final outline = _assColor(refStyle['strokeColor'] as String?, fallback: '&H00000000');
    final outlineW = ((refStyle['strokeWidthPx'] as num?)?.toDouble() ?? 3).clamp(0, 12).toStringAsFixed(1);
    final b = StringBuffer()
      ..writeln('[Script Info]')
      ..writeln('Title: $title')
      ..writeln('ScriptType: v4.00+')
      ..writeln('PlayResX: ${ir.canvas.width}')
      ..writeln('PlayResY: ${ir.canvas.height}')
      ..writeln('ScaledBorderAndShadow: yes')
      ..writeln()
      ..writeln('[V4+ Styles]')
      ..writeln('Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding')
      ..writeln('Style: Default,$fontFamily,$fontSize,$primary,$secondary,$outline,&H80000000,-1,0,0,0,100,100,0,0,1,$outlineW,2,2,60,60,180,1')
      ..writeln()
      ..writeln('[Events]')
      ..writeln('Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text');

    for (final c in speech) {
      final start = _assStamp(c.startMs);
      final end = _assStamp(c.endMs);
      final text = c.words.isEmpty
          ? _assEscape(c.text.trim())
          : c.words.map((w) {
              final durCs = ((w.endMs - w.startMs) ~/ 10).clamp(1, 3000);
              return '{\\kf$durCs}${_assEscape(w.text)}';
            }).join(' ');
      b.writeln('Dialogue: 0,$start,$end,Default,,0,0,0,,$text');
    }
    return b.toString();
  }

  // ── Key words ──────────────────────────────────────────────────────────────

  static const _stop = {
    'because', 'should', 'would', 'could', 'really', 'actually', 'basically', 'literally', 'something', 'anything',
    'everything', 'nothing', 'people', 'things', 'through', 'before', 'between', 'without', 'around', 'another',
    'always', 'little', 'having', 'going', 'doing', 'being', 'there', 'their', 'these', 'those', 'which', 'where',
    'about', 'after', 'again', 'other', 'every',
  };

  static String _bare(String w) => w.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}%$₹€£]', unicode: true), '');

  static const _moneyKeywords = {
    'dollar', 'dollars', 'million', 'millions', 'billion', 'billions', 'crore', 'crores', 'lakh', 'lakhs',
    'money', 'profit', 'profits', 'revenue', 'wealth', 'salary', 'investment', 'invest', 'billionaire', 'millionaire',
    'paisa', 'paise', 'rupee', 'rupees', 'income', 'earning', 'earnings', 'sales', 'roas', 'roi', 'cash', 'price',
    'fayda', 'kamai', 'dabbu',
  };

  static const _warningKeywords = {
    'danger', 'dangerous', 'warning', 'mistake', 'mistakes', 'failure', 'fail', 'ruined', 'illegal', 'banned',
    'scam', 'trap', 'avoid', 'stop', 'never', 'wrong', 'loss', 'galti', 'nuksan', 'khatra', 'ban', 'blocked',
  };

  static const _emojiByKeyword = <String, String>{
    'money': '💰', 'cash': '💵', 'profit': '📈', 'profits': '📈', 'revenue': '💰', 'salary': '💵',
    'crore': '💰', 'crores': '💰', 'lakh': '💰', 'lakhs': '💰', 'million': '🚀', 'billion': '🚀',
    'paisa': '💰', 'paise': '💰', 'kamai': '💰', 'growth': '📈', 'grow': '📈', 'scale': '🚀',
    'viral': '🔥', 'fire': '🔥', 'insane': '🔥', 'crazy': '🤯', 'mind': '🧠', 'brain': '🧠',
    'secret': '🤫', 'hack': '⚡', 'fast': '⚡', 'speed': '⚡', 'quick': '⚡', 'power': '💪',
    'mistake': '⚠️', 'mistakes': '⚠️', 'warning': '⚠️', 'danger': '🚨', 'galti': '⚠️', 'stop': '🛑',
    'banned': '🚫', 'ban': '🚫', 'illegal': '🚫', 'scam': '🚨', 'loss': '📉', 'nuksan': '📉',
    'idea': '💡', 'tip': '💡', 'tips': '💡', 'trick': '✨', 'free': '🎁', 'gift': '🎁',
    'time': '⏱️', 'minute': '⏱️', 'minutes': '⏱️', 'hour': '⏳', 'hours': '⏳', 'daily': '📅',
    'win': '🏆', 'best': '🏆', 'top': '🔝', 'goal': '🎯', 'focus': '🎯', 'target': '🎯',
    'love': '❤️', 'heart': '❤️', 'happy': '😊', 'smile': '😊', 'super': '🔥', 'bro': '👊',
    'video': '🎬', 'reel': '🎬', 'reels': '🎬', 'camera': '📸', 'shoot': '🎥', 'edit': '✂️',
    'ai': '🤖', 'app': '📱', 'phone': '📱', 'mobile': '📱', 'youtube': '▶️', 'instagram': '📸',
    'check': '✅', 'done': '✅', 'right': '✅', 'easy': '✅', 'step': '👉', 'link': '🔗',
    'book': '📚', 'learn': '📚', 'study': '📚', 'work': '💼', 'business': '💼', 'founder': '🚀',
    'lock': '🔒', 'trust': '🤝', 'team': '👥', 'brand': '✨', 'fayda': '✅', 'khatra': '🚨',
  };

  /// Detects the highest-impact word and its semantic colour category (`money` → green,
  /// `warning` → red, else `highlight`), matching `packages/video-contracts/src/caption-enhance.ts`
  /// plus Hinglish/Tenglish business keywords.
  static ({int index, String color, String category})? detectCaptionEmphasis(
    List<String> words, {
    String defaultHighlight = '#FFE600',
  }) {
    for (var i = 0; i < words.length; i++) {
      final raw = words[i];
      if (RegExp(r'[$₹€£]').hasMatch(raw) || _moneyKeywords.contains(_bare(raw))) {
        return (index: i, color: '#22C55E', category: 'money');
      }
    }
    for (var i = 0; i < words.length; i++) {
      if (_warningKeywords.contains(_bare(words[i]))) {
        return (index: i, color: '#EF4444', category: 'warning');
      }
    }
    final idx = keywordIndex(words);
    if (idx != null) {
      return (index: idx, color: defaultHighlight, category: 'highlight');
    }
    return null;
  }

  /// True when [w] is a filler/stop word that should never receive automatic emphasis or emoji.
  static bool isStopWord(String w) => _stop.contains(_bare(w)) || _bare(w).runes.length < 3;

  /// Estimates vocal emphasis peak timestamps (ms) from speech prosody rather than
  /// musical beat detection: pause-preceded punch words (`>= 220 ms` breath), numbers/currency,
  /// money/warning keywords, and exclamation/question emphasis words.
  static List<int> vocalStressPeaksFromWords(List<TranscriptWord> words) {
    final peaks = <int>[];
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      final text = w.text.trim();
      if (isStopWord(text)) continue;
      final gapBefore = i == 0 ? 0 : w.startMs - words[i - 1].endMs;
      final isSemantic = RegExp(r'[$₹€£%0-9]').hasMatch(text) ||
          _moneyKeywords.contains(_bare(text)) ||
          _warningKeywords.contains(_bare(text));
      final isExclaimed = text.endsWith('!') || text.endsWith('?');
      final isAfterPause = gapBefore >= 220 && _bare(text).runes.length >= 4;
      if (isSemantic || isExclaimed || isAfterPause) {
        peaks.add((w.startMs + w.endMs) ~/ 2);
      }
    }
    return peaks;
  }

  /// Returns a tasteful contextual emoji for [word], or null when none fits.
  static String? suggestEmojiForWord(String word) {
    final key = _bare(word);
    if (key.isEmpty) return null;
    if (_emojiByKeyword.containsKey(key)) return _emojiByKeyword[key];
    if (RegExp(r'[%₹$€£]').hasMatch(word)) return '💰';
    return null;
  }

  static final _hasEmojiRe = RegExp(r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]', unicode: true);

  /// Inserts tasteful contextual emojis into speech captions (at most 1 emoji per [minGapCues]
  /// cues; skips cues that already contain an emoji). Idempotent and offline-safe.
  static MobileEditIr insertAutoEmojis(MobileEditIr ir, {int minGapCues = 2}) {
    var gap = minGapCues;
    final next = <EditIrCaption>[];
    for (final c in ir.captions) {
      if (c.kind != 'caption' || c.words.isEmpty || _hasEmojiRe.hasMatch(c.text)) {
        next.add(c);
        gap++;
        continue;
      }
      if (gap < minGapCues) {
        next.add(c);
        gap++;
        continue;
      }
      String? picked;
      for (final w in c.words) {
        final em = suggestEmojiForWord(w.text);
        if (em != null) {
          picked = em;
          break;
        }
      }
      if (picked == null) {
        next.add(c);
        gap++;
        continue;
      }
      gap = 0;
      final last = c.words.last;
      final words = [
        ...c.words.sublist(0, c.words.length - 1),
        EditIrWord(
          text: '${last.text} $picked',
          startMs: last.startMs,
          endMs: last.endMs,
          highlight: last.highlight,
          color: last.color,
          scale: last.scale,
        ),
      ];
      next.add(EditIrCaption(
        id: c.id,
        kind: c.kind,
        startMs: c.startMs,
        endMs: c.endMs,
        text: '${c.text.trimRight()} $picked',
        words: words,
        style: c.style,
        language: c.language,
      ));
    }
    return ir.copyWith(captions: next);
  }

  /// Index of the word worth emphasising in one caption, or null: a number / amount first, else the
  /// longest content word (6+ letters). At most one per caption.
  static int? keywordIndex(List<String> words) {
    for (var i = 0; i < words.length; i++) {
      if (RegExp(r'[0-9%$₹€£]').hasMatch(words[i])) return i;
    }
    int? best;
    var bestLen = 5;
    for (var i = 0; i < words.length; i++) {
      final w = _bare(words[i]);
      final len = w.runes.length;
      if (len > bestLen && !_stop.contains(w)) {
        best = i;
        bestLen = len;
      }
    }
    return best;
  }

  // ── Fonts for non-Latin scripts ────────────────────────────────────────────

  static const _scripts = <(int, int, String, Set<String>)>[
    (0x0900, 0x097F, 'Noto Sans Devanagari', {'Poppins', 'Baloo 2'}),
    (0x0980, 0x09FF, 'Noto Sans Bengali', {}),
    (0x0A00, 0x0A7F, 'Noto Sans Gurmukhi', {}),
    (0x0A80, 0x0AFF, 'Noto Sans Gujarati', {}),
    (0x0B00, 0x0B7F, 'Noto Sans Oriya', {}),
    (0x0B80, 0x0BFF, 'Noto Sans Tamil', {}),
    (0x0C00, 0x0C7F, 'Noto Sans Telugu', {}),
    (0x0C80, 0x0CFF, 'Noto Sans Kannada', {}),
    (0x0D00, 0x0D7F, 'Noto Sans Malayalam', {}),
    (0x0600, 0x06FF, 'Noto Sans Arabic', {'Cairo', 'Tajawal'}),
    (0x0750, 0x077F, 'Noto Sans Arabic', {'Cairo', 'Tajawal'}),
    (0x08A0, 0x08FF, 'Noto Sans Arabic', {'Cairo', 'Tajawal'}),
    (0xFB50, 0xFEFF, 'Noto Sans Arabic', {'Cairo', 'Tajawal'}),
    (0x0E00, 0x0E7F, 'Noto Sans Thai', {'Kanit', 'Prompt'}),
    (0x3040, 0x30FF, 'Noto Sans JP', {}),
    (0x31F0, 0x31FF, 'Noto Sans JP', {}),
    (0xAC00, 0xD7AF, 'Noto Sans KR', {}),
    (0x1100, 0x11FF, 'Noto Sans KR', {}),
    (0x3130, 0x318F, 'Noto Sans KR', {}),
    (0x4E00, 0x9FFF, 'Noto Sans SC', {'Noto Sans JP'}),
    (0x3400, 0x4DBF, 'Noto Sans SC', {'Noto Sans JP'}),
    (0x0590, 0x05FF, 'Noto Sans Hebrew', {}),
  ];

  /// The font family to draw [text] with: [family] when it covers the text's script, else the Noto Sans
  /// family for that script (so Hindi, Tamil, … keep the caption's weight instead of a thin system font).
  static String fontFor(String text, String family) {
    for (final r in text.runes) {
      for (final (lo, hi, noto, covered) in _scripts) {
        if (r >= lo && r <= hi) return covered.contains(family) ? family : noto;
      }
    }
    return family;
  }
}
