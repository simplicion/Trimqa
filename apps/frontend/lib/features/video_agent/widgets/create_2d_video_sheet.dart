import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';
import 'editing_style_sheet.dart';
import 'skills_picker_sheet.dart';
import 'video_agent_settings_screen.dart';
import 'video_job_actions.dart';
import 'video_render_player_screen.dart';

/// Composer bottom sheet for queuing a server-side 2D animation video render.
class Create2dVideoSheet extends ConsumerStatefulWidget {
  const Create2dVideoSheet({
    super.key,
    required this.snapshot,
    this.projectId,
    this.calendarPieceId,
    this.initialPrompt,
    this.initialAttachmentPaths,
    this.initialVoiceMode,
    this.initialDurationSec,
  });

  final VideoAgentAccountsSnapshot snapshot;
  final String? projectId;
  final String? calendarPieceId;
  final String? initialPrompt;
  final List<String>? initialAttachmentPaths;
  final String? initialVoiceMode;
  final int? initialDurationSec;

  static Future<VideoRenderJob?> show(
    BuildContext context, {
    required VideoAgentAccountsSnapshot snapshot,
    String? projectId,
    String? calendarPieceId,
    String? initialPrompt,
    List<String>? initialAttachmentPaths,
    String? initialVoiceMode,
    int? initialDurationSec,
  }) {
    return showModalBottomSheet<VideoRenderJob>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Create2dVideoSheet(
        snapshot: snapshot,
        projectId: projectId,
        calendarPieceId: calendarPieceId,
        initialPrompt: initialPrompt,
        initialAttachmentPaths: initialAttachmentPaths,
        initialVoiceMode: initialVoiceMode,
        initialDurationSec: initialDurationSec,
      ),
    );
  }

  @override
  ConsumerState<Create2dVideoSheet> createState() => _Create2dVideoSheetState();
}

class _Create2dVideoSheetState extends ConsumerState<Create2dVideoSheet> {
  late VideoAgentProvider _selectedProvider;
  late final TextEditingController _promptController;
  String _aspectRatio = '9:16';
  int _durationSec = 30;
  String _stylePreset = 'kinetic_explainer';
  VideoAgentEditingStyle? _selectedCustomStyle;
  bool _appliedDefaultStyle = false;
  String _voiceMode = 'ai_voice';
  String _voiceId = 'ryan';
  final _voiceStyleController = TextEditingController();
  Set<String> _selectedSkillIds = {};
  final List<UploadedVideoAsset> _attachments = [];
  bool _uploading = false;
  bool _submitting = false;
  String? _error;
  VideoRenderJob? _activeJob;
  Timer? _pollTimer;

  static const _maxVideos = 3;
  static const _maxImages = 10;
  static const _maxAudios = 5;
  static const _maxVideoBytes = 300 * 1024 * 1024;
  static const _maxImageBytes = 2 * 1024 * 1024;
  static const _maxAudioBytes = 10 * 1024 * 1024;

