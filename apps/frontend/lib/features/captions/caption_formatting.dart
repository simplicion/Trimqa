import '../../core/native_engine/edit_ir.dart';
import '../../core/network/audio_transcription_service.dart';

/// User-controlled transcription formatting rules shared across Whisper STT,
/// pasted scripts, and `.srt` subtitle imports.
class TranscriptionPreferences {
  const TranscriptionPreferences({
    this.punctuation = true,
    this.titleCase = true,
    this.showCurseWords = true,
  });

  final bool punctuation;
  final bool titleCase;
  final bool showCurseWords;

  static const defaults = TranscriptionPreferences();

  TranscriptionPreferences copyWith({
    bool? punctuation,
    bool? titleCase,
    bool? showCurseWords,
  }) =>
      TranscriptionPreferences(
        punctuation: punctuation ?? this.punctuation,
        titleCase: titleCase ?? this.titleCase,
        showCurseWords: showCurseWords ?? this.showCurseWords,
      );

  Map<String, dynamic> toJson() => {
        'punctuation': punctuation,
        'titleCase': titleCase,
        'showCurseWords': showCurseWords,
      };
}

/// Pure-Dart formatting engine for caption words and cues.
class CaptionFormatting {
  CaptionFormatting._();

  static const _profanityRoots = <String>{
    'fuck', 'fucking', 'fucked', 'fucker', 'motherfucker',
    'shit', 'shitty', 'bullshit',
    'bitch', 'bitches',
    'asshole', 'bastard', 'dick', 'pussy', 'cunt', 'whore', 'slut',
    'damn', 'crap',
    // Common Hinglish profanity roots
    'mc', 'bc', 'bhenchod', 'madarchod', 'chutiya', 'gandu', 'harami', 'kamina', 'saala',
  };

  static const _smallTitleWords = <String>{
    'a', 'an', 'and', 'as', 'at', 'but', 'by', 'for', 'in', 'nor',
    'of', 'on', 'or', 'so', 'the', 'to', 'up', 'via',
  };

  static final _stripPunctRe = RegExp(r'''[.,!?;:…"'“”‘’()\[\]{}—–-]+''');
  static final _leadingPunctRe = RegExp(r'^[^\p{L}\p{N}]+', unicode: true);
  static final _trailingPunctRe = RegExp(r'[^\p{L}\p{N}]+$', unicode: true);

  /// Formats a single token obeying `showCurseWords`, `punctuation`, and `titleCase`.
  static String formatWord(
    String raw,
    TranscriptionPreferences prefs, {
    bool isFirstInCue = true,
  }) {
    var token = raw.trim();
    if (token.isEmpty) return token;

    if (!prefs.showCurseWords) {
      final bare = token
          .replaceAll(_leadingPunctRe, '')
          .replaceAll(_trailingPunctRe, '')
          .toLowerCase();
      if (_profanityRoots.contains(bare) && bare.length >= 2) {
        final masked = '${bare[0]}${'*' * (bare.length - 1)}';
        token = token.replaceFirst(
          RegExp(RegExp.escape(bare), caseSensitive: false),
          masked,
        );
      }
    }

    if (!prefs.punctuation) {
      // Preserve decimal numbers like 3.5 or 100%, strip sentence/clause marks
      token = token.replaceAllMapped(
        RegExp(r'''(?<!\d)[.,!?;:…"'“”‘’()[\]{}—–]+|[.,!?;:…"'“”‘’()[\]{}—–]+(?!\d)'''),
        (_) => '',
      );
      token = token.replaceAll(_stripPunctRe, '');
      if (token.isEmpty) return '';
    }

    if (prefs.titleCase) {
      token = _toTitleWord(token, forceCap: isFirstInCue);
    }
    return token;
  }

  static String _toTitleWord(String word, {required bool forceCap}) {
    if (word.isEmpty) return word;
    final core = word.replaceAll(_leadingPunctRe, '').replaceAll(_trailingPunctRe, '');
    if (core.isEmpty) return word;
    // Preserve intentional ALL-CAPS acronyms (AI, CEO, USA, INR, ROI)
    if (core.length >= 2 && core.length <= 5 && core == core.toUpperCase() && RegExp(r'^[A-Z]+$').hasMatch(core)) {
      return word;
    }
    final lowerCore = core.toLowerCase();
    if (!forceCap && _smallTitleWords.contains(lowerCore)) {
      return word.replaceFirst(core, lowerCore);
    }
    final titled = '${lowerCore[0].toUpperCase()}${lowerCore.substring(1)}';
    return word.replaceFirst(core, titled);
  }

  /// Formats a [Transcript] cleanly without mutating word timestamps.
  static Transcript formatTranscript(
    Transcript transcript,
    TranscriptionPreferences prefs,
  ) {
    final formattedWords = <TranscriptWord>[];
    for (var i = 0; i < transcript.words.length; i++) {
      final w = transcript.words[i];
      final nextText = formatWord(w.text, prefs, isFirstInCue: i == 0 || i % 4 == 0);
      if (nextText.isEmpty) continue;
      formattedWords.add(TranscriptWord(
        text: nextText,
        startMs: w.startMs,
        endMs: w.endMs,
        speaker: w.speaker,
      ));
    }
    return Transcript(
      language: transcript.language,
      durationMs: transcript.durationMs,
      text: formattedWords.map((w) => w.text).join(' '),
      words: formattedWords,
      speakers: transcript.speakers,
    );
  }

  /// Formats a list of [EditIrCaption] speech cues (leaves titles intact).
  static List<EditIrCaption> formatCaptions(
    List<EditIrCaption> captions,
    TranscriptionPreferences prefs,
  ) {
    return [
      for (final c in captions)
        if (c.kind != 'caption')
          c
        else
          () {
            final newWords = <EditIrWord>[];
            for (var i = 0; i < c.words.length; i++) {
              final w = c.words[i];
              final formatted = formatWord(w.text, prefs, isFirstInCue: i == 0);
              if (formatted.isEmpty) continue;
              newWords.add(EditIrWord(text: formatted, startMs: w.startMs, endMs: w.endMs));
            }
            final nextText = newWords.isNotEmpty
                ? newWords.map((w) => w.text).join(' ')
                : c.text
                    .split(RegExp(r'\s+'))
                    .asMap()
                    .entries
                    .map((e) => formatWord(e.value, prefs, isFirstInCue: e.key == 0))
                    .where((s) => s.isNotEmpty)
                    .join(' ');
            return EditIrCaption(
              id: c.id,
              kind: c.kind,
              startMs: c.startMs,
              endMs: c.endMs,
              text: nextText,
              words: newWords,
              style: c.style,
              language: c.language,
            );
          }(),
    ];
  }
}
