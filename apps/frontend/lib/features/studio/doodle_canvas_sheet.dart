import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/native_engine/edit_ir.dart';
import '../../core/theme/app_theme.dart';
import 'studio_controller.dart';
import 'studio_tools.dart';
import 'timeline_ops.dart';
import 'video_thumbnails.dart';

enum DoodleBrush {
  round('Simple round', 'Classic', Icons.brush_rounded),
  naturalRound('Natural round', 'Classic', Icons.draw_rounded),
  marker('Marker', 'Analogue', Icons.edit_rounded),
  highlighter('Highlighter', 'Analogue', Icons.border_color_rounded),
  outline('Outline', 'Digital', Icons.panorama_fish_eye_rounded),
  dotted('Dotted', 'Digital', Icons.more_horiz_rounded),
  glow('Glow', 'FX', Icons.auto_awesome_rounded),
  neon('Neon', 'FX', Icons.bolt_rounded);

  const DoodleBrush(this.label, this.category, this.icon);
  final String label;
  final String category;
  final IconData icon;
}

enum DoodleMotion {
  none('None', Icons.block_rounded),
  drawIn('Draw in', Icons.gesture_rounded),
  drawOut('Draw out', Icons.undo_rounded),
  stepSeq('Step-seq', Icons.linear_scale_rounded);

  const DoodleMotion(this.label, this.icon);
  final String label;
  final IconData icon;
}

class DoodleStroke {
  DoodleStroke({
    required this.brush,
    required this.color,
    required this.widthPx,
    required this.points,
    this.secondaryColor = Colors.white,
    this.opacity = 1.0,
  });

  final DoodleBrush brush;
  final Color color;
  final Color secondaryColor;
  final double widthPx;
  final double opacity;
  final List<Offset> points; // normalized 0..1 coordinates
}

/// Chaikin corner-cutting smoothing for freehand doodle strokes (`smoothing` 0..1).
List<Offset> smoothStrokePoints(List<Offset> raw, double smoothing) {
  if (raw.length < 3 || smoothing <= 0.05) return raw;
  final passes = smoothing >= 0.65 ? 2 : 1;
  var pts = raw;
  for (var p = 0; p < passes; p++) {
    final next = <Offset>[pts.first];
    for (var i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      final q = Offset(a.dx * 0.75 + b.dx * 0.25, a.dy * 0.75 + b.dy * 0.25);
      final r = Offset(a.dx * 0.25 + b.dx * 0.75, a.dy * 0.25 + b.dy * 0.75);
      next.add(q);
      next.add(r);
    }
    next.add(pts.last);
    pts = next;
  }
  return pts;
}

Path buildSmoothStrokePath(List<Offset> points, Size size) {
  final path = Path()..moveTo(points.first.dx * size.width, points.first.dy * size.height);
  if (points.length == 1) {
    path.lineTo(points.first.dx * size.width + 0.5, points.first.dy * size.height + 0.5);
    return path;
  }
  for (var i = 1; i < points.length - 1; i++) {
    final p0 = points[i];
    final p1 = points[i + 1];
    path.quadraticBezierTo(
      p0.dx * size.width,
      p0.dy * size.height,
      ((p0.dx + p1.dx) / 2) * size.width,
      ((p0.dy + p1.dy) / 2) * size.height,
    );
  }
  final last = points.last;
  path.lineTo(last.dx * size.width, last.dy * size.height);
  return path;
}

