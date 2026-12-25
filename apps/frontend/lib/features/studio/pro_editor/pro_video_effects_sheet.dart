import 'package:flutter/material.dart';
import 'package:pro_video_editor/pro_video_editor.dart';

import '../../../core/widgets/common.dart';
import '../studio_controller.dart';
import 'pro_director_bridge.dart';

/// Complete 4-tab Obsidian Pro Video Editor Studio Toolkit covering every native
/// `hm21/pro_video_editor` capability (GPU Effects, Speed/Stabilization/Split/Loop,
/// Audio EQ/Ducking/Extract/Chroma Key, Censor/Glass/Visualizers/Composition/Transitions/Export).
Future<void> showProVideoEffectsSheet(BuildContext context, StudioController c) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF121214),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => _ProEffectsSheet(controller: c),
  );
}

class _ProEffectsSheet extends StatefulWidget {
  const _ProEffectsSheet({required this.controller});
  final StudioController controller;

  @override
  State<_ProEffectsSheet> createState() => _ProEffectsSheetState();
}

class _ProEffectsSheetState extends State<_ProEffectsSheet> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  double _intensity = 0.7;
  bool _fireOnBeats = false;
  bool _utilityBusy = false;
  String? _utilityStatus;

  StudioController get c => widget.controller;

  static const _effectList = <(String, String, IconData)>[
    ('vignette', 'Vignette', Icons.vignette_rounded),
    ('glow', 'Glow', Icons.flare_rounded),
    ('vhs', 'VHS Tape', Icons.tv_rounded),
    ('filmGrain', 'Film Grain', Icons.grain_rounded),
    ('oldFilm', 'Old Film', Icons.movie_filter_rounded),
    ('glitch', 'Glitch', Icons.broken_image_rounded),
    ('rgbSplit', 'RGB Split', Icons.filter_center_focus_rounded),
    ('blockGlitch', 'Block Glitch', Icons.grid_view_rounded),
    ('shake', 'Camera Shake', Icons.vibration_rounded),
    ('zoomPulse', 'Beat Zoom', Icons.zoom_in_rounded),
    ('crt', 'CRT Scan', Icons.monitor_rounded),
    ('wave', 'Wave Warp', Icons.waves_rounded),
    ('mirror', 'Mirror', Icons.flip_rounded),
    ('kaleidoscope', 'Kaleidoscope', Icons.hive_rounded),
    ('splitScreen', '2x2 Split', Icons.dashboard_rounded),
    ('pixelate', 'Pixelate', Icons.blur_on_rounded),
    ('pixelPulse', 'Pixel Pulse', Icons.motion_photos_on_rounded),
    ('tvStatic', 'TV Static', Icons.noise_aware_rounded),
    ('signalInterference', 'Signal', Icons.signal_cellular_alt_rounded),
    ('strobe', 'Strobe', Icons.flash_on_rounded),
    ('negativeFlash', 'Flash Cut', Icons.invert_colors_rounded),
  ];

  static const _transitions = [
    'dissolve', 'fadeToBlack', 'fadeToWhite', 'slide', 'push', 'wipe',
    'zoomIn', 'zoomOut', 'spin', 'whipPan', 'blur', 'glitch', 'flash', 'iris',
    'stretch', 'lightLeak', 'clockWipe', 'diagonalWipe', 'flip', 'cube',
  ];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _updatePro(Map<String, dynamic> Function(Map<String, dynamic> cur) fn, String label) {
    c.applyEdit(
      (ir) {
        final cur = Map<String, dynamic>.from(ir.proEngine ?? const {});
        final next = fn(cur);
        return ir.copyWith(proEngine: next);
      },
      done: label,
    );
    if (mounted) setState(() {});
  }

  Future<void> _runUtility(String label, Future<String> Function() fn) async {
    if (_utilityBusy) return;
    setState(() {
      _utilityBusy = true;
      _utilityStatus = label;
    });
    try {
      final msg = await fn();
      if (mounted) {
        setState(() => _utilityStatus = msg);
        showSuccess(context, msg);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _utilityStatus = 'Error: $e');
        showError(context, '$e');
      }
    } finally {
      if (mounted) setState(() => _utilityBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ir = c.ir;
    final pro = ir?.proEngine ?? const <String, dynamic>{};
    final activeEffects = ProDirectorBridge.extractEffects(ir);
    final motion = Map<String, dynamic>.from((pro['motion'] as Map?) ?? const {});
    final audioMaster = Map<String, dynamic>.from((pro['audioMaster'] as Map?) ?? const {});
    final chroma = Map<String, dynamic>.from((pro['chromaKey'] as Map?) ?? const {});
    final layerFx = List<Map<String, dynamic>>.from(
      ((pro['layerFx'] as List?) ?? const []).whereType<Map>().map((e) => e.cast<String, dynamic>()),
    );
    final compList = List<Map<String, dynamic>>.from(
      ((pro['composition'] as List?) ?? const []).whereType<Map>().map((e) => e.cast<String, dynamic>()),
    );
    final exportCfg = Map<String, dynamic>.from((pro['exportConfig'] as Map?) ?? const {});

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.78,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: const Color(0xFF3F3F46), borderRadius: BorderRadius.circular(4)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  const Icon(Icons.auto_fix_high_rounded, color: Color(0xFFEA580C), size: 20),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Pro Video Studio Tools', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                  TextButton(
                    onPressed: activeEffects.isEmpty && layerFx.isEmpty && compList.isEmpty
                        ? null
                        : () => _updatePro(
                              (cur) => {...cur, 'effects': [], 'layerFx': [], 'composition': []},
                              'Cleared all FX & layers',
                            ),
                    child: const Text('Clear All'),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Color(0xFFA1A1AA)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorColor: const Color(0xFFEA580C),
              labelColor: Colors.white,
              unselectedLabelColor: const Color(0xFFA1A1AA),
              tabs: const [
                Tab(text: 'GPU FX (21)'),
                Tab(text: 'Motion & Cut'),
                Tab(text: 'Audio & Chroma'),
                Tab(text: 'Layers & Export'),
              ],
            ),
            const Divider(height: 1, color: Color(0xFF27272A)),
            if (_utilityStatus != null)
              Container(
                width: double.infinity,
                color: const Color(0xFF18181B),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Row(
                  children: [
                    if (_utilityBusy)
                      const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    else
                      const Icon(Icons.info_outline_rounded, size: 14, color: Color(0xFFEA580C)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _utilityStatus!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  // Tab 1: 21 GPU VideoEffects + Beat Sync
                  ListView(
                    padding: const EdgeInsets.all(14),
                    children: [
                      Row(
                        children: [
                          const Text('Intensity', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                          Expanded(
                            child: Slider(
                              value: _intensity,
                              min: 0.1,
                              max: 1.0,
                              activeColor: const Color(0xFFEA580C),
                              onChanged: (v) => setState(() => _intensity = v),
                            ),
                          ),
                          Text('${(_intensity * 100).round()}%', style: const TextStyle(color: Colors.white, fontSize: 12)),
                        ],
                      ),
                      SwitchListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Pulse on Audio Beats', style: TextStyle(color: Colors.white, fontSize: 13)),
                        value: _fireOnBeats,
                        onChanged: (v) => setState(() => _fireOnBeats = v),
                      ),
                      const SizedBox(height: 6),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          childAspectRatio: 1.55,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                        itemCount: _effectList.length,
                        itemBuilder: (_, idx) {
                          final (id, title, icon) = _effectList[idx];
                          final rawEffects = ((pro['effects'] as List?) ?? const []).whereType<Map>();
                          final selected = rawEffects.any((e) => e['effect'] == id);
                          return InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _updatePro((cur) {
                              final list = List<Map<String, dynamic>>.from(
                                ((cur['effects'] as List?) ?? const []).whereType<Map>().map((e) => e.cast<String, dynamic>()),
                              );
                              if (selected) {
                                list.removeWhere((e) => e['effect'] == id);
                              } else {
                                list.add({
                                  'effect': id,
                                  'intensity': _intensity,
                                  if (_fireOnBeats) 'fireOnBeats': true,
                                });
                              }
                              return {...cur, 'effects': list};
                            }, selected ? 'Removed $title' : 'Applied $title'),
                            child: Container(
                              decoration: BoxDecoration(
                                color: selected ? const Color(0xFFEA580C).withValues(alpha: 0.2) : const Color(0xFF18181B),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: selected ? const Color(0xFFEA580C) : const Color(0xFF27272A)),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(icon, size: 20, color: selected ? const Color(0xFFEA580C) : Colors.white70),
                                  const SizedBox(height: 4),
                                  Text(title, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  // Tab 2: Motion, Speed Ramps, Stabilization, Split & Loop Point Finder
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text('Speed Ramp Preset', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final p in const ['none', 'montage', 'hero', 'bullet', 'flash_in', 'flash_out'])
                            ChoiceChip(
                              label: Text(p),
                              selected: (motion['speedRampPreset'] ?? 'none') == p,
                              onSelected: (_) => _updatePro(
                                (cur) => {...cur, 'motion': {...motion, 'speedRampPreset': p}},
                                'Speed ramp: $p',
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile(
                        title: const Text('Reverse Playback', style: TextStyle(color: Colors.white)),
                        subtitle: const Text('Render clip backwards with audio reversal', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                        value: motion['reverseVideo'] == true,
                        onChanged: (v) => _updatePro((cur) => {...cur, 'motion': {...motion, 'reverseVideo': v}}, 'Reverse: $v'),
                      ),
                      SwitchListTile(
                        title: const Text('Frame Blending Slow-Mo', style: TextStyle(color: Colors.white)),
                        subtitle: const Text('Blend neighboring frames on slowed clips', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                        value: motion['frameBlending'] == true,
                        onChanged: (v) => _updatePro((cur) => {...cur, 'motion': {...motion, 'frameBlending': v}}, 'Frame blending: $v'),
                      ),
                      SwitchListTile(
                        title: const Text('Optical Flow Stabilization', style: TextStyle(color: Colors.white)),
                        subtitle: const Text('Auto-steady handheld camera shake on export', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                        value: (motion['stabilizationStrength'] as num? ?? 0) > 0,
                        onChanged: (v) => _updatePro(
                          (cur) => {...cur, 'motion': {...motion, 'stabilizationStrength': v ? 0.75 : 0.0}},
                          v ? 'Enabled stabilization' : 'Disabled stabilization',
                        ),
                      ),
                      const Divider(color: Color(0xFF27272A)),
                      const Text('Frame-Accurate Utilities', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _utilityBusy
                                ? null
                                : () => _runUtility('Splitting clip at playhead…', () async {
                                      final parts = await c.splitClipAt(Duration(milliseconds: c.playheadMs.clamp(500, 3600000)));
                                      return 'Split saved: ${parts.length} files created';
                                    }),
                            icon: const Icon(Icons.content_cut_rounded, size: 16),
                            label: const Text('Split at Playhead'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _utilityBusy
                                ? null
                                : () => _runUtility('Scanning seamless loop point…', () async {
                                      final lp = await c.findSeamlessLoop();
                                      return 'Best loop cut: ${(lp.end.inMilliseconds / 1000).toStringAsFixed(2)}s';
                                    }),
                            icon: const Icon(Icons.loop_rounded, size: 16),
                            label: const Text('Find Loop Cut'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  // Tab 3: Audio EQ, Ducking, Extract & Chroma Key
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text('Equalizer Preset', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final p in const ['flat', 'voice_clarity', 'bass_boost', 'warm_podcast', 'bright_crisp'])
                            ChoiceChip(
                              label: Text(p.replaceAll('_', ' ')),
                              selected: (audioMaster['equalizerPreset'] ?? 'flat') == p,
                              onSelected: (_) => _updatePro(
                                (cur) => {...cur, 'audioMaster': {...audioMaster, 'equalizerPreset': p}},
                                'EQ preset: $p',
                              ),
                            ),
                        ],
                      ),
                      SwitchListTile(
                        title: const Text('Auto Audio Ducking', style: TextStyle(color: Colors.white)),
                        subtitle: const Text('Dip background music automatically while speaking', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                        value: audioMaster['autoDuckUnderVoice'] == true,
                        onChanged: (v) => _updatePro(
                          (cur) => {...cur, 'audioMaster': {...audioMaster, 'autoDuckUnderVoice': v}},
                          'Auto ducking: $v',
                        ),
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _utilityBusy
                                ? null
                                : () => _runUtility('Extracting MP3 audio…', () async {
                                      final p = await c.extractAudioFile(format: AudioFormat.mp3);
                                      return 'Audio extracted: ${p.split('/').last}';
                                    }),
                            icon: const Icon(Icons.audiotrack_rounded, size: 16),
                            label: const Text('Extract MP3'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _utilityBusy
                                ? null
                                : () => _runUtility('Extracting WAV audio…', () async {
                                      final p = await c.extractAudioFile(format: AudioFormat.wav);
                                      return 'Audio extracted: ${p.split('/').last}';
                                    }),
                            icon: const Icon(Icons.graphic_eq_rounded, size: 16),
                            label: const Text('Extract WAV'),
                          ),
                        ],
                      ),
                      const Divider(color: Color(0xFF27272A)),
                      const SizedBox(height: 6),
                      const Text('Chroma Key (Green/Blue/AutoDetect Removal)', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final ck in const ['off', 'autoDetect', 'green', 'blue', 'white'])
                            ChoiceChip(
                              label: Text(ck),
                              selected: (chroma['preset'] ?? 'off') == ck,
                              onSelected: (_) => _updatePro((cur) {
                                final next = Map<String, dynamic>.from(cur);
                                if (ck == 'off') {
                                  next.remove('chromaKey');
                                } else {
                                  next['chromaKey'] = {'preset': ck, 'similarity': 0.35, 'smoothness': 0.12, 'spill': 0.5};
                                }
                                return next;
                              }, 'Chroma key: $ck'),
                            ),
                        ],
                      ),
                    ],
                  ),
                  // Tab 4: Layer FX (Visualizer/Censor/Glass), Spatial PiP, Transitions & Export Quality
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text('Pro Layer FX (Audio Visualizer / Censor / Frosted Glass)', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ActionChip(
                            label: const Text('+ Audio Visualizer'),
                            onPressed: () => _updatePro(
                              (cur) => {
                                ...cur,
                                'layerFx': [
                                  ...layerFx,
                                  {'kind': 'audioVisualizer', 'visualizerStyle': 'bars', 'x': 0.5, 'y': 0.82, 'width': 0.8, 'height': 0.12, 'colorHex': '#FFFFFF'},
                                ],
                              },
                              'Added Audio Visualizer layer',
                            ),
                          ),
                          ActionChip(
                            label: const Text('+ Circular Wave'),
                            onPressed: () => _updatePro(
                              (cur) => {
                                ...cur,
                                'layerFx': [
                                  ...layerFx,
                                  {'kind': 'audioVisualizer', 'visualizerStyle': 'circularBars', 'x': 0.5, 'y': 0.5, 'width': 0.45, 'height': 0.25, 'colorHex': '#EA580C'},
                                ],
                              },
                              'Added Circular Visualizer',
                            ),
                          ),
                          ActionChip(
                            label: const Text('+ Censor Blur'),
                            onPressed: () => _updatePro(
                              (cur) => {
                                ...cur,
                                'layerFx': [
                                  ...layerFx,
                                  {'kind': 'censor', 'censorMode': 'blur', 'x': 0.5, 'y': 0.45, 'width': 0.35, 'height': 0.25, 'intensity': 0.75},
                                ],
                              },
                              'Added Blur Censor region',
                            ),
                          ),
                          ActionChip(
                            label: const Text('+ Pixelate Privacy'),
                            onPressed: () => _updatePro(
                              (cur) => {
                                ...cur,
                                'layerFx': [
                                  ...layerFx,
                                  {'kind': 'censor', 'censorMode': 'pixelate', 'x': 0.5, 'y': 0.45, 'width': 0.35, 'height': 0.25, 'intensity': 0.7},
                                ],
                              },
                              'Added Pixelate Censor region',
                            ),
                          ),
                          ActionChip(
                            label: const Text('+ Frosted Glass'),
                            onPressed: () => _updatePro(
                              (cur) => {
                                ...cur,
                                'layerFx': [
                                  ...layerFx,
                                  {'kind': 'glass', 'x': 0.5, 'y': 0.72, 'width': 0.82, 'height': 0.2, 'intensity': 0.75},
                                ],
                              },
                              'Added Frosted Glass overlay',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      const Text('Clip Transition (20 GPU Shaders)', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final tr in _transitions)
                            ChoiceChip(
                              label: Text(tr),
                              selected: ((pro['transitions'] as List?)?.lastOrNull as Map?)?['transitionType'] == tr,
                              onSelected: (_) => _updatePro(
                                (cur) => {...cur, 'transitions': [{'transitionType': tr, 'durationSec': 0.5}]},
                                'Transition: $tr',
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      const Text('Export Resolution & HDR Mastering', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final q in const ['p4k', 'p1080', 'p720', 'p480'])
                            ChoiceChip(
                              label: Text(q.toUpperCase()),
                              selected: (exportCfg['qualityPreset'] ?? 'p1080') == q,
                              onSelected: (_) => _updatePro(
                                (cur) => {...cur, 'exportConfig': {...exportCfg, 'qualityPreset': q}},
                                'Quality: $q',
                              ),
                            ),
                        ],
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Tone-Map HDR to SDR', style: TextStyle(color: Colors.white)),
                        value: exportCfg['toneMapHdrToSdr'] == true,
                        onChanged: (v) => _updatePro(
                          (cur) => {...cur, 'exportConfig': {...exportCfg, 'toneMapHdrToSdr': v}},
                          'HDR tone-mapping: $v',
                        ),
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
