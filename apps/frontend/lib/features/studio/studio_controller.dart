import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Size;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:pro_video_editor/pro_video_editor.dart' as pro;

import '../../core/native_engine/media_engine_service.dart';
import '../../core/network/audio_transcription_service.dart';
import '../director/ai_director_service.dart';
import '../director/local_director_planner.dart';
import '../director/vision_service.dart';
import 'caption_catalog.dart';
import 'caption_formatting.dart';
import 'caption_template_apply.dart';
import 'caption_tools.dart';
import 'caption_v2_painter.dart';
import 'pro_editor/pro_clips_sync.dart';
import 'pro_editor/pro_director_bridge.dart';
import 'studio_drafts_service.dart';
import 'studio_telemetry.dart';

enum TranscriptState { idle, running, ready, failed }

/// One chat bubble in the AI Director panel.
class DirectorMessage {
  DirectorMessage({
    required this.fromUser,
    required this.text,
    this.response,
    this.applied = false,
    this.failed = false,
    this.structuralConflict = false,
    this.baseRevision = 0,
  });

  final bool fromUser;
  final String text;
  final DirectorResponse? response;
  bool applied;
  final bool failed;
  bool structuralConflict;
  final int baseRevision;
}

/// Live export progress + result state read by [ExportSheet].
class ExportState {
  const ExportState({
    this.stage = 'Preparing…',
    this.progress = 0.0,
    this.result,
    this.error,
    this.warnings = const [],
    this.credits = const [],
  });

  final String stage;
  final double progress;
  final RenderResult? result;
  final Object? error;
  final List<String> warnings;
  final List<String> credits;

  ExportState copyWith({
    String? stage,
    double? progress,
    RenderResult? result,
    Object? error,
    bool clearError = false,
    List<String>? warnings,
    List<String>? credits,
  }) =>
      ExportState(
        stage: stage ?? this.stage,
        progress: progress ?? this.progress,
        result: result ?? this.result,
        error: clearError ? null : (error ?? this.error),
        warnings: warnings ?? this.warnings,
        credits: credits ?? this.credits,
      );
}

/// Optional callback injected by [StudioSessionScreen] to composite active
/// ProImageEditor paint/text/filter/crop/caption layers during export.
typedef ProExportRenderCallback = Future<String> Function(
  ExportSettings settings,
  String taskId,
  void Function(double progress) onProgress,
);

/// Coordinates Trimqa's `pro_video_editor` editing session with AI Director,
/// Whisper transcription, 52 Curated Captions V2, drafts, and export.
class StudioController extends ChangeNotifier {
  StudioController({
    required this.director,
    required this.transcriber,
    this.localPlanner,
    this.vision,
    this.projectId,
    this.postId,
    this.pieceId,
    this.hook,
    this.script,
    this.aspect = '9:16',
    this.draftId,
    this.onDraftSaved,
    this.requestMicPermission,
  });

  final AiDirectorService director;
  final AudioTranscriptionService transcriber;
  final LocalDirectorPlanner? localPlanner;
  final ShotLogService? vision;
  final String? projectId;
  final String? postId;
  final String? pieceId;
  final String? hook;
  final String? script;
  final String aspect;
  String? draftId;
  final Future<void> Function(StudioDraft draft)? onDraftSaved;
  final Future<bool> Function()? requestMicPermission;

  /// Injected by [StudioSessionScreen] so [ExportSheet] delegates rendering to
  /// `ProVideoEditor.instance.renderVideoToFile` with live editor parameters.
  ProExportRenderCallback? onExportRender;

  // ── Media & Timeline IR State ─────────────────────────────────────────────
  MobileEditIr? _ir;
  MobileEditIr? get ir => _ir;

  String? _sourcePath;
  String? get sourcePath => _sourcePath;

  final Map<String, String> _sourcePaths = {};
  Map<String, String> get sourcePaths => Map.unmodifiable(_sourcePaths);
  Map<String, String> get assetPaths => sourcePaths;

  void addSourcePath(String assetId, String path) {
    if (path.isNotEmpty) _sourcePaths[assetId] = path;
  }

  int _selectedClipIndex = 0;
  int get selectedClipIndex {
    final len = _ir?.clips.length ?? 0;
    if (len == 0) return 0;
    return _selectedClipIndex.clamp(0, len - 1);
  }

  void selectClip(int index) {
    final len = _ir?.clips.length ?? 0;
    _selectedClipIndex = len == 0 ? 0 : index.clamp(0, len - 1);
    _safeNotify();
  }

  int? _voiceoverStartMs;
  int? get voiceoverStartMs => _voiceoverStartMs;
  bool get recordingVoiceover => _voiceoverStartMs != null;

  /// Optional preview playback callback hooked by StudioSessionScreen.
  void Function(bool play)? onPreviewPlayback;

  VideoMetadata? _metadata;
  VideoMetadata? get metadata => _metadata;

