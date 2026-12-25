import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/native_engine/edit_ir.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../studio_controller.dart';
import 'pro_clips_sync.dart';

/// Grounded Video & Image Overlay Sheet: add Picture-in-Picture, Full Cutaway,
/// Split Screen, or Green Screen video/image layers synced to preview & export.
Future<void> showProOverlaySheet(BuildContext context, StudioController c) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF121214),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _ProOverlaySheet(controller: c),
  );
}

class _ProOverlaySheet extends StatefulWidget {
  const _ProOverlaySheet({required this.controller});
  final StudioController controller;

  @override
  State<_ProOverlaySheet> createState() => _ProOverlaySheetState();
}

class _ProOverlaySheetState extends State<_ProOverlaySheet> {
  String _layout = 'pip';
  String _shape = 'rounded';
  String _posPreset = 'topRight';
  double _durationSec = 4.0;
  double _scale = 0.36;
  double _opacity = 1.0;
  bool _greenScreen = false;
  bool _busy = false;

  static const _pipPositions = <(String, String, double, double)>[
    ('topRight', 'Top Right', 0.74, 0.18),
    ('topLeft', 'Top Left', 0.26, 0.18),
    ('bottomRight', 'Bottom Right', 0.74, 0.76),
    ('bottomLeft', 'Bottom Left', 0.26, 0.76),
    ('center', 'Center', 0.50, 0.50),
  ];

  Future<void> _pickMedia({required bool isVideo}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final res = await FilePicker.pickFiles(
        type: isVideo ? FileType.video : FileType.image,
      );
      final path = res.firstOrNull?.path;
      if (path == null || !mounted) return;
      final name = res.firstOrNull?.name ?? (isVideo ? 'Overlay Video' : 'Overlay Image');
      final assetId = 'ov_${DateTime.now().millisecondsSinceEpoch}';
      widget.controller.addSourcePath(assetId, path);
      final pos = _pipPositions.where((p) => p.$1 == _posPreset).firstOrNull ?? _pipPositions.first;
      widget.controller.applyEdit(
        (ir) => ProClipsSync.addOverlay(
          ir,
          source: {'kind': 'file', 'path': path, 'assetId': assetId, 'query': name},
          mediaType: isVideo ? 'video' : 'image',
          startMs: widget.controller.playheadMs,
          durationMs: (_durationSec * 1000).round(),
          layout: _layout,
          x: pos.$3,
          y: pos.$4,
          scale: _scale,
          opacity: _opacity,
          shape: _shape,
          greenScreen: _greenScreen ? 'green' : null,
        ),
        done: 'Added ${isVideo ? 'video' : 'image'} overlay',
      );
      if (mounted) {
        Navigator.pop(context);
        showSuccess(context, 'Added "$name" overlay');
      }
    } catch (e) {
      if (mounted) showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final overlays = widget.controller.ir?.overlays ?? const <EditIrOverlay>[];
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.78,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(width: 36, height: 4, decoration: BoxDecoration(color: const Color(0xFF3F3F46), borderRadius: BorderRadius.circular(4))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Icon(Icons.layers_rounded, color: AppTheme.primary, size: 20),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Video & Image Overlay', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Color(0xFFA1A1AA)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFF27272A)),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          key: const Key('proOverlay.pickVideo'),
                          style: FilledButton.styleFrom(backgroundColor: AppTheme.primary, padding: const EdgeInsets.symmetric(vertical: 13)),
                          onPressed: _busy ? null : () => _pickMedia(isVideo: true),
                          icon: const Icon(Icons.video_library_rounded, size: 18),
                          label: const Text('Add Video'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('proOverlay.pickImage'),
                          style: OutlinedButton.styleFrom(foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 13)),
                          onPressed: _busy ? null : () => _pickMedia(isVideo: false),
                          icon: const Icon(Icons.image_rounded, size: 18),
                          label: const Text('Add Image'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Text('Overlay Layout', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (id, lbl) in const [
                        ('pip', 'PiP Floating'),
                        ('fullscreen', 'Full Cutaway'),
                        ('splitTopBottom', 'Split Top/Bottom'),
                        ('splitLeftRight', 'Split Left/Right'),
                      ])
                        ChoiceChip(
                          label: Text(lbl),
                          selected: _layout == id,
                          onSelected: (_) => setState(() => _layout = id),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_layout == 'pip') ...[
                    const Text('PiP Position', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (id, lbl, _, _) in _pipPositions)
                          ChoiceChip(
                            label: Text(lbl),
                            selected: _posPreset == id,
                            onSelected: (_) => setState(() => _posPreset = id),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  const Text('Mask Shape', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final (id, lbl) in const [('rounded', 'Rounded'), ('circle', 'Circle'), ('rect', 'Rectangle')])
                        ChoiceChip(
                          label: Text(lbl),
                          selected: _shape == id,
                          onSelected: (_) => setState(() => _shape = id),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Duration', style: TextStyle(color: Colors.white70)),
                      Text('${_durationSec.toStringAsFixed(1)}s', style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(value: _durationSec, min: 1, max: 30, onChanged: (v) => setState(() => _durationSec = v)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Size (PiP)', style: TextStyle(color: Colors.white70)),
                      Text('${(_scale * 100).round()}%', style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(value: _scale, min: 0.2, max: 0.85, onChanged: (v) => setState(() => _scale = v)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Opacity', style: TextStyle(color: Colors.white70)),
                      Text('${(_opacity * 100).round()}%', style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(value: _opacity, min: 0.1, max: 1.0, onChanged: (v) => setState(() => _opacity = v)),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Remove Green Screen Background', style: TextStyle(color: Colors.white)),
                    value: _greenScreen,
                    onChanged: (v) => setState(() => _greenScreen = v),
                  ),
                  if (overlays.isNotEmpty) ...[
                    const Divider(color: Color(0xFF27272A)),
                    const SizedBox(height: 6),
                    Text('Active Overlays (${overlays.length})', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                    for (final ov in overlays)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(ov.mediaType == 'video' ? Icons.videocam_rounded : Icons.image_rounded, color: AppTheme.primary),
                        title: Text(
                          '${(ov.source['layout']?.toString() ?? (ov.isLayer ? 'PIP' : 'CUTAWAY')).toUpperCase()} (${(ov.timelineStartMs / 1000).toStringAsFixed(1)}s–${(ov.timelineEndMs / 1000).toStringAsFixed(1)}s)',
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                        ),
                        trailing: IconButton(
                          icon: Icon(Icons.delete_outline_rounded, color: AppTheme.error),
                          onPressed: () {
                            widget.controller.applyEdit(
                              (cur) => cur.copyWith(overlays: cur.overlays.where((x) => x.id != ov.id).toList()),
                              done: 'Removed overlay',
                            );
                            setState(() {});
                          },
                        ),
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