/// Converts normalized doodle strokes into an animated SVG `Scene2D` vector scene
/// so `drawIn`, `drawOut`, and `stepSeq` play natively in BOTH Flutter preview AND Android Media3!
Scene2D buildAnimatedDoodleScene({
  required List<DoodleStroke> strokes,
  required int startMs,
  required int endMs,
  required DoodleMotion motion,
}) {
  final dur = (endMs - startMs).clamp(500, 120000);
  final nodes = <Node2D>[];
  String toHex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  for (var i = 0; i < strokes.length; i++) {
    final s = strokes[i];
    if (s.points.isEmpty) continue;
    final buf = StringBuffer();
    buf.write('M ${(s.points.first.dx * 1080).toStringAsFixed(1)} ${(s.points.first.dy * 1920).toStringAsFixed(1)}');
    for (var j = 1; j < s.points.length; j++) {
      buf.write(' L ${(s.points[j].dx * 1080).toStringAsFixed(1)} ${(s.points[j].dy * 1920).toStringAsFixed(1)}');
    }
    final perStrokeDur = motion == DoodleMotion.stepSeq
        ? (dur * 0.7 / strokes.length).round().clamp(150, 2000)
        : (dur * 0.45).round().clamp(250, 2500);
    final stagger = motion == DoodleMotion.stepSeq ? (i * perStrokeDur) : (i * 90);
    final strokeW = switch (s.brush) {
      DoodleBrush.highlighter => s.widthPx * 1.85,
      DoodleBrush.marker => s.widthPx * 1.15,
      DoodleBrush.glow => s.widthPx * 1.35,
      _ => s.widthPx,
    };
    final alpha = s.brush == DoodleBrush.highlighter ? s.opacity * 0.45 : s.opacity;
    final isDrawOut = motion == DoodleMotion.drawOut;
    nodes.add(Node2D(
      id: 'doodle_path_$i',
      type: 'svgPath',
      x: 0.5,
      y: 0.5,
      width: 1.0,
      height: 1.0,
      pathData: buf.toString(),
      viewBoxWidth: 1080,
      viewBoxHeight: 1920,
      stroke: toHex(s.color),
      strokeWidthPx: strokeW,
      opacity: alpha.clamp(0.05, 1.0),
      enter: isDrawOut ? 'linear' : 'easeOutCubic',
      startMs: isDrawOut ? 0 : stagger,
      enterDurationMs: perStrokeDur,
      drawProgress: isDrawOut ? 1.0 : 0.0,
      keyframes: [
        if (isDrawOut) ...[
          Keyframe2D(atMs: 0, progress: 1.0),
          Keyframe2D(atMs: (dur - perStrokeDur).clamp(0, dur), progress: 1.0),
          Keyframe2D(atMs: dur, progress: 0.0),
        ] else ...[
          Keyframe2D(atMs: stagger, progress: 0.0),
          Keyframe2D(atMs: (stagger + perStrokeDur).clamp(stagger + 1, dur), progress: 1.0),
        ],
      ],
    ));
  }
  return Scene2D(
    id: 'doodle_${DateTime.now().microsecondsSinceEpoch}',
    startMs: startMs,
    endMs: endMs,
    nodes: nodes,
  );
}

/// Renders freehand [strokes] onto a transparent PNG sized cleanly to [canvasW]×[canvasH].
Future<Uint8List> renderDoodlePngBytes({
  required List<DoodleStroke> strokes,
  required int canvasW,
  required int canvasH,
}) async {
  final scale = 1080.0 / (canvasW > canvasH ? canvasW : canvasH).clamp(1, 4096);
  final outW = (canvasW * scale).round().clamp(16, 1080);
  final outH = (canvasH * scale).round().clamp(16, 1920);
  final size = Size(outW.toDouble(), outH.toDouble());

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Offset.zero & size);
  DoodlePainter(strokes: strokes, previewScale: scale).paint(canvas, size);
  final pic = recorder.endRecording();
  final img = await pic.toImage(outW, outH);
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  pic.dispose();
  if (bytes == null) throw StateError('Failed to encode doodle PNG.');
  return bytes.buffer.asUint8List();
}

class DoodlePainter extends CustomPainter {
  DoodlePainter({required this.strokes, this.previewScale = 1.0});