  int _revision = 0;
  int get revision => _revision;

  int _playheadMs = 0;
  int get playheadMs => _playheadMs;
  final ValueNotifier<Duration> playheadNotifier = ValueNotifier(Duration.zero);

  bool _playing = false;
  bool get playing => _playing;

  final List<MobileEditIr> _undoStack = [];
  final List<MobileEditIr> _redoStack = [];
  static const int _maxHistory = 60;

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  String? _lastActionLabel;
  String? get lastActionLabel => _lastActionLabel;

  // ── Speech / Captions / Analysis State ────────────────────────────────────
  TranscriptState _transcriptState = TranscriptState.idle;
  TranscriptState get transcriptState => _transcriptState;

  Transcript? _transcript;
  Transcript? get transcript => _transcript;

  Object? _transcriptError;
  Object? get transcriptError => _transcriptError;

  List<TranscriptWord> get words => _transcript?.words ?? const [];

  String? _spokenLanguage;
  String? get spokenLanguage => _spokenLanguage;

  String? _selectedCaptionTemplateId;
  String? get selectedCaptionTemplateId => _selectedCaptionTemplateId;

  TranscriptionPreferences _transcriptionPrefs = TranscriptionPreferences.defaults;
  TranscriptionPreferences get transcriptionPrefs => _transcriptionPrefs;

  void setTranscriptionPreferences(TranscriptionPreferences prefs) {
    _transcriptionPrefs = prefs;
    _safeNotify();
  }

  CaptionOverrides _pendingCaptionOverrides = const CaptionOverrides();
  CaptionOverrides get pendingCaptionOverrides => _pendingCaptionOverrides;

  String? _selectedCaptionId;
  String? get selectedCaptionId => _selectedCaptionId;

  EditIrCaption? get selectedCaption {
    final id = _selectedCaptionId;
    if (id == null || _ir == null) return null;
    for (final c in _ir!.captions) {
      if (c.id == id) return c;
    }
    return null;
  }

  List<SilenceRange>? _silences;
  List<SilenceRange>? get silences => _silences;

  List<FaceSample>? _faces;
  List<FaceSample>? get faces => _faces;

  List<int>? _beatsMs;
  List<int>? get beatsMs => _beatsMs;

  MediaIntelligence? _intelligence;
  MediaIntelligence? get intelligence => _intelligence;

  Map<String, dynamic>? _shotLog;
  bool _visionBusy = false;
  bool get visionBusy => _visionBusy;

  bool? _visionConsent;
  bool? get visionConsent => _visionConsent;

  // ── AI Director Conversation State ────────────────────────────────────────
  final List<DirectorMessage> _messages = [];
  List<DirectorMessage> get messages => List.unmodifiable(_messages);

  bool _directorBusy = false;
  bool get directorBusy => _directorBusy;

  bool _visualChecking = false;
  bool get visualChecking => _visualChecking;

  bool _waitingForClipAnalysis = false;
  bool get waitingForClipAnalysis => _waitingForClipAnalysis;

  String? _lastDirectorPrompt;
  final Map<String, String> _collectedCredits = {};

  // ── Export State ──────────────────────────────────────────────────────────
  ExportSettings exportSettings = ExportSettings.studioDefault;
  ExportState? _export;
  ExportState? get export => _export;

  String? _activeExportTaskId;
  StreamSubscription<pro.ProgressModel>? _exportProgressSub;
  bool _disposed = false;
  CancelToken? _activeCancel;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  // ── Initialization & Media Analysis ───────────────────────────────────────
  Future<void> load(
    String path, {
    List<String>? extraSourcePaths,
    MobileEditIr? initialIr,
    int initialPlayheadMs = 0,
    String? draftId,
    bool autoTranscribe = false,
  }) async {
    _sourcePath = path;
    _sourcePaths['primary'] = path;
    if (extraSourcePaths != null) {
      for (var i = 0; i < extraSourcePaths.length; i++) {
        final p = extraSourcePaths[i];
        if (p.isNotEmpty && p != path) {
          _sourcePaths['clip_${i + 2}'] = p;
        }
      }
    }
    if (draftId != null) this.draftId = draftId;
    _playheadMs = initialPlayheadMs;
    playheadNotifier.value = Duration(milliseconds: initialPlayheadMs);

    try {
      _metadata = await MediaEngineService.getVideoInfo(path);
    } catch (_) {
      _metadata = VideoMetadata(
        durationMs: initialIr?.durationMs ?? 15000,
        width: initialIr?.canvas.width ?? 1080,
        height: initialIr?.canvas.height ?? 1920,
        rotation: 0,
        hasVideo: true,
        hasAudio: true,
        frameRate: 30,
      );
    }

    final dur = _metadata!.durationMs > 0 ? _metadata!.durationMs : 15000;
    final w = (_metadata!.displayWidth > 0 ? _metadata!.displayWidth : 1080) & ~1;
    final h = (_metadata!.displayHeight > 0 ? _metadata!.displayHeight : 1920) & ~1;

    _ir = initialIr ??
        MobileEditIr(
          projectId: projectId ?? '',
          canvas: EditIrCanvas(aspect: aspect, width: w, height: h, fps: (_metadata!.frameRate ?? 30).round()),
          durationMs: dur,
          clips: [
            EditIrClip(
              id: 'clip_1',
              assetId: 'primary',
              sourceStartMs: 0,
              sourceEndMs: dur,
              timelineStartMs: 0,
              timelineEndMs: dur,
            ),
          ],
          sources: [
            EditIrSource(assetId: 'primary', durationMs: dur, width: w, height: h),
          ],
        );

    _undoStack.clear();
    _redoStack.clear();
    _safeNotify();

    // Background clip intelligence + transcription (non-blocking).
    unawaited(_probeClipAnalysis(path));
    if (autoTranscribe && (_metadata?.hasAudio ?? true)) {
      unawaited(transcribe());
    }
  }

