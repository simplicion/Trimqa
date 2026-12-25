import 'dart:async';
import 'dart:io' as io;
import 'dart:math';
import 'dart:ui';

import 'package:file_picker/file_picker.dart';
import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pro_image_editor/designs/grounded/grounded_design.dart';
import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:pro_video_editor/pro_video_editor.dart' as pro;
import 'package:video_player/video_player.dart';

import '../../core/native_engine/color_grade.dart';
import '../../core/native_engine/edit_ir.dart';
import '../../core/native_engine/media_engine_service.dart' as me;
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../projects/project_provider.dart';
import 'caption_setup_sheet.dart';
import 'caption_templates_panel.dart';
import 'caption_v2_painter.dart';
import 'clip_audio_fades.dart';
import 'director_panel.dart';
import 'export_sheet.dart';
import 'pro_editor/pro_adjust_sheet.dart';
import 'pro_editor/pro_audio_studio_sheet.dart';
import 'pro_editor/pro_clips_studio_sheet.dart';
import 'pro_editor/pro_clips_sync.dart';
import 'pro_editor/pro_director_bridge.dart';
import 'pro_editor/pro_editor_audio_service.dart';
import 'pro_editor/pro_editor_clips_previewer.dart';
import 'pro_editor/pro_editor_widgets.dart';
import 'pro_editor/pro_grounded_main_bar.dart';
import 'pro_editor/pro_overlay_sheet.dart';
import 'pro_editor/pro_templates_sheet.dart';
import 'pro_editor/pro_text_studio_sheet.dart';
import 'pro_editor/pro_video_effects_sheet.dart';
import 'studio_controller.dart';
import 'studio_drafts_service.dart';

/// Full `hm21/pro_video_editor` Grounded UI session integrated directly with Trimqa's
/// AI Director (full programmatic tool control), 52 Curated Captions V2 + Whisper,
/// drafts persistence, and Calendar/Post export flows.
class StudioSessionScreen extends ConsumerStatefulWidget {
  const StudioSessionScreen({
    super.key,
    this.sourcePath,
    this.sourcePaths = const [],
    this.postId,
    this.projectId,
    this.pieceId,
    this.hook,
    this.script,
    this.folderId,
    this.folderName,
    this.draftId,
    this.draft,
    this.autoPickGallery = false,
  });

  final String? sourcePath;
  final List<String> sourcePaths;
  final String? postId;
  final String? projectId;
  final String? pieceId;
  final String? hook;
  final String? script;
  final String? folderId;
  final String? folderName;
  final String? draftId;
  final StudioDraft? draft;
  final bool autoPickGallery;

  @override
  ConsumerState<StudioSessionScreen> createState() => _StudioSessionScreenState();
}

enum _EditHistorySource { canvas, timeline }

