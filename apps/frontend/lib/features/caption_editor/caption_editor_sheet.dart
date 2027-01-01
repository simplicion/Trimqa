import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../core/billing/plan_access_guard.dart';
import '../../core/media/gallery_saver.dart';
import '../../core/native_engine/caption_v2.dart';
import '../../core/native_engine/color_grade.dart';
import '../../core/native_engine/media_engine_service.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/vault_item.dart';
import '../library/library_asset_picker_sheet.dart';
import '../library/save_to_folder_sheet.dart';
import '../captions/caption_catalog.dart';
import '../captions/caption_languages.dart';
import '../captions/caption_presets_store.dart';
import '../captions/caption_template_apply.dart';
import '../captions/caption_tools.dart';
import '../captions/caption_v2_painter.dart';
import '../captions/font_picker_sheet.dart';
import '../captions/remote_caption_catalog_service.dart';
import '../captions/safe_zone_guide.dart';
import 'caption_editor_api.dart';
import 'caption_editor_models.dart';

/// Parses raw `.srt` text into editable [CaptionEditorSegment]s (strips UTF-8 BOM & HTML tags).
List<CaptionEditorSegment> parseSrtSegments(String rawSrt) {
  final cleaned = rawSrt.replaceFirst('\uFEFF', '').trim();
  final blocks = cleaned.split(RegExp(r'\r?\n\s*\r?\n'));
  final out = <CaptionEditorSegment>[];
  int parseTs(String s) {
    final m = RegExp(r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{3})').firstMatch(s.trim());
    if (m == null) return 0;
    return int.parse(m.group(1)!) * 3600000 +
        int.parse(m.group(2)!) * 60000 +
        int.parse(m.group(3)!) * 1000 +
        int.parse(m.group(4)!);
  }

  for (final block in blocks) {
    final lines = block.trim().split(RegExp(r'\r?\n'));
    if (lines.length < 2) continue;
    final tsIdx = lines.indexWhere((l) => l.contains('-->'));
    if (tsIdx < 0) continue;
    final parts = lines[tsIdx].split('-->');
    if (parts.length != 2) continue;
    final startMs = parseTs(parts[0]);
    final endMs = parseTs(parts[1]);
    final rawText = lines.sublist(tsIdx + 1).join(' ');
    final text = rawText.replaceAll(RegExp(r'<[^>]+>'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty || endMs <= startMs) continue;
    final wordsList = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final step = wordsList.isEmpty ? 100 : ((endMs - startMs) / wordsList.length).round().clamp(60, 1000);
    out.add(
      CaptionEditorSegment(
        id: 'srt_${out.length}',
        startMs: startMs,
        endMs: endMs,
        text: text,
        words: [
          for (var i = 0; i < wordsList.length; i++)
            CaptionEditorWord(
              word: wordsList[i],
              startMs: startMs + i * step,
              endMs: i == wordsList.length - 1 ? endMs : (startMs + (i + 1) * step),
            ),
        ],
      ),
    );
  }
  return out;
}

/// Shorts Caption & Template Editor:
/// Opens a clean "Attach Video(s)" bottom sheet first, then expands smoothly into
/// a full-screen 40% (9:16 interactive preview) / 60% (Auto, 52 Styles + Presets,
/// Clips, Text, 17 Color Sliders, Audio & Overlays) deterministic sandbox editor.
class CaptionEditorSheet extends ConsumerStatefulWidget {
  const CaptionEditorSheet({
    super.key,
    this.initialClips = const [],
    this.projectId,
    this.autoPrepareOnOpen = true,
  });

  final List<CaptionEditorClip> initialClips;
  final String? projectId;
  final bool autoPrepareOnOpen;

  static Future<void> show(
    BuildContext context, {
    WidgetRef? ref,
    List<VaultItem>? initialLibraryItems,
    String? localVideoPath,
    String? projectId,
  }) async {
    if (ref != null) {
      final allowed = await guardPlanFeature(
        context,
        ref,
        featureKey: 'shorts_caption_editing',
        title: 'Shorts Caption & Template Editor',
        message: 'Auto word-synced captions across 52 creator templates, silence cuts & audio mastering.',
      );
      if (!allowed || !context.mounted) return;
    }

    final clips = <CaptionEditorClip>[];
    if (localVideoPath != null && localVideoPath.trim().isNotEmpty) {
      final name = localVideoPath.split(RegExp(r'[/\\]')).last;
      clips.add(
        CaptionEditorClip(
          id: 'local_${DateTime.now().millisecondsSinceEpoch}',
          filename: name.isEmpty ? 'clip.mp4' : name,
          mimeType: 'video/mp4',
          localPath: localVideoPath,
        ),
      );
    }
    if (initialLibraryItems != null) {
      for (final item in initialLibraryItems) {
        if (item.type != VaultItemType.video) continue;
        clips.add(
          CaptionEditorClip(
            id: item.id,
            filename: item.name,
            mimeType: item.mimeType ?? 'video/mp4',
            localPath: item.localPath,
            r2Key: item.r2Key,
            r2Url: item.r2Url,
            sizeBytes: item.fileSizeBytes,
          ),
        );
      }
    }

    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.78),
      builder: (_) => CaptionEditorSheet(
        initialClips: clips,
        projectId: projectId,
      ),
    );
  }

  @override
  ConsumerState<CaptionEditorSheet> createState() => _CaptionEditorSheetState();
}

class _CaptionEditorSheetState extends ConsumerState<CaptionEditorSheet> with TickerProviderStateMixin {
  late final List<CaptionEditorClip> _clips = [...widget.initialClips];
  final int _selectedClipIndex = 0;

  CaptionEditorAutoSettings _auto = const CaptionEditorAutoSettings();
  String _captionTemplateId = 'FOUNDER_PUNCH';
  CaptionOverrides _captionOverrides = const CaptionOverrides();
  final SafeZonePlatform _safeZone = SafeZonePlatform.none;
  List<CaptionEditorWord> _words = const [];
  List<CaptionEditorSegment> _segments = const [];
  final List<CaptionEditorSegment> _secondarySegments = const [];
  List<CaptionEditorSilenceRange> _silences = const [];
  final List<CaptionEditorTextOverlay> _textOverlays = [];
  final List<CaptionEditorMediaOverlay> _mediaOverlays = [];
  CaptionEditorColorGrade _color = const CaptionEditorColorGrade();
  final CaptionEditorAudioSettings _audio = const CaptionEditorAudioSettings();
  String _exportMode = 'video'; // video | green_screen | blue_screen
  String _upscaleQuality = 'hd_1080'; // hd_1080 | uhd_2k
  List<FaceSample> _faceSamples = const [];