  Future<void> _probeClipAnalysis(String path) async {
    try {
      final rawSilences = await MediaEngineService.detectSilences(sourcePath: path);
      _silences = [for (final s in rawSilences) SilenceRange(s.startMs, s.endMs)];
    } catch (_) {
      _silences = const [];
    }
    _safeNotify();

    try {
      final beatInfo = await MediaEngineService.detectBeats(audioPath: path);
      _beatsMs = beatInfo.beatsMs;
    } catch (_) {}

    try {
      final rawFaces = await MediaEngineService.detectFaces(sourcePath: path);
      _faces = rawFaces;
    } catch (_) {}
    _safeNotify();
  }

  // ── Timeline Mutation + Undo/Redo ─────────────────────────────────────────
  void apply(
    MobileEditIr Function(MobileEditIr ir) op, {
    String? done,
    bool recordUndo = true,
  }) {
    final cur = _ir;
    if (cur == null) return;
    final next = op(cur);
    if (identical(next, cur)) return;
    if (recordUndo) {
      _undoStack.add(cur);
      if (_undoStack.length > _maxHistory) _undoStack.removeAt(0);
      _redoStack.clear();
    }
    _ir = next;
    _revision++;
    _lastActionLabel = done;
    _safeNotify();
  }

  void applyEdit(MobileEditIr Function(MobileEditIr ir) op, {String? done}) =>
      apply(op, done: done);

  bool undo() {
    if (_undoStack.isEmpty || _ir == null) return false;
    _redoStack.add(_ir!);
    _ir = _undoStack.removeLast();
    _revision++;
    _lastActionLabel = 'Undone';
    _safeNotify();
    return true;
  }

  bool redo() {
    if (_redoStack.isEmpty || _ir == null) return false;
    _undoStack.add(_ir!);
    _ir = _redoStack.removeLast();
    _revision++;
    _lastActionLabel = 'Redone';
    _safeNotify();
    return true;
  }

  void setPlaytime(Duration pos) {
    final ms = pos.inMilliseconds;
    if (_playheadMs == ms) return;
    _playheadMs = ms;
    playheadNotifier.value = pos;
  }

  void setPlaying(bool v) {
    if (_playing == v) return;
    _playing = v;
    _safeNotify();
  }

  void selectCaption(String? id) {
    _selectedCaptionId = id;
    _safeNotify();
  }

  void setSpokenLanguage(String? code) {
    _spokenLanguage = code;
    _safeNotify();
  }

  void setSelectedCaptionTemplate(String? templateId) {
    _selectedCaptionTemplateId = templateId;
    _safeNotify();
  }

  void setPendingCaptionOverrides(CaptionOverrides overrides) {
    _pendingCaptionOverrides = overrides;
    _safeNotify();
  }

  // ── Whisper Speech-to-Text & Translation ──────────────────────────────────
  Future<void> transcribe({
    String language = 'auto',
    String scriptMode = 'native',
    bool enhanceAudio = false,
    bool punctuation = true,
    bool titleCase = true,
    bool showCurseWords = true,
  }) async {
    final path = _sourcePath;
    if (path == null || _transcriptState == TranscriptState.running) return;
    _transcriptState = TranscriptState.running;
    _transcriptError = null;
    if (language != 'auto') _spokenLanguage = language;
    _transcriptionPrefs = TranscriptionPreferences(
      punctuation: punctuation,
      titleCase: titleCase,
      showCurseWords: showCurseWords,
    );
    _safeNotify();

    try {
      final tmp = await getTemporaryDirectory();
      final wavPath = '${tmp.path}/stt_${DateTime.now().microsecondsSinceEpoch}.m4a';
      final audio = await MediaEngineService.extractAudio(sourcePath: path, destPath: wavPath);
      final rawResult = await transcriber.transcribe(
        audio.path,
        language: language,
        prompt: script,
        enhanceAudio: enhanceAudio,
        scriptMode: scriptMode,
        punctuation: punctuation,
        titleCase: titleCase,
        showCurseWords: showCurseWords,
      );
      _transcript = CaptionFormatting.formatTranscript(rawResult, _transcriptionPrefs);
      if (_transcript!.language.isNotEmpty && _transcript!.language != 'und') {
        _spokenLanguage ??= _transcript!.language;
      }
      _transcriptState = TranscriptState.ready;
      _safeNotify();
    } catch (e) {
      _transcriptError = e;
      _transcriptState = TranscriptState.failed;
      StudioTelemetry.recordError('studio.transcribe', e);
      _safeNotify();
    }
  }

