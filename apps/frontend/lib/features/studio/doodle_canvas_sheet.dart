import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/theme/app_theme.dart';
import 'studio_controller.dart';
import 'studio_tools.dart';
import 'timeline_ops.dart';
import 'video_thumbnails.dart';

enum DoodleBrush {
  round('Round', Icons.brush_rounded),
  marker('Marker', Icons.edit_rounded),
  highlighter('Highlighter', Icons.border_color_rounded),
  glow('Glow', Icons.auto_awesome_rounded);

  const DoodleBrush(this.label, this.icon);
  final String label;
  final IconData icon;
}

class DoodleStroke {
  DoodleStroke({
    required this.brush,
    required this.color,
    required this.widthPx,
    required this.points,
  });

  final DoodleBrush brush;
  final Color color;
  final double widthPx;
  final List<Offset> points; // normalized 0..1 coordinates within canvas aspect
}

/// Renders freehand [strokes] onto a transparent PNG sized cleanly to [canvasW]x[canvasH]
/// (capped to max edge 1080px for crisp quality & fast memory-safe export).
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
      final path = Path()
        ..moveTo(s.points.first.dx * size.width, s.points.first.dy * size.height);
      if (s.points.length == 1) {
        path.lineTo(s.points.first.dx * size.width + 0.5, s.points.first.dy * size.height + 0.5);
      } else {
        for (var i = 1; i < s.points.length - 1; i++) {
          final p0 = s.points[i];
          final p1 = s.points[i + 1];
          path.quadraticBezierTo(
            p0.dx * size.width,
            p0.dy * size.height,
            ((p0.dx + p1.dx) / 2) * size.width,
            ((p0.dy + p1.dy) / 2) * size.height,
          );
        }
        final last = s.points.last;
        path.lineTo(last.dx * size.width, last.dy * size.height);
      }

      final baseWidth = (s.widthPx * previewScale).clamp(1.0, 96.0);
      switch (s.brush) {
        case DoodleBrush.round:
          canvas.drawPath(
            path,
            Paint()
              ..color = s.color
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = baseWidth,
          );
        case DoodleBrush.marker:
          canvas.drawPath(
            path,
            Paint()
              ..color = s.color.withValues(alpha: 0.90)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.square
              ..strokeJoin = StrokeJoin.bevel
              ..strokeWidth = baseWidth * 1.15,
          );
        case DoodleBrush.highlighter:
          canvas.drawPath(
            path,
            Paint()
              ..color = s.color.withValues(alpha: 0.42)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.butt
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = baseWidth * 1.85,
          );
        case DoodleBrush.glow:
          canvas.drawPath(
            path,
            Paint()
              ..color = s.color.withValues(alpha: 0.72)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = baseWidth * 2.1
              ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, baseWidth * 0.8),
          );
          canvas.drawPath(
            path,
            Paint()
              ..color = Colors.white.withValues(alpha: 0.95)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = (baseWidth * 0.55).clamp(1.5, 24.0),
          );
      }
    }
  }

  @override
  bool shouldRepaint(covariant DoodlePainter oldDelegate) => true;
}

/// Interactive freehand drawing sheet that exports a real transparent PNG overlay onto the timeline.
Future<void> showDoodleCanvasSheet(
  BuildContext context,
  StudioController c, {
  required EditFn onEdit,
}) {
  if (c.ir == null) return Future.value();
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (_) => _DoodleCanvasSheet(c: c, onEdit: onEdit),
  );
}

class _DoodleCanvasSheet extends StatefulWidget {
  const _DoodleCanvasSheet({required this.c, required this.onEdit});
  final StudioController c;
  final EditFn onEdit;

  @override
  State<_DoodleCanvasSheet> createState() => _DoodleCanvasSheetState();
}

class _DoodleCanvasSheetState extends State<_DoodleCanvasSheet> {
  static const _swatches = <Color>[
    Color(0xFFFFFFFF),
    Color(0xFF000000),
    Color(0xFFFACC15),
    Color(0xFFF97316),
    Color(0xFFEF4444),
    Color(0xFF22D3EE),
    Color(0xFF22C55E),
    Color(0xFFA855F7),
  ];

  final List<DoodleStroke> _strokes = [];
  DoodleBrush _brush = DoodleBrush.round;
  Color _color = const Color(0xFFFACC15);
  double _widthPx = 10;
  int _durationSec = 3;
  int _tab = 0; // 0 = Brushes, 1 = Colour, 2 = Size
  bool _saving = false;
  String? _framePath;

  @override
  void initState() {
    super.initState();
    _loadFrame();
  }

  Future<void> _loadFrame() async {
    final c = widget.c;
    final ir = c.ir;
    if (ir == null || ir.clips.isEmpty) return;
    final idx = TimelineOps.clipIndexAt(ir, c.playheadMs);
    final clip = ir.clips[idx];
    final path = c.pathForAsset(clip.assetId) ?? c.sourcePath;
    if (path != null && VideoThumbnails.isLocalVideo(path)) {
      final atMs = (clip.sourceStartMs + ((c.playheadMs - clip.timelineStartMs) * clip.speed).round())
          .clamp(0, ir.durationMs);
      final frame = await VideoThumbnails.frameFor(path, atMs: atMs);
      if (mounted && frame != null) setState(() => _framePath = frame);
    } else if (path != null && !c.isStillAsset(clip.assetId)) {
      final frame = await VideoThumbnails.frameFor(path);
      if (mounted && frame != null) setState(() => _framePath = frame);
    } else if (path != null && mounted) {
      setState(() => _framePath = path);
    }
  }