  static const _videoExts = {'mp4', 'mov', 'webm', 'mkv', 'm4v'};
  static const _imageExts = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'svg'};
  static const _audioExts = {'mp3', 'wav', 'm4a', 'aac', 'ogg', 'flac', 'opus'};

  @override
  void initState() {
    super.initState();
    _selectedProvider = widget.snapshot.defaultProvider ?? VideoAgentProvider.claudeCode;
    _promptController = TextEditingController(text: widget.initialPrompt ?? '');
    if (widget.initialVoiceMode != null) {
      _voiceMode = widget.initialVoiceMode!;
    }
    if (widget.initialDurationSec != null) {
      const allowed = [15, 30, 60, 90, 120, 180, 300];
      _durationSec = allowed.firstWhere(
        (d) => d >= widget.initialDurationSec!,
        orElse: () => 300,
      );
    }
    final preAttachments = widget.initialAttachmentPaths;
    if (preAttachments != null && preAttachments.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _uploadLocalPaths(preAttachments);
      });
    }
  }

  Future<void> _uploadLocalPaths(List<String> paths) async {
    if (!mounted) return;
    setState(() {
      _uploading = true;
      _error = null;
    });
    try {
      for (final p in paths) {
        final file = File(p);
        if (!await file.exists()) continue;
        final filename = p.split(Platform.pathSeparator).last.split('/').last;
        final size = await file.length();
        final ext = filename.split('.').last.toLowerCase();
        final maxBytes = _videoExts.contains(ext)
            ? _maxVideoBytes
            : (_audioExts.contains(ext) ? _maxAudioBytes : _maxImageBytes);
        if (size <= 0 || size > maxBytes) {
          throw Exception('"$filename" exceeds the attachment size limit.');
        }
        final uploaded = await ref.read(videoAgentApiProvider).uploadAttachment(
              filePath: p,
              filename: filename,
            );
        if (mounted) {
          setState(() => _attachments.add(uploaded));
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  void _applyCustomStyle(VideoAgentEditingStyle style) {
    setState(() {
      _selectedCustomStyle = style;
      _stylePreset = style.name;
      if (style.defaultSkillIds.isNotEmpty) {
        _selectedSkillIds = Set<String>.from(style.defaultSkillIds);
      }
      if (style.preferredAspectRatio != null &&
          const {'9:16', '16:9', '1:1'}.contains(style.preferredAspectRatio)) {
        _aspectRatio = style.preferredAspectRatio!;
      }
      if (widget.initialVoiceMode == null &&
          style.preferredVoiceMode != null &&
          const {'ai_voice', 'original_audio', 'custom_audio', 'silent'}
              .contains(style.preferredVoiceMode)) {
        _voiceMode = style.preferredVoiceMode!;
      }
      if (style.preferredVoiceId != null && kAllowedVideoVoiceIds.contains(style.preferredVoiceId)) {
        _voiceId = style.preferredVoiceId!;
      }
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _promptController.dispose();
    _voiceStyleController.dispose();
    super.dispose();
  }

  void _startPolling(String jobId) {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) async {
      try {
        final updated = await ref.read(videoAgentApiProvider).getJob(jobId);
        if (!mounted) return;
        setState(() => _activeJob = updated);
        if (!updated.isActive) {
          _pollTimer?.cancel();
          ref.invalidate(videoRenderJobsProvider);
        }
      } catch (_) {
        // Keep polling gracefully on transient error
      }
    });
  }

  Future<void> _switchOrConnect(VideoAgentProvider provider) async {
    final acc = widget.snapshot.accountFor(provider);
    if (!acc.connected) {
      final linked = await AgentConnectFlowSheet.show(context, provider: provider);
      if (linked == true) {
        ref.invalidate(videoAgentAccountsProvider);
        setState(() => _selectedProvider = provider);
      }
      return;
    }
    setState(() => _selectedProvider = provider);
  }

  Future<void> _pickAttachments() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [..._videoExts, ..._imageExts, ..._audioExts],
    );
    if (files.isEmpty) return;

    int vCount = _attachments.where((a) => a.category == 'video').length;
    int iCount = _attachments.where((a) => a.category == 'image').length;
    int aCount = _attachments.where((a) => a.category == 'audio').length;

    setState(() {
      _uploading = true;
      _error = null;
    });

    try {
      for (final f in files) {
        final ext = (f.extension ?? f.name.split('.').last).toLowerCase();
        String? cat;
        int maxBytes = 0;
        if (_videoExts.contains(ext)) {
          if (vCount >= _maxVideos) throw Exception('Max $_maxVideos videos allowed.');
          cat = 'video';
          maxBytes = _maxVideoBytes;
          vCount++;
        } else if (_imageExts.contains(ext)) {
          if (iCount >= _maxImages) throw Exception('Max $_maxImages images allowed.');
          cat = 'image';
          maxBytes = _maxImageBytes;
          iCount++;
        } else if (_audioExts.contains(ext)) {
          if (aCount >= _maxAudios) throw Exception('Max $_maxAudios audio files allowed.');
          cat = 'audio';
          maxBytes = _maxAudioBytes;
          aCount++;
        } else {
          throw Exception('Unsupported format ".$ext" for "${f.name}".');
        }

        final fileSize = await f.length() ?? 0;
        if (fileSize <= 0 || fileSize > maxBytes) {
          final maxMb = maxBytes ~/ (1024 * 1024);
          throw Exception('"${f.name}" exceeds $maxMb MB limit for $cat files.');
        }

        final localPath = f.path;
        final fileBytes = localPath == null ? await f.readAsBytes() : null;
        final uploaded = await ref.read(videoAgentApiProvider).uploadAttachment(
              filePath: localPath ?? '',
              fileBytes: fileBytes,
              filename: f.name,
            );
        if (mounted) {
          setState(() => _attachments.add(uploaded));
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _submit() async {
    final prompt = _promptController.text.trim();
    if (prompt.length < 5) {
      setState(() => _error = 'Describe the 2D animation you want to create.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final job = await ref.read(videoAgentApiProvider).createJob(
            prompt: prompt,
            provider: _selectedProvider,
            projectId: widget.projectId,
            calendarPieceId: widget.calendarPieceId,
            styleId: _selectedCustomStyle?.id,
            skillIds: _selectedSkillIds.toList(),
            sourceAssets: _attachments.toList(),
            instructions: {
              'aspectRatio': _aspectRatio,
              'durationSec': _durationSec,
              'style': _stylePreset,
              'voiceMode': _voiceMode,
              'voiceId': _voiceId,
              if (_voiceMode == 'ai_voice' &&
                  _voiceId.startsWith('gemini_') &&
                  _voiceStyleController.text.trim().isNotEmpty)
                'voiceStyle': _voiceStyleController.text.trim(),
            },
          );
      ref.invalidate(videoRenderJobsProvider);
      if (mounted) {
        setState(() => _activeJob = job);
        _startPolling(job.id);
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      decoration: const BoxDecoration(
        color: Color(0xFF0F172A),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.animation_rounded, color: Color(0xFF38BDF8)),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Create 2D Animation Video',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white54),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_activeJob != null) ...[
              _SameScreenJobTracker(
                job: _activeJob!,
                projectId: widget.projectId,
                onJobUpdated: (updated) {
                  setState(() => _activeJob = updated);
                  if (updated.isActive) _startPolling(updated.id);
                },
                onNewPrompt: () {
                  _pollTimer?.cancel();
                  setState(() => _activeJob = null);
                },
              ),
            ] else ...[
            // Engine selector chips
            Wrap(
              spacing: 8,
              children: VideoAgentProvider.values.map((p) {
                final selected = p == _selectedProvider;
                final acc = widget.snapshot.accountFor(p);
                final label = !acc.connected
                    ? '${p.displayName} (Link)'
                    : (acc.isQuotaActivelyExhausted ? '${p.displayName} (Quota Out)' : p.displayName);
                return ChoiceChip(
                  label: Text(label),
                  selected: selected,
                  onSelected: (_) => _switchOrConnect(p),
                  selectedColor: acc.isQuotaActivelyExhausted
                      ? const Color(0xFFD97706)
                      : const Color(0xFF2563EB),
                  labelStyle: TextStyle(
                    color: selected ? Colors.white : Colors.grey.shade300,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  backgroundColor: const Color(0xFF1E293B),
                );
              }).toList(),
            ),
            if (widget.snapshot.accountFor(_selectedProvider).isQuotaActivelyExhausted) ...[
              const SizedBox(height: 10),
              _QuotaWarningBanner(
                account: widget.snapshot.accountFor(_selectedProvider),
                onReconnect: () async {
                  final nav = Navigator.of(context);
                  final linked = await AgentConnectFlowSheet.show(context, provider: _selectedProvider);
                  if (linked == true && mounted) {
                    ref.invalidate(videoAgentAccountsProvider);
                    nav.pop();
                  }
                },
                onOpenSettings: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const VideoAgentSettingsScreen()),
                  );
                },
              ),
            ],
            const SizedBox(height: 14),
            TextField(
              controller: _promptController,
              maxLines: 4,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'e.g. Create a 30s explainer reel with animated charts showing why hook retention doubles in the first 3 seconds...',
                hintStyle: TextStyle(color: Colors.grey.shade500, fontSize: 13),
                filled: true,
                fillColor: const Color(0xFF1E293B),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _aspectRatio,
                    dropdownColor: const Color(0xFF1E293B),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: 'Aspect Ratio',
                      labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                    items: const [
                      DropdownMenuItem(value: '9:16', child: Text('9:16 (Reels/Shorts)')),
                      DropdownMenuItem(value: '16:9', child: Text('16:9 (YouTube)')),
                      DropdownMenuItem(value: '1:1', child: Text('1:1 (Square)')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _aspectRatio = v);
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: _durationSec,
                    dropdownColor: const Color(0xFF1E293B),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: 'Target Length',
                      labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                    items: const [
                      DropdownMenuItem(value: 15, child: Text('15 seconds')),
                      DropdownMenuItem(value: 30, child: Text('30 seconds')),
                      DropdownMenuItem(value: 60, child: Text('60 seconds (1 min)')),
                      DropdownMenuItem(value: 90, child: Text('90 seconds')),
                      DropdownMenuItem(value: 120, child: Text('2 minutes')),
                      DropdownMenuItem(value: 180, child: Text('3 minutes')),
                      DropdownMenuItem(value: 300, child: Text('5 minutes (max)')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _durationSec = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Consumer(
              builder: (_, ref, _) {
                final customStyles = ref.watch(videoAgentStylesProvider).valueOrNull ?? const <VideoAgentEditingStyle>[];
                if (!_appliedDefaultStyle && customStyles.isNotEmpty) {
                  final def = customStyles.where((s) => s.isDefault).firstOrNull;
                  if (def != null) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && !_appliedDefaultStyle) {
                        _appliedDefaultStyle = true;
                        _applyCustomStyle(def);
                      }
                    });
                  } else {
                    _appliedDefaultStyle = true;
                  }
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ...customStyles.map((style) {
                          final selected = _selectedCustomStyle?.id == style.id;
                          return ChoiceChip(
                            avatar: Icon(
                              style.referenceAssets.isNotEmpty ? Icons.video_library_rounded : Icons.palette_rounded,
                              size: 14,
                              color: selected ? Colors.black : const Color(0xFF38BDF8),
                            ),
                            label: Text(style.name),
                            selected: selected,
                            onSelected: (_) => _applyCustomStyle(style),
                            selectedColor: const Color(0xFF10B981),
                            backgroundColor: const Color(0xFF1E293B),
                            labelStyle: TextStyle(
                              color: selected ? Colors.black : Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          );
                        }),
                        ...[
                          ('kinetic_explainer', 'Kinetic Explainer'),
                          ('3d_studio', '3D Studio (PBR)'),
                          ('data_story', 'Animated Charts'),
                          ('saas_demo', 'SaaS Product'),
                          ('minimal_editorial', 'Editorial'),
                        ].map((entry) {
                          final selected = _selectedCustomStyle == null && _stylePreset == entry.$1;
                          return ChoiceChip(
                            label: Text(entry.$2),
                            selected: selected,
                            onSelected: (_) => setState(() {
                              _selectedCustomStyle = null;
                              _stylePreset = entry.$1;
                              if (entry.$1 == '3d_studio') {
                                _selectedSkillIds = {..._selectedSkillIds, 'builtin:3d-pbr-cinematic-engine'};
                              }
                            }),
                            selectedColor: const Color(0xFF0EA5E9),
                            backgroundColor: const Color(0xFF1E293B),
                            labelStyle: TextStyle(color: selected ? Colors.black : Colors.grey.shade300, fontSize: 12),
                          );
                        }),
                        ActionChip(
                          avatar: const Icon(Icons.add_rounded, size: 15, color: Color(0xFF38BDF8)),
                          label: const Text('My Styles', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12)),
                          backgroundColor: const Color(0xFF1E293B),
                          side: BorderSide(color: const Color(0xFF38BDF8).withValues(alpha: 0.5)),
                          onPressed: () async {
                            final picked = await EditingStylesManagerSheet.show(
                              context,
                              selectedStyleId: _selectedCustomStyle?.id,
                            );
                            ref.invalidate(videoAgentStylesProvider);
                            if (picked != null && mounted) {
                              _applyCustomStyle(picked);
                            }
                          },
                        ),
                      ],
                    ),
                    if (_selectedCustomStyle != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Style "${_selectedCustomStyle!.name}" active'
                        '${_selectedCustomStyle!.referenceAssets.isNotEmpty ? ' · ${_selectedCustomStyle!.referenceAssets.length} reference media' : ''}'
                        '${(_selectedCustomStyle!.learnedNotesMd ?? '').isNotEmpty ? ' · AI memory learned' : ''}',
                        style: const TextStyle(color: Color(0xFF34D399), fontSize: 11.5),
                      ),
                    ],
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final picked = await SkillsPickerSheet.show(
                    context,
                    initialSelectedIds: _selectedSkillIds,
                  );
                  if (picked != null && mounted) {
                    setState(() => _selectedSkillIds = picked);
                  }
                },
                icon: const Icon(Icons.auto_stories_rounded, size: 18, color: Color(0xFF38BDF8)),
                label: Text(
                  _selectedSkillIds.isEmpty
                      ? 'Select Editing Skills (6 base active)'
                      : 'Skills: ${_selectedSkillIds.length} selected + 6 base',
                  style: const TextStyle(color: Colors.white),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF38BDF8)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _voiceMode,
                    dropdownColor: const Color(0xFF1E293B),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: 'Voiceover',
                      labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'ai_voice', child: Text('AI Voice (Free)')),
                      DropdownMenuItem(value: 'original_audio', child: Text('Keep Video Speech')),
                      DropdownMenuItem(value: 'custom_audio', child: Text('My Audio File')),
                      DropdownMenuItem(value: 'silent', child: Text('Music / Silent')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _voiceMode = v);
                    },
                  ),
                ),
                if (_voiceMode == 'ai_voice') ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: kAllowedVideoVoiceIds.contains(_voiceId) ? _voiceId : 'ryan',
                      isExpanded: true,
                      dropdownColor: const Color(0xFF1E293B),
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: 'Voice Actor',
                        labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                        filled: true,
                        fillColor: const Color(0xFF1E293B),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                      ),
                      items: kVideoAgentVoices
                          .map((v) => DropdownMenuItem(
                                value: v.id,
                                child: Text(v.label, overflow: TextOverflow.ellipsis),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _voiceId = v);
                      },
                    ),
                  ),
                ],
              ],
            ),
            if (_voiceMode == 'ai_voice' && _voiceId.startsWith('gemini_')) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _voiceStyleController,
                style: const TextStyle(color: Colors.white, fontSize: 12.5),
                decoration: InputDecoration(
                  labelText: 'Gemini Voice Delivery / Mood (optional)',
                  hintText: 'e.g. calm confident narrator, warm founder, punchy energetic hook',
                  hintStyle: TextStyle(color: Colors.grey.shade500, fontSize: 11.5),
                  labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 11.5),
                  filled: true,
                  fillColor: const Color(0xFF1E293B),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _uploading || _submitting ? null : _pickAttachments,
                icon: _uploading
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.attach_file_rounded, size: 18, color: Color(0xFF10B981)),
                label: Text(
                  _uploading
                      ? 'Uploading attachment...'
                      : 'Attach Videos / Images / Voice (${_attachments.length})',
                  style: const TextStyle(color: Colors.white),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF10B981)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Limits: 3 videos (300 MB ea) · 10 images (2 MB ea) · 5 audio (10 MB ea)',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
              ),
            ),
            if (_attachments.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _attachments.asMap().entries.map((e) {
                  final a = e.value;
                  return InputChip(
                    label: Text('${a.category.toUpperCase()}: ${a.filename}', style: const TextStyle(fontSize: 11, color: Colors.white)),
                    backgroundColor: const Color(0xFF1E293B),
                    deleteIconColor: Colors.white70,
                    onDeleted: () => setState(() => _attachments.removeAt(e.key)),
                  );
                }).toList(),
              ),
            ],
            if (_selectedSkillIds.isNotEmpty) ...[
              const SizedBox(height: 8),
              Consumer(
                builder: (_, ref, _) {
                  final catalog = ref.watch(videoAgentSkillsProvider).valueOrNull;
                  return Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _selectedSkillIds.map((id) {
                      final match = catalog?.skills.where((s) => s.id == id).firstOrNull;
                      final label = match?.name ?? id.replaceFirst('builtin:', '');
                      return InputChip(
                        label: Text(label, style: const TextStyle(fontSize: 11, color: Colors.white)),
                        backgroundColor: const Color(0xFF1E293B),
                        deleteIconColor: Colors.white70,
                        onDeleted: () => setState(() => _selectedSkillIds.remove(id)),
                      );
                    }).toList(),
                  );
                },
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: Color(0xFFF87171), fontSize: 12)),
            ],
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                onPressed: _submitting ? null : _submit,
                icon: _submitting
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.cloud_upload_rounded),
                label: Text(
                  _submitting ? 'Starting Render...' : 'Generate on Cloud Server',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SameScreenJobTracker extends ConsumerWidget {
  const _SameScreenJobTracker({
    required this.job,
    required this.onNewPrompt,
    required this.onJobUpdated,
    this.projectId,
  });

  final VideoRenderJob job;
  final VoidCallback onNewPrompt;
  final ValueChanged<VideoRenderJob> onJobUpdated;
  final String? projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = job.isCompleted
        ? const Color(0xFF10B981)
        : job.isFailed
            ? const Color(0xFFEF4444)
            : const Color(0xFF38BDF8);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withValues(alpha: 0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    job.isCompleted
                        ? Icons.check_circle_rounded
                        : job.isFailed
                            ? Icons.error_outline_rounded
                            : Icons.auto_awesome_motion_rounded,
                    color: color,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      job.isCompleted ? 'Your 2D video is ready!' : job.stageLabel,
                      style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(job.prompt, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
              if (job.isActive) ...[
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: job.progressPercent > 0 ? job.progressPercent / 100.0 : null,
                    backgroundColor: Colors.white12,
                    color: color,
                    minHeight: 6,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  job.progressMessage ?? 'Rendering on your private cloud workspace...',
                  style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                ),
              ],
              if (job.isFailed && job.errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(job.errorMessage!, style: const TextStyle(color: Color(0xFFF87171), fontSize: 12.5)),
              ],
              if (job.canContinue) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      final resumed = await resumeOrSwitchAccountForJob(context, ref, job);
                      if (resumed != null) onJobUpdated(resumed);
                    },
                    icon: Icon(job.isQuotaExhausted ? Icons.swap_horiz_rounded : Icons.play_circle_filled_rounded),
                    label: Text(
                      job.isQuotaExhausted
                          ? (job.hasSourceBundle ? 'Switch Account & Continue' : 'Switch Account & Retry')
                          : (job.hasSourceBundle ? 'Continue From Checkpoint' : 'Retry Video'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFF59E0B),
                      foregroundColor: Colors.black,
                    ),
                  ),
                ),
              ],
              if (job.isCompleted && job.outputVideoUrl != null) ...[
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => VideoRenderPlayerScreen(job: job)),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Watch Video Now', style: TextStyle(fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.black,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => downloadVideoToGallery(context, job),
                        icon: const Icon(Icons.download_rounded, size: 17),
                        label: const Text('Download'),
                        style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => openSocialPostWithVideo(context, job, projectId: projectId),
                        icon: const Icon(Icons.send_rounded, size: 17, color: Color(0xFF38BDF8)),
                        label: const Text('Post Social'),
                        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF38BDF8)),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextButton.icon(
          onPressed: onNewPrompt,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('Create Another 2D Video'),
        ),
      ],
    );
  }
}

class _QuotaWarningBanner extends StatelessWidget {
  const _QuotaWarningBanner({
    required this.account,
    required this.onReconnect,
    required this.onOpenSettings,
  });

  final VideoAgentAccount account;
  final VoidCallback onReconnect;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final resetLabel = account.quotaResetLabel;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF451A03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: Color(0xFFFBBF24), size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${account.provider.displayName} credits exhausted'
                  '${resetLabel != null ? ' · Resets in $resetLabel' : ''}',
                  style: const TextStyle(color: Color(0xFFFDE68A), fontSize: 12.5, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Switch to another engine or link a fresh ID so your next render starts immediately.',
            style: TextStyle(color: Colors.amber.shade100.withValues(alpha: 0.9), fontSize: 11.5),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              OutlinedButton(
                onPressed: onReconnect,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFFDE68A),
                  side: const BorderSide(color: Color(0xFFF59E0B)),
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('Link New ID', style: TextStyle(fontSize: 11.5)),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: onOpenSettings,
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF38BDF8),
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('View Credits', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