  /// Generates formatted word-timed captions onto the timeline using the selected template & toggles.
  void generateCaptionsFromTranscript({
    String? templateId,
    TranscriptionPreferences? prefs,
    bool autoEmojis = false,
  }) {
    final wordsList = words;
    if (wordsList.isEmpty || _ir == null) return;
    final p = prefs ?? _transcriptionPrefs;
    final chunks = <EditIrCaption>[];
    for (var i = 0; i < wordsList.length; i += 4) {
      final slice = wordsList.sublist(i, (i + 4).clamp(0, wordsList.length));
      final baseWords = [
        for (final w in slice) EditIrWord(text: w.text, startMs: w.startMs, endMs: w.endMs),
      ];
      final style = CaptionTemplateApply.captionStyle('CLEAN');
      chunks.add(EditIrCaption(
        id: 'cap_${chunks.length + 1}_${slice.first.startMs}',
        startMs: slice.first.startMs,
        endMs: slice.last.endMs,
        text: slice.map((w) => w.text).join(' '),
        words: baseWords,
        style: style,
        language: _spokenLanguage,
      ));
    }

    var formattedChunks = CaptionFormatting.formatCaptions(chunks, p);
    final chosenId = templateId ?? _selectedCaptionTemplateId ?? CaptionCatalog.templates.first.id;
    _selectedCaptionTemplateId = chosenId;

    apply(
      (cur) {
        var next = cur.copyWith(captions: [
          ...cur.captions.where((c) => c.kind != 'caption'),
          ...formattedChunks,
        ]);
        if (autoEmojis) next = CaptionTools.insertAutoEmojis(next);
        return CaptionTemplateApply.applyTemplate(
          next,
          chosenId,
          overrides: _pendingCaptionOverrides,
          languageCode: _spokenLanguage,
        );
      },
      done: 'Generated speech captions',
    );
  }