  final List<DoodleStroke> strokes;
  final double previewScale;

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      final path = buildSmoothStrokePath(s.points, size);
      final baseWidth = (s.widthPx * previewScale).clamp(1.0, 96.0);
      final alpha = s.opacity.clamp(0.05, 1.0);
      switch (s.brush) {
        case DoodleBrush.round:
          canvas.drawPath(
            path,
            Paint()
              ..color = s.color.withValues(alpha: alpha)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = baseWidth,
          );
        case DoodleBrush.naturalRound:
          canvas.drawPath(
            path,
            Paint()
              ..color = s.color.withValues(alpha: alpha * 0.85)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = baseWidth * 1.15
              ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, baseWidth * 0.14),
          );
        case DoodleBrush.marker:
          canvas.drawPath(
            path,
            Paint()
              ..color = s.color.withValues(alpha: alpha * 0.90)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.square
              ..strokeJoin = StrokeJoin.bevel
              ..strokeWidth = baseWidth * 1.2,
          );
        case DoodleBrush.highlighter:
          canvas.drawPath(
            path,
            Paint()
              ..color = s.color.withValues(alpha: alpha * 0.42)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.butt
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = baseWidth * 1.9,
          );
        case DoodleBrush.outline:
          canvas.drawPath(
            path,
            Paint()
              ..color = s.secondaryColor.withValues(alpha: alpha)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = baseWidth * 1.65,
          );
          canvas.drawPath(
            path,
            Paint()
              ..color = s.color.withValues(alpha: alpha)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = baseWidth * 0.72,
          );
        case DoodleBrush.dotted:
          final dotPaint = Paint()..color = s.color.withValues(alpha: alpha);
          final step = (baseWidth * 1.4).clamp(4.0, 64.0);
          for (final metric in path.computeMetrics()) {
            for (var d = 0.0; d < metric.length; d += step) {
              final tangent = metric.getTangentForOffset(d);
              if (tangent != null) canvas.drawCircle(tangent.position, baseWidth * 0.48, dotPaint);
            }
          }
        case DoodleBrush.glow:
          canvas.drawPath(
            path,
            Paint()
              ..color = s.color.withValues(alpha: alpha * 0.75)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = baseWidth * 2.1
              ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, baseWidth * 0.8),
          );
          canvas.drawPath(
            path,
            Paint()
              ..color = s.secondaryColor.withValues(alpha: alpha * 0.95)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = (baseWidth * 0.52).clamp(1.0, 22.0),
          );
        case DoodleBrush.neon:
          canvas.drawPath(
            path,
            Paint()
              ..color = s.color.withValues(alpha: alpha * 0.45)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = baseWidth * 3.0
              ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, baseWidth * 1.1),
          );
          canvas.drawPath(
            path,
            Paint()
              ..color = s.color.withValues(alpha: alpha)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = baseWidth * 1.35,
          );
          canvas.drawPath(
            path,
            Paint()
              ..color = Colors.white.withValues(alpha: alpha)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = (baseWidth * 0.42).clamp(1.0, 14.0),
          );
      }
    }
  }

  @override
  bool shouldRepaint(covariant DoodlePainter oldDelegate) => true;
}

Future<void> showDoodleCanvasSheet(
  BuildContext context,
  StudioController c, {
  required EditFn onEdit,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xFF0A0B0E),
      builder: (_) => DoodleCanvasSheet(c: c, onEdit: onEdit),
    );

class DoodleCanvasSheet extends StatefulWidget {
  const DoodleCanvasSheet({
    super.key,
    required this.c,
    required this.onEdit,
  });

  final StudioController c;
  final EditFn onEdit;

  @override
  State<DoodleCanvasSheet> createState() => _DoodleCanvasSheetState();
}

class _DoodleCanvasSheetState extends State<DoodleCanvasSheet> {
  static const _swatches = <Color>[
    Color(0xFFFFFFFF),
    Color(0xFFFACC15),
    Color(0xFFEF4444),
    Color(0xFF22C55E),
    Color(0xFF38BDF8),
    Color(0xFFA855F7),
    Color(0xFFF97316),
    Color(0xFFEC4899),
    Color(0xFF000000),
  ];
  static const _brushCategories = ['All', 'Classic', 'Analogue', 'Digital', 'FX'];

  final List<DoodleStroke> _strokes = [];
  DoodleStroke? _activeStroke;
  DoodleBrush _brush = DoodleBrush.round;
  DoodleMotion _motion = DoodleMotion.none;
  String _brushCat = 'All';
  int _tab = 0; // 0=Brushes, 1=Settings, 2=Colour, 3=Motion
  Color _color = const Color(0xFFFACC15);
  Color _secondaryColor = const Color(0xFFFFFFFF);
  bool _editSecondary = false;
  double _widthPx = 12;
  double _opacity = 1.0;
  double _smoothing = 0.4;
  double _durationSec = 3.0;
  final _hexCtl = TextEditingController(text: '#FACC15');
  bool _saving = false;
  String? _bgFramePath;

  @override
  void dispose() {
    _hexCtl.dispose();
    super.dispose();
  }