  VideoPlayerController? _player;
  Ticker? _playbackTicker;
  final Stopwatch _syncStopwatch = Stopwatch();
  int _syncAnchorPosMs = 0;
  int _lastPlayerPosMs = -1;
  bool _playerReady = false;
  bool _isPlaying = false;
  bool _isDraggingCaption = false;
  int _playheadMs = 0;
  int _tabIndex = 0; // 0: Captions, 1: Color Controls
  int _colorSubTab = 0; // 0: Light, 1: Color, 2: Details
  bool _isPreparing = false;
  bool _isExporting = false;
  String? _statusMessage;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _playbackTicker = createTicker(_onPlaybackFrame);
    if (_clips.isNotEmpty && widget.autoPrepareOnOpen) {
      Future.microtask(_bootstrapClips);
    }
  }

  void _applyTemplateSelection(CaptionTemplate tpl, [CaptionOverrides presetOverrides = const CaptionOverrides()]) {
    final grouping = tpl.styleV2['grouping'] as Map?;
    final gMode = grouping?['mode']?.toString() ?? 'phrase';
    final maxWords = gMode == 'word'
        ? 1
        : ((grouping?['maxWords'] as num?)?.toInt() ?? 4).clamp(1, 8);
    final maxChars = ((grouping?['maxCharsPerLine'] as num?)?.toInt() ?? 28).clamp(12, 48);
    final pauseMs = ((grouping?['pauseBreakMs'] as num?)?.toInt() ?? 520).clamp(180, 1200);
    setState(() {
      _captionTemplateId = tpl.id;
      _captionOverrides = presetOverrides;
      if (_words.isNotEmpty) {
        _segments = _regroupWordsForTemplate(_words, maxWords: maxWords, maxChars: maxChars, pauseBreakMs: pauseMs);
      }
    });
  }

  List<CaptionEditorSegment> _regroupWordsForTemplate(
    List<CaptionEditorWord> words, {
    required int maxWords,
    required int maxChars,
    required int pauseBreakMs,
  }) {
    final out = <CaptionEditorSegment>[];
    if (words.isEmpty) return out;
    final buf = <CaptionEditorWord>[];
    void flush() {
      if (buf.isEmpty) return;
      final first = buf.first;
      final last = buf.last;
      out.add(
        CaptionEditorSegment(
          id: 'seg_${out.length}',
          startMs: first.startMs,
          endMs: last.endMs < first.startMs + 140 ? first.startMs + 140 : last.endMs,
          text: buf.map((w) => w.word).join(' ').trim(),
          words: [...buf],
        ),
      );
      buf.clear();
    }

    for (final w in words) {
      final prev = buf.isNotEmpty ? buf.last : null;
      final gapMs = prev != null ? w.startMs - prev.endMs : 0;
      final speakerChanged = prev?.speaker != null && w.speaker != null && prev!.speaker != w.speaker;
      final projectedChars = buf.fold<int>(0, (acc, x) => acc + x.word.length + 1) + w.word.length;
      if (buf.isNotEmpty &&
          (buf.length >= maxWords || projectedChars > maxChars || gapMs > pauseBreakMs || speakerChanged)) {
        flush();
      }
      buf.add(w);
      if (maxWords > 1 && RegExp(r'[.!?।]$').hasMatch(w.word) && buf.length >= 2) {
        flush();
      }
    }
    flush();
    return out;
  }

  @override
  void dispose() {
    _playbackTicker?.stop();
    _playbackTicker?.dispose();
    _playbackTicker = null;
    _syncStopwatch.stop();
    _disposePlayer();
    super.dispose();
  }

  void _disposePlayer() {
    _playbackTicker?.stop();
    _syncStopwatch.stop();
    final p = _player;
    _player = null;
    _playerReady = false;
    _isPlaying = false;
    _lastPlayerPosMs = -1;
    if (p != null) {
      p.removeListener(_onPlayerTick);
      p.dispose();
    }
  }

  void _onPlaybackFrame(Duration _) {
    final p = _player;
    if (!mounted || p == null || !_playerReady || !_isPlaying || _clips.isEmpty) return;
    final active = _clips[_selectedClipIndex.clamp(0, _clips.length - 1)];
    final start = active.trimStartMs;
    final end = active.effectiveEndMs;
    final speed = active.speed.clamp(0.25, 4.0);
    final elapsedMs = (_syncStopwatch.elapsedMicroseconds * speed / 1000.0).round();
    var interpolated = _syncAnchorPosMs + elapsedMs;
    if (end > start + 250 && interpolated >= end) {
      interpolated = start + ((interpolated - start) % (end - start));
    }
    interpolated = interpolated.clamp(start, end > start ? end : start + 15000);
    if (interpolated != _playheadMs) {
      setState(() => _playheadMs = interpolated);
    }
  }

  void _onPlayerTick() {
    final p = _player;
    if (p == null || !mounted || _clips.isEmpty) return;
    final val = p.value;
    if (!val.isInitialized) return;
    final active = _clips[_selectedClipIndex.clamp(0, _clips.length - 1)];
    final start = active.trimStartMs;
    final end = active.effectiveEndMs;
    var posMs = val.position.inMilliseconds;
    if (val.isPlaying && end > start + 250 && (posMs < start || posMs >= end)) {
      p.seekTo(Duration(milliseconds: start));
      posMs = start;
    }
    final playing = val.isPlaying;
    final reportedChanged = posMs != _lastPlayerPosMs;
    if (reportedChanged || playing != _isPlaying) {
      _lastPlayerPosMs = posMs;
      _syncAnchorPosMs = posMs;
      _syncStopwatch.reset();
      if (playing) {
        _syncStopwatch.start();
        if (_playbackTicker?.isActive != true) {
          _playbackTicker?.start();
        }
      } else {
        _syncStopwatch.stop();
        _playbackTicker?.stop();
      }
      setState(() {
        _playheadMs = posMs;
        _isPlaying = playing;
      });
    }
  }

  void _syncPlayerParams() {
    final p = _player;
    if (p == null || !_playerReady || _clips.isEmpty) return;
    final clip = _clips[_selectedClipIndex.clamp(0, _clips.length - 1)];
    p.setPlaybackSpeed(clip.speed.clamp(0.25, 4.0));
    final linVol = _audio.muted ? 0.0 : (1.0 + (_audio.masterVolumeDb / 30.0)).clamp(0.0, 1.0);
    p.setVolume(linVol);
  }

  Future<void> _initPreviewPlayer() async {
    _disposePlayer();
    if (_clips.isEmpty || !mounted) return;
    final clip = _clips[_selectedClipIndex.clamp(0, _clips.length - 1)];
    VideoPlayerController? ctrl;
    try {
      if (clip.localPath != null && clip.localPath!.isNotEmpty && File(clip.localPath!).existsSync()) {
        ctrl = VideoPlayerController.file(File(clip.localPath!));
      } else if (clip.r2Url != null && clip.r2Url!.isNotEmpty) {
        ctrl = VideoPlayerController.networkUrl(Uri.parse(clip.r2Url!));
      }
      if (ctrl == null) return;
      _player = ctrl;
      await ctrl.initialize();
      await ctrl.setLooping(true);
      ctrl.addListener(_onPlayerTick);
      if (!mounted) return;
      final durMs = ctrl.value.duration.inMilliseconds;
      setState(() {
        _playerReady = true;
        if (durMs > 500 && _clips[_selectedClipIndex].durationMs == 15000) {
          _clips[_selectedClipIndex] = _clips[_selectedClipIndex].copyWith(durationMs: durMs);
        }
      });
      _syncPlayerParams();
      final localClipPath = clip.localPath;
      if (localClipPath != null && localClipPath.isNotEmpty && File(localClipPath).existsSync()) {
        unawaited(
          MediaEngineService.detectFaces(sourcePath: localClipPath, sampleEveryMs: 800)
              .then((faces) {
                if (mounted) setState(() => _faceSamples = faces);
              })
              .catchError((_) {}),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _playerReady = false);
    }
  }

  Future<void> _bootstrapClips() async {
    await _initPreviewPlayer();
    if (_clips.isNotEmpty && _segments.isEmpty) {
      await _runPrepare();
    }
  }

  Future<String?> _ensureLocalClipPath(int index) async {
    final clip = _clips[index];
    if (clip.localPath != null && clip.localPath!.isNotEmpty && await File(clip.localPath!).exists()) {
      return clip.localPath!;
    }
    final remote = clip.r2Url?.trim();
    if (remote != null && remote.isNotEmpty) {
      final tmpDir = await getTemporaryDirectory();
      final dest = '${tmpDir.path}/ce_clip_${clip.id}_${DateTime.now().microsecondsSinceEpoch}.mp4';
      await Dio().download(remote, dest);
      if (mounted) {
        _clips[index] = clip.copyWith(localPath: dest);
      }
      return dest;
    }
    return null;
  }

  Future<void> _attachFromLibrary() async {
    final picked = await LibraryAssetPickerSheet.show(
      context,
      allowedTypes: const {VaultItemType.video},
      multiSelect: true,
      maxSelection: 6,
      title: 'Pick Video(s) for Caption Editor',
    );
    if (picked == null || picked.isEmpty || !mounted) return;

    setState(() {
      _statusMessage = 'Loading Library clip(s)...';
      _errorMessage = null;
    });
    try {
      for (final item in picked) {
        _clips.add(
          CaptionEditorClip(
            id: item.id,
            filename: item.name,
            mimeType: item.mimeType ?? 'video/mp4',
            localPath: item.localPath,
            r2Key: item.r2Key,
            r2Url: item.r2Url,
            sizeBytes: item.fileSizeBytes,
            durationMs: item.durationMs > 0 ? item.durationMs : 15000,
          ),
        );
      }
      await _bootstrapClips();
    } catch (e) {
      if (mounted) setState(() => _errorMessage = errorText(e));
    } finally {
      if (mounted) setState(() => _statusMessage = null);
    }
  }

  Future<void> _attachFromGallery() async {
    final picker = ImagePicker();
    final xfile = await picker.pickVideo(source: ImageSource.gallery);
    if (xfile == null || !mounted) return;
    _clips.add(
      CaptionEditorClip(
        id: 'gal_${DateTime.now().millisecondsSinceEpoch}',
        filename: xfile.name,
        mimeType: 'video/mp4',
        localPath: xfile.path,
      ),
    );
    setState(() {});
    await _bootstrapClips();
  }

  Future<void> _runPrepare() async {
    if (_clips.isEmpty || _isPreparing) return;
    setState(() {
      _isPreparing = true;
      _statusMessage = 'Extracting audio & scanning silences locally...';
      _errorMessage = null;
    });
    final tempFiles = <String>[];
    try {
      final api = ref.read(captionEditorApiProvider);
      final allWords = <CaptionEditorWord>[];
      final allSilences = <CaptionEditorSilenceRange>[];
      var offsetMs = 0;

      for (var i = 0; i < _clips.length; i++) {
        final localPath = await _ensureLocalClipPath(i);
        if (localPath != null) {
          final tmpDir = await getTemporaryDirectory();
          final audioDest = '${tmpDir.path}/ce_stt_${i}_${DateTime.now().microsecondsSinceEpoch}.m4a';
          tempFiles.add(audioDest);
          final extracted = await MediaEngineService.extractAudio(
            sourcePath: localPath,
            destPath: audioDest,
            format: SttAudioFormat.m4a,
          );
          final rawSilences = await MediaEngineService.detectSilences(
            sourcePath: localPath,
            minSilenceMs: 450,
            thresholdDb: -34.0,
          ).catchError((_) => const <({int startMs, int endMs})>[]);
          final clipDur = extracted.durationMs > 0 ? extracted.durationMs : _clips[i].durationMs;
          if (clipDur > 605000 || (offsetMs + clipDur) > 605000) {
            if (mounted) {
              setState(() => _errorMessage = 'Shorts Caption Editor supports up to 10 minutes (600 seconds) total.');
            }
            return;
          }
          if (mounted) {
            _clips[i] = _clips[i].copyWith(durationMs: clipDur);
          }
          final clipSilences = <CaptionEditorSilenceRange>[];
          for (final s in rawSilences) {
            clipSilences.add(
              CaptionEditorSilenceRange(
                startMs: s.startMs,
                endMs: s.endMs,
                durationMs: (s.endMs - s.startMs).clamp(0, 600000),
              ),
            );
            allSilences.add(
              CaptionEditorSilenceRange(
                startMs: offsetMs + s.startMs,
                endMs: offsetMs + s.endMs,
                durationMs: (s.endMs - s.startMs).clamp(0, 600000),
              ),
            );
          }
          if (!mounted) return;
          setState(() => _statusMessage = 'Transcribing clip ${i + 1}/${_clips.length} with Whisper AI...');
          final prep = await api.prepareAudioFile(
            audioPath: extracted.path,
            autoSettings: _auto,
            durationMs: clipDur,
            maxWordsPerSegment: _captionOverrides.maxWords ?? 4,
            silences: clipSilences,
          );
          for (final w in prep.words) {
            allWords.add(
              CaptionEditorWord(
                word: w.word,
                startMs: offsetMs + w.startMs,
                endMs: offsetMs + w.endMs,
                speaker: w.speaker,
              ),
            );
          }
          offsetMs += _clips[i].effectiveDurationMs;
        } else if (i == 0) {
          final firstKey = _clips.first.r2Key ?? _clips.first.r2Url ?? '';
          if (firstKey.isEmpty) {
            setState(() => _errorMessage = 'Please select a local video clip.');
            return;
          }
          final prep = await api.prepareClip(
            r2Key: firstKey,
            autoSettings: _auto,
            maxWordsPerSegment: _captionOverrides.maxWords ?? 4,
          );
          if (!mounted) return;
          setState(() {
            if (prep.durationMs > 0) {
              _clips[0] = _clips[0].copyWith(durationMs: prep.durationMs);
            }
            _silences = prep.silences;
            _words = prep.words;
            _segments = prep.segments;
            _statusMessage =
                '${prep.words.length} words · ${prep.segments.length} lines · ${prep.silences.length} silence(s)';
          });
          return;
        }
      }

      if (!mounted) return;
      final tpl = CaptionCatalog.byId(_captionTemplateId) ?? CaptionCatalog.templates.first;
      final grouping = tpl.styleV2['grouping'] as Map?;
      final gMode = grouping?['mode']?.toString() ?? 'phrase';
      final maxWords = _captionOverrides.maxWords ??
          (gMode == 'word' ? 1 : ((grouping?['maxWords'] as num?)?.toInt() ?? 4).clamp(1, 8));
      final maxChars = ((grouping?['maxCharsPerLine'] as num?)?.toInt() ?? 28).clamp(12, 48);
      final pauseMs = ((grouping?['pauseBreakMs'] as num?)?.toInt() ?? 520).clamp(180, 1200);
      final regrouped = _regroupWordsForTemplate(allWords, maxWords: maxWords, maxChars: maxChars, pauseBreakMs: pauseMs);

      setState(() {
        _silences = allSilences;
        _words = allWords;
        _segments = regrouped;
        _statusMessage = '${allWords.length} words · ${regrouped.length} lines · ${allSilences.length} silence(s)';
      });
    } catch (e) {
      if (mounted) setState(() => _errorMessage = errorText(e));
    } finally {
      for (final p in tempFiles) {
        unawaited(File(p).delete().catchError((_) => File(p)));
      }
      if (mounted) setState(() => _isPreparing = false);
    }
  }

  Future<void> _openExportSheet() async {
    if (_clips.isEmpty) {
      if (mounted) showError(context, 'Attach a video clip first before exporting.');
      return;
    }
    final totalDurationMs = _clips.fold<int>(0, (sum, c) => sum + c.effectiveDurationMs);
    if (totalDurationMs > 605000) {
      if (mounted) showError(context, 'Shorts Caption Editor supports up to 10 minutes (600 seconds) total.');
      return;
    }
    if (!mounted) return;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(ctx).padding.bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 14),
              const Text('Export Captioned Video', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Processed locally on your device (₹0 server wait) · ${_segments.length} caption line(s)',
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 12),
              const Text('Resolution Quality', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    key: const Key('captionEditor.quality.1080p'),
                    label: const Text('1080p HD (Fast)'),
                    selected: _upscaleQuality == 'hd_1080',
                    onSelected: (_) {
                      setState(() => _upscaleQuality = 'hd_1080');
                      setModalState(() {});
                    },
                  ),
                  ChoiceChip(
                    key: const Key('captionEditor.quality.2k'),
                    label: const Text('2K QHD'),
                    selected: _upscaleQuality == 'uhd_2k',
                    onSelected: (_) {
                      setState(() => _upscaleQuality = 'uhd_2k');
                      setModalState(() {});
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text('Output Mode', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Standard 9:16 MP4'),
                    selected: _exportMode == 'video',
                    onSelected: (_) {
                      setState(() => _exportMode = 'video');
                      setModalState(() {});
                    },
                  ),
                  ChoiceChip(
                    label: const Text('Green Screen'),
                    selected: _exportMode == 'green_screen',
                    onSelected: (_) {
                      setState(() => _exportMode = 'green_screen');
                      setModalState(() {});
                    },
                  ),
                  ChoiceChip(
                    label: const Text('Blue Screen'),
                    selected: _exportMode == 'blue_screen',
                    onSelected: (_) {
                      setState(() => _exportMode = 'blue_screen');
                      setModalState(() {});
                    },
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => Navigator.pop(ctx, true),
                  icon: const Icon(Icons.bolt_rounded, size: 18),
                  label: const Text('Export on Device (Instant)'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _isExporting = true;
      _statusMessage = 'Exporting video locally on device...';
      _errorMessage = null;
    });
    final exportTempStab = <String>[];
    try {
      final exportClips = [..._clips];
      for (var i = 0; i < exportClips.length; i++) {
        final local = await _ensureLocalClipPath(i);
        if (local == null) {
          throw StateError('Clip "${exportClips[i].filename}" is missing its local file.');
        }
        if (_auto.stabilizeVideo && Platform.isAndroid) {
          if (mounted) setState(() => _statusMessage = 'Stabilizing clip ${i + 1}/${exportClips.length}...');
          final tmpDir = await getTemporaryDirectory();
          final stabPath = '${tmpDir.path}/ce_stab_${i}_${DateTime.now().millisecondsSinceEpoch}.mp4';
          try {
            final stab = await MediaEngineService.stabilizeClip(
              sourcePath: local,
              startMs: exportClips[i].trimStartMs,
              endMs: exportClips[i].effectiveEndMs,
              outputPath: stabPath,
              strength: 1.0,
            );
            exportTempStab.add(stab.path);
            exportClips[i] = exportClips[i].copyWith(localPath: stab.path, trimStartMs: 0, trimEndMs: stab.durationMs);
          } catch (_) {
            // Non-fatal fallback if device encoder cannot stabilize short clip
          }
        }
      }
      final tpl = CaptionCatalog.byId(_captionTemplateId) ?? CaptionCatalog.templates.first;
      final applied = CaptionTemplateApply.applyToSpec(
        tpl.styleV2,
        _captionOverrides,
        editable: tpl.editable,
        sizeRange: tpl.sizeRangePx,
      ).spec;
      if (_captionOverrides.position == 'custom') {
        final layoutMap = Map<String, dynamic>.from((applied['layout'] as Map?) ?? const {});
        layoutMap['safeZone'] = 'none';
        applied['layout'] = layoutMap;
      } else if (_safeZone != SafeZonePlatform.none) {
        final layoutMap = Map<String, dynamic>.from((applied['layout'] as Map?) ?? const {});
        layoutMap['safeZone'] = _safeZone.name;
        applied['layout'] = layoutMap;
      }
      final paint = (applied['paint'] as Map?) ?? const {};
      final fill = (paint['fill'] as Map?) ?? const {};
      final bg = (paint['background'] as Map?) ?? const {};
      final bgMode = bg['mode']?.toString() ?? 'none';
      final wordsCfg = (applied['words'] as Map?) ?? const {};
      final activeCfg = (wordsCfg['active'] as Map?) ?? const {};
      final strokes = (paint['strokes'] as List?) ?? const [];
      final firstStroke = strokes.isNotEmpty && strokes.first is Map ? strokes.first as Map : const {};
      final typo = (applied['typography'] as Map?) ?? const {};
      final layout = (applied['layout'] as Map?) ?? const {};

      final spec = CaptionEditorRenderSpec(
        clips: exportClips,
        autoSettings: _auto,
        captionTemplateId: _captionTemplateId,
        captionOverrides: _captionOverrides,
        safeZone: _safeZone,
        words: _words,
        segments: _segments,
        secondarySegments: _secondarySegments,
        textOverlays: _textOverlays,
        mediaOverlays: _mediaOverlays,
        colorGrade: _color,
        audio: _audio,
        exportMode: _exportMode,
        upscaleQuality: _upscaleQuality,
        extractAudioFormat: null,
      );
      final payload = spec.toRequestPayload(projectId: widget.projectId);
      payload['clips'] = [
        for (final c in exportClips)
          {
            ...c.toJson(),
            'localPath': c.localPath,
          },
      ];
      payload['silences'] = [
        for (final s in _silences) {'startMs': s.startMs, 'endMs': s.endMs},
      ];
      payload['styleV2'] = applied;
      if (_captionOverrides.underline == true) {
        payload['underline'] = true;
      }
      payload['faces'] = [
        for (final f in _faceSamples) {'tMs': f.tMs, 'x': f.x, 'y': f.y, 'w': f.w, 'h': f.h},
      ];
      payload['resolvedStyle'] = {
        'textColor': fill['color'] ?? fill['top'] ?? '#FFFFFF',
        'activeColor': activeCfg['color'] ?? '#FACC15',
        'strokeColor': firstStroke['color'] ?? '#09090B',
        'strokeWidthPx': firstStroke['widthPx'] ?? 0.0,
        'backgroundMode': bgMode,
        'bgColor': bg['color'] ?? '#09090B',
        'bgOpacity': bgMode == 'none' ? 0.0 : ((bg['opacity'] as num?)?.toDouble() ?? 0.85),
        'sizePx': typo['sizePx'] ?? 58.0,
        'case': typo['case'] ?? 'none',
        'positionPreset': layout['position'] ?? 'lower-third',
      };

      final docs = await getApplicationDocumentsDirectory();
      final outPath = '${docs.path}/trimqa_exports/caption_export_${DateTime.now().millisecondsSinceEpoch}.mp4';
      final result = await MediaEngineService.exportCaptionEditorLocal(
        spec: payload,
        destPath: outPath,
        onProgress: (p) {
          if (mounted) {
            setState(() => _statusMessage = 'Exporting locally ${(p * 100).round()}%...');
          }
        },
      );
      final finalOut = result['outputPath']?.toString() ?? outPath;
      final durMs = (result['durationMs'] as num?)?.toInt() ?? spec.totalDurationMs;
      if (!mounted) return;
      setState(() => _statusMessage = 'Export complete!');
      await _showLocalExportDoneSheet(outputPath: finalOut, durationMs: durMs);
    } catch (e) {
      if (mounted) showError(context, errorText(e));
    } finally {
      for (final sp in exportTempStab) {
        unawaited(File(sp).delete().catchError((_) => File(sp)));
      }
      if (mounted) {
        setState(() {
          _isExporting = false;
          _statusMessage = null;
        });
      }
    }
  }

  Future<void> _showLocalExportDoneSheet({
    required String outputPath,
    required int durationMs,
  }) async {
    final baseName = _clips.firstOrNull?.filename.replaceAll(RegExp(r'\.[^.]+$'), '') ?? 'Caption Edit';
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => PopScope(
        canPop: false,
        child: Padding(
          key: const Key('captionEditor.exportDoneSheet'),
          padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(ctx).padding.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.check_circle_rounded, color: AppTheme.success, size: 24),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Video Ready on Device', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Save or discard your exported captioned video before continuing:',
                style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('captionEditor.exportSaveLibrary'),
                onPressed: () async {
                  final savedFolder = await SaveToFolderSheet.showVideo(
                    context,
                    defaultTitle: '$baseName (Captioned)',
                    localVideoPath: outputPath,
                    durationMs: durationMs,
                    tags: const ['caption-editor', 'local-only'],
                  );
                  if (savedFolder != null && ctx.mounted) {
                    Navigator.pop(ctx);
                  }
                },
                icon: const Icon(Icons.create_new_folder_rounded, size: 18),
                label: const Text('Save to Library Folder'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('captionEditor.exportSaveGallery'),
                onPressed: () async {
                  final saved = await GallerySaver.saveVideo(outputPath);
                  if (ctx.mounted && saved) {
                    Navigator.pop(ctx);
                  }
                  if (mounted) {
                    if (saved) {
                      showSuccess(context, 'Saved to Phone Gallery');
                    } else {
                      showError(context, 'Could not save to Phone Gallery.');
                    }
                  }
                },
                icon: const Icon(Icons.photo_library_rounded, size: 18),
                label: const Text('Save to Phone Gallery'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('captionEditor.exportShare'),
                onPressed: () async {
                  await SharePlus.instance.share(ShareParams(files: [XFile(outputPath)]));
                },
                icon: const Icon(Icons.share_rounded, size: 18),
                label: const Text('Share Video'),
              ),
              const SizedBox(height: 10),
              TextButton.icon(
                key: const Key('captionEditor.exportDiscard'),
                onPressed: () async {
                  try {
                    final f = File(outputPath);
                    if (await f.exists()) {
                      await f.delete();
                    }
                  } catch (_) {}
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    setState(() => _statusMessage = 'Export discarded');
                  }
                },
                icon: Icon(Icons.delete_outline_rounded, size: 18, color: AppTheme.error),
                label: Text('Discard', style: TextStyle(color: AppTheme.error, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openCaptionTemplatesPicker() async {
    final templates = CaptionCatalog.templates;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => _CaptionTemplatesGridModal(
        templates: templates,
        selectedId: _captionTemplateId,
        currentOverrides: _captionOverrides,
        apiClient: ref.read(apiClientProvider),
        onSelect: (tpl, [presetOverrides = const CaptionOverrides()]) {
          _applyTemplateSelection(tpl, presetOverrides);
          Navigator.pop(ctx);
        },
      ),
    );
  }

  Future<void> _openAutoPreferencesSheet() async {
    final initialLang = _auto.language;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final safeLang = CaptionLanguages.spoken.containsKey(_auto.language) ? _auto.language : CaptionLanguages.auto;
          void updateAuto(CaptionEditorAutoSettings next) {
            setState(() => _auto = next);
            setModalState(() {});
          }

          return SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.78,
            child: Padding(
              key: const Key('captionEditor.autoPreferencesSheet'),
              padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(ctx).padding.bottom + 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: AppSheetGrabHandle()),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Expanded(
                        child: Text('Auto Preferences', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    key: const Key('captionEditor.spokenLanguage'),
                    initialValue: safeLang,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Spoken Language', isDense: true),
                    items: [
                      for (final entry in CaptionLanguages.spoken.entries)
                        DropdownMenuItem(value: entry.key, child: Text(entry.value, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) {
                      if (v != null) updateAuto(_auto.copyWith(language: v));
                    },
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView(
                      children: [
                        _checkboxTile(
                          key: const Key('captionEditor.check.autoCaptions'),
                          title: 'Auto Captions (Word-Sync)',
                          subtitle: 'Sample-accurate word timing synced automatically',
                          value: _auto.autoCaptions,
                          onChanged: (v) => updateAuto(_auto.copyWith(autoCaptions: v)),
                        ),
                        _checkboxTile(
                          key: const Key('captionEditor.check.autoCutSilences'),
                          title: 'Auto-Cut Silences (Dead Air)',
                          subtitle: 'Removes pauses > 0.45s automatically on export',
                          value: _auto.autoCutSilences,
                          onChanged: (v) => updateAuto(_auto.copyWith(autoCutSilences: v)),
                        ),
                        _checkboxTile(
                          key: const Key('captionEditor.check.autoCutFillers'),
                          title: 'Remove Fillers ("um/uh") & Retakes',
                          subtitle: 'Trims hesitation fillers and false starts automatically',
                          value: _auto.autoCutFillers,
                          onChanged: (v) => updateAuto(_auto.copyWith(autoCutFillers: v)),
                        ),
                        _checkboxTile(
                          key: const Key('captionEditor.check.cleanVoiceNoise'),
                          title: 'Clean Background Voice Noise',
                          subtitle: 'Isolates crisp voice frequencies',
                          value: _auto.cleanVoiceNoise,
                          onChanged: (v) => updateAuto(_auto.copyWith(cleanVoiceNoise: v)),
                        ),
                        _checkboxTile(
                          key: const Key('captionEditor.check.levelVolume'),
                          title: 'Level Voice Volume (-14 LUFS)',
                          subtitle: 'Consistent broadcast loudness mastering',
                          value: _auto.levelVolume,
                          onChanged: (v) => updateAuto(_auto.copyWith(levelVolume: v)),
                        ),
                        _checkboxTile(
                          key: const Key('captionEditor.check.enhanceVideoQuality'),
                          title: 'Enhance Video Quality & Beauty',
                          subtitle: 'Crisp sharpening, denoise & balanced tone',
                          value: _auto.enhanceVideoQuality,
                          onChanged: (v) => updateAuto(_auto.copyWith(enhanceVideoQuality: v)),
                        ),
                        _checkboxTile(
                          key: const Key('captionEditor.check.stabilizeVideo'),
                          title: 'Stabilize Shaky Video (Optical Flow)',
                          subtitle: 'Smooths handheld camera shake on export',
                          value: _auto.stabilizeVideo,
                          onChanged: (v) => updateAuto(_auto.copyWith(stabilizeVideo: v)),
                        ),
                        _checkboxTile(
                          key: const Key('captionEditor.check.autoReframe'),
                          title: 'Auto Reframe Speaker (9:16 Center)',
                          subtitle: 'Keeps moving speaker centered inside 9:16 crop',
                          value: _auto.autoReframe,
                          onChanged: (v) => updateAuto(_auto.copyWith(autoReframe: v)),
                        ),
                        _checkboxTile(
                          key: const Key('captionEditor.check.autoEmoji'),
                          title: 'Auto-Emoji On Key Words',
                          subtitle: 'Adds contextual reaction emojis onto caption hooks',
                          value: _auto.autoEmoji,
                          onChanged: (v) => updateAuto(_auto.copyWith(autoEmoji: v)),
                        ),
                        _checkboxTile(
                          key: const Key('captionEditor.check.keywordEmphasis'),
                          title: 'Semantic Keyword Highlighting',
                          subtitle: 'Highlights key numbers, money & hook words cleanly',
                          value: _auto.keywordEmphasis,
                          onChanged: (v) => updateAuto(_auto.copyWith(keywordEmphasis: v)),
                        ),
                        _checkboxTile(
                          key: const Key('captionEditor.check.faceAvoid'),
                          title: 'Face Avoidance Placement',
                          subtitle: 'Keeps captions clear of detected face boxes',
                          value: _auto.faceAvoid,
                          onChanged: (v) => updateAuto(_auto.copyWith(faceAvoid: v)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (mounted && _auto.language != initialLang && _clips.isNotEmpty && !_isPreparing) {
      await _runPrepare();
    }
  }

  Future<void> _openEditThemeSheet() async {
    final tpl = CaptionCatalog.byId(_captionTemplateId) ?? CaptionCatalog.templates.first;
    final legacy = CaptionTemplateApply.baseStyle(tpl);
    final v2Typo = (tpl.styleV2['typography'] as Map?) ?? const {};
    final v2Paint = (tpl.styleV2['paint'] as Map?) ?? const {};
    final v2Fill = (v2Paint['fill'] as Map?) ?? const {};
    final v2Words = (tpl.styleV2['words'] as Map?) ?? const {};
    final v2Active = (v2Words['active'] as Map?) ?? const {};
    final v2Motion = (v2Words['activeWord'] as Map?) ?? const {};
    final v2Strokes = (v2Paint['strokes'] as List?) ?? const [];
    final v2Bg = (v2Paint['background'] as Map?) ?? const {};
    final v2Emphasis = (tpl.styleV2['emphasis'] as Map?) ?? const {};

    final defaultFont = _captionOverrides.fontFamily ??
        ((v2Typo['fonts'] is Map ? (v2Typo['fonts'] as Map)['latin'] : null)?.toString()) ??
        (legacy['fontFamily']?.toString()) ??
        'Inter';
    final defaultWeight = ((v2Typo['weight'] ?? legacy['fontWeight'] ?? 800) as num).toInt();
    final minSize = tpl.sizeRangePx.min;
    final maxSize = tpl.sizeRangePx.max > tpl.sizeRangePx.min ? tpl.sizeRangePx.max : tpl.sizeRangePx.min + 40;
    final defaultSize = ((v2Typo['sizePx'] ?? legacy['fontSizePx'] ?? 58.0) as num).toDouble().clamp(minSize, maxSize);

    // Strictly determine only the color roles actually drawn by this theme
    final hasActiveRole = v2Active['color'] != null ||
        (v2Motion['type']?.toString() ?? 'none') != 'none' ||
        legacy['highlightColor'] != null;
    final hasStrokeRole = v2Strokes.any((s) => s is Map && ((s['widthPx'] as num?) ?? 0) > 0) ||
        ((legacy['strokeWidthPx'] as num?) ?? 0) > 0;
    final hasBgRole = (v2Bg['mode']?.toString() ?? 'none') != 'none' ||
        v2Active['background'] != null ||
        legacy['background'] != null;
    final hasEmphasisRole = (v2Emphasis['policy']?.toString() ?? 'auto') != 'none' &&
        (v2Emphasis['color'] != null || (v2Emphasis['defaultColor'] != null));

    final colorRoles = <(String, String, String)>[
      (
        'text',
        'Text',
        v2Fill['color']?.toString() ?? v2Fill['top']?.toString() ?? legacy['textColor']?.toString() ?? '#FFFFFF',
      ),
      if (hasActiveRole)
        (
          'active',
          'Active Word',
          v2Active['color']?.toString() ?? legacy['highlightColor']?.toString() ?? '#FACC15',
        ),
      if (hasStrokeRole)
        (
          'stroke',
          'Outline',
          (v2Strokes.firstOrNull is Map ? (v2Strokes.first as Map)['color']?.toString() : null) ??
              legacy['strokeColor']?.toString() ??
              '#000000',
        ),
      if (hasBgRole)
        (
          'background',
          'Background',
          v2Bg['color']?.toString() ??
              ((v2Active['background'] as Map?)?['color']?.toString()) ??
              ((legacy['background'] as Map?)?['color']?.toString()) ??
              '#09090B',
        ),
      if (hasEmphasisRole)
        (
          'emphasis',
          'Key Word',
          v2Emphasis['color']?.toString() ?? '#FACC15',
        ),
    ];

    const palette = [
      '#FFFFFF',
      '#000000',
      '#FFE600',
      '#FACC15',
      '#22C55E',
      '#22D3EE',
      '#3B82F6',
      '#F472B6',
      '#EF4444',
      '#A855F7',
    ];
    const weightOptions = <(int, String)>[
      (300, 'Light (300)'),
      (400, 'Regular (400)'),
      (500, 'Medium (500)'),
      (600, 'SemiBold (600)'),
      (700, 'Bold (700)'),
      (800, 'ExtraBold (800)'),
      (900, 'Black (900)'),
    ];

    var draftFont = defaultFont;
    var draftWeight = _captionOverrides.fontWeight ?? defaultWeight;
    var draftSize = (_captionOverrides.sizePx ?? defaultSize).clamp(minSize, maxSize);
    final draftColors = Map<String, String>.from(_captionOverrides.colors);

    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final snappedWeight = weightOptions
              .map((w) => w.$1)
              .reduce((a, b) => (a - draftWeight).abs() <= (b - draftWeight).abs() ? a : b);
          final previewTextHex = draftColors['text'] ?? colorRoles.first.$3;
          final previewActiveHex = draftColors['active'] ??
              colorRoles.where((r) => r.$1 == 'active').firstOrNull?.$3 ??
              previewTextHex;
          final previewBgHex = draftColors['background'] ??
              colorRoles.where((r) => r.$1 == 'background').firstOrNull?.$3;

          return SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.78,
            child: Padding(
              key: const Key('captionEditor.editThemeSheet'),
              padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(ctx).padding.bottom + 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: AppSheetGrabHandle()),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text('Edit ${tpl.name}', style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
                      ),
                      TextButton(
                        key: const Key('editTheme.reset'),
                        onPressed: () {
                          setState(() {
                            _captionOverrides = CaptionOverrides(
                              position: _captionOverrides.position,
                              x: _captionOverrides.x,
                              y: _captionOverrides.y,
                            );
                          });
                          Navigator.pop(ctx);
                        },
                        child: const Text('Reset'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0E1015),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.border),
                    ),
                    alignment: Alignment.center,
                    child: Container(
                      padding: previewBgHex != null
                          ? const EdgeInsets.symmetric(horizontal: 10, vertical: 5)
                          : EdgeInsets.zero,
                      decoration: previewBgHex != null
                          ? BoxDecoration(
                              color: _parseHex(previewBgHex, Colors.black87),
                              borderRadius: BorderRadius.circular(8),
                            )
                          : null,
                      child: RichText(
                        textAlign: TextAlign.center,
                        text: TextSpan(
                          style: googleCaptionFont(draftFont, draftWeight).copyWith(
                            fontSize: (draftSize * 0.34).clamp(15.0, 26.0),
                          ),
                          children: [
                            TextSpan(
                              text: 'Captions ',
                              style: TextStyle(color: _parseHex(previewTextHex, Colors.white)),
                            ),
                            TextSpan(
                              text: 'sync cleanly',
                              style: TextStyle(color: _parseHex(previewActiveHex, Colors.amber)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ListView(
                      children: [
                        StylePickerRow(
                          key: const Key('editTheme.fontFamily'),
                          label: 'Font Family',
                          valueLabel: draftFont,
                          onTap: () async {
                            final picked = await showFontPickerSheet(
                              ctx,
                              selectedFont: draftFont,
                            );
                            if (picked != null && ctx.mounted) {
                              setModalState(() => draftFont = picked);
                            }
                          },
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<int>(
                          key: const Key('editTheme.fontWeight'),
                          initialValue: snappedWeight,
                          decoration: const InputDecoration(labelText: 'Font Weight', isDense: true),
                          items: [
                            for (final w in weightOptions) DropdownMenuItem(value: w.$1, child: Text(w.$2)),
                          ],
                          onChanged: (v) {
                            if (v != null) setModalState(() => draftWeight = v);
                          },
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            const Text('Font Size', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                            const Spacer(),
                            Text('${draftSize.round()} px', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                          ],
                        ),
                        Slider(
                          key: const Key('editTheme.fontSize'),
                          value: draftSize.clamp(minSize, maxSize),
                          min: minSize,
                          max: maxSize,
                          onChanged: (v) => setModalState(() => draftSize = v.roundToDouble()),
                        ),
                        for (final role in colorRoles) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 10, bottom: 6),
                            child: Text(
                              role.$2,
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
                            ),
                          ),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final hex in palette)
                                  GestureDetector(
                                    key: Key('editTheme.color.${role.$1}.$hex'),
                                    onTap: () => setModalState(() => draftColors[role.$1] = hex),
                                    child: Container(
                                      width: 30,
                                      height: 30,
                                      margin: const EdgeInsets.only(right: 8),
                                      decoration: BoxDecoration(
                                        color: _parseHex(hex, Colors.white),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: (draftColors[role.$1] ?? role.$3).toUpperCase() == hex
                                              ? AppTheme.primary
                                              : AppTheme.border,
                                          width: (draftColors[role.$1] ?? role.$3).toUpperCase() == hex ? 3 : 1,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton(
                    key: const Key('editTheme.apply'),
                    onPressed: () {
                      setState(() {
                        _captionOverrides = CaptionOverrides(
                          colors: draftColors,
                          sizePx: draftSize,
                          position: _captionOverrides.position,
                          x: _captionOverrides.x,
                          y: _captionOverrides.y,
                          textCase: _captionOverrides.textCase,
                          maxWords: _captionOverrides.maxWords,
                          motionIntensity: _captionOverrides.motionIntensity,
                          fontFamily: draftFont,
                          fontWeight: draftWeight,
                        );
                      });
                      Navigator.pop(ctx);
                    },
                    child: const Text('Apply Theme'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _editSegmentDialog(int idx) async {
    final seg = _segments[idx];
    final ctrl = TextEditingController(text: seg.text);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Edit Caption Line', style: TextStyle(fontSize: 16)),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Caption text'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (updated == null || updated.isEmpty || !mounted) return;
    final wordsList = updated.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final step = ((seg.endMs - seg.startMs) / (wordsList.isEmpty ? 1 : wordsList.length)).round().clamp(50, 2000);
    setState(() {
      _segments = [
        for (var i = 0; i < _segments.length; i++)
          if (i == idx)
            seg.copyWith(
              text: updated,
              words: [
                for (var j = 0; j < wordsList.length; j++)
                  CaptionEditorWord(
                    word: wordsList[j],
                    startMs: seg.startMs + j * step,
                    endMs: j == wordsList.length - 1 ? seg.endMs : seg.startMs + (j + 1) * step,
                  ),
              ],
            )
          else
            _segments[i],
      ];
    });
    ctrl.dispose();
  }

  void _splitSegment(int idx) {
    final seg = _segments[idx];
    final words = seg.text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.length < 2) return;
    final mid = words.length ~/ 2;
    final midMs = ((seg.startMs + seg.endMs) / 2).round();
    final firstText = words.sublist(0, mid).join(' ');
    final secondText = words.sublist(mid).join(' ');
    setState(() {
      _segments = [
        ..._segments.sublist(0, idx),
        CaptionEditorSegment(id: '${seg.id}_a', startMs: seg.startMs, endMs: midMs, text: firstText),
        CaptionEditorSegment(id: '${seg.id}_b', startMs: midMs, endMs: seg.endMs, text: secondText),
        ..._segments.sublist(idx + 1),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_clips.isEmpty) {
      return _buildAttachMediaSheet(context);
    }
    return _buildFullScreenEditor(context);
  }

  Widget _buildAttachMediaSheet(BuildContext context) {
    return Material(
      key: const Key('captionEditor.attachSheet'),
      color: AppTheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(context).padding.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.closed_caption_rounded, color: AppTheme.primary, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Shorts Caption & Template Editor',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Attach 1+ video clips — auto captions, noise clean & 52 styles run in sandbox.',
                        style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    key: const Key('captionEditor.attachFromLibrary'),
                    onPressed: _attachFromLibrary,
                    icon: const Icon(Icons.folder_copy_rounded, size: 18),
                    label: const Text('From Library'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('captionEditor.attachFromGallery'),
                    onPressed: _attachFromGallery,
                    icon: const Icon(Icons.video_library_rounded, size: 18),
                    label: const Text('Device Gallery'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFullScreenEditor(BuildContext context) {
    final screenH = MediaQuery.of(context).size.height;
    final activeClip = _clips[_selectedClipIndex.clamp(0, _clips.length - 1)];
    final totalMs = _clips.fold<int>(0, (acc, c) => acc + c.effectiveDurationMs).clamp(1000, 600000);
    final tpl = CaptionCatalog.byId(_captionTemplateId) ?? CaptionCatalog.templates.first;
    final activeSeg = _segments.where((s) => _playheadMs >= s.startMs && _playheadMs <= s.endMs).firstOrNull;
    final activeSecondarySeg =
        _secondarySegments.where((s) => _playheadMs >= s.startMs && _playheadMs <= s.endMs).firstOrNull;
    final activeMediaOv = _mediaOverlays
        .where((ov) => _playheadMs >= ov.startMs && _playheadMs <= ov.endMs)
        .toList();
    final splitOv = activeMediaOv
        .where((ov) => ov.layout == 'split_top_bottom' || ov.layout == 'split_left_right')
        .firstOrNull;

    final tplLayout = tpl.styleV2['layout'] as Map?;
    final tplPos = tplLayout?['position']?.toString() ?? 'lower-third';
    final tplCustomY = (tplLayout?['y'] as num?)?.toDouble();
    final primaryCaptionY = _captionOverrides.y ??
        (_captionOverrides.position == 'center'
            ? 0.5
            : _captionOverrides.position == 'upper-third'
                ? 0.30
                : _captionOverrides.position == 'lower-third'
                    ? 0.68
                    : (tplPos == 'center'
                        ? 0.5
                        : tplPos == 'upper-third'
                            ? 0.30
                            : (tplCustomY ?? 0.68)));
    final secAlignY = primaryCaptionY > 0.62 ? (primaryCaptionY - 0.16) : (primaryCaptionY + 0.16);

    return Material(
      key: const Key('captionEditor.fullScreen'),
      color: AppTheme.background,
      child: SizedBox(
        height: screenH,
        child: Column(
          children: [
            // Compact Header Bar
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 22),
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            activeClip.filename,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                          ),
                          Text(
                            _statusMessage ??
                                '${tpl.name} · ${(_playheadMs / 1000).toStringAsFixed(1)}s / ${(totalMs / 1000).toStringAsFixed(1)}s',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: _errorMessage != null ? AppTheme.error : AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.icon(
                      key: const Key('captionEditor.exportButton'),
                      onPressed: (_isExporting || _isPreparing) ? null : _openExportSheet,
                      icon: _isExporting
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.download_rounded, size: 16),
                      label: const Text('Export'),
                    ),
                  ],
                ),
              ),
            ),

            // TOP 40%: Interactive 9:16 Shorts Preview + Scrub Bar with Silence Markers
            Expanded(
              flex: 40,
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: 9 / 16,
                        child: LayoutBuilder(
                          builder: (ctx, box) => ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Container(
                              color: _exportMode == 'green_screen'
                                  ? const Color(0xFF00FF00)
                                  : _exportMode == 'blue_screen'
                                      ? const Color(0xFF0000FF)
                                      : Colors.black,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (_exportMode == 'video')
                                    _buildBaseVideoPreview(activeClip, splitOv),

                                  // Cutaway / PiP Media Overlays
                                  for (final ov in activeMediaOv)
                                    if (ov.layout == 'cutaway')
                                      _buildOverlayPreviewBox(ov)
                                    else if (ov.layout == 'pip')
                                      Positioned(
                                        left: (ov.x * box.maxWidth - (box.maxWidth * ov.scale) / 2)
                                            .clamp(0.0, box.maxWidth * 0.7),
                                        top: (ov.y * box.maxHeight - (box.maxWidth * ov.scale * 1.15) / 2)
                                            .clamp(0.0, box.maxHeight * 0.75),
                                        width: box.maxWidth * ov.scale,
                                        height: box.maxWidth * ov.scale * 1.15,
                                        child: GestureDetector(
                                          onPanUpdate: (d) {
                                            final idx = _mediaOverlays.indexWhere((e) => e.id == ov.id);
                                            if (idx < 0) return;
                                            setState(() {
                                              _mediaOverlays[idx] = _mediaOverlays[idx].copyWith(
                                                x: (ov.x + d.delta.dx / box.maxWidth).clamp(0.15, 0.85),
                                                y: (ov.y + d.delta.dy / box.maxHeight).clamp(0.15, 0.85),
                                              );
                                            });
                                          },
                                          child: Container(
                                            decoration: BoxDecoration(
                                              borderRadius: BorderRadius.circular(10),
                                              border: Border.all(color: Colors.white54, width: 1.5),
                                            ),
                                            clipBehavior: Clip.antiAlias,
                                            child: _buildOverlayPreviewBox(ov),
                                          ),
                                        ),
                                      ),

                                  // Draggable Text Overlays
                                  for (var tIdx = 0; tIdx < _textOverlays.length; tIdx++)
                                    if (_textOverlays[tIdx].expandToFullVideo ||
                                        (_playheadMs >= _textOverlays[tIdx].startMs &&
                                            _playheadMs <= _textOverlays[tIdx].endMs))
                                      Align(
                                        alignment: Alignment(
                                          (_textOverlays[tIdx].x * 2 - 1).clamp(-0.9, 0.9),
                                          (_textOverlays[tIdx].y * 2 - 1).clamp(-0.9, 0.9),
                                        ),
                                        child: GestureDetector(
                                          onPanUpdate: (d) {
                                            final t = _textOverlays[tIdx];
                                            setState(() {
                                              _textOverlays[tIdx] = t.copyWith(
                                                x: (t.x + d.delta.dx / box.maxWidth).clamp(0.1, 0.9),
                                                y: (t.y + d.delta.dy / box.maxHeight).clamp(0.1, 0.9),
                                              );
                                            });
                                          },
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                            decoration: _textOverlays[tIdx].bgColor != null
                                                ? BoxDecoration(
                                                    color: _parseHex(_textOverlays[tIdx].bgColor!, Colors.black87),
                                                    borderRadius: BorderRadius.circular(8),
                                                  )
                                                : null,
                                            child: Text(
                                              _textOverlays[tIdx].text,
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                color: _parseHex(_textOverlays[tIdx].color, Colors.white),
                                                fontWeight: FontWeight.w800,
                                                fontSize: (_textOverlays[tIdx].fontSize * 0.34).clamp(11.0, 32.0),
                                                shadows: const [Shadow(color: Colors.black87, blurRadius: 6)],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),

                                  // Live Draggable 52-Template Caption V2 Layer
                                  if (_auto.autoCaptions && activeSeg != null)
                                    GestureDetector(
                                      key: const Key('captionEditor.previewDragSurface'),
                                      behavior: HitTestBehavior.translucent,
                                      onPanStart: (_) => setState(() => _isDraggingCaption = true),
                                      onPanEnd: (_) => setState(() => _isDraggingCaption = false),
                                      onPanCancel: () => setState(() => _isDraggingCaption = false),
                                      onPanUpdate: (d) {
                                        final curX = _captionOverrides.x ?? 0.5;
                                        final curY = primaryCaptionY;
                                        final nextX = (curX + d.delta.dx / box.maxWidth).clamp(0.12, 0.88);
                                        final nextY = (curY + d.delta.dy / box.maxHeight).clamp(0.10, 0.90);
                                        setState(() {
                                          _captionOverrides = _captionOverrides.merge(
                                            CaptionOverrides(position: 'custom', x: nextX, y: nextY),
                                          );
                                        });
                                      },
                                      child: CustomPaint(
                                        painter: _CaptionV2PreviewPainter(
                                          template: tpl,
                                          overrides: _captionOverrides,
                                          segment: activeSeg,
                                          playheadMs: _playheadMs,
                                          safeZone: _safeZone,
                                          autoEmoji: _auto.autoEmoji,
                                          keywordEmphasis: _auto.keywordEmphasis,
                                          faceAvoid: _auto.faceAvoid,
                                          faces: _faceSamples,
                                          titleCase: _auto.titleCase,
                                          languageCode: _auto.language,
                                        ),
                                      ),
                                    ),

                                  if (_isDraggingCaption)
                                    Positioned(
                                      top: 10,
                                      left: 0,
                                      right: 0,
                                      child: Center(
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withValues(alpha: 0.78),
                                            borderRadius: BorderRadius.circular(20),
                                            border: Border.all(color: Colors.white24),
                                          ),
                                          child: Text(
                                            'Position · ${((_captionOverrides.x ?? 0.5) * 100).round()}%, ${(primaryCaptionY * 100).round()}%',
                                            style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600),
                                          ),
                                        ),
                                      ),
                                    ),

                                  // Non-colliding dual-language secondary caption
                                  if (_auto.autoCaptions && activeSecondarySeg != null)
                                    Align(
                                      alignment: Alignment(0, (secAlignY * 2 - 1).clamp(-0.78, 0.78)),
                                      child: Container(
                                        margin: const EdgeInsets.symmetric(horizontal: 16),
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(alpha: 0.76),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          activeSecondarySeg.text,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Scrub & Play/Pause Row + Silence Detection Markers
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: Icon(_isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                              onPressed: () {
                                final p = _player;
                                if (p == null || !_playerReady) return;
                                if (p.value.isPlaying) {
                                  p.pause();
                                } else {
                                  p.play();
                                }
                              },
                            ),
                            Text(
                              '${(_playheadMs / 1000).toStringAsFixed(1)}s',
                              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                            ),
                            Expanded(
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  if (_silences.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 18),
                                      child: CustomPaint(
                                        size: const Size(double.infinity, 6),
                                        painter: _SilenceTrackPainter(silences: _silences, totalMs: totalMs),
                                      ),
                                    ),
                                  Slider(
                                    value: _playheadMs.clamp(0, totalMs).toDouble(),
                                    min: 0,
                                    max: totalMs.toDouble(),
                                    onChanged: (v) {
                                      final ms = v.round();
                                      _syncAnchorPosMs = ms;
                                      _lastPlayerPosMs = ms;
                                      _syncStopwatch.reset();
                                      if (_isPlaying) _syncStopwatch.start();
                                      setState(() => _playheadMs = ms);
                                      _player?.seekTo(Duration(milliseconds: ms));
                                    },
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              '${(totalMs / 1000).toStringAsFixed(1)}s',
                              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const Divider(height: 1),

            // BOTTOM 60%: Clean Segmented Tab Workspace
            Expanded(
              flex: 60,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      children: [
                        for (final tab in const [
                          (0, Icons.closed_caption_rounded, 'Captions'),
                          (1, Icons.tune_rounded, 'Color Controls'),
                        ])
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(right: tab.$1 == 0 ? 8 : 0),
                              child: ChoiceChip(
                                key: Key('captionEditor.tab.${tab.$1}'),
                                avatar: Icon(tab.$2, size: 15),
                                label: Text(tab.$3, style: const TextStyle(fontSize: 12.5)),
                                selected: _tabIndex == tab.$1,
                                onSelected: (_) => setState(() => _tabIndex = tab.$1),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(14, 4, 14, MediaQuery.of(context).padding.bottom + 20),
                      child: _tabIndex == 0 ? _buildCaptionsTab(tpl) : _buildColorTab(),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBaseVideoPreview(CaptionEditorClip activeClip, CaptionEditorMediaOverlay? splitOv) {
    Widget vidSurface(BoxFit fit) {
      if (!_playerReady || _player == null) {
        return Container(
          color: const Color(0xFF111114),
          alignment: Alignment.center,
          child: const Icon(
            Icons.play_circle_outline_rounded,
            color: Colors.white54,
            size: 40,
          ),
        );
      }
      return Transform.flip(
        flipX: activeClip.flipH,
        child: ColorFiltered(
          colorFilter: ColorFilter.matrix(gradeMatrix(_color.toEditIrFilter())),
          child: FittedBox(
            fit: fit,
            child: SizedBox(
              width: _player!.value.size.width > 0 ? _player!.value.size.width : 1080,
              height: _player!.value.size.height > 0 ? _player!.value.size.height : 1920,
              child: VideoPlayer(_player!),
            ),
          ),
        ),
      );
    }

    if (splitOv != null && splitOv.layout == 'split_top_bottom') {
      return Column(
        children: [
          Expanded(child: _buildOverlayPreviewBox(splitOv)),
          Expanded(child: ClipRect(child: vidSurface(BoxFit.cover))),
        ],
      );
    }
    if (splitOv != null && splitOv.layout == 'split_left_right') {
      return Row(
        children: [
          Expanded(child: ClipRect(child: vidSurface(BoxFit.cover))),
          Expanded(child: _buildOverlayPreviewBox(splitOv)),
        ],
      );
    }
    final fit = activeClip.cropMode == 'fit' ? BoxFit.contain : BoxFit.cover;
    return ClipRect(child: vidSurface(fit));
  }

  Widget _buildOverlayPreviewBox(CaptionEditorMediaOverlay ov) {
    if ((ov.r2Url?.isNotEmpty ?? false) && !ov.mimeType.startsWith('video/')) {
      return Image.network(
        ov.r2Url!,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Container(
          color: Colors.black54,
          alignment: Alignment.center,
          child: const Icon(Icons.image_rounded, color: Colors.white70),
        ),
      );
    }
    return Container(
      color: ov.chromaKey ? const Color(0xFF064E3B) : const Color(0xFF1F2937),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            ov.mimeType.startsWith('video/') ? Icons.videocam_rounded : Icons.image_rounded,
            color: Colors.white70,
            size: 20,
          ),
          const SizedBox(height: 3),
          Text(
            ov.filename,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 10),
          ),
        ],
      ),
    );
  }

  Widget _buildCaptionsTab(CaptionTemplate tpl) {
    final activeLangName = CaptionLanguages.spoken[_auto.language] ?? 'Auto Detect';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Full-Width Theme Card (Active Theme + Change + Edit Theme)
        Container(
          key: const Key('captionEditor.themeCard'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.style_rounded, size: 18, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Theme', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                        Text(
                          tpl.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      key: const Key('captionEditor.openAll52Templates'),
                      onPressed: _openCaptionTemplatesPicker,
                      icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                      label: const Text('Change'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('captionEditor.editThemeButton'),
                      onPressed: _openEditThemeSheet,
                      icon: const Icon(Icons.palette_outlined, size: 17),
                      label: const Text('Edit Theme'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Dedicated Auto Preferences Bottom-Sheet Trigger
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const Key('captionEditor.autoPreferencesButton'),
            style: OutlinedButton.styleFrom(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
            onPressed: _openAutoPreferencesSheet,
            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
            label: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Auto Preferences', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                      Text(
                        '$activeLangName · Drag captions on preview to reposition',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.textSecondary),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                'Caption Lines (${_segments.length})',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
            if (_isPreparing)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 6),
                  Text('Syncing...', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                ],
              )
            else if (_errorMessage != null)
              TextButton.icon(
                onPressed: _runPrepare,
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: const Text('Retry', style: TextStyle(fontSize: 12)),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (_segments.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Text(
              _isPreparing
                  ? 'Extracting audio and syncing captions automatically...'
                  : 'Captions generate automatically when a video is attached.',
              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
          )
        else
          for (var i = 0; i < _segments.length; i++)
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              title: Text(_segments[i].text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              subtitle: Text(
                '${(_segments[i].startMs / 1000).toStringAsFixed(2)}s → ${(_segments[i].endMs / 1000).toStringAsFixed(2)}s',
                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.call_split_rounded, size: 16),
                    tooltip: 'Split line',
                    onPressed: () => _splitSegment(i),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 16),
                    tooltip: 'Delete line',
                    onPressed: () => setState(() => _segments = [..._segments]..removeAt(i)),
                  ),
                ],
              ),
              onTap: () => _editSegmentDialog(i),
            ),
      ],
    );
  }

  Widget _buildColorTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Color Controls', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            ),
            TextButton(
              key: const Key('captionEditor.colorReset'),
              onPressed: () => setState(() => _color = const CaptionEditorColorGrade()),
              child: const Text('Reset'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final sub in const [(0, 'Light'), (1, 'Color'), (2, 'Details')])
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: sub.$1 < 2 ? 8 : 0),
                  child: ChoiceChip(
                    key: Key('captionEditor.colorSub.${sub.$1}'),
                    label: Text(sub.$2, style: const TextStyle(fontSize: 12)),
                    selected: _colorSubTab == sub.$1,
                    onSelected: (_) => setState(() => _colorSubTab = sub.$1),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (_colorSubTab == 0) ...[
          _sliderRow('Brightness', _color.brightness, -0.5, 0.5, (v) => setState(() => _color = _color.copyWith(brightness: v)), resetVal: 0),
          _sliderRow('Contrast', _color.contrast, -0.5, 0.8, (v) => setState(() => _color = _color.copyWith(contrast: v)), resetVal: 0),
          _sliderRow('Exposure', _color.exposure, -1.0, 1.0, (v) => setState(() => _color = _color.copyWith(exposure: v)), resetVal: 0),
          _sliderRow('Highlights', _color.highlights, -1.0, 1.0, (v) => setState(() => _color = _color.copyWith(highlights: v)), resetVal: 0),
          _sliderRow('Shadows', _color.shadows, -1.0, 1.0, (v) => setState(() => _color = _color.copyWith(shadows: v)), resetVal: 0),
          _sliderRow('Whites', _color.whites, -1.0, 1.0, (v) => setState(() => _color = _color.copyWith(whites: v)), resetVal: 0),
          _sliderRow('Blacks', _color.blacks, -1.0, 1.0, (v) => setState(() => _color = _color.copyWith(blacks: v)), resetVal: 0),
        ] else if (_colorSubTab == 1) ...[
          _sliderRow('Saturation', _color.saturation, -1.0, 1.0, (v) => setState(() => _color = _color.copyWith(saturation: v)), resetVal: 0),
          _sliderRow('Vibrance', _color.vibrance, -1.0, 1.0, (v) => setState(() => _color = _color.copyWith(vibrance: v)), resetVal: 0),
          _sliderRow('Temperature', _color.temperature, -1.0, 1.0, (v) => setState(() => _color = _color.copyWith(temperature: v)), resetVal: 0),
          _sliderRow('Tint', _color.tint, -1.0, 1.0, (v) => setState(() => _color = _color.copyWith(tint: v)), resetVal: 0),
        ] else ...[
          _sliderRow('Clarity', _color.clarity, -1.0, 1.0, (v) => setState(() => _color = _color.copyWith(clarity: v)), resetVal: 0),
          _sliderRow('Sharpness', _color.sharpness, 0.0, 1.0, (v) => setState(() => _color = _color.copyWith(sharpness: v)), resetVal: 0),
          _sliderRow('Vignette', _color.vignette, 0.0, 1.0, (v) => setState(() => _color = _color.copyWith(vignette: v)), resetVal: 0),
          _sliderRow('Fade', _color.fade, 0.0, 1.0, (v) => setState(() => _color = _color.copyWith(fade: v)), resetVal: 0),
          _sliderRow('Noise Reduction', _color.noiseReduction, 0.0, 1.0, (v) => setState(() => _color = _color.copyWith(noiseReduction: v)), resetVal: 0),
        ],
      ],
    );
  }

  Widget _checkboxTile({
    Key? key,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return CheckboxListTile(
      key: key,
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
      value: value,
      onChanged: (v) => onChanged(v ?? false),
    );
  }

  Widget _sliderRow(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged, {
    double? resetVal,
  }) {
    return Row(
      children: [
        GestureDetector(
          onTap: resetVal != null ? () => onChanged(resetVal) : null,
          child: SizedBox(
            width: 100,
            child: Text(label, style: const TextStyle(fontSize: 11.5), overflow: TextOverflow.ellipsis),
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        GestureDetector(
          onTap: resetVal != null ? () => onChanged(resetVal) : null,
          child: SizedBox(
            width: 40,
            child: Text(
              value.toStringAsFixed(2),
              textAlign: TextAlign.end,
              style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
            ),
          ),
        ),
      ],
    );
  }

  static Color _parseHex(String hex, Color fallback) {
    final cleaned = hex.replaceFirst('#', '').trim();
    final val = int.tryParse(cleaned.length == 6 ? 'FF$cleaned' : cleaned, radix: 16);
    return val != null ? Color(val) : fallback;
  }
}

class _SilenceTrackPainter extends CustomPainter {
  const _SilenceTrackPainter({required this.silences, required this.totalMs});
  final List<CaptionEditorSilenceRange> silences;
  final int totalMs;

  @override
  void paint(Canvas canvas, Size size) {
    if (totalMs <= 0 || size.width <= 0) return;
    final paint = Paint()..color = const Color(0xFFF59E0B).withValues(alpha: 0.75);
    for (final s in silences) {
      final left = (s.startMs / totalMs).clamp(0.0, 1.0) * size.width;
      final right = (s.endMs / totalMs).clamp(0.0, 1.0) * size.width;
      final w = (right - left).clamp(2.5, size.width);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(left, 0, w, size.height), const Radius.circular(3)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SilenceTrackPainter oldDelegate) =>
      oldDelegate.silences.length != silences.length || oldDelegate.totalMs != totalMs;
}

class _CaptionV2PreviewPainter extends CustomPainter {
  _CaptionV2PreviewPainter({
    required this.template,
    required this.overrides,
    required this.segment,
    required this.playheadMs,
    required this.safeZone,
    this.autoEmoji = false,
    this.keywordEmphasis = true,
    this.faceAvoid = true,
    this.faces = const [],
    this.titleCase = false,
    this.languageCode = 'auto',
  });

  final CaptionTemplate template;
  final CaptionOverrides overrides;
  final CaptionEditorSegment segment;
  final int playheadMs;
  final SafeZonePlatform safeZone;
  final bool autoEmoji;
  final bool keywordEmphasis;
  final bool faceAvoid;
  final List<FaceSample> faces;
  final bool titleCase;
  final String languageCode;

  @override
  void paint(Canvas canvas, Size size) {
    final applied = CaptionTemplateApply.applyToSpec(
      template.styleV2,
      overrides,
      editable: template.editable,
      sizeRange: template.sizeRangePx,
    ).spec;
    final layout = Map<String, dynamic>.from((applied['layout'] as Map?) ?? const {});
    if (overrides.position == 'custom') {
      layout['safeZone'] = 'none';
    } else if (safeZone != SafeZonePlatform.none) {
      layout['safeZone'] = safeZone.name;
    }
    layout['faceAvoid'] = faceAvoid;
    applied['layout'] = layout;
    final spec = CaptionSpecV2.parse(applied);
    if (spec == null) return;
    final caseMode = titleCase ? 'title' : 'preserve';
    String? injectedEmoji;
    if (autoEmoji) {
      for (final w in segment.words) {
        injectedEmoji = CaptionTools.suggestEmojiForWord(w.word);
        if (injectedEmoji != null) break;
      }
    }
    final emphPolicy = (template.styleV2['emphasis'] as Map?)?['policy']?.toString() ?? 'auto';
    final emPick = (keywordEmphasis && emphPolicy != 'none' && segment.words.isNotEmpty)
        ? CaptionTools.detectCaptionEmphasis([for (final w in segment.words) w.word])
        : null;
    final previewWords = [
      for (var i = 0; i < segment.words.length; i++)
        EditIrWord(
          text: i == segment.words.length - 1 && injectedEmoji != null
              ? '${CaptionLanguages.applyCase(segment.words[i].word, caseMode, languageCode)} $injectedEmoji'
              : CaptionLanguages.applyCase(segment.words[i].word, caseMode, languageCode),
          startMs: segment.words[i].startMs,
          endMs: segment.words[i].endMs,
          highlight: emPick != null && emPick.index == i,
          color: (emPick != null && emPick.index == i) ? emPick.color : null,
        ),
    ];
    final previewText = injectedEmoji != null
        ? '${CaptionLanguages.applyCase(segment.text, caseMode, languageCode)} $injectedEmoji'
        : CaptionLanguages.applyCase(segment.text, caseMode, languageCode);
    final cap = EditIrCaption(
      id: segment.id,
      startMs: segment.startMs,
      endMs: segment.endMs,
      text: previewText,
      words: previewWords,
      style: {
        'styleV2': applied,
        if (overrides.underline == true) 'underline': true,
      },
    );
    final renderer = CaptionV2Renderer(
      fontFor: googleCaptionFont,
      canvasWidth: 1080,
      faces: faceAvoid ? faces : const [],
    );
    // CaptionV2Renderer expects milliseconds (`t` in ms), matching EditIrCaption word timings.
    renderer.draw(canvas, size, cap, spec, playheadMs.toDouble());
  }

  @override
  bool shouldRepaint(covariant _CaptionV2PreviewPainter oldDelegate) {
    return oldDelegate.template.id != template.id ||
        oldDelegate.segment.id != segment.id ||
        oldDelegate.segment.text != segment.text ||
        oldDelegate.playheadMs != playheadMs ||
        oldDelegate.safeZone != safeZone ||
        oldDelegate.autoEmoji != autoEmoji ||
        oldDelegate.keywordEmphasis != keywordEmphasis ||
        oldDelegate.faceAvoid != faceAvoid ||
        oldDelegate.faces.length != faces.length ||
        oldDelegate.titleCase != titleCase ||
        oldDelegate.languageCode != languageCode ||
        oldDelegate.overrides != overrides;
  }
}

class _CaptionTemplatesGridModal extends StatefulWidget {
  const _CaptionTemplatesGridModal({
    required this.templates,
    required this.selectedId,
    required this.currentOverrides,
    required this.onSelect,
    this.apiClient,
  });

  final List<CaptionTemplate> templates;
  final String selectedId;
  final CaptionOverrides currentOverrides;
  final void Function(CaptionTemplate tpl, [CaptionOverrides overrides]) onSelect;
  final dynamic apiClient;

  @override
  State<_CaptionTemplatesGridModal> createState() => _CaptionTemplatesGridModalState();
}

class _CaptionTemplatesGridModalState extends State<_CaptionTemplatesGridModal> {
  static const _categories = ['All', 'Clean', 'Viral', 'Cinematic', 'Podcast', 'Desi', 'Luxury'];
  String _search = '';
  String _category = 'All';
  int _tab = 0; // 0: Built-in (52), 1: My Presets, 2: Community (@handle)
  List<CustomCaptionPreset> _myPresets = const [];
  List<CommunityCaptionPreset> _community = RemoteCaptionCatalogService.starterCommunity;

  @override
  void initState() {
    super.initState();
    _loadStores();
  }

  Future<void> _loadStores() async {
    final mine = await CaptionPresetsStore.load();
    final comm = await RemoteCaptionCatalogService.loadCached();
    if (!mounted) return;
    setState(() {
      _myPresets = mine;
      if (comm.isNotEmpty) _community = comm;
    });
    if (widget.apiClient != null) {
      final synced = await RemoteCaptionCatalogService.sync(widget.apiClient);
      if (mounted && synced.isNotEmpty) {
        setState(() => _community = synced);
      }
    }
  }

  Future<void> _saveCurrentPreset() async {
    final nameCtrl = TextEditingController(text: 'My Custom Style');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Save My Preset', style: TextStyle(fontSize: 15.5)),
        content: TextField(controller: nameCtrl, autofocus: true, decoration: const InputDecoration(labelText: 'Preset Name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final next = await CaptionPresetsStore.save(
      name: name,
      templateId: widget.selectedId,
      overrides: widget.currentOverrides,
    );
    if (!mounted) return;
    setState(() {
      _myPresets = next;
      _tab = 1;
    });
  }

  bool _matchesCategory(CaptionTemplate t) {
    final q = _search.trim().toLowerCase();
    if (q.isNotEmpty) {
      final hay = '${t.name} ${t.id} ${t.description} ${t.bestFor.join(' ')}'.toLowerCase();
      if (!hay.contains(q)) return false;
    }
    if (_category == 'All') return true;
    final tags = t.bestFor.map((b) => b.toLowerCase()).join(' ');
    final id = t.id.toLowerCase();
    return switch (_category) {
      'Clean' => t.energy <= 2 || tags.contains('minimal') || tags.contains('clean') || id.contains('clean') || id.contains('ivory'),
      'Viral' => t.energy >= 4 || tags.contains('hype') || tags.contains('viral') || id.contains('impact') || id.contains('spotlight'),
      'Cinematic' => tags.contains('cinematic') || tags.contains('story') || id.contains('cinema') || id.contains('typewriter'),
      'Podcast' => tags.contains('podcast') || tags.contains('talking') || id.contains('podcast') || id.contains('kinetic'),
      'Desi' => tags.contains('hindi') || tags.contains('hinglish') || tags.contains('indian') || id.contains('desi'),
      'Luxury' => tags.contains('luxury') || tags.contains('editorial') || id.contains('gold') || id.contains('luxe'),
      _ => true,
    };
  }

  @override
  Widget build(BuildContext context) {
    final filtered = widget.templates.where(_matchesCategory).toList()
      ..sort((a, b) {
        if (a.id == widget.selectedId && b.id != widget.selectedId) return -1;
        if (b.id == widget.selectedId && a.id != widget.selectedId) return 1;
        return 0;
      });

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.78,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(context).padding.bottom + 16),
        child: Column(
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (final t in const [(0, '52 Templates'), (1, 'My Presets'), (2, 'Community')])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(t.$2, style: const TextStyle(fontSize: 11.5)),
                      selected: _tab == t.$1,
                      onSelected: (_) => setState(() => _tab = t.$1),
                    ),
                  ),
                const Spacer(),
                TextButton(onPressed: _saveCurrentPreset, child: const Text('+ Save', style: TextStyle(fontSize: 12))),
              ],
            ),
            if (_tab == 0) ...[
              const SizedBox(height: 8),
              TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded, size: 18),
                  hintText: 'Search 52 caption styles (Hindi, founder, hype...)',
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _search = v),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 32,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _categories.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (_, idx) => ChoiceChip(
                    label: Text(_categories[idx], style: const TextStyle(fontSize: 11)),
                    selected: _category == _categories[idx],
                    onSelected: (_) => setState(() => _category = _categories[idx]),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: GridView.builder(
                  itemCount: filtered.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 2.1,
                  ),
                  itemBuilder: (_, idx) {
                    final tpl = filtered[idx];
                    final selected = tpl.id == widget.selectedId;
                    return InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => widget.onSelect(tpl),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: selected ? AppTheme.primary.withValues(alpha: 0.14) : AppTheme.background,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: selected ? AppTheme.primary : AppTheme.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    tpl.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                if (selected)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primary.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'Selected',
                                      style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: AppTheme.primary),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(tpl.description, maxLines: 2, overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ] else if (_tab == 1) ...[
              const SizedBox(height: 8),
              Expanded(
                child: _myPresets.isEmpty
                    ? Center(
                        child: Text('No saved presets yet — tap "+ Save" above to keep your style.',
                            style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary)),
                      )
                    : ListView.builder(
                        itemCount: _myPresets.length,
                        itemBuilder: (_, idx) {
                          final p = _myPresets[idx];
                          final base = CaptionCatalog.byId(p.templateId) ?? widget.templates.first;
                          return ListTile(
                            title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text('Base: ${base.name}', style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline_rounded, size: 18),
                              onPressed: () async {
                                final next = await CaptionPresetsStore.remove(p.id);
                                if (mounted) setState(() => _myPresets = next);
                              },
                            ),
                            onTap: () => widget.onSelect(base, p.overrides),
                          );
                        },
                      ),
              ),
            ] else ...[
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  itemCount: _community.length,
                  itemBuilder: (_, idx) {
                    final cp = _community[idx];
                    final base = CaptionCatalog.byId(cp.templateId) ?? widget.templates.first;
                    return ListTile(
                      title: Text(cp.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${cp.handle} · ${base.name} · ♥ ${cp.likes}',
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
                      trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                      onTap: () => widget.onSelect(base, cp.overrides),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