  /// Generates word-timed captions directly from a creator-pasted script.
  void attachScript(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty || _ir == null) return;
    final tokens = trimmed.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (tokens.isEmpty) return;
    final totalMs = _ir!.durationMs.clamp(1000, 600000);
    final step = (totalMs / tokens.length).round().clamp(120, 1200);
    final generatedWords = <TranscriptWord>[];
    var cursor = 0;
    for (final t in tokens) {
      final end = (cursor + step).clamp(cursor + 50, totalMs);
      generatedWords.add(TranscriptWord(text: t, startMs: cursor, endMs: end));
      cursor = end;
      if (cursor >= totalMs) break;
    }
    _transcript = CaptionFormatting.formatTranscript(
      Transcript(
        language: _spokenLanguage ?? 'en',
        durationMs: totalMs,
        text: trimmed,
        words: generatedWords,
      ),
      _transcriptionPrefs,
    );
    _transcriptState = TranscriptState.ready;
    _transcriptError = null;
    generateCaptionsFromTranscript();
  }

  // ── Voiceover Microphone Recording & AI Narration ─────────────────────────
  Future<void> startVoiceover() async {
    if (_ir == null || recordingVoiceover) return;
    final granted = requestMicPermission != null
        ? await requestMicPermission!()
        : (await Permission.microphone.request()).isGranted;
    if (!granted) {
      throw MediaEngineException(
        'PERMISSION_DENIED',
        'Allow microphone access to record a voiceover.',
      );
    }
    final path = await MediaEngineService.getVoiceoverPath(
      'vo_${DateTime.now().millisecondsSinceEpoch}.m4a',
    );
    _voiceoverStartMs = _playheadMs;
    await MediaEngineService.startVoiceRecording(path);
    _safeNotify();
    onPreviewPlayback?.call(true);
  }

  Future<void> stopVoiceover() async {
    final at = _voiceoverStartMs;
    if (at == null) return;
    _voiceoverStartMs = null;
    onPreviewPlayback?.call(false);
    _safeNotify();
    final r = await MediaEngineService.stopVoiceRecording();
    final assetId = 'vo_asset_${DateTime.now().millisecondsSinceEpoch}';
    _sourcePaths[assetId] = r.path;
    apply(
      (ir) => ProClipsSync.addVoiceover(
        ir,
        assetId: assetId,
        atMs: at,
        durationMs: r.durationMs,
      ),
      done: 'Recorded voiceover added',
    );
  }

  Future<void> cancelVoiceover() async {
    if (!recordingVoiceover) return;
    _voiceoverStartMs = null;
    onPreviewPlayback?.call(false);
    _safeNotify();
    await MediaEngineService.cancelVoiceRecording();
  }

  Future<void> addNarration(String text, {int? atMs, double rate = 1}) async {
    if (_ir == null || text.trim().isEmpty) return;
    final path = await MediaEngineService.getVoiceoverPath(
      'tts_${DateTime.now().millisecondsSinceEpoch}.wav',
    );
    final r = await MediaEngineService.synthesizeSpeech(
      text: text.trim(),
      outputPath: path,
      language: _spokenLanguage,
      rate: rate,
    );
    final assetId = 'tts_asset_${DateTime.now().millisecondsSinceEpoch}';
    _sourcePaths[assetId] = r.path;
    final at = atMs ?? _playheadMs;
    apply(
      (ir) => ProClipsSync.addVoiceover(
        ir,
        assetId: assetId,
        atMs: at,
        durationMs: r.durationMs,
      ),
      done: 'AI narration added',
    );
  }

  Future<Map<String, String>> translateCaptions(
    String targetLanguage, {
    String script = 'native',
  }) async {
    final cur = _ir;
    if (cur == null) return const {};
    final map = <String, String>{
      for (final c in cur.captions)
        if (c.kind == 'caption' && c.text.trim().isNotEmpty) c.id: c.text,
    };
    if (map.isEmpty) return const {};
    return transcriber.translateCaptions(map, targetLanguage: targetLanguage, script: script);
  }

  // ── AI Director + Vision Integration ──────────────────────────────────────
  Future<void> loadVisionConsent() async {
    _visionConsent = await VisionConsent.read();
    _safeNotify();
  }

  Future<void> setVisionConsent(bool allowed) async {
    _visionConsent = allowed;
    await VisionConsent.write(allowed);
    _safeNotify();
    if (allowed && _sourcePath != null && _shotLog == null) {
      await _ensureShotLog();
    }
  }

  Future<void> _ensureShotLog() async {
    if (vision == null || _sourcePath == null || _ir == null) return;
    _visionBusy = true;
    _safeNotify();
    try {
      _shotLog = await vision!.lookAt(
        path: _sourcePath!,
        assetId: 'primary',
        durationMs: _ir!.durationMs,
        width: _ir!.canvas.width,
        height: _ir!.canvas.height,
      );
    } finally {
      _visionBusy = false;
      _safeNotify();
    }
  }

  MediaAnalysis _buildMediaAnalysis() {
    final cur = _ir;
    final dur = cur?.durationMs ?? _metadata?.durationMs ?? 15000;
    final w = cur?.canvas.width ?? _metadata?.displayWidth ?? 1080;
    final h = cur?.canvas.height ?? _metadata?.displayHeight ?? 1920;
    return MediaAnalysis(
      durationMs: dur,
      width: w,
      height: h,
      fps: _metadata?.frameRate ?? cur?.canvas.fps.toDouble() ?? 30,
      words: words,
      silences: _silences,
      faces: _faces,
      beatsMs: _beatsMs,
      intelligence: _intelligence,
      shotLog: _shotLog,
    );
  }

  Future<void> askDirector(String prompt) async {
    final clean = prompt.trim();
    if (clean.isEmpty || _directorBusy || _ir == null) return;
    _lastDirectorPrompt = clean;
    _messages.add(DirectorMessage(fromUser: true, text: clean, baseRevision: _revision));
    _directorBusy = true;
    _safeNotify();

    final baseRev = _revision;
    final cancel = CancelToken();
    _activeCancel = cancel;

    try {
      final history = <DirectorTurn>[
        for (final m in _messages.take(_messages.length - 1))
          DirectorTurn(
            role: m.fromUser ? 'user' : 'assistant',
            content: m.response?.reply ?? m.text,
            status: m.fromUser
                ? null
                : (m.applied ? 'applied' : 'proposed_not_applied'),
            appliedOps: m.response?.appliedOperations ?? const [],
          ),
      ];

      if (_visionConsent == true && _shotLog == null && vision != null) {
        await _ensureShotLog();
      }

      DirectorResponse resp;
      try {
        resp = await director.direct(
          prompt: clean,
          history: history,
          media: _buildMediaAnalysis(),
          projectId: projectId,
          calendarPieceId: pieceId,
          postId: postId,
          currentEditIR: _ir!.toJson(),
          baseRevision: baseRev,
          musicBeatsMs: _beatsMs ?? const [],
          cancelToken: cancel,
        );
      } catch (err) {
        final planned = await director.planViaCloudProxy(
          prompt: clean,
          history: history,
          media: _buildMediaAnalysis(),
          currentIr: _ir!,
        );
        if (planned == null) rethrow;
        resp = planned;
      }

      if (resp.credits.isNotEmpty) {
        _collectedCredits.addAll(resp.credits);
      }

      final hasStructuralConflict = _revision != baseRev && resp.appliedOperations.isNotEmpty;
      final autoApply = !hasStructuralConflict &&
          (resp.autoApplied || !resp.isProposal) &&
          resp.appliedOperations.isNotEmpty;

      final msg = DirectorMessage(
        fromUser: false,
        text: resp.message.isNotEmpty ? resp.message : resp.summary,
        response: resp,
        applied: autoApply,
        structuralConflict: hasStructuralConflict,
        baseRevision: baseRev,
      );
      _messages.add(msg);

      if (autoApply) {
        apply((_) => resp.editIr, done: resp.summary.isNotEmpty ? resp.summary : 'AI Director edit');
      }
    } catch (e) {
      StudioTelemetry.recordError('studio.director', e);
      _messages.add(DirectorMessage(
        fromUser: false,
        text: 'I could not do that: $e',
        failed: true,
        baseRevision: baseRev,
      ));
    } finally {
      _directorBusy = false;
      _visualChecking = false;
      _waitingForClipAnalysis = false;
      _activeCancel = null;
      _safeNotify();
    }
  }

  void applyProposal(int index) {
    if (index < 0 || index >= _messages.length) return;
    final msg = _messages[index];
    final resp = msg.response;
    if (resp == null || msg.applied) return;
    msg.applied = true;
    msg.structuralConflict = false;
    apply((_) => resp.editIr, done: resp.summary.isNotEmpty ? resp.summary : 'Applied AI Director plan');
    if (projectId != null) {
      unawaited(director.sendFeedback(
        projectId: projectId!,
        accepted: true,
        runId: resp.runId,
        summary: resp.summary,
        operations: resp.appliedOperations,
      ));
    }
    _safeNotify();
  }

  void resolveDirectorConflict(int index, {required bool useDirectors}) {
    if (index < 0 || index >= _messages.length) return;
    final msg = _messages[index];
    msg.structuralConflict = false;
    if (useDirectors && msg.response != null) {
      msg.applied = true;
      apply((_) => msg.response!.editIr, done: msg.response!.summary);
    }
    _safeNotify();
  }

  Future<void> rerunDirectorOnLatest(int index) async {
    if (index < 0 || index >= _messages.length) return;
    _messages[index].structuralConflict = false;
    String? userText = _lastDirectorPrompt;
    for (var i = index - 1; i >= 0; i--) {
      if (_messages[i].fromUser) {
        userText = _messages[i].text;
        break;
      }
    }
    if (userText != null) await askDirector(userText);
  }

  Future<void> retryLastDirectorTurn() async {
    if (_lastDirectorPrompt != null) {
      await askDirector(_lastDirectorPrompt!);
    }
  }

  // ── Draft Persistence ─────────────────────────────────────────────────────
  StudioDraft buildDraft({String? title}) => StudioDraft(
        id: draftId ?? 'draft_${DateTime.now().millisecondsSinceEpoch}',
        title: title ?? hook ?? 'Untitled Edit',
        sourcePath: _sourcePath ?? '',
        sourcePaths: _sourcePaths,
        ir: _ir ??
            MobileEditIr(
              projectId: projectId ?? '',
              canvas: EditIrCanvas(aspect: aspect),
              durationMs: 15000,
              clips: [
                EditIrClip(
                  id: 'clip_1',
                  sourceStartMs: 0,
                  sourceEndMs: 15000,
                  timelineStartMs: 0,
                  timelineEndMs: 15000,
                ),
              ],
            ),
        playheadMs: _playheadMs,
        updatedAt: DateTime.now(),
        projectId: projectId,
        postId: postId,
        pieceId: pieceId,
        hook: hook,
        script: script,
      );

  Future<void> saveDraft({String? title}) async {
    final draft = buildDraft(title: title);
    draftId = draft.id;
    await onDraftSaved?.call(draft);
  }

  // ── Export Lifecycle (wired to ProVideoEditor) ────────────────────────────
  void clearExport() {
    _exportProgressSub?.cancel();
    _exportProgressSub = null;
    _export = null;
    _safeNotify();
  }

  void setReadyExport(RenderResult result, {List<String> warnings = const []}) {
    _export = ExportState(
      stage: 'Ready',
      progress: 1.0,
      result: result,
      warnings: warnings,
      credits: _collectedCredits.values.toList(),
    );
    _safeNotify();
  }

  Future<void> startExport() async {
    final taskId = 'pro_exp_${DateTime.now().microsecondsSinceEpoch}';
    _activeExportTaskId = taskId;
    _export = ExportState(
      stage: 'Rendering…',
      progress: 0.0,
      credits: _collectedCredits.values.toList(),
    );
    _safeNotify();

    try {
      String outputPath;
      if (onExportRender != null) {
        outputPath = await onExportRender!(exportSettings, taskId, (p) {
          if (_disposed || _export == null) return;
          _export = _export!.copyWith(stage: 'Rendering…', progress: p.clamp(0.0, 1.0));
          _safeNotify();
        });
      } else {
        outputPath = await _renderIrDirectly(exportSettings, taskId);
      }

      final file = File(outputPath);
      final meta = await pro.ProVideoEditor.instance.getMetadata(pro.EditorVideo.file(outputPath));
      final probed = RenderResult(
        outputPath: outputPath,
        durationMs: meta.duration.inMilliseconds,
        expectedDurationMs: _ir?.durationMs ?? meta.duration.inMilliseconds,
        width: meta.resolution.width.round(),
        height: meta.resolution.height.round(),
        hasAudio: true,
        fileSizeBytes: await file.length(),
      );

      _export = ExportState(
        stage: 'Completed',
        progress: 1.0,
        result: probed,
        credits: _collectedCredits.values.toList(),
      );
      _safeNotify();
    } catch (e) {
      if (_export != null) {
        _export = _export!.copyWith(stage: 'Failed', error: e);
        _safeNotify();
      }
    }
  }

  Future<String> _renderIrDirectly(ExportSettings settings, String taskId) async {
    final src = _sourcePath;
    if (src == null || src.isEmpty) {
      throw StateError('No source video loaded');
    }
    final dir = await getTemporaryDirectory();
    final outPath = '${dir.path}/trimqa_pro_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final curIr = _ir;
    final dur = Duration(milliseconds: curIr?.durationMs ?? _metadata?.durationMs ?? 15000);
    final motion = ProDirectorBridge.extractMotionConfig(curIr, dur);
    final audioCfg = ProDirectorBridge.extractAudioMaster(curIr);

    final activeCaptions = [
      for (final c in curIr?.captions ?? const <EditIrCaption>[])
        if (c.text.trim().isNotEmpty) c,
    ];
    final canvasSize = Size(
      (curIr?.canvas.width ?? 1080).toDouble(),
      (curIr?.canvas.height ?? 1920).toDouble(),
    );
    final captionLayers = await rasterizeCaptionsForProVideoEditor(
      captions: activeCaptions,
      canvasSize: canvasSize,
    );

    _exportProgressSub?.cancel();
    _exportProgressSub = pro.ProVideoEditor.instance.progressStreamById(taskId).listen((p) {
      if (_disposed || _export == null) return;
      _export = _export!.copyWith(stage: 'Rendering…', progress: p.progress.clamp(0.0, 1.0));
      _safeNotify();
    });

    final exportMeta = ProDirectorBridge.extractExportSettings(curIr);
    final qualityPreset = settings.maxShortSide != null
        ? (settings.maxShortSide! <= 480
            ? pro.VideoQualityPreset.p480
            : settings.maxShortSide! <= 720
                ? pro.VideoQualityPreset.p720
                : settings.maxShortSide! >= 2160
                    ? pro.VideoQualityPreset.k4
                    : pro.VideoQualityPreset.p1080)
        : exportMeta.qualityPreset;

    final editorVideo = pro.EditorVideo.file(src);
    final chromaKey = await ProDirectorBridge.resolveChromaKey(curIr, editorVideo);
    final canStabilize = motion.stabilizationStrength != null &&
        motion.stabilizationStrength! > 0 &&
        motion.speedRamp == null &&
        (motion.playbackSpeed == null || (motion.playbackSpeed! - 1.0).abs() < 0.01) &&
        !motion.reverseVideo &&
        chromaKey == null;
    pro.VideoStabilization? stabilization;
    if (canStabilize) {
      try {
        stabilization = await pro.VideoStabilizationAnalyzer.analyzeVideo(
          editorVideo,
          maxZoom: 1.0 + (motion.stabilizationStrength!.clamp(0.0, 1.0) * 0.25),
        );
      } catch (_) {}
    }

    final layerFxLayers = await ProDirectorBridge.extractLayerFxLayers(
      curIr,
      canvasSize: canvasSize,
      audioSourcePath: src,
      videoDuration: dur,
    );
    final overlayAndTitleLayers = await ProDirectorBridge.extractVisualOverlaysAndTitles(
      curIr,
      canvasSize: canvasSize,
      sourcePaths: _sourcePaths,
    );
    final allImageLayers = <pro.ImageLayer>[
      ...layerFxLayers,
      ...overlayAndTitleLayers,
      ...captionLayers,
    ];
    final adjustCustomEffects = ProDirectorBridge.extractCustomAdjustEffects(curIr);

    final transition = ProDirectorBridge.extractPrimaryTransition(curIr);
    final composition = ProDirectorBridge.buildComposition(
      ir: curIr,
      primaryVideo: editorVideo,
      canvasSize: canvasSize,
      sourcePaths: _sourcePaths,
      playbackSpeed: motion.playbackSpeed,
      speedRamp: motion.speedRamp,
      reverseVideo: motion.reverseVideo,
      frameBlending: motion.frameBlending,
      transition: transition,
      equalizer: audioCfg.equalizer,
      stabilization: stabilization,
      chromaKey: chromaKey,
    );

    final audioTracks = await ProDirectorBridge.buildAudioTracks(
      curIr,
      mainVideoPath: src,
      sourcePaths: _sourcePaths,
      videoDuration: dur,
    );

    final useIosCompFallback = !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS &&
        composition != null &&
        adjustCustomEffects.isNotEmpty;
    final renderData = pro.VideoRenderData(
      id: taskId,
      composition: composition,
      videoSegments: composition == null
          ? ProDirectorBridge.buildVideoSegments(
              ir: curIr,
              primaryVideo: editorVideo,
              sourcePaths: _sourcePaths,
              overridePlaybackSpeed: motion.playbackSpeed,
              speedRamp: motion.speedRamp,
              reverseVideo: motion.reverseVideo,
              frameBlending: motion.frameBlending,
              transition: transition,
              equalizer: audioCfg.equalizer,
              stabilization: stabilization,
            )
          : null,
      effects: ProDirectorBridge.extractEffects(
        curIr,
        beatsMs: _beatsMs ?? const [],
        totalDuration: dur,
      ),
      colorFilters: useIosCompFallback
          ? ProDirectorBridge.extractIosColorFilterFallback(curIr)
          : const [],
      customEffects: adjustCustomEffects,
      chromaKey: chromaKey,
      imageLayers: allImageLayers.isEmpty ? null : allImageLayers,
      audioTracks: audioTracks,
      qualityConfig: qualityPreset != null ? pro.VideoQualityConfig.fromPreset(qualityPreset) : null,
      bitrate: exportMeta.bitrateBps,
      maxFrameRate: exportMeta.maxFps ?? settings.fps,
      constantFrameRate: exportMeta.constantFps,
      toneMapHdrToSdr: exportMeta.toneMapHdr || adjustCustomEffects.isNotEmpty,
      shouldOptimizeForNetworkUse: exportMeta.optimizeForNetwork,
      maxLoudness: settings.normalizeLoudness
          ? ExportSettings.targetLufs
          : audioCfg.maxLoudnessLufs,
    );

    return pro.ProVideoEditor.instance.renderVideoToFile(outPath, renderData);
  }

  /// Frame-accurate split via native `ProVideoEditor.splitVideo`.
  Future<List<String>> splitClipAt(Duration position) async {
    final src = _sourcePath;
    if (src == null || src.isEmpty) throw StateError('No source video loaded');
    final dir = await getTemporaryDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final model = pro.SplitVideoModel(
      video: pro.EditorVideo.file(src),
      splitPosition: position,
      startOutputPath: '${dir.path}/split_${ts}_part1.mp4',
      endOutputPath: '${dir.path}/split_${ts}_part2.mp4',
    );
    return pro.ProVideoEditor.instance.splitVideo(model);
  }

  /// Finds the most seamless loop cut window via `VideoLoopPointFinder`.
  Future<pro.VideoLoopPoint> findSeamlessLoop({Duration start = Duration.zero}) async {
    final src = _sourcePath;
    if (src == null || src.isEmpty) throw StateError('No source video loaded');
    final total = Duration(milliseconds: _ir?.durationMs ?? _metadata?.durationMs ?? 10000);
    final endFrom = total > const Duration(seconds: 3) ? total - const Duration(seconds: 3) : Duration.zero;
    return pro.VideoLoopPointFinder.findLoopPoint(
      pro.EditorVideo.file(src),
      start: start,
      end: total,
      endFrom: endFrom,
      endTo: total,
    );
  }

  /// Extracts clean audio file from the current video via `ProVideoEditor.extractAudioToFile`.
  Future<String> extractAudioFile({pro.AudioFormat format = pro.AudioFormat.mp3}) async {
    final src = _sourcePath;
    if (src == null || src.isEmpty) throw StateError('No source video loaded');
    final dir = await getTemporaryDirectory();
    final outPath = '${dir.path}/extracted_${DateTime.now().millisecondsSinceEpoch}.${format.extension}';
    return pro.ProVideoEditor.instance.extractAudioToFile(
      outPath,
      pro.AudioExtractConfigs(video: pro.EditorVideo.file(src), format: format),
    );
  }

  Future<void> cancelExport() async {
    final id = _activeExportTaskId;
    if (id != null) {
      try {
        await pro.ProVideoEditor.instance.cancel(id);
      } catch (_) {}
    }
    _exportProgressSub?.cancel();
    _exportProgressSub = null;
    _export = null;
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    _activeCancel?.cancel();
    _exportProgressSub?.cancel();
    playheadNotifier.dispose();
    super.dispose();
  }
}
