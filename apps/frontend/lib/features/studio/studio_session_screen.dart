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

import '../../core/native_engine/edit_ir.dart';
import '../../core/native_engine/media_engine_service.dart' as me;
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../projects/project_provider.dart';
import 'caption_setup_sheet.dart';
import 'caption_templates_panel.dart';
import 'caption_v2_painter.dart';
import 'director_panel.dart';
import 'export_sheet.dart';
import 'pro_editor/pro_director_bridge.dart';
import 'pro_editor/pro_editor_audio_service.dart';
import 'pro_editor/pro_editor_clips_previewer.dart';
import 'pro_editor/pro_editor_widgets.dart';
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

class _StudioSessionScreenState extends ConsumerState<StudioSessionScreen>
    with SingleTickerProviderStateMixin {
  final _editorKey = GlobalKey<ProImageEditorState>();
  final _mainEditorBarKey = GlobalKey<GroundedMainBarState>();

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
            return GroundedMainBar(
              key: _mainEditorBarKey,
              editor: editor,
              configs: editor.configs,
              callbacks: editor.callbacks,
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
    )..addListener(_onStudioControllerChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrapSession());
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
    _playheadNotifier.value = pos;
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
    final duration = vc.value.position;
    _reportedPosition = duration;
    _reportedAt = _elapsed;
    proCtrl.setPlayTime(duration);
    _playheadNotifier.value = duration;
    _studioController.setPlaytime(duration);

    if (_durationSpan != null && duration >= _durationSpan!.end) {
      _seekToPosition(_durationSpan!);
    } else if (duration >= totalVideoDuration) {
      _seekToPosition(TrimDurationSpan(start: Duration.zero, end: totalVideoDuration));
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

    final combinedImageLayers = <pro.ImageLayer>[
      if (parameters.layers.isNotEmpty)
        pro.ImageLayer(image: pro.EditorLayerImage.memory(parameters.image)),
      ...proLayerFx,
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

    final exportModel = pro.VideoRenderData(
      id: _taskId,
      composition: composition,
      videoSegments: composition == null
          ? [
              pro.VideoSegment(
                video: _video!,
                equalizer: audioCfg.equalizer,
                playbackSpeed: motion.playbackSpeed,
                speedRamp: motion.speedRamp,
                reverseVideo: motion.reverseVideo,
                frameBlending: motion.frameBlending,
                transition: transition,
                stabilization: stabilization,
              ),
            ]
          : null,
      outputFormat: _outputFormat,
      enableAudio: _proVideoController?.isAudioEnabled ?? true,
      imageLayers: combinedImageLayers.isEmpty ? null : combinedImageLayers,
      audioTracks: audioTracks,
      blur: parameters.blur,
      colorFilters: parameters.colorFilters.map((el) => pro.ColorFilter(matrix: el)).toList(),
      effects: ProDirectorBridge.extractEffects(
        curIr,
        beatsMs: _studioController.beatsMs ?? const [],
        totalDuration: dur,
      ),
      chromaKey: chromaKey,
      startTime: parameters.startTime,
      endTime: parameters.endTime,
      qualityConfig: exportMeta.qualityPreset != null
          ? pro.VideoQualityConfig.fromPreset(exportMeta.qualityPreset!)
          : null,
      bitrate: exportMeta.bitrateBps,
      maxFrameRate: exportMeta.maxFps,
      constantFrameRate: exportMeta.constantFps,
      toneMapHdrToSdr: exportMeta.toneMapHdr,
      shouldOptimizeForNetworkUse: exportMeta.optimizeForNetwork,
      maxLoudness: audioCfg.maxLoudnessLufs ?? me.ExportSettings.targetLufs,
      transform: parameters.isTransformed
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
      _studioController.setReadyExport(
        me.RenderResult(
          outputPath: exportedPath,
          durationMs: _videoMetadata.duration.inMilliseconds,
          expectedDurationMs: _studioController.ir?.durationMs ?? _videoMetadata.duration.inMilliseconds,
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

    _video = pro.EditorVideo.file(updatedFile.path);
    await _setMetadata();
    await _generateThumbnails(updateClipThumbnails: false);
    await _initializePlayer(updatedFile.path);
    await _studioController.load(updatedFile.path, autoTranscribe: false);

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

  /// Minimal translucent obsidian pill overlay leaving the full Grounded UI unobstructed.
  Widget _buildFloatingStudioOverlay() {
    final activeFxCount = ((_studioController.ir?.proEngine?['effects'] as List?) ?? const []).length +
        ((_studioController.ir?.proEngine?['layerFx'] as List?) ?? const []).length;
    final captionCount = (_studioController.ir?.captions ?? const []).where((c) => c.kind == 'caption').length;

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
      left: 8,
      right: 8,
      child: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              pill(
                key: const Key('studio.openDirector'),
                icon: Icons.auto_awesome_rounded,
                label: 'AI Director',
                accent: AppTheme.primary,
                onTap: _openAiDirector,
              ),
              const SizedBox(width: 6),
              pill(
                key: const Key('studio.openCaptions'),
                icon: Icons.closed_caption_rounded,
                label: captionCount > 0 ? 'Captions ($captionCount)' : 'Captions',
                onTap: _openCaptionsFlow,
              ),
              const SizedBox(width: 6),
              pill(
                key: const Key('studio.openProFx'),
                icon: Icons.tune_rounded,
                label: activeFxCount > 0 ? 'Pro Tools ($activeFxCount)' : 'Pro Tools',
                onTap: () => showProVideoEffectsSheet(context, _studioController),
              ),
              const SizedBox(width: 6),
              pill(
                key: const Key('studio.saveDraft'),
                icon: Icons.bookmark_border_rounded,
                label: 'Draft',
                onTap: () async {
                  await _studioController.saveDraft();
                  if (mounted) showSuccess(context, 'Draft saved');
                },
              ),
            ],
          ),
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

  Future<void> _openCaptionsFlow() async {
    final ir = _studioController.ir;
    final hasCaptions = ir?.captions.any((c) => c.kind == 'caption') ?? false;
    if (!hasCaptions && _studioController.words.isEmpty) {
      final setup = await showModalBottomSheet<CaptionSetupResult>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF121214),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (_) => CaptionSetupSheet(
          initialLanguage: _studioController.spokenLanguage ?? 'hi',
        ),
      );
      if (setup == null || !mounted) return;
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
        );
        if (_studioController.words.isNotEmpty) {
          _studioController.attachScript(
            _studioController.words.map((w) => w.text).join(' '),
          );
        }
      }
      if (!mounted) return;
    }

    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF121214),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_,) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.80,
        minChildSize: 0.5,
        maxChildSize: 0.94,
        builder: (_, _) => CaptionTemplatesPanel(
          controller: _studioController,
          onEdit: (op, {done}) => _studioController.apply(op, done: done),
        ),
      ),
    );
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
    final activeEffects = ProDirectorBridge.extractEffects(
      _studioController.ir,
      beatsMs: _studioController.beatsMs ?? const [],
      totalDuration: _videoMetadata.duration,
    );
    final activeCaptions = [
      for (final c in _studioController.ir?.captions ?? const <EditIrCaption>[])
        if (c.text.trim().isNotEmpty) c,
    ];
    final canvasW = _studioController.ir?.canvas.width ?? 1080;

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
                final visibleCaptions = [
                  for (final cap in activeCaptions)
                    if (tMs >= cap.startMs && tMs <= cap.endMs) cap,
                ];
                return pro.VideoEffectPreview(
                  effects: activeEffects,
                  position: _playheadNotifier,
                  videoDuration: _videoMetadata.duration,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      VideoPlayer(vc),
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
}
