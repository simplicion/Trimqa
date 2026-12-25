import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pro_video_editor/pro_video_editor.dart' as pro;

import '../../../core/native_engine/media_engine_service.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../director/ai_director_service.dart';
import '../studio_controller.dart';
import 'pro_clips_sync.dart';

/// Complete Grounded Obsidian Audio Studio:
/// Tab 0: Voiceover Recording (Mic + Teleprompter script) & AI Voice (TTS)
/// Tab 1: Sound Effects (Offline synth pack + Stock SFX search)
/// Tab 2: Background Music (Local audio, Stock search, Volume & Ducking)
/// Tab 3: Clip Audio Fades (Fade In / Out), Volume, & Extract Audio
Future<void> showProAudioStudioSheet(
  BuildContext context,
  StudioController c, {
  int initialTab = 0,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF121214),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _ProAudioStudioSheet(controller: c, initialTab: initialTab),
  );
}

class _ProAudioStudioSheet extends ConsumerStatefulWidget {
  const _ProAudioStudioSheet({required this.controller, required this.initialTab});
  final StudioController controller;
  final int initialTab;

  @override
  ConsumerState<_ProAudioStudioSheet> createState() => _ProAudioStudioSheetState();
}

class _ProAudioStudioSheetState extends ConsumerState<_ProAudioStudioSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: 4,
    vsync: this,
    initialIndex: widget.initialTab.clamp(0, 3),
  );

  final _ttsCtl = TextEditingController();
  final _teleprompterCtl = TextEditingController();
  final _sfxQueryCtl = TextEditingController(text: 'whoosh');
  final _musicQueryCtl = TextEditingController(text: 'upbeat');

  bool _showTeleprompter = false;
  Timer? _recTimer;
  DateTime? _recSince;
  bool _busy = false;
  List<StockAudioResult>? _sfxResults;
  List<StockAudioResult>? _musicResults;

  StudioController get c => widget.controller;

  static const _quickSfx = [
    ('whoosh', 'Whoosh', Icons.air_rounded),
    ('pop', 'Pop', Icons.bubble_chart_rounded),
    ('click', 'UI Click', Icons.touch_app_rounded),
    ('sub_drop', 'Sub Drop', Icons.graphic_eq_rounded),
    ('riser', 'Riser', Icons.trending_up_rounded),
    ('impact', 'Impact', Icons.bolt_rounded),
    ('bell', 'Bell / Ding', Icons.notifications_active_rounded),
  ];

  @override
  void dispose() {
    _tabs.dispose();
    _ttsCtl.dispose();
    _teleprompterCtl.dispose();
    _sfxQueryCtl.dispose();
    _musicQueryCtl.dispose();
    _recTimer?.cancel();
    if (c.recordingVoiceover) unawaited(c.cancelVoiceover());
    super.dispose();
  }

  String _fmtMs(int ms) {
    final s = (ms / 1000).floor();
    final m = s ~/ 60;
    final rem = s % 60;
    return '${m.toString().padLeft(2, '0')}:${rem.toString().padLeft(2, '0')}';
  }

  Future<void> _toggleMicRecording() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (c.recordingVoiceover) {
        _recTimer?.cancel();
        await c.stopVoiceover();
        if (mounted) showSuccess(context, 'Voiceover recording added to timeline');
      } else {
        await c.startVoiceover();
        _recSince = DateTime.now();
        _recTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
          if (mounted) setState(() {});
        });
      }
    } catch (e) {
      if (mounted) showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _generateAiVoice() async {
    final txt = _ttsCtl.text.trim();
    if (txt.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await c.addNarration(txt);
      _ttsCtl.clear();
      if (mounted) showSuccess(context, 'AI narration added at playhead');
    } catch (e) {
      if (mounted) showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addSynthSfx(String sfxId, String label) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final pack = await MediaEngineService.synthesizeAudioPack();
      final localPath = pack.sfx[sfxId] ?? pack.sfx.values.firstOrNull;
      final source = localPath != null
          ? {'kind': 'file', 'path': localPath, 'query': sfxId}
          : {'kind': 'asset', 'assetId': 'sfx_$sfxId', 'query': sfxId};
      if (localPath != null) {
        c.addSourcePath('sfx_$sfxId', localPath);
      }
      c.applyEdit(
        (ir) => ProClipsSync.addSfx(
          ir,
          source: source,
          startMs: c.playheadMs,
          credit: label,
        ),
        done: 'Added $label sound effect',
      );
      if (mounted) showSuccess(context, 'Added "$label" SFX at ${_fmtMs(c.playheadMs)}');
    } catch (e) {
      if (mounted) showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _searchStockAudio({required bool isSfx}) async {
    final query = (isSfx ? _sfxQueryCtl.text : _musicQueryCtl.text).trim();
    if (query.isEmpty) return;
    setState(() => _busy = true);
    try {
      final res = await ref.read(aiDirectorServiceProvider).searchStockAudio(
            query,
            type: isSfx ? 'sfx' : 'music',
          );
      if (!mounted) return;
      setState(() {
        if (isSfx) {
          _sfxResults = res;
        } else {
          _musicResults = res;
        }
      });
    } catch (e) {
      if (mounted) showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickLocalAudioFile({required bool asMusic}) async {
    final res = await FilePicker.pickFiles(type: FileType.audio);
    final path = res.firstOrNull?.path;
    if (path == null || !mounted) return;
    final name = res.firstOrNull?.name ?? 'Audio';
    final assetId = 'local_aud_${DateTime.now().millisecondsSinceEpoch}';
    c.addSourcePath(assetId, path);
    if (asMusic) {
      c.applyEdit(
        (ir) => ir.copyWith(
          audio: EditIrAudio(
            originalVolumeDb: ir.audio.originalVolumeDb,
            music: [
              ...ir.audio.music,
              EditIrMusic(
                id: 'mus_${DateTime.now().millisecondsSinceEpoch}',
                timelineStartMs: 0,
                timelineEndMs: ir.durationMs,
                source: {'kind': 'file', 'path': path, 'assetId': assetId},
                volumeDb: -16,
                fadeInMs: 350,
                fadeOutMs: 600,
                duck: EditIrDuck(enabled: true),
              ),
            ],
            sfx: ir.audio.sfx,
            voiceovers: ir.audio.voiceovers,
            speechRangesMs: ir.audio.speechRangesMs,
          ),
        ),
        done: 'Added music track ($name)',
      );
      if (mounted) showSuccess(context, 'Added music "$name"');
    } else {
      c.applyEdit(
        (ir) => ProClipsSync.addSfx(
          ir,
          source: {'kind': 'file', 'path': path, 'assetId': assetId},
          startMs: c.playheadMs,
          credit: name,
        ),
        done: 'Added $name SFX',
      );
      if (mounted) showSuccess(context, 'Added SFX "$name"');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ir = c.ir;
    final clipIdx = c.selectedClipIndex;
    final clip = (ir != null && clipIdx < ir.clips.length) ? ir.clips[clipIdx] : null;
    final elapsedMs = _recSince == null ? 0 : DateTime.now().difference(_recSince!).inMilliseconds;
    final voiceovers = ir?.audio.voiceovers ?? const <EditIrVoiceover>[];
    final musicList = ir?.audio.music ?? const <EditIrMusic>[];

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.80,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(width: 36, height: 4, decoration: BoxDecoration(color: const Color(0xFF3F3F46), borderRadius: BorderRadius.circular(4))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  Icon(Icons.graphic_eq_rounded, color: AppTheme.primary, size: 20),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Audio, Voice & SFX Studio', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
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
              indicatorColor: AppTheme.primary,
              labelColor: Colors.white,
              unselectedLabelColor: const Color(0xFFA1A1AA),
              tabs: const [
                Tab(text: 'Voiceover'),
                Tab(text: 'Sound FX'),
                Tab(text: 'Music'),
                Tab(text: 'Fade & Extract'),
              ],
            ),
            const Divider(height: 1, color: Color(0xFF27272A)),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  // Tab 0: Mic Recording + AI Voice
                  ListView(
                    padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(context).viewInsets.bottom + 16),
                    children: [
                      Text(
                        c.recordingVoiceover
                            ? 'Recording from ${_fmtMs(c.voiceoverStartMs ?? 0)}… (${_fmtMs(elapsedMs)})'
                            : 'Record voiceover directly at playhead (${_fmtMs(c.playheadMs)})',
                        style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12.5),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => setState(() => _showTeleprompter = !_showTeleprompter),
                          icon: Icon(_showTeleprompter ? Icons.visibility_off_outlined : Icons.description_outlined, size: 16),
                          label: Text(_showTeleprompter ? 'Hide teleprompter script' : 'Read script while recording'),
                        ),
                      ),
                      if (_showTeleprompter) ...[
                        TextField(
                          controller: _teleprompterCtl,
                          minLines: 3,
                          maxLines: 6,
                          style: const TextStyle(color: Colors.white),
                          decoration: const InputDecoration(
                            hintText: 'Paste talking points here…',
                            filled: true,
                            fillColor: Color(0xFF18181B),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      Center(
                        child: SizedBox(
                          width: 72,
                          height: 72,
                          child: FilledButton(
                            key: const Key('proAudio.micButton'),
                            style: FilledButton.styleFrom(
                              shape: const CircleBorder(),
                              backgroundColor: c.recordingVoiceover ? AppTheme.error : AppTheme.primary,
                              padding: EdgeInsets.zero,
                            ),
                            onPressed: _busy ? null : _toggleMicRecording,
                            child: Icon(
                              c.recordingVoiceover ? Icons.stop_rounded : Icons.mic_rounded,
                              size: 32,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Center(
                        child: Text(
                          c.recordingVoiceover ? 'Tap to stop & save' : 'Tap mic to record',
                          style: const TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ),
                      const Divider(height: 28, color: Color(0xFF27272A)),
                      const Text('AI Voiceover (Text-to-Speech)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _ttsCtl,
                              style: const TextStyle(color: Colors.white),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: 'Type a line to speak…',
                                filled: true,
                                fillColor: const Color(0xFF18181B),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: _busy ? null : _generateAiVoice,
                            child: const Text('Speak'),
                          ),
                        ],
                      ),
                      if (voiceovers.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Text('Voice Tracks (${voiceovers.length})', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                        for (final vo in voiceovers)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.record_voice_over_rounded, color: AppTheme.primary, size: 18),
                            title: Text('${vo.assetId} (${_fmtMs(vo.timelineStartMs)})', style: const TextStyle(color: Colors.white, fontSize: 12.5)),
                            trailing: IconButton(
                              icon: Icon(Icons.delete_outline_rounded, color: AppTheme.error, size: 18),
                              onPressed: () {
                                c.applyEdit((cur) => cur.copyWith(
                                      audio: EditIrAudio(
                                        originalVolumeDb: cur.audio.originalVolumeDb,
                                        music: cur.audio.music,
                                        sfx: cur.audio.sfx,
                                        voiceovers: cur.audio.voiceovers.where((x) => x.id != vo.id).toList(),
                                        speechRangesMs: cur.audio.speechRangesMs,
                                      ),
                                    ));
                                setState(() {});
                              },
                            ),
                          ),
                      ],
                    ],
                  ),
                  // Tab 1: Sound FX
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text('Instant Sound Effects (Insert at Playhead)', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final (id, lbl, ic) in _quickSfx)
                            ActionChip(
                              key: Key('proAudio.sfx.$id'),
                              avatar: Icon(ic, size: 16, color: AppTheme.primary),
                              label: Text(lbl),
                              onPressed: _busy ? null : () => _addSynthSfx(id, lbl),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: () => _pickLocalAudioFile(asMusic: false),
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        label: const Text('Import SFX File from Phone'),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _sfxQueryCtl,
                              style: const TextStyle(color: Colors.white),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: 'Search SFX library…',
                                filled: true,
                                fillColor: const Color(0xFF18181B),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filled(
                            onPressed: _busy ? null : () => _searchStockAudio(isSfx: true),
                            icon: const Icon(Icons.search_rounded),
                          ),
                        ],
                      ),
                      if (_sfxResults != null) ...[
                        const SizedBox(height: 8),
                        for (final r in _sfxResults!)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(r.title, style: const TextStyle(color: Colors.white, fontSize: 13)),
                            trailing: TextButton(
                              onPressed: () {
                                c.applyEdit((cur) => ProClipsSync.addSfx(
                                      cur,
                                      source: {'kind': 'url', 'url': r.url},
                                      startMs: c.playheadMs,
                                      credit: r.title,
                                    ));
                                showSuccess(context, 'Added "${r.title}"');
                              },
                              child: const Text('Add'),
                            ),
                          ),
                      ],
                    ],
                  ),
                  // Tab 2: Music
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _pickLocalAudioFile(asMusic: true),
                        icon: const Icon(Icons.library_music_rounded, size: 18),
                        label: const Text('Pick Music File from Phone'),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _musicQueryCtl,
                              style: const TextStyle(color: Colors.white),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: 'Search mood (upbeat, lo-fi)…',
                                filled: true,
                                fillColor: const Color(0xFF18181B),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filled(
                            onPressed: _busy ? null : () => _searchStockAudio(isSfx: false),
                            icon: const Icon(Icons.search_rounded),
                          ),
                        ],
                      ),
                      if (musicList.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        for (final m in musicList)
                          Card(
                            color: const Color(0xFF18181B),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Expanded(child: Text('Background Music', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
                                      Text('${m.volumeDb.toStringAsFixed(0)} dB', style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700)),
                                      IconButton(
                                        icon: Icon(Icons.delete_outline_rounded, size: 18, color: AppTheme.error),
                                        onPressed: () {
                                          c.applyEdit((cur) => cur.copyWith(
                                                audio: EditIrAudio(
                                                  originalVolumeDb: cur.audio.originalVolumeDb,
                                                  music: cur.audio.music.where((x) => x.id != m.id).toList(),
                                                  sfx: cur.audio.sfx,
                                                  voiceovers: cur.audio.voiceovers,
                                                  speechRangesMs: cur.audio.speechRangesMs,
                                                ),
                                              ));
                                          setState(() {});
                                        },
                                      ),
                                    ],
                                  ),
                                  Slider(
                                    value: m.volumeDb.clamp(-40.0, 6.0),
                                    min: -40,
                                    max: 6,
                                    onChanged: (v) {
                                      c.applyEdit((cur) => cur.copyWith(
                                            audio: EditIrAudio(
                                              originalVolumeDb: cur.audio.originalVolumeDb,
                                              music: [
                                                for (final item in cur.audio.music)
                                                  if (item.id == m.id)
                                                    EditIrMusic(
                                                      id: item.id,
                                                      timelineStartMs: item.timelineStartMs,
                                                      timelineEndMs: item.timelineEndMs,
                                                      sourceStartMs: item.sourceStartMs,
                                                      source: item.source,
                                                      volumeDb: v,
                                                      fadeInMs: item.fadeInMs,
                                                      fadeOutMs: item.fadeOutMs,
                                                      duck: item.duck,
                                                    )
                                                  else
                                                    item,
                                              ],
                                              sfx: cur.audio.sfx,
                                              voiceovers: cur.audio.voiceovers,
                                              speechRangesMs: cur.audio.speechRangesMs,
                                            ),
                                          ));
                                      setState(() {});
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                      if (_musicResults != null) ...[
                        const SizedBox(height: 8),
                        for (final r in _musicResults!)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(r.title, style: const TextStyle(color: Colors.white, fontSize: 13)),
                            trailing: TextButton(
                              onPressed: () {
                                c.applyEdit((cur) => cur.copyWith(
                                      audio: EditIrAudio(
                                        originalVolumeDb: cur.audio.originalVolumeDb,
                                        music: [
                                          ...cur.audio.music,
                                          EditIrMusic(
                                            id: 'mus_${DateTime.now().millisecondsSinceEpoch}',
                                            timelineStartMs: 0,
                                            timelineEndMs: cur.durationMs,
                                            source: {'kind': 'url', 'url': r.url},
                                            volumeDb: -16,
                                            fadeInMs: 400,
                                            fadeOutMs: 600,
                                            duck: EditIrDuck(enabled: true),
                                          ),
                                        ],
                                        sfx: cur.audio.sfx,
                                        voiceovers: cur.audio.voiceovers,
                                        speechRangesMs: cur.audio.speechRangesMs,
                                      ),
                                    ));
                                showSuccess(context, 'Added "${r.title}"');
                              },
                              child: const Text('Use'),
                            ),
                          ),
                      ],
                    ],
                  ),
                  // Tab 3: Fade Audio + Extract Audio
                  if (clip == null)
                    const Center(child: Text('No clip selected', style: TextStyle(color: Color(0xFFA1A1AA))))
                  else
                    ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Clip ${clipIdx + 1} Volume', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                            Text(
                              clip.volumeDb <= -59 ? 'Muted' : '${clip.volumeDb.toStringAsFixed(0)} dB',
                              style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                        Slider(
                          activeColor: AppTheme.primary,
                          value: clip.volumeDb.clamp(-60.0, 12.0),
                          min: -60,
                          max: 12,
                          onChanged: (v) {
                            c.applyEdit((cur) => ProClipsSync.setClipVolume(cur, clipIdx, v));
                            setState(() {});
                          },
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Fade In', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                            Text('${(clip.audioFadeInMs / 1000).toStringAsFixed(1)}s', style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700)),
                          ],
                        ),
                        Slider(
                          activeColor: AppTheme.primary,
                          value: (clip.audioFadeInMs / 1000.0).clamp(0.0, 3.0),
                          min: 0,
                          max: 3,
                          divisions: 30,
                          onChanged: (v) {
                            c.applyEdit((cur) => ProClipsSync.setClipAudioFades(
                                  cur,
                                  clipIdx,
                                  fadeInMs: (v * 1000).round(),
                                  fadeOutMs: clip.audioFadeOutMs,
                                ));
                            setState(() {});
                          },
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Fade Out', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                            Text('${(clip.audioFadeOutMs / 1000).toStringAsFixed(1)}s', style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700)),
                          ],
                        ),
                        Slider(
                          activeColor: AppTheme.primary,
                          value: (clip.audioFadeOutMs / 1000.0).clamp(0.0, 3.0),
                          min: 0,
                          max: 3,
                          divisions: 30,
                          onChanged: (v) {
                            c.applyEdit((cur) => ProClipsSync.setClipAudioFades(
                                  cur,
                                  clipIdx,
                                  fadeInMs: clip.audioFadeInMs,
                                  fadeOutMs: (v * 1000).round(),
                                ));
                            setState(() {});
                          },
                        ),
                        const Divider(height: 24, color: Color(0xFF27272A)),
                        FilledButton.icon(
                          key: const Key('proAudio.extractClipTrack'),
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF18181B), foregroundColor: Colors.white),
                          onPressed: _busy
                              ? null
                              : () async {
                                  setState(() => _busy = true);
                                  try {
                                    final outPath = await c.extractAudioFile(format: pro.AudioFormat.m4a);
                                    final assetId = 'ext_${DateTime.now().millisecondsSinceEpoch}';
                                    c.addSourcePath(assetId, outPath);
                                    c.applyEdit(
                                      (cur) => ProClipsSync.extractClipAudio(cur, clipIdx, extractedAssetId: assetId),
                                      done: 'Extracted clip ${clipIdx + 1} audio to Voiceover track',
                                    );
                                    if (context.mounted) showSuccess(context, 'Audio extracted to independent track');
                                  } catch (e) {
                                    if (context.mounted) showError(context, '$e');
                                  } finally {
                                    if (mounted) setState(() => _busy = false);
                                  }
                                },
                          icon: Icon(Icons.audiotrack_rounded, color: AppTheme.primary),
                          label: const Text('Extract Clip Audio to Track'),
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