  void _applyHexColor(String raw) {
    final cleaned = raw.trim().replaceFirst('#', '');
    if (cleaned.length != 6) return;
    final val = int.tryParse('FF$cleaned', radix: 16);
    if (val == null) return;
    setState(() {
      if (_editSecondary) {
        _secondaryColor = Color(val);
      } else {
        _color = Color(val);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _loadBgFrame();
  }

  Future<void> _loadBgFrame() async {
    final ir = widget.c.ir;
    if (ir == null || ir.clips.isEmpty) return;
    final ph = widget.c.playheadMs;
    var clipIdx = 0;
    for (var i = 0; i < ir.clips.length; i++) {
      if (ph >= ir.clips[i].timelineStartMs && ph < ir.clips[i].timelineEndMs) {
        clipIdx = i;
        break;
      }
    }
    final clip = ir.clips[clipIdx.clamp(0, ir.clips.length - 1)];
    final path = widget.c.pathForAsset(clip.assetId) ?? widget.c.sourcePath;
    if (path == null) return;
    if (widget.c.isStillAsset(clip.assetId)) {
      if (mounted) setState(() => _bgFramePath = path);
      return;
    }
    final offsetMs = ((widget.c.playheadMs - clip.timelineStartMs) * clip.speed).round();
    final frame = await VideoThumbnails.frameFor(path, atMs: clip.sourceStartMs + offsetMs);
    if (mounted && frame != null) setState(() => _bgFramePath = frame);
  }

  Future<void> _commit() async {
    if (_strokes.isEmpty || _saving) return;
    final ir = widget.c.ir;
    if (ir == null) return;
    setState(() => _saving = true);
    try {
      final startMs = widget.c.playheadMs.clamp(0, (ir.durationMs - 300).clamp(0, ir.durationMs));
      final endMs = (startMs + (_durationSec * 1000).round()).clamp(startMs + 300, ir.durationMs);

      if (_motion != DoodleMotion.none) {
        final scene = buildAnimatedDoodleScene(
          strokes: _strokes,
          startMs: startMs,
          endMs: endMs,
          motion: _motion,
        );
        if (!mounted) return;
        Navigator.of(context).pop();
        widget.onEdit(
          (cur) => cur.copyWith(scenes2d: [...cur.scenes2d, scene]),
          done: 'Animated doodle (${_motion.label}) added to timeline.',
        );
        return;
      }

      final bytes = await renderDoodlePngBytes(
        strokes: _strokes,
        canvasW: ir.canvas.width,
        canvasH: ir.canvas.height,
      );
      final dir = await getApplicationDocumentsDirectory();
      final outDir = Directory('${dir.path}/studio_doodles');
      if (!outDir.existsSync()) outDir.createSync(recursive: true);
      final file = File('${outDir.path}/doodle_${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(bytes, flush: true);

      final assetId = 'doodle_${DateTime.now().millisecondsSinceEpoch}';
      widget.c.sourcePaths[assetId] = file.path;

      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onEdit(
        (cur) => TimelineOps.addSticker(
          cur,
          {'kind': 'asset', 'assetId': assetId},
          startMs: startMs,
        ).copyWith(
          overlays: [
            for (final o in TimelineOps.addSticker(cur, {'kind': 'asset', 'assetId': assetId}, startMs: startMs).overlays)
              if (o.source['assetId'] == assetId)
                o.copyWith(
                  timelineStartMs: startMs,
                  timelineEndMs: endMs,
                  layer: const EditIrLayer(mode: 'overlay', x: 0.5, y: 0.5, scale: 1.0, rotation: 0.0),
                )
              else
                o,
          ],
        ),
        done: 'Doodle added to timeline.',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save doodle: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ir = widget.c.ir;
    final aspect = ir == null || ir.canvas.height <= 0 ? 9 / 16 : ir.canvas.width / ir.canvas.height;
    final filteredBrushes = _brushCat == 'All'
        ? DoodleBrush.values
        : DoodleBrush.values.where((b) => b.category == _brushCat).toList();

    return Material(
      color: const Color(0xFF0A0B0E),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                    tooltip: 'Cancel',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const Expanded(
                    child: Text(
                      'Doodles',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.undo_rounded, color: Colors.white),
                    tooltip: 'Undo stroke',
                    onPressed: _strokes.isEmpty ? null : () => setState(() => _strokes.removeLast()),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_sweep_rounded, color: Colors.white70),
                    tooltip: 'Clear canvas',
                    onPressed: _strokes.isEmpty ? null : () => setState(() => _strokes.clear()),
                  ),
                  IconButton(
                    key: const Key('doodles.apply'),
                    icon: _saving
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Icon(Icons.check_rounded, color: _strokes.isEmpty ? Colors.white30 : AppTheme.primary, size: 26),
                    tooltip: 'Apply doodle',
                    onPressed: _strokes.isEmpty || _saving ? null : _commit,
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: AspectRatio(
                    aspectRatio: aspect,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (_bgFramePath != null)
                            Image.file(File(_bgFramePath!), fit: BoxFit.cover, errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black))
                          else
                            const ColoredBox(color: Colors.black),
                          ColoredBox(color: Colors.black.withValues(alpha: 0.14)),
                          LayoutBuilder(
                            builder: (ctx, box) {
                              Offset norm(Offset local) => Offset(
                                    (local.dx / box.maxWidth).clamp(0.0, 1.0),
                                    (local.dy / box.maxHeight).clamp(0.0, 1.0),
                                  );
                              return GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onPanStart: (d) {
                                  final s = DoodleStroke(
                                    brush: _brush,
                                    color: _color,
                                    secondaryColor: _secondaryColor,
                                    widthPx: _widthPx,
                                    opacity: _opacity,
                                    points: [norm(d.localPosition)],
                                  );
                                  setState(() {
                                    _activeStroke = s;
                                    _strokes.add(s);
                                  });
                                },
                                onPanUpdate: (d) {
                                  if (_activeStroke == null) return;
                                  setState(() => _activeStroke!.points.add(norm(d.localPosition)));
                                },
                                onPanEnd: (_) {
                                  final active = _activeStroke;
                                  _activeStroke = null;
                                  if (active != null && _smoothing > 0.05 && active.points.length >= 3) {
                                    final smoothed = smoothStrokePoints(active.points, _smoothing);
                                    setState(() {
                                      active.points
                                        ..clear()
                                        ..addAll(smoothed);
                                    });
                                  }
                                },
                                child: CustomPaint(
                                  painter: DoodlePainter(
                                    strokes: _strokes,
                                    previewScale: box.maxWidth / (ir?.canvas.width ?? 1080).clamp(1, 4096),
                                  ),
                                ),
                              );
                            },
                          ),
                          if (_strokes.isEmpty)
                            const IgnorePointer(
                              child: Center(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.all(Radius.circular(20))),
                                  child: Padding(
                                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                                    child: Text('Draw on the preview', style: TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w600)),
                                  ),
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
            Container(
              decoration: const BoxDecoration(
                color: Color(0xFF15171C),
                border: Border(top: BorderSide(color: Color(0xFF2A2D34))),
              ),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      for (final (i, label, icon) in const [
                        (0, 'Brushes', Icons.brush_rounded),
                        (1, 'Settings', Icons.tune_rounded),
                        (2, 'Colour', Icons.palette_rounded),
                        (3, 'Motion', Icons.animation_rounded),
                      ])
                        InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => setState(() => _tab = i),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(icon, size: 18, color: _tab == i ? AppTheme.primary : Colors.white54),
                                const SizedBox(height: 2),
                                Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _tab == i ? Colors.white : Colors.white54)),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_tab == 0) ...[
                    SizedBox(
                      height: 30,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final cat in _brushCategories)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(cat, style: const TextStyle(fontSize: 11)),
                                selected: _brushCat == cat,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => setState(() => _brushCat = cat),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 54,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final b in filteredBrushes)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => setState(() => _brush = b),
                                child: Container(
                                  width: 82,
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: _brush == b ? AppTheme.primary.withValues(alpha: 0.2) : const Color(0xFF20232A),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: _brush == b ? AppTheme.primary : const Color(0xFF2E323B)),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(b.icon, size: 17, color: _brush == b ? AppTheme.primary : Colors.white70),
                                      const SizedBox(height: 2),
                                      Text(b.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: Colors.white)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ] else if (_tab == 1) ...[
                    Row(children: [
                      const SizedBox(width: 56, child: Text('Size', style: TextStyle(color: Colors.white70, fontSize: 12))),
                      Expanded(child: Slider(value: _widthPx, min: 3, max: 48, onChanged: (v) => setState(() => _widthPx = v))),
                      SizedBox(width: 34, child: Text('${_widthPx.round()}', textAlign: TextAlign.end, style: const TextStyle(color: Colors.white, fontSize: 12))),
                    ]),
                    Row(children: [
                      const SizedBox(width: 68, child: Text('Opacity', style: TextStyle(color: Colors.white70, fontSize: 12))),
                      Expanded(child: Slider(value: _opacity, min: 0.15, max: 1.0, onChanged: (v) => setState(() => _opacity = v))),
                      SizedBox(width: 34, child: Text('${(_opacity * 100).round()}%', textAlign: TextAlign.end, style: const TextStyle(color: Colors.white, fontSize: 11))),
                    ]),
                    Row(children: [
                      const SizedBox(width: 68, child: Text('Smooth', style: TextStyle(color: Colors.white70, fontSize: 12))),
                      Expanded(child: Slider(value: _smoothing, min: 0.0, max: 1.0, onChanged: (v) => setState(() => _smoothing = v))),
                      SizedBox(width: 34, child: Text('${(_smoothing * 100).round()}%', textAlign: TextAlign.end, style: const TextStyle(color: Colors.white, fontSize: 11))),
                    ]),
                    Row(children: [
                      const SizedBox(width: 56, child: Text('Hold', style: TextStyle(color: Colors.white70, fontSize: 12))),
                      Expanded(child: Slider(value: _durationSec, min: 0.5, max: 15.0, onChanged: (v) => setState(() => _durationSec = v))),
                      SizedBox(width: 34, child: Text('${_durationSec.toStringAsFixed(1)}s', textAlign: TextAlign.end, style: const TextStyle(color: Colors.white, fontSize: 11))),
                    ]),
                  ] else if (_tab == 2) ...[
                    Row(children: [
                      ChoiceChip(label: const Text('Primary', style: TextStyle(fontSize: 11.5)), selected: !_editSecondary, onSelected: (_) => setState(() => _editSecondary = false)),
                      const SizedBox(width: 8),
                      ChoiceChip(label: const Text('Secondary', style: TextStyle(fontSize: 11.5)), selected: _editSecondary, onSelected: (_) => setState(() => _editSecondary = true)),
                      const Spacer(),
                      SizedBox(
                        width: 96,
                        child: TextField(
                          key: const Key('doodles.hex'),
                          controller: _hexCtl,
                          style: const TextStyle(color: Colors.white, fontSize: 12),
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText: '#FACC15',
                            hintStyle: TextStyle(color: Colors.white38),
                            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            border: OutlineInputBorder(),
                          ),
                          onChanged: _applyHexColor,
                        ),
                      ),
                    ]),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final c in _swatches)
                            GestureDetector(
                              onTap: () => setState(() {
                                if (_editSecondary) {
                                  _secondaryColor = c;
                                } else {
                                  _color = c;
                                }
                              }),
                              child: Container(
                                width: 32,
                                height: 32,
                                margin: const EdgeInsets.only(right: 10),
                                decoration: BoxDecoration(
                                  color: c,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: (_editSecondary ? _secondaryColor : _color) == c ? AppTheme.primary : Colors.white38,
                                    width: (_editSecondary ? _secondaryColor : _color) == c ? 3 : 1.5,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ] else ...[
                    SizedBox(
                      height: 54,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final m in DoodleMotion.values)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => setState(() => _motion = m),
                                child: Container(
                                  width: 86,
                                  decoration: BoxDecoration(
                                    color: _motion == m ? AppTheme.primary.withValues(alpha: 0.2) : const Color(0xFF20232A),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: _motion == m ? AppTheme.primary : const Color(0xFF2E323B)),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(m.icon, size: 17, color: _motion == m ? AppTheme.primary : Colors.white70),
                                      const SizedBox(height: 2),
                                      Text(m.label, style: const TextStyle(fontSize: 10.5, color: Colors.white)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _motion == DoodleMotion.none
                          ? 'Exports as crisp static transparent PNG layer.'
                          : 'Exports as animated Scene2D vector stroke (preview & Media3).',
                      style: const TextStyle(fontSize: 10.5, color: Colors.white54),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