  void _startStroke(DragStartDetails d, BoxConstraints box) {
    final norm = Offset(
      (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
      (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0),
    );
    setState(() {
      _strokes.add(DoodleStroke(brush: _brush, color: _color, widthPx: _widthPx, points: [norm]));
    });
  }

  void _extendStroke(DragUpdateDetails d, BoxConstraints box) {
    if (_strokes.isEmpty) return;
    final norm = Offset(
      (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
      (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0),
    );
    setState(() => _strokes.last.points.add(norm));
  }

  Future<void> _save() async {
    if (_strokes.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _saving = true);
    try {
      final ir = widget.c.ir!;
      final bytes = await renderDoodlePngBytes(
        strokes: _strokes,
        canvasW: ir.canvas.width,
        canvasH: ir.canvas.height,
      );
      final dir = await getTemporaryDirectory();
      final outPath = '${dir.path}/doodle_${DateTime.now().millisecondsSinceEpoch}.png';
      await File(outPath).writeAsBytes(bytes);
      final startMs = widget.c.playheadMs;
      final durMs = _durationSec * 1000;
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onEdit(
        (cur) => TimelineOps.addDoodleOverlay(
          cur,
          outPath,
          startMs: startMs,
          durationMs: durMs,
        ),
        done: 'Doodle added to timeline',
      );
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save doodle: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ir = widget.c.ir!;
    final aspect = ir.canvas.width / ir.canvas.height;
    final cs = Theme.of(context).colorScheme;
    final h = MediaQuery.of(context).size.height;

    return Container(
      height: h * 0.92,
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            // Header: X | Doodles | Undo | Clear | Checkmark
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  ),
                  const Text('Doodles', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  IconButton(
                    key: const Key('doodle.undo'),
                    tooltip: 'Undo stroke',
                    onPressed: _strokes.isEmpty || _saving ? null : () => setState(() => _strokes.removeLast()),
                    icon: const Icon(Icons.undo_rounded, size: 20),
                  ),
                  IconButton(
                    key: const Key('doodle.clear'),
                    tooltip: 'Clear all',
                    onPressed: _strokes.isEmpty || _saving ? null : () => setState(() => _strokes.clear()),
                    icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  ),
                  IconButton.filled(
                    key: const Key('doodle.apply'),
                    tooltip: 'Add doodle overlay',
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.check_rounded, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            // Live interactive canvas over real frame thumbnail
            Expanded(
              child: Container(
                color: Colors.black,
                alignment: Alignment.center,
                padding: const EdgeInsets.all(12),
                child: AspectRatio(
                  aspectRatio: aspect,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: LayoutBuilder(
                      builder: (ctx, box) => GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (d) => _startStroke(d, box),
                        onPanUpdate: (d) => _extendStroke(d, box),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (_framePath != null)
                              Image.file(
                                File(_framePath!),
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => Container(color: const Color(0xFF141418)),
                              )
                            else
                              Container(color: const Color(0xFF141418)),
                            CustomPaint(
                              painter: DoodlePainter(
                                strokes: _strokes,
                                previewScale: (box.maxWidth / 360.0).clamp(0.4, 2.5),
                              ),
                            ),
                            if (_strokes.isEmpty)
                              IgnorePointer(
                                child: Center(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.55),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: const Text(
                                      'Draw directly on the frame',
                                      style: TextStyle(color: Colors.white70, fontSize: 12),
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
            ),
            // Compact tabbed controls: Brushes | Colour | Settings
            Container(
              color: cs.surfaceContainerLow,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      for (final (i, label, icon) in [
                        (0, 'Brushes', Icons.brush_rounded),
                        (1, 'Colour', Icons.palette_rounded),
                        (2, 'Settings', Icons.tune_rounded),
                      ])
                        InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => setState(() => _tab = i),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(
                                  color: _tab == i ? AppTheme.primary : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(icon, size: 16, color: _tab == i ? AppTheme.primary : cs.onSurfaceVariant),
                                const SizedBox(width: 6),
                                Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: _tab == i ? FontWeight.w700 : FontWeight.w500,
                                    color: _tab == i ? cs.onSurface : cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_tab == 0)
                    Row(
                      children: [
                        for (final b in DoodleBrush.values)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 3),
                              child: OutlinedButton(
                                key: Key('doodle.brush.${b.name}'),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                                  side: BorderSide(
                                    color: _brush == b ? AppTheme.primary : cs.outlineVariant,
                                    width: _brush == b ? 2 : 1,
                                  ),
                                  backgroundColor: _brush == b ? AppTheme.primary.withValues(alpha: 0.14) : null,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                onPressed: () => setState(() => _brush = b),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(b.icon, size: 18, color: _brush == b ? AppTheme.primary : cs.onSurface),
                                    const SizedBox(height: 3),
                                    Text(
                                      b.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 10.5),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    )
                  else if (_tab == 1)
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final sw in _swatches)
                          GestureDetector(
                            onTap: () => setState(() => _color = sw),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: sw,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _color == sw ? AppTheme.primary : Colors.white24,
                                  width: _color == sw ? 3 : 1.5,
                                ),
                              ),
                            ),
                          ),
                      ],
                    )
                  else
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Text('Brush size  ${_widthPx.round()} px', style: const TextStyle(fontSize: 12)),
                            Expanded(
                              child: Slider(
                                value: _widthPx,
                                min: 3,
                                max: 36,
                                divisions: 33,
                                onChanged: (v) => setState(() => _widthPx = v),
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Text('Show on timeline  ${_durationSec}s', style: const TextStyle(fontSize: 12)),
                            Expanded(
                              child: Slider(
                                value: _durationSec.toDouble(),
                                min: 1,
                                max: 10,
                                divisions: 9,
                                onChanged: (v) => setState(() => _durationSec = v.round()),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