class _StudioSessionScreenState extends ConsumerState<StudioSessionScreen>
    with SingleTickerProviderStateMixin {
  final _editorKey = GlobalKey<ProImageEditorState>();
  final _mainEditorBarKey = GlobalKey<ProGroundedMainBarState>();

  final List<_EditHistorySource> _undoOrder = [];
  final List<_EditHistorySource> _redoOrder = [];
  bool _navigatingHistory = false;
  int _canvasHistoryPos = 0;
  double _lastAppliedPreviewVolume = -1.0;
  double _lastAppliedPlaybackSpeed = 1.0;
  final Map<String, Uint8List> _overlayThumbCache = {};
  final Set<String> _overlayThumbPending = {};

  ImageEditorDesignMode get _designMode =>
      !kIsWeb &&
              (defaultTargetPlatform == TargetPlatform.iOS ||
                  defaultTargetPlatform == TargetPlatform.macOS)
          ? ImageEditorDesignMode.cupertino
          : ImageEditorDesignMode.material;

  bool get _useMaterialDesign => _designMode == ImageEditorDesignMode.material;

  final _outputFormat = pro.VideoOutputFormat.mp4;
  bool _isSeeking = false;
  TrimDurationSpan? _durationSpan;
  TrimDurationSpan? _tempDurationSpan;
  ProVideoController? _proVideoController;
  List<ImageProvider>? _thumbnails;
  late pro.VideoMetadata _videoMetadata;
  final int _thumbnailCount = 7;

  pro.EditorVideo? _video;
  String? _outputPath;
  Duration _videoGenerationTime = Duration.zero;
  VideoPlayerController? _videoController;
  AudioHelperService? _audioService;

  final _updateClipsNotifier = ValueNotifier(false);
  final _playheadNotifier = ValueNotifier(Duration.zero);
  late final Ticker _ticker;
  Duration _reportedPosition = Duration.zero;
  Duration _reportedAt = Duration.zero;
  Duration _elapsed = Duration.zero;

  final _proVideoEditor = pro.ProVideoEditor.instance;
  final _taskId = DateTime.now().microsecondsSinceEpoch.toString();

  final Map<String, Uint8List> _cachedKeyFrames = {};
  final Map<String, List<Uint8List>> _cachedKeyFrameList = {};

  late final StudioController _studioController;
  String? _initError;
  bool _needsVideoPick = false;
  String _loadingLabel = 'Preparing Pro Video Editor…';
  int _lastSyncedIrRevision = -1;

  late final ProImageEditorConfigs _configs = ProImageEditorConfigs(
    designMode: _designMode,
    dialogConfigs: DialogConfigs(
      widgets: DialogWidgets(
        loadingDialog: (message, configs) => VideoProgressAlert(taskId: _taskId),
      ),
    ),
    mainEditor: MainEditorConfigs(
      tools: [
        SubEditorMode.videoClips,
        SubEditorMode.audio,
        SubEditorMode.paint,
        SubEditorMode.text,
        SubEditorMode.cropRotate,
        SubEditorMode.tune,
        SubEditorMode.filter,
        SubEditorMode.blur,
        SubEditorMode.emoji,
        SubEditorMode.sticker,
      ],
      widgets: MainEditorWidgets(
        // Exact hm21/pro_video_editor Grounded UI layout (full canvas + bottom bar).
        appBar: (editor, rebuildStream) => null,
        bodyItems: (editor, rebuildStream) => [
          ReactiveWidget(
            stream: rebuildStream,
            builder: (_) => editor.isSubEditorOpen
                ? const SizedBox.shrink()
                : _buildFloatingStudioOverlay(),
          ),
        ],
        bottomBar: (editor, rebuildStream, key) => ReactiveWidget(
          key: key,
          builder: (context) {
            return ProGroundedMainBar(
              key: _mainEditorBarKey,
              editor: editor,
              onOpenDirector: _openAiDirector,
              onOpenTemplates: () => showProTemplatesSheet(context, _studioController),
              onOpenClipsStudio: () => showProClipsStudioSheet(
                context,
                _studioController,
                onOpenFilterEditor: editor.openFilterEditor,
                onOpenCropRotateEditor: editor.openCropRotateEditor,
                onOpenMultiClipManager: editor.openClipsEditor,
              ),
              onOpenCaptions: _openCaptionsFlow,
              onOpenTextStudio: () => showProTextStudioSheet(context, _studioController),
              onOpenAudioStudio: () => showProAudioStudioSheet(context, _studioController),
              onOpenOverlay: () => showProOverlaySheet(context, _studioController),
              onOpenAdjust: () => showProAdjustSheet(context, _studioController),
              onOpenEffects: () => showProVideoEffectsSheet(context, _studioController),
              onUndo: () => _handleUnifiedUndo(editor),
              onRedo: () => _handleUnifiedRedo(editor),
              canUndo: editor.canUndo || _studioController.canUndo,
              canRedo: editor.canRedo || _studioController.canRedo,
            );
          },
          stream: rebuildStream,
        ),
      ),
      style: const MainEditorStyle(
        background: Color(0xFF000000),
        bottomBarBackground: Color(0xFF161616),
      ),
    ),
    paintEditor: PaintEditorConfigs(
      tools: [
        PaintMode.freeStyle,
        PaintMode.arrow,
        PaintMode.line,
        PaintMode.rect,
        PaintMode.circle,
        PaintMode.dashLine,
        PaintMode.polygon,
        PaintMode.eraser,
      ],
      style: const PaintEditorStyle(
        background: Color(0xFF000000),
        bottomBarBackground: Color(0xFF161616),
        initialStrokeWidth: 5,
      ),
      widgets: PaintEditorWidgets(
        appBar: (paintEditor, rebuildStream) => null,
        colorPicker: (paintEditor, rebuildStream, currentColor, setColor) => null,
        bottomBar: (editorState, rebuildStream) {
          return ReactiveWidget(
            builder: (context) {
              return GroundedPaintBar(
                configs: editorState.configs,
                callbacks: editorState.callbacks,
                editor: editorState,
                i18nColor: 'Color',
                showColorPicker: (currentColor) {
                  Color? newColor;
                  showDialog(
                    context: context,
                    builder: (context) => AlertDialog(
                      backgroundColor: const Color(0xFF121214),
                      content: SingleChildScrollView(
                        child: ColorPicker(
                          wheelHasBorder: true,
                          enableOpacity: true,
                          showColorCode: true,
                          colorCodeHasColor: false,
                          enableShadesSelection: false,
                          pickersEnabled: const {
                            ColorPickerType.primary: false,
                            ColorPickerType.accent: false,
                            ColorPickerType.wheel: true,
                          },
                          color: currentColor,
                          onColorChanged: (color) => newColor = color,
                        ),
                      ),
                      actions: <Widget>[
                        ElevatedButton(
                          child: const Text('Got it'),
                          onPressed: () {
                            if (newColor != null) {
                              setState(() => editorState.setColor(newColor!));
                            }
                            Navigator.of(context).pop();
                          },
                        ),
                      ],
                    ),
                  );
                },
              );
            },
            stream: rebuildStream,
          );
        },
      ),
    ),
    textEditor: TextEditorConfigs(
      customTextStyles: [
        GoogleFonts.roboto(),
        GoogleFonts.averiaLibre(),
        GoogleFonts.lato(),
        GoogleFonts.comicNeue(),
        GoogleFonts.actor(),
        GoogleFonts.odorMeanChey(),
        GoogleFonts.nabla(),
      ],
      style: TextEditorStyle(
        textFieldMargin: const EdgeInsets.only(top: kToolbarHeight),
        bottomBarBackground: const Color(0xFF161616),
        bottomBarMainAxisAlignment: !_useMaterialDesign
            ? MainAxisAlignment.spaceEvenly
            : MainAxisAlignment.start,
      ),
      widgets: TextEditorWidgets(
        appBar: (textEditor, rebuildStream) => null,
        colorPicker: (textEditor, rebuildStream, currentColor, setColor) => null,
        bottomBar: (editorState, rebuildStream) {
          return ReactiveWidget(
            builder: (context) {
              return GroundedTextBar(
                configs: editorState.configs,
                callbacks: editorState.callbacks,
                editor: editorState,
                i18nColor: 'Color',
                showColorPicker: (currentColor) {
                  Color? newColor;
                  showDialog(
                    context: context,
                    builder: (context) => AlertDialog(
                      backgroundColor: const Color(0xFF121214),
                      content: SingleChildScrollView(
                        child: ColorPicker(
                          enableOpacity: true,
                          showColorCode: true,
                          colorCodeHasColor: false,
                          enableShadesSelection: false,
                          pickersEnabled: const {
                            ColorPickerType.primary: false,
                            ColorPickerType.accent: false,
                            ColorPickerType.wheel: true,
                          },
                          color: currentColor,
                          onColorChanged: (color) => newColor = color,
                        ),
                      ),
                      actions: <Widget>[
                        ElevatedButton(
                          child: const Text('Got it'),
                          onPressed: () {
                            if (newColor != null) {
                              setState(() => editorState.primaryColor = newColor!);
                            }
                            Navigator.of(context).pop();
                          },
                        ),
                      ],
                    ),
                  );
                },
              );
            },
            stream: rebuildStream,
          );
        },
        bodyItems: (editorState, rebuildStream) => [
          ReactiveWidget(
            stream: rebuildStream,
            builder: (_) => Padding(
              padding: const EdgeInsets.only(top: kToolbarHeight),
              child: GroundedTextSizeSlider(textEditor: editorState),
            ),
          ),
        ],
      ),
    ),
    cropRotateEditor: CropRotateEditorConfigs(
      style: const CropRotateEditorStyle(
        cropCornerColor: Color(0xFFFFFFFF),
        cropCornerLength: 36,
        cropCornerThickness: 4,
        background: Color(0xFF000000),
        bottomBarBackground: Color(0xFF161616),
        helperLineColor: Color(0x25FFFFFF),
      ),
      widgets: CropRotateEditorWidgets(
        appBar: (cropRotateEditor, rebuildStream) => null,
        bottomBar: (cropRotateEditor, rebuildStream) => ReactiveWidget(
          stream: rebuildStream,
          builder: (_) => GroundedCropRotateBar(
            configs: cropRotateEditor.configs,
            callbacks: cropRotateEditor.callbacks,
            editor: cropRotateEditor,
            selectedRatioColor: kImageEditorPrimaryColor,
          ),
        ),
      ),
    ),
    filterEditor: FilterEditorConfigs(
      fadeInUpDuration: kGroundedFadeInDuration,
      fadeInUpStaggerDelayDuration: kGroundedFadeInStaggerDelay,
      style: const FilterEditorStyle(
        filterListSpacing: 7,
        filterListMargin: EdgeInsets.fromLTRB(8, 0, 8, 8),
        background: Color(0xFF000000),
      ),
      widgets: FilterEditorWidgets(
        slider: (editorState, rebuildStream, value, onChanged, onChangeEnd) =>
            ReactiveWidget(
              stream: rebuildStream,
              builder: (_) => Slider(
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
                value: value,
                activeColor: Colors.blue.shade200,
              ),
            ),
        appBar: (editorState, rebuildStream) => null,
        bottomBar: (editorState, rebuildStream) {
          return ReactiveWidget(
            builder: (context) {
              return GroundedFilterBar(
                configs: editorState.configs,
                callbacks: editorState.callbacks,
                editor: editorState,
                image: _buildVideoPlayer(),
              );
            },
            stream: rebuildStream,
          );
        },
      ),
    ),
    tuneEditor: TuneEditorConfigs(
      style: const TuneEditorStyle(
        background: Color(0xFF000000),
        bottomBarBackground: Color(0xFF161616),
      ),
      widgets: TuneEditorWidgets(
        appBar: (editor, rebuildStream) => null,
        bottomBar: (editorState, rebuildStream) {
          return ReactiveWidget(
            builder: (context) {
              return GroundedTuneBar(
                configs: editorState.configs,
                callbacks: editorState.callbacks,
                editor: editorState,
              );
            },
            stream: rebuildStream,
          );
        },
      ),
    ),
    blurEditor: BlurEditorConfigs(
      style: const BlurEditorStyle(background: Color(0xFF000000)),
      widgets: BlurEditorWidgets(
        appBar: (blurEditor, rebuildStream) => null,
        bottomBar: (editorState, rebuildStream) {
          return ReactiveWidget(
            builder: (context) {
              return GroundedBlurBar(
                configs: editorState.configs,
                callbacks: editorState.callbacks,
                editor: editorState,
              );
            },
            stream: rebuildStream,
          );
        },
      ),
    ),
    emojiEditor: EmojiEditorConfigs(
      checkPlatformCompatibility: !kIsWeb,
      style: EmojiEditorStyle(
        backgroundColor: Colors.transparent,
        textStyle: DefaultEmojiTextStyle.copyWith(
          fontFamily: !kIsWeb ? null : GoogleFonts.notoColorEmoji().fontFamily,
          fontSize: _useMaterialDesign ? 48 : 30,
        ),
        bottomActionBarConfig: const BottomActionBarConfig(enabled: false),
      ),
    ),
    i18n: const I18n(
      paintEditor: I18nPaintEditor(
        changeOpacity: 'Opacity',
        lineWidth: 'Thickness',
      ),
      textEditor: I18nTextEditor(backgroundMode: 'Mode', textAlign: 'Align'),
    ),
    stickerEditor: StickerEditorConfigs(
      builder: (setLayer, scrollController) => DemoBuildStickers(
        categoryColor: const Color(0xFF161616),
        setLayer: setLayer,
        scrollController: scrollController,
      ),
    ),
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: Colors.blue.shade800,
        brightness: Brightness.dark,
      ),
    ),
    layerInteraction: const LayerInteractionConfigs(
      hideToolbarOnInteraction: false,
    ),
    audioEditor: AudioEditorConfigs(
      audioTracks: kDefaultProAudioTracks,
      style: const AudioEditorStyle(reversedTrackList: true),
      widgets: AudioEditorWidgets(
        appBar: (editorState, rebuildStream) => null,
        bottomBar: (editorState, rebuildStream) {
          return ReactiveWidget(
            builder: (_) {
              return GroundedAudioBar(
                configs: editorState.configs,
                callbacks: editorState.callbacks,
                editor: editorState,
              );
            },
            stream: rebuildStream,
          );
        },
      ),
    ),
    clipsEditor: ClipsEditorConfigs(
      style: const ClipsEditorStyle(reversedClipsList: true),
      widgets: ClipsEditorWidgets(
        appBar: (editorState, rebuildStream) => null,
        bottomBar: (editorState, rebuildStream) {
          return ReactiveWidget(
            builder: (_) {
              return GroundedClipsBar(
                configs: editorState.configs,
                callbacks: editorState.callbacks,
                editor: editorState,
              );
            },
            stream: rebuildStream,
          );
        },
        editClipAppBar: (editorState, rebuildStream) => null,
        editClipBottomBar: (editorState, rebuildStream) {
          return ReactiveWidget(
            builder: (_) {
              return GroundedClipEditorBar(
                configs: editorState.configs,
                callbacks: editorState.callbacks,
                editor: editorState,
              );
            },
            stream: rebuildStream,
          );
        },
      ),
      clips: [],
    ),
    videoEditor: const VideoEditorConfigs(
      initialMuted: false,
      initialPlay: false,
      isAudioSupported: true,
      minTrimDuration: Duration(seconds: 7),
      playTimeSmoothingDuration: Duration(milliseconds: 600),
      controlsPosition: VideoEditorControlPosition.bottom,
      style: VideoEditorStyle(
        toolbarPadding: EdgeInsets.fromLTRB(12, 0, 12, 20),
      ),
    ),
    imageGeneration: const ImageGenerationConfigs(
      captureImageByteFormat: ImageByteFormat.rawStraightRgba,
    ),
  );

  @override
  void initState() {
    super.initState();
    pro.VideoEffectPreview.precache();
    _ticker = createTicker(_onTick);
    _studioController = StudioController(
      director: ref.read(aiDirectorServiceProvider),
      transcriber: ref.read(transcriptionServiceProvider),
      localPlanner: ref.read(localDirectorPlannerProvider),
      vision: ref.read(shotLogServiceProvider),
      projectId: widget.projectId ?? ref.read(activeProjectIdProvider),
      postId: widget.postId,
      pieceId: widget.pieceId,
      hook: widget.hook,
      script: widget.script,
      draftId: widget.draft?.id ?? widget.draftId,
      onDraftSaved: (draft) => ref.read(studioDraftsProvider.notifier).save(draft),
    )
      ..onPreviewPlayback = ((play) {
        if (play) {
          _lastAppliedPreviewVolume = 0;
          _videoController?.setVolume(0);
          _proVideoController?.play();
          _videoController?.play();
        } else {
          _lastAppliedPreviewVolume = -1;
          _proVideoController?.pause();
          _videoController?.pause();
        }
      })
      ..addListener(_onStudioControllerChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrapSession());
  }

  void _handleUnifiedUndo(ProImageEditorState ed) {
    final preferTimeline = _undoOrder.isNotEmpty &&
        _undoOrder.last == _EditHistorySource.timeline &&
        _studioController.canUndo;
    if (preferTimeline || (!ed.canUndo && _studioController.canUndo)) {
      _navigatingHistory = true;
      try {
        if (_studioController.undo()) {
          if (_undoOrder.isNotEmpty && _undoOrder.last == _EditHistorySource.timeline) {
            _undoOrder.removeLast();
          }
          _redoOrder.add(_EditHistorySource.timeline);
        }
      } finally {
        _navigatingHistory = false;
      }
      return;
    }
    if (ed.canUndo) {
      _navigatingHistory = true;
      try {
        ed.undoAction();
        if (_undoOrder.isNotEmpty && _undoOrder.last == _EditHistorySource.canvas) {
          _undoOrder.removeLast();
        }
        _redoOrder.add(_EditHistorySource.canvas);
      } finally {
        _navigatingHistory = false;
      }
    }
  }

  void _handleUnifiedRedo(ProImageEditorState ed) {
    final preferTimeline = _redoOrder.isNotEmpty &&
        _redoOrder.last == _EditHistorySource.timeline &&
        _studioController.canRedo;
    if (preferTimeline || (!ed.canRedo && _studioController.canRedo)) {
      _navigatingHistory = true;
      try {
        if (_studioController.redo()) {
          if (_redoOrder.isNotEmpty && _redoOrder.last == _EditHistorySource.timeline) {
            _redoOrder.removeLast();
          }
          _undoOrder.add(_EditHistorySource.timeline);
        }
      } finally {
        _navigatingHistory = false;
      }
      return;
    }
    if (ed.canRedo) {
      _navigatingHistory = true;
      try {
        ed.redoAction();
        if (_redoOrder.isNotEmpty && _redoOrder.last == _EditHistorySource.canvas) {
          _redoOrder.removeLast();
        }
        _undoOrder.add(_EditHistorySource.canvas);
      } finally {
        _navigatingHistory = false;
      }
    }
  }

  void _onTick(Duration elapsed) {
    _elapsed = elapsed;
    final vc = _videoController;
    if (vc == null || !vc.value.isInitialized) return;
    var pos = _reportedPosition;
    if (vc.value.isPlaying) pos += elapsed - _reportedAt;
    if (vc.value.duration > Duration.zero && pos > vc.value.duration) {
      pos = vc.value.duration;
    }
    final curIr = _studioController.ir;
    final tlMs = curIr != null
        ? ProClipsSync.timelineMsForSource(curIr, pos.inMilliseconds)
        : pos.inMilliseconds;
    _playheadNotifier.value = Duration(milliseconds: tlMs);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _studioController.removeListener(_onStudioControllerChanged);
    _studioController.dispose();
    _videoController?.dispose();
    _audioService?.dispose();
    _updateClipsNotifier.dispose();
    _playheadNotifier.dispose();
    super.dispose();
  }

  void _onStudioControllerChanged() {
    if (!mounted) return;
    if (_studioController.revision != _lastSyncedIrRevision) {
      if (!_navigatingHistory && _lastSyncedIrRevision >= 0) {
        _undoOrder.add(_EditHistorySource.timeline);
        _redoOrder.clear();
      }
      _lastSyncedIrRevision = _studioController.revision;
      _syncDirectorStateToEditor();
    }
    setState(() {});
  }

  void _syncDirectorStateToEditor() {
    final ir = _studioController.ir;
    if (ir == null) return;
    final firstClip = ir.clips.firstOrNull;
    if (firstClip != null && _proVideoController != null && _videoMetadata.duration > Duration.zero) {
      final start = Duration(milliseconds: firstClip.sourceStartMs);
      final end = Duration(milliseconds: firstClip.sourceEndMs);
      if (start < end && end <= _videoMetadata.duration) {
        _durationSpan = TrimDurationSpan(start: start, end: end);
      }
    }
    if (ir.clips.isNotEmpty) {
      final nextClips = <VideoClip>[];
      for (var i = 0; i < ir.clips.length; i++) {
        final c = ir.clips[i];
        final clipPath = _studioController.sourcePaths[c.assetId] ?? _studioController.sourcePath;
        if (clipPath == null || clipPath.isEmpty) continue;
        nextClips.add(VideoClip(
          id: c.id,
          title: 'Clip ${i + 1}',
          duration: Duration(milliseconds: max(100, c.sourceEndMs - c.sourceStartMs)),
          trimSpan: TrimDurationSpan(
            start: Duration(milliseconds: c.sourceStartMs),
            end: Duration(milliseconds: c.sourceEndMs),
          ),
          clip: EditorVideoClip.file(clipPath),
        ));
      }
      if (nextClips.isNotEmpty) {
        _configs.clipsEditor.clips
          ..clear()
          ..addAll(nextClips);
      }
    }
  }

  Future<void> _bootstrapSession() async {
    try {
      final String? initialPath = widget.draft?.sourcePath ?? widget.sourcePath;
      final List<String> allPaths = [
        if (initialPath != null && initialPath.isNotEmpty) initialPath,
        for (final p in widget.sourcePaths)
          if (p.isNotEmpty && p != initialPath) p,
      ];

      if (allPaths.isEmpty) {
        if (!widget.autoPickGallery) {
          if (mounted) setState(() => _needsVideoPick = true);
          return;
        }
        await _pickFromGalleryAndStart();
        return;
      }
      await _loadVideoPaths(allPaths);
    } catch (e) {
      if (mounted) setState(() => _initError = 'Could not open video: $e');
    }
  }

  Future<void> _pickFromGalleryAndStart() async {
    if (mounted) {
      setState(() {
        _needsVideoPick = false;
        _loadingLabel = 'Select a video from gallery…';
      });
    }
    final picked = await FilePicker.pickFiles(type: FileType.video);
    if (!mounted) return;
    final allPaths = <String>[
      for (final f in picked)
        if (f.path != null && f.path!.isNotEmpty) f.path!,
    ];
    if (allPaths.isEmpty) {
      if (widget.autoPickGallery) {
        Navigator.of(context).pop();
      } else {
        setState(() => _needsVideoPick = true);
      }
      return;
    }
    await _loadVideoPaths(allPaths);
  }

  Future<void> _loadVideoPaths(List<String> allPaths) async {
    try {
      final primaryPath = allPaths.first;
      _video = pro.EditorVideo.file(primaryPath);
      await _setMetadata();

      _configs.clipsEditor.clips
        ..clear()
        ..add(
          VideoClip(
            id: '001',
            title: io.File(primaryPath).uri.pathSegments.last,
            duration: _videoMetadata.duration,
            clip: EditorVideoClip.file(primaryPath),
          ),
        );

      for (var i = 1; i < allPaths.length; i++) {
        final extraPath = allPaths[i];
        final extraMeta = await _proVideoEditor.getMetadata(pro.EditorVideo.file(extraPath));
        _configs.clipsEditor.clips.add(
          VideoClip(
            id: '00${i + 1}',
            title: io.File(extraPath).uri.pathSegments.last,
            duration: extraMeta.duration,
            clip: EditorVideoClip.file(extraPath),
          ),
        );
      }

      await _initializePlayer(primaryPath);
      await _studioController.load(
        primaryPath,
        extraSourcePaths: allPaths.skip(1).toList(),
        initialIr: widget.draft?.ir,
        initialPlayheadMs: widget.draft?.playheadMs ?? 0,
        draftId: widget.draft?.id ?? widget.draftId,
        autoTranscribe: false,
      );
      _lastSyncedIrRevision = _studioController.revision;
    } catch (e) {
      if (mounted) setState(() => _initError = 'Could not open video: $e');
    }
  }

  Future<void> _setMetadata() async {
    _videoMetadata = await _proVideoEditor.getMetadata(_video!);
  }

  Future<void> _generateThumbnails({bool updateClipThumbnails = true}) async {
    if (!mounted || _video == null) return;
    final imageWidth = MediaQuery.sizeOf(context).width /
        _thumbnailCount *
        MediaQuery.devicePixelRatioOf(context);

    final duration = _videoMetadata.duration;
    final segmentDuration = duration.inMilliseconds / _thumbnailCount;
    final thumbnailList = await _proVideoEditor.getThumbnails(
      pro.ThumbnailConfigs(
        video: _video!,
        outputSize: Size.square(imageWidth),
        boxFit: pro.ThumbnailBoxFit.cover,
        timestamps: List.generate(_thumbnailCount, (i) {
          final midpointMs = (i + 0.5) * segmentDuration;
          return Duration(milliseconds: midpointMs.round());
        }),
        outputFormat: pro.ThumbnailFormat.jpeg,
      ),
    );

    final temporaryThumbnails = thumbnailList.map(MemoryImage.new).toList();
    if (updateClipThumbnails && _configs.clipsEditor.clips.isNotEmpty) {
      _configs.clipsEditor.clips.first =
          _configs.clipsEditor.clips.first.copyWith(thumbnails: temporaryThumbnails);
    }

    await Future.wait(
      temporaryThumbnails.map((item) => precacheImage(item, context)),
    );
    _thumbnails = temporaryThumbnails;
    if (_proVideoController != null) {
      _proVideoController!.thumbnails = _thumbnails;
    }
  }

  Future<void> _initializePlayer(String filePath) async {
    final prevCtrl = _videoController;
    final prevAudio = _audioService;

    final vc = VideoPlayerController.file(io.File(filePath));
    final audioSvc = AudioHelperService(videoController: vc);

    await Future.wait([
      vc.initialize(),
      vc.setLooping(false),
      vc.setVolume(_configs.videoEditor.initialMuted ? 0 : 100),
      audioSvc.initialize(),
    ]);
    if (!mounted) {
      await vc.dispose();
      await audioSvc.dispose();
      return;
    }

    _videoController = vc;
    _audioService = audioSvc;
    await prevCtrl?.dispose();
    await prevAudio?.dispose();

    _proVideoController = ProVideoController(
      videoPlayer: _buildVideoPlayer(),
      initialResolution: _videoMetadata.resolution,
      videoDuration: _videoMetadata.duration,
      fileSize: _videoMetadata.fileSize,
      thumbnails: _thumbnails,
    );

    vc.addListener(_onDurationChange);
    WidgetsBinding.instance.addPostFrameCallback((_) => _generateThumbnails());
    if (mounted) setState(() {});
  }

  void _onDurationChange() {
    final vc = _videoController;
    final proCtrl = _proVideoController;
    if (vc == null || proCtrl == null || !mounted) return;
    final totalVideoDuration = _videoMetadata.duration;
    final rawPos = vc.value.position;
    final curIr = _studioController.ir;

    // Jump seamlessly across excised cut gaps / deleted segments and loop at end.
    if (curIr != null && !_isSeeking && vc.value.isPlaying) {
      final jumpMs = ProClipsSync.nextSourceJumpMs(curIr, rawPos.inMilliseconds);
      if (jumpMs != null) {
        final targetStart = jumpMs >= 0
            ? Duration(milliseconds: jumpMs)
            : Duration(milliseconds: curIr.clips.firstOrNull?.sourceStartMs ?? 0);
        final activeEnd = Duration(
          milliseconds: curIr.clips.firstOrNull?.sourceEndMs ?? totalVideoDuration.inMilliseconds,
        );
        if (jumpMs < 0) {
          unawaited(_seekToPosition(TrimDurationSpan(start: targetStart, end: activeEnd)));
        } else {
          unawaited(vc.seekTo(targetStart));
        }
        return;
      }
    }

    final tlMs = curIr != null
        ? ProClipsSync.timelineMsForSource(curIr, rawPos.inMilliseconds)
        : rawPos.inMilliseconds;
    final tlDuration = Duration(milliseconds: tlMs);

    _reportedPosition = rawPos;
    _reportedAt = _elapsed;
    proCtrl.setPlayTime(tlDuration);
    _playheadNotifier.value = tlDuration;
    _studioController.setPlaytime(tlDuration);

    // Apply per-clip speed & volume fades outside widget build() to avoid build-phase mutations.
    if (curIr != null) {
      final activeClip = ProClipsSync.clipAtSourceMs(curIr, rawPos.inMilliseconds) ?? curIr.clips.firstOrNull;
      final nextSpeed = (activeClip?.speed ?? 1.0).clamp(0.25, 4.0);
      if ((_lastAppliedPlaybackSpeed - nextSpeed).abs() > 0.02) {
        _lastAppliedPlaybackSpeed = nextSpeed;
        unawaited(vc.setPlaybackSpeed(nextSpeed));
      }
      if (!_studioController.recordingVoiceover && (proCtrl.isAudioEnabled)) {
        final gain = timelineAudioGainAt(curIr, tlMs);
        if ((_lastAppliedPreviewVolume - gain).abs() > 0.04) {
          _lastAppliedPreviewVolume = gain;
          unawaited(vc.setVolume(gain));
        }
      }
    }

    if (curIr == null || curIr.clips.length <= 1) {
      if (_durationSpan != null && rawPos >= _durationSpan!.end) {
        _seekToPosition(_durationSpan!);
      } else if (rawPos >= totalVideoDuration) {
        _seekToPosition(TrimDurationSpan(start: Duration.zero, end: totalVideoDuration));
      }
    }
  }

  Future<void> _seekToPosition(TrimDurationSpan span) async {
    _durationSpan = span;
    if (_isSeeking) {
      _tempDurationSpan = span;
      return;
    }
    _isSeeking = true;
    _proVideoController?.pause();
    _proVideoController?.setPlayTime(_durationSpan!.start);
    await _videoController?.pause();
    await _videoController?.seekTo(span.start);
    _isSeeking = false;
    if (_tempDurationSpan != null) {
      final nextSeek = _tempDurationSpan!;
      _tempDurationSpan = null;
      await _seekToPosition(nextSeek);
    }
  }

  /// Renders the final video cleanly through `ProVideoEditor.instance.renderVideoToFile`,
  /// combining user manual edits (`CompleteParameters`) + ALL AI Director `proEngine` tools
  /// (composition PiP, 21 FX, 20 transitions, chromaKey, speedRamp, stabilization, EQ, audioDucking,
  /// censor/glass/visualizer layers) + Trimqa's 52 animated Caption V2 styles.
  Future<void> generateVideo(CompleteParameters parameters) async {
    final stopwatch = Stopwatch()..start();
    unawaited(_videoController?.pause());

    final curIr = _studioController.ir;
    final dur = _videoMetadata.duration;
    final srcPath = _studioController.sourcePath ?? '';
    final motion = ProDirectorBridge.extractMotionConfig(curIr, dur);
    final audioCfg = ProDirectorBridge.extractAudioMaster(curIr);
    final exportMeta = ProDirectorBridge.extractExportSettings(curIr);
    final chromaKey = await ProDirectorBridge.resolveChromaKey(curIr, _video);

    final activeCaptions = [
      for (final c in curIr?.captions ?? const <EditIrCaption>[])
        if (c.text.trim().isNotEmpty) c,
    ];
    final canvasSize = Size(
      _videoMetadata.resolution.width > 0 ? _videoMetadata.resolution.width : 1080,
      _videoMetadata.resolution.height > 0 ? _videoMetadata.resolution.height : 1920,
    );
    final captionLayers = await rasterizeCaptionsForProVideoEditor(
      captions: activeCaptions,
      canvasSize: canvasSize,
    );
    final proLayerFx = await ProDirectorBridge.extractLayerFxLayers(
      curIr,
      canvasSize: canvasSize,
      audioSourcePath: srcPath,
      videoDuration: dur,
    );
    final overlayAndTitleLayers = await ProDirectorBridge.extractVisualOverlaysAndTitles(
      curIr,
      canvasSize: canvasSize,
      sourcePaths: _studioController.sourcePaths,
    );
    final adjustCustomEffects = ProDirectorBridge.extractCustomAdjustEffects(curIr);

    final combinedImageLayers = <pro.ImageLayer>[
      if (parameters.layers.isNotEmpty)
        pro.ImageLayer(image: pro.EditorLayerImage.memory(parameters.image)),
      ...proLayerFx,
      ...overlayAndTitleLayers,
      ...captionLayers,
    ];

    final canStabilize = motion.stabilizationStrength != null &&
        motion.stabilizationStrength! > 0 &&
        motion.speedRamp == null &&
        (motion.playbackSpeed == null || (motion.playbackSpeed! - 1.0).abs() < 0.01) &&
        !motion.reverseVideo &&
        chromaKey == null;
    pro.VideoStabilization? stabilization;
    if (canStabilize && _video != null) {
      try {
        stabilization = await pro.VideoStabilizationAnalyzer.analyzeVideo(
          _video!,
          maxZoom: 1.0 + (motion.stabilizationStrength!.clamp(0.0, 1.0) * 0.25),
        );
      } catch (_) {}
    }

    final transition = ProDirectorBridge.extractPrimaryTransition(curIr);
    final composition = _video != null
        ? ProDirectorBridge.buildComposition(
            ir: curIr,
            primaryVideo: _video!,
            canvasSize: canvasSize,
            sourcePaths: _studioController.sourcePaths,
            playbackSpeed: motion.playbackSpeed,
            speedRamp: motion.speedRamp,
            reverseVideo: motion.reverseVideo,
            frameBlending: motion.frameBlending,
            transition: transition,
            equalizer: audioCfg.equalizer,
            stabilization: stabilization,
            chromaKey: chromaKey,
          )
        : null;

    final audioTracks = srcPath.isNotEmpty
        ? await ProDirectorBridge.buildAudioTracks(
            curIr,
            mainVideoPath: srcPath,
            sourcePaths: _studioController.sourcePaths,
            videoDuration: dur,
          )
        : const <pro.VideoAudioTrack>[];

    final useIosCompFallback = !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS &&
        composition != null &&
        adjustCustomEffects.isNotEmpty;
    final userFilters = parameters.colorFilters.map((el) => pro.ColorFilter(matrix: el)).toList();
    final exportModel = pro.VideoRenderData(
      id: _taskId,
      composition: composition,
      videoSegments: composition == null && _video != null
          ? ProDirectorBridge.buildVideoSegments(
              ir: curIr,
              primaryVideo: _video!,
              sourcePaths: _studioController.sourcePaths,
              overridePlaybackSpeed: motion.playbackSpeed,
              speedRamp: motion.speedRamp,
              reverseVideo: motion.reverseVideo,
              frameBlending: motion.frameBlending,
              transition: transition,
              equalizer: audioCfg.equalizer,
              stabilization: stabilization,
            )
          : null,
      outputFormat: _outputFormat,
      enableAudio: _proVideoController?.isAudioEnabled ?? true,
      imageLayers: combinedImageLayers.isEmpty ? null : combinedImageLayers,
      audioTracks: audioTracks,
      blur: parameters.blur,
      colorFilters: useIosCompFallback
          ? [...userFilters, ...ProDirectorBridge.extractIosColorFilterFallback(curIr)]
          : userFilters,
      effects: ProDirectorBridge.extractEffects(
        curIr,
        beatsMs: _studioController.beatsMs ?? const [],
        totalDuration: dur,
      ),
      customEffects: adjustCustomEffects,
      chromaKey: chromaKey,
      startTime: parameters.startTime,
      endTime: parameters.endTime,
      qualityConfig: exportMeta.qualityPreset != null
          ? pro.VideoQualityConfig.fromPreset(exportMeta.qualityPreset!)
          : null,
      bitrate: exportMeta.bitrateBps,
      maxFrameRate: exportMeta.maxFps,
      constantFrameRate: exportMeta.constantFps,
      toneMapHdrToSdr: exportMeta.toneMapHdr || adjustCustomEffects.isNotEmpty,
      shouldOptimizeForNetworkUse: exportMeta.optimizeForNetwork,
      maxLoudness: audioCfg.maxLoudnessLufs ?? me.ExportSettings.targetLufs,
      transform: ProDirectorBridge.buildExportTransform(
        curIr,
        userTransform: parameters.isTransformed
            ? pro.ExportTransform(
                width: parameters.cropWidth,
                height: parameters.cropHeight,
                rotateTurns: parameters.rotateTurns,
                x: parameters.cropX,
                y: parameters.cropY,
                flipX: parameters.flipX,
                flipY: parameters.flipY,
              )
            : null,
      ),
    );

    final directory = await getTemporaryDirectory();
    final now = DateTime.now().millisecondsSinceEpoch;
    try {
      _outputPath = await _proVideoEditor.renderVideoToFile(
        '${directory.path}/trimqa_pro_$now.mp4',
        exportModel,
      );
    } on pro.RenderCanceledException {
      stopwatch.stop();
      _outputPath = null;
      _videoGenerationTime = Duration.zero;
      return;
    }
    _videoGenerationTime = stopwatch.elapsed;
  }

  Future<void> onCloseEditor(EditorMode editorMode) async {
    if (editorMode != EditorMode.main) {
      if (mounted) Navigator.pop(context);
      return;
    }
    if (_outputPath != null) {
      final exportedPath = _outputPath!;
      _outputPath = null;
      final file = io.File(exportedPath);
      final sizeBytes = await file.exists() ? await file.length() : 0;
      final editedDurationMs = _studioController.ir?.durationMs ?? _videoMetadata.duration.inMilliseconds;
      _studioController.setReadyExport(
        me.RenderResult(
          outputPath: exportedPath,
          durationMs: editedDurationMs,
          expectedDurationMs: editedDurationMs,
          width: _videoMetadata.resolution.width.round(),
          height: _videoMetadata.resolution.height.round(),
          hasAudio: true,
          fileSizeBytes: sizeBytes,
        ),
        warnings: _videoGenerationTime > Duration.zero
            ? ['Rendered in ${(_videoGenerationTime.inMilliseconds / 1000).toStringAsFixed(1)}s (${(sizeBytes / 1048576).toStringAsFixed(1)} MB) via Pro Video Editor']
            : const [],
      );
      if (mounted) {
        await showExportSheet(context, _studioController);
      }
    } else if (mounted) {
      Navigator.pop(context);
    }
  }

  int _calculateEmojiColumns(BoxConstraints constraints) =>
      max(1, ((_useMaterialDesign ? 6 : 10) / 400 * constraints.maxWidth - 1)).floor();

  Future<VideoClip?> _addClip() async {
    final res = await FilePicker.pickFiles(type: FileType.video);
    final file = res.firstOrNull;
    if (!mounted || file == null) return null;

    final path = file.path;
    if (path == null) return null;

    final title = file.name.split('.').first;
    LoadingDialog.instance.show(context, configs: _configs);
    final meta = await _proVideoEditor.getMetadata(pro.EditorVideo.file(path));
    LoadingDialog.instance.hide();

    return VideoClip(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: title,
      clip: EditorVideoClip.file(path),
      duration: meta.duration,
    );
  }

  Future<void> _mergeClips(
    List<VideoClip> clips,
    void Function(double) onProgress,
  ) async {
    LoadingDialog.instance.show(context, configs: _configs);
    final directory = await getApplicationCacheDirectory();
    final updatedFile = io.File('${directory.path}/merged_${DateTime.now().millisecondsSinceEpoch}.mp4');

    _updateClipsNotifier.value = true;
    await _proVideoEditor.renderVideoToFile(
      updatedFile.path,
      pro.VideoRenderData(
        id: _taskId,
        videoSegments: clips.map((el) {
          final clip = el.clip;
          return pro.VideoSegment(
            video: pro.EditorVideo.autoSource(
              networkUrl: clip.networkUrl,
              assetPath: clip.assetPath,
              byteArray: clip.bytes,
              file: clip.file,
            ),
            startTime: el.trimSpan?.start,
            endTime: el.trimSpan?.end,
          );
        }).toList(),
      ),
    );
    if (!mounted) {
      LoadingDialog.instance.hide();
      return;
    }

    final prevIr = _studioController.ir;
    _video = pro.EditorVideo.file(updatedFile.path);
    await _setMetadata();
    await _generateThumbnails(updateClipThumbnails: false);
    await _initializePlayer(updatedFile.path);
    final mergedDurMs = _videoMetadata.duration.inMilliseconds;
    final preservedIr = prevIr?.copyWith(
      durationMs: mergedDurMs,
      sources: [
        EditIrSource(
          assetId: 'primary',
          durationMs: mergedDurMs,
          width: _videoMetadata.resolution.width.round(),
          height: _videoMetadata.resolution.height.round(),
        ),
      ],
      clips: [
        EditIrClip(
          id: 'c_merged',
          assetId: 'primary',
          sourceStartMs: 0,
          sourceEndMs: mergedDurMs,
          timelineStartMs: 0,
          timelineEndMs: mergedDurMs,
          filter: prevIr.clips.firstOrNull?.filter,
          opacity: prevIr.clips.firstOrNull?.opacity ?? 1.0,
          flipH: prevIr.clips.firstOrNull?.flipH ?? false,
        ),
      ],
    );
    await _studioController.load(
      updatedFile.path,
      initialIr: preservedIr,
      autoTranscribe: false,
    );

    final editor = _editorKey.currentState!;
    _proVideoController = ProVideoController(
      videoPlayer: _buildVideoPlayer(),
      initialResolution: _videoMetadata.resolution,
      videoDuration: _videoMetadata.duration,
      fileSize: _videoMetadata.fileSize,
      thumbnails: _thumbnails,
    )..initialize(
        configsFunction: () => _configs.videoEditor,
        callbacksAudioFunction: () =>
            editor.audioEditorCallbacks ?? const AudioEditorCallbacks(),
        callbacksFunction: () =>
            editor.callbacks.videoEditorCallbacks ?? VideoEditorCallbacks(),
      );

    LoadingDialog.instance.hide();
    if (!mounted) return;
    editor.initializeVideoEditor();
    _updateClipsNotifier.value = false;
    setState(() {});
  }

  /// Minimal translucent obsidian Draft pill leaving the full Grounded UI unobstructed.
  Widget _buildFloatingStudioOverlay() {
    Widget pill({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      Color? accent,
    }) {
      return Material(
        color: Colors.black.withValues(alpha: 0.65),
        shape: StadiumBorder(
          side: BorderSide(color: (accent ?? Colors.white).withValues(alpha: 0.25)),
        ),
        child: InkWell(
          key: key,
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: accent ?? Colors.white),
                const SizedBox(width: 5),
                Text(label, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      );
    }

    return Positioned(
      top: 8,
      right: 10,
      child: SafeArea(
        bottom: false,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            pill(
              key: const Key('studio.saveDraft'),
              icon: Icons.bookmark_border_rounded,
              label: 'Save Draft',
              onTap: () async {
                await _studioController.saveDraft();
                if (mounted) showSuccess(context, 'Draft saved');
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openAiDirector() async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF121214),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => DirectorPanel(controller: _studioController),
    );
  }

  Future<void> _openCaptionTemplatesModal() async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF121214),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.80,
        minChildSize: 0.5,
        maxChildSize: 0.94,
        builder: (_, _) => CaptionTemplatesPanel(
          controller: _studioController,
          onEdit: (op, {done}) => _studioController.apply(op, done: done),
          onRegenerate: () {
            Navigator.of(context).pop();
            _openCaptionsFlow(forceSetup: true);
          },
        ),
      ),
    );
  }

  Future<void> _openCaptionsFlow({bool forceSetup = false}) async {
    final ir = _studioController.ir;
    final hasCaptions = ir?.captions.any((c) => c.kind == 'caption') ?? false;
    if (forceSetup || !hasCaptions) {
      final prefs = _studioController.transcriptionPrefs;
      final setup = await showCaptionSetupSheet(
        context,
        initialLanguage: _studioController.spokenLanguage ?? 'hi',
        initialTemplateId: _studioController.selectedCaptionTemplateId,
        initialPunctuation: prefs.punctuation,
        initialTitleCase: prefs.titleCase,
        initialShowCurseWords: prefs.showCurseWords,
        onOpenTemplates: (curId) async {
          _studioController.setSelectedCaptionTemplate(curId);
          await _openCaptionTemplatesModal();
          return _studioController.selectedCaptionTemplateId ?? curId;
        },
      );
      if (setup == null || !mounted) return;
      _studioController.setSelectedCaptionTemplate(setup.templateId);
      _studioController.setTranscriptionPreferences(setup.formattingPrefs);

      if (setup.importedCaptions != null && setup.importedCaptions!.isNotEmpty) {
        _studioController.apply(
          (cur) => cur.copyWith(
            captions: [
              ...cur.captions.where((c) => c.kind != 'caption'),
              ...setup.importedCaptions!,
            ],
          ),
          done: 'Imported captions from SRT',
        );
      } else {
        await _studioController.transcribe(
          language: setup.languageCode,
          scriptMode: setup.scriptMode,
          enhanceAudio: setup.enhanceAudio,
          punctuation: setup.punctuation,
          titleCase: setup.titleCase,
          showCurseWords: setup.showCurseWords,
        );
        if (!mounted) return;
        if (_studioController.words.isNotEmpty) {
          _studioController.generateCaptionsFromTranscript(
            templateId: setup.templateId,
            prefs: setup.formattingPrefs,
            autoEmojis: setup.autoEmojis,
          );
        } else if (_studioController.transcriptError != null) {
          showError(context, 'Transcription failed: ${_studioController.transcriptError}');
          return;
        }
      }
      if (!mounted) return;
    }

    await _openCaptionTemplatesModal();
  }

  @override
  Widget build(BuildContext context) {
    if (_needsVideoPick) {
      return Scaffold(
        backgroundColor: const Color(0xFF09090B),
        appBar: AppBar(
          backgroundColor: const Color(0xFF09090B),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          title: const Text('Pro Video Editor'),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.video_library_rounded, size: 56, color: Colors.white70),
                const SizedBox(height: 14),
                const Text(
                  'Choose a video to edit',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _pickFromGalleryAndStart,
                  icon: const Icon(Icons.add_circle_outline_rounded),
                  label: const Text('Open Gallery'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_initError != null) {
      return Scaffold(
        backgroundColor: const Color(0xFF09090B),
        appBar: AppBar(title: const Text('Pro Video Editor')),
        body: ErrorView(
          error: _initError!,
          onRetry: () {
            setState(() => _initError = null);
            _bootstrapSession();
          },
        ),
      );
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: _proVideoController == null
          ? VideoInitializingWidget(statusLabel: _loadingLabel)
          : _buildEditor(),
    );
  }

  Widget _buildEditor() {
    return LayoutBuilder(
      builder: (context, constraints) {
        return ProImageEditor.video(
          _proVideoController!,
          key: _editorKey,
          callbacks: ProImageEditorCallbacks(
            onCompleteWithParameters: generateVideo,
            onCloseEditor: onCloseEditor,
            videoEditorCallbacks: VideoEditorCallbacks(
              onPause: () {
                if (_ticker.isActive) _ticker.stop();
                _videoController?.pause();
              },
              onPlay: () {
                if (!_ticker.isActive) _ticker.start();
                _videoController?.play();
              },
              onMuteToggle: (isMuted) {
                if (isMuted) {
                  _audioService?.setVolume(0);
                  _videoController?.setVolume(0);
                } else {
                  _audioService?.balanceAudio();
                }
              },
              onTrimSpanUpdate: (durationSpan) {
                if (_videoController?.value.isPlaying ?? false) {
                  _proVideoController?.pause();
                }
              },
              onTrimSpanEnd: _seekToPosition,
            ),
            audioEditorCallbacks: AudioEditorCallbacks(
              onBalanceChange: (v) async => await _audioService?.balanceAudio(v),
              onStartTimeChange: (startTime) async {
                await Future.wait([
                  if (_audioService != null) _audioService!.seek(startTime),
                  if (_videoController != null) _videoController!.seekTo(Duration.zero),
                ]);
              },
              onPlay: (track) async => await _audioService?.play(track),
              onStop: (audio) async => await _audioService?.pause(),
            ),
            clipsEditorCallbacks: ClipsEditorCallbacks(
              onBuildPlayer: (controller, videoClip) {
                return ClipsPreviewer(
                  videoConfigs: _configs.videoEditor,
                  proController: controller,
                  videoClip: videoClip,
                );
              },
              onMergeClips: _mergeClips,
              onReadKeyFrame: (source) async {
                if (_cachedKeyFrames.containsKey(source.id)) {
                  return _cachedKeyFrames[source.id]!;
                }
                final result = await _proVideoEditor.getKeyFrames(
                  pro.KeyFramesConfigs(
                    video: pro.EditorVideo.autoSource(
                      assetPath: source.clip.assetPath,
                      byteArray: source.clip.bytes,
                      file: source.clip.file,
                      networkUrl: source.clip.networkUrl,
                    ),
                    outputSize: const Size.square(200),
                    boxFit: pro.ThumbnailBoxFit.cover,
                    maxOutputFrames: 1,
                    outputFormat: pro.ThumbnailFormat.jpeg,
                  ),
                );
                _cachedKeyFrames[source.id] = result.first;
                return result.first;
              },
              onReadKeyFrames: (source) async {
                if (_cachedKeyFrameList.containsKey(source.id)) {
                  return _cachedKeyFrameList[source.id]!;
                }
                final result = await _proVideoEditor.getKeyFrames(
                  pro.KeyFramesConfigs(
                    video: pro.EditorVideo.autoSource(
                      assetPath: source.clip.assetPath,
                      byteArray: source.clip.bytes,
                      file: source.clip.file,
                      networkUrl: source.clip.networkUrl,
                    ),
                    outputSize: const Size.square(200),
                    boxFit: pro.ThumbnailBoxFit.cover,
                    maxOutputFrames: _thumbnailCount,
                    outputFormat: pro.ThumbnailFormat.jpeg,
                  ),
                );
                _cachedKeyFrameList[source.id] = result;
                return result;
              },
              onAddClip: _addClip,
            ),
            mainEditorCallbacks: MainEditorCallbacks(
              onStateHistoryChange: (stateManager, editor) {
                if (!_navigatingHistory && stateManager.historyPointer > _canvasHistoryPos) {
                  _undoOrder.add(_EditHistorySource.canvas);
                  _redoOrder.clear();
                }
                _canvasHistoryPos = stateManager.historyPointer;
                _mainEditorBarKey.currentState?.setState(() {});
              },
              onStartCloseSubEditor: (value) {
                _mainEditorBarKey.currentState?.setState(() {});
              },
            ),
            stickerEditorCallbacks: StickerEditorCallbacks(
              onSearchChanged: (value) {
                debugPrint('Sticker search: $value');
              },
            ),
          ),
          configs: _configs.copyWith(
            emojiEditor: _configs.emojiEditor.copyWith(
              style: _configs.emojiEditor.style.copyWith(
                emojiViewConfig: EmojiViewConfig(
                  gridPadding: EdgeInsets.zero,
                  horizontalSpacing: 0,
                  verticalSpacing: 0,
                  recentsLimit: 40,
                  backgroundColor: Colors.transparent,
                  buttonMode: !_useMaterialDesign
                      ? ButtonMode.CUPERTINO
                      : ButtonMode.MATERIAL,
                  loadingIndicator: const Center(child: CircularProgressIndicator()),
                  columns: _calculateEmojiColumns(constraints),
                  emojiSizeMax: !_useMaterialDesign ? 32 : 64,
                  replaceEmojiOnLimitExceed: false,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildVideoPlayer() {
    final vc = _videoController;
    if (vc == null) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }
    final curIr = _studioController.ir;
    final activeEffects = ProDirectorBridge.extractEffects(
      curIr,
      beatsMs: _studioController.beatsMs ?? const [],
      totalDuration: _videoMetadata.duration,
    );
    final activeCaptions = [
      for (final c in curIr?.captions ?? const <EditIrCaption>[])
        if (c.kind == 'caption' && c.text.trim().isNotEmpty) c,
    ];
    final activeTitles = [
      for (final c in curIr?.captions ?? const <EditIrCaption>[])
        if (c.kind == 'title' && c.text.trim().isNotEmpty) c,
    ];
    final overlays = curIr?.overlays ?? const <EditIrOverlay>[];
    final canvasW = curIr?.canvas.width ?? 1080;

    return ValueListenableBuilder<bool>(
      valueListenable: _updateClipsNotifier,
      builder: (_, isLoading, _) {
        if (isLoading) {
          return const Center(child: CircularProgressIndicator.adaptive());
        }
        return Center(
          child: AspectRatio(
            aspectRatio: vc.value.size.aspectRatio > 0 ? vc.value.size.aspectRatio : (9 / 16),
            child: ValueListenableBuilder<Duration>(
              valueListenable: _playheadNotifier,
              builder: (_, pos, _) {
                final tMs = pos.inMilliseconds;
                final activeClip = curIr?.clips
                        .where((c) => tMs >= c.timelineStartMs && tMs <= c.timelineEndMs)
                        .firstOrNull ??
                    curIr?.clips.firstOrNull;
                final clipFilter = activeClip?.filter;
                final hasFilter = clipFilter != null && !clipFilter.isNeutral;
                final opacity = activeClip?.opacity ?? 1.0;
                final flipH = activeClip?.flipH ?? false;

                Widget videoLayer = VideoPlayer(vc);
                if (flipH) {
                  videoLayer = Transform.scale(scaleX: -1, scaleY: 1, child: videoLayer);
                }
                if (hasFilter) {
                  videoLayer = ColorFiltered(
                    colorFilter: ColorFilter.matrix(gradeMatrix(clipFilter)),
                    child: videoLayer,
                  );
                }
                if (opacity < 0.999) {
                  videoLayer = Opacity(opacity: opacity.clamp(0.0, 1.0), child: videoLayer);
                }

                final visibleCaptions = [
                  for (final cap in activeCaptions)
                    if (tMs >= cap.startMs && tMs <= cap.endMs) cap,
                ];
                final visibleTitles = [
                  for (final t in activeTitles)
                    if (tMs >= t.startMs && tMs <= t.endMs) t,
                ];
                final visibleOverlays = [
                  for (final o in overlays)
                    if (tMs >= o.timelineStartMs && tMs <= o.timelineEndMs) o,
                ];

                return pro.VideoEffectPreview(
                  effects: activeEffects,
                  position: _playheadNotifier,
                  videoDuration: _videoMetadata.duration,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      videoLayer,
                      if (hasFilter && clipFilter.vignette > 0.01)
                        IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                radius: 0.95,
                                colors: [
                                  Colors.transparent,
                                  Colors.transparent,
                                  Colors.black.withValues(alpha: (clipFilter.vignette * 0.85).clamp(0.0, 1.0)),
                                ],
                                stops: const [0.0, 0.55, 1.0],
                              ),
                            ),
                          ),
                        ),
                      for (final ov in visibleOverlays)
                        _buildOverlayPreviewBox(ov),
                      for (final title in visibleTitles)
                        _buildTitlePreviewLayer(title, tMs, canvasW),
                      for (final cap in visibleCaptions)
                        Positioned.fill(
                          child: captionPreviewLayer(
                            caption: cap,
                            t: tMs,
                            canvasWidth: canvasW,
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildOverlayPreviewBox(EditIrOverlay ov) {
    final localPath = ov.source['path']?.toString() ??
        (ov.source['assetId'] != null ? _studioController.sourcePaths[ov.source['assetId']] : null);
    final layout = ov.source['layout']?.toString() ?? (ov.isLayer ? 'pip' : 'fullscreen');
    final isFull = layout == 'fullscreen' || !ov.isLayer;
    final shape = ov.mask?.shape;
    final isCircle = shape == 'circle';
    final radius = isCircle ? 999.0 : (shape == 'rounded' ? 14.0 : 0.0);
    final hasLocalFile = localPath != null && io.File(localPath).existsSync();
    if (ov.mediaType == 'video' &&
        hasLocalFile &&
        !_overlayThumbCache.containsKey(ov.id) &&
        !_overlayThumbPending.contains(ov.id)) {
      _overlayThumbPending.add(ov.id);
      unawaited(
        _proVideoEditor
            .getThumbnails(
              pro.ThumbnailConfigs(
                video: pro.EditorVideo.file(localPath),
                outputSize: const Size(320, 320),
                boxFit: pro.ThumbnailBoxFit.cover,
                timestamps: const [Duration.zero],
                outputFormat: pro.ThumbnailFormat.jpeg,
              ),
            )
            .then((thumbs) {
              if (!mounted) return;
              if (thumbs.isNotEmpty) {
                setState(() => _overlayThumbCache[ov.id] = thumbs.first);
              }
            })
            .catchError((_) {}),
      );
    }
    final vidThumb = _overlayThumbCache[ov.id];
    Widget content = (ov.mediaType == 'image' && hasLocalFile)
        ? Image.file(io.File(localPath), fit: BoxFit.cover)
        : (vidThumb != null
            ? Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(vidThumb, fit: BoxFit.cover),
                  Positioned(
                    bottom: 4,
                    right: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Icon(Icons.videocam_rounded, color: Colors.white, size: 11),
                    ),
                  ),
                ],
              )
            : Container(
                color: const Color(0xFF18181B),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(ov.mediaType == 'video' ? Icons.videocam_rounded : Icons.image_rounded, color: AppTheme.primary, size: 18),
                    const SizedBox(width: 4),
                    Text(layout.toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                  ],
                ),
              ));
    content = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Opacity(opacity: ov.opacity.clamp(0.05, 1.0), child: content),
    );
    if (isFull) return Positioned.fill(child: content);
    return LayoutBuilder(
      builder: (_, box) {
        final scale = (ov.layer?.scale ?? 0.36).clamp(0.18, 0.85);
        final posX = ov.layer?.x ?? 0.65;
        final posY = ov.layer?.y ?? 0.14;
        final w = box.maxWidth * scale;
        final h = box.maxHeight * scale;
        return Stack(
          children: [
            Positioned(
              left: (box.maxWidth * posX - w / 2).clamp(0.0, max(0.0, box.maxWidth - w)),
              top: (box.maxHeight * posY - h / 2).clamp(0.0, max(0.0, box.maxHeight - h)),
              width: w,
              height: h,
              child: GestureDetector(
                onTap: () => showProOverlaySheet(context, _studioController),
                child: content,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTitlePreviewLayer(EditIrCaption title, int tMs, int canvasW) {
    final s = title.style;
    final mot = ProDirectorBridge.titleMotionAt(title, tMs);
    var txt = s['uppercase'] == true ? title.text.toUpperCase() : title.text;
    if (mot.reveal < 0.999 && txt.isNotEmpty) {
      final keep = (txt.length * mot.reveal).ceil().clamp(0, txt.length);
      txt = txt.substring(0, keep);
    }
    final bgHex = (s['background'] as Map?)?['color']?.toString();
    final textHex = s['textColor']?.toString() ?? '#FFFFFF';
    final posY = ((s['positionY'] as num?)?.toDouble() ?? 0.25).clamp(0.08, 0.92);
    final posX = ((s['positionX'] as num?)?.toDouble() ?? 0.5).clamp(0.08, 0.92);
    final fontSize = (((s['fontSizePx'] as num?)?.toDouble() ?? 64) * 0.28).clamp(13.0, 44.0);
    Color parseC(String? hex, Color fallback) {
      if (hex == null || !hex.startsWith('#')) return fallback;
      final clean = hex.replaceFirst('#', '').trim();
      if (clean.length == 6) return Color(int.parse('FF$clean', radix: 16));
      if (clean.length == 8) return Color(int.parse('${clean.substring(6, 8)}${clean.substring(0, 6)}', radix: 16));
      return fallback;
    }

    final strokeW = (((s['strokeWidthPx'] as num?)?.toDouble() ?? 0.0) * 0.28).clamp(0.0, 5.0);
    final strokeColor = parseC(s['strokeColor']?.toString(), Colors.black);
    final baseStyle = TextStyle(
      fontFamily: s['fontFamily']?.toString(),
      color: parseC(textHex, Colors.white),
      fontSize: fontSize,
      fontWeight: FontWeight.w800,
      shadows: s['shadow'] == false
          ? null
          : const [Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(0, 1))],
    );
    return Positioned.fill(
      child: Align(
        alignment: Alignment(posX * 2 - 1, posY * 2 - 1),
        child: GestureDetector(
          onTap: () => showProTextStudioSheet(context, _studioController, existingTitle: title),
          child: Opacity(
            opacity: mot.opacity.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(mot.dx * 160, mot.dy * 160),
              child: Transform.scale(
                scale: mot.scale.clamp(0.2, 2.5),
                child: Container(
                  padding: bgHex != null ? const EdgeInsets.symmetric(horizontal: 10, vertical: 5) : EdgeInsets.zero,
                  decoration: bgHex != null
                      ? BoxDecoration(color: parseC(bgHex, Colors.black87), borderRadius: BorderRadius.circular(8))
                      : null,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (strokeW > 0)
                        Text(
                          txt,
                          textAlign: TextAlign.center,
                          style: baseStyle.copyWith(
                            color: null,
                            foreground: Paint()
                              ..style = PaintingStyle.stroke
                              ..strokeWidth = strokeW
                              ..color = strokeColor,
                          ),
                        ),
                      Text(txt, textAlign: TextAlign.center, style: baseStyle),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
