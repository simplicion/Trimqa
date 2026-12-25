import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/optimistic_ui.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';
import 'editing_style_sheet.dart';
import 'skills_picker_sheet.dart';
import 'video_agent_settings_screen.dart';
import 'video_job_actions.dart';
import 'video_render_player_screen.dart';

/// Composer bottom sheet for queuing a server-side 2D/3D animation video render.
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
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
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
  String _stylePreset = 'clean_white_orange';
  VideoAgentEditingStyle? _selectedCustomStyle;
  bool _appliedDefaultStyle = false;
  String _voiceMode = 'ai_voice';
  String _voiceId = 'ryan';
  bool _enhanceMedia = true;
  String _upscaleQuality = 'hd_1080';
  final _voiceStyleController = TextEditingController();
  Set<String> _selectedSkillIds = {
    'builtin:reel-caption-sync-engine',
    'builtin:2d-animation',
  };
  final List<UploadedVideoAsset> _attachments = [];
  bool _uploading = false;
  double _uploadFraction = 0.0;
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

  static const _builtInStylePresets = [
    ('clean_white_orange', 'White & Orange (Default)'),
    ('kinetic_explainer', 'Kinetic Explainer'),
    ('3d_studio', '3D Studio (PBR)'),
    ('data_story', 'Animated Charts'),
    ('saas_demo', 'SaaS Product'),
    ('minimal_editorial', 'Editorial'),
  ];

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
      _uploadFraction = 0.0;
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
              onProgress: (sent, total) {
                if (mounted && total > 0) {
                  setState(() => _uploadFraction = (sent / total).clamp(0.0, 1.0));
                }
              },
            );
        if (mounted) {
          setState(() => _attachments.add(uploaded));
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) {
        setState(() {
          _uploading = false;
          _uploadFraction = 0.0;
        });
      }
    }
  }

  void _applyCustomStyle(VideoAgentEditingStyle style) {
    setState(() {
      _selectedCustomStyle = style;
      _stylePreset = style.name;
      if (style.defaultSkillIds.isNotEmpty) {
        _selectedSkillIds = {
          'builtin:reel-caption-sync-engine',
          'builtin:2d-animation',
          ...style.defaultSkillIds,
        };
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
    final effectiveProjectId = widget.projectId ?? ref.read(activeVideoAgentProjectIdProvider);
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      try {
        final updated = await ref.read(videoAgentApiProvider).getJob(jobId, projectId: effectiveProjectId);
        if (!mounted) return;
        setState(() => _activeJob = updated);
        if (!updated.isActive) {
          _pollTimer?.cancel();
          ref.invalidate(videoRenderJobsProvider);
          ref.invalidate(videoAgentAccountsProvider);
        }
      } catch (_) {}
    });
  }

  Future<void> _switchOrConnect(VideoAgentProvider provider) async {
    final acc = widget.snapshot.accountFor(provider);
    if (!acc.connected) {
      final linked = await AgentConnectFlowSheet.show(
        context,
        provider: provider,
        projectId: widget.projectId ?? ref.read(activeVideoAgentProjectIdProvider),
      );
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
      _uploadFraction = 0.0;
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
              onProgress: (sent, total) {
                if (mounted && total > 0) {
                  setState(() => _uploadFraction = (sent / total).clamp(0.0, 1.0));
                }
              },
            );
        if (mounted) {
          setState(() => _attachments.add(uploaded));
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) {
        setState(() {
          _uploading = false;
          _uploadFraction = 0.0;
        });
      }
    }
  }

  Future<void> _submit() async {
    final prompt = _promptController.text.trim();
    if (prompt.length < 5) {
      setState(() => _error = 'Describe the animation you want to create.');
      return;
    }
    await ref.read(inFlightActionsProvider.notifier).runExclusive('video_job:create', () async {
      if (mounted) {
        setState(() {
          _submitting = true;
          _error = null;
        });
      }
      try {
        final effectiveProjectId = widget.projectId ?? ref.read(activeVideoAgentProjectIdProvider);
        final job = await ref.read(videoAgentApiProvider).createJob(
              prompt: prompt,
              provider: _selectedProvider,
              projectId: effectiveProjectId,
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
                'enhanceMedia': _enhanceMedia,
                'denoiseVoice': _enhanceMedia,
                'enhanceBeauty': _enhanceMedia,
                'upscaleQuality': _upscaleQuality,
                if (_voiceMode == 'ai_voice' &&
                    _voiceId.startsWith('gemini_') &&
                    _voiceStyleController.text.trim().isNotEmpty)
                  'voiceStyle': _voiceStyleController.text.trim(),
              },
            );
        ref
            .read(optimisticVideoJobsOverlayForProjectProvider(effectiveProjectId ?? '').notifier)
            .applyUpsert(job);
        ref.invalidate(videoRenderJobsProvider);
        if (mounted) {
          setState(() => _activeJob = job);
          _startPolling(job.id);
        }
      } catch (e) {
        if (mounted) setState(() => _error = errorText(e));
      } finally {
        if (mounted) setState(() => _submitting = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    InputDecoration fieldDeco(String label, {String? hint}) => InputDecoration(
          labelText: label,
          hintText: hint,
          hintStyle: TextStyle(color: textSecondary, fontSize: 12),
          labelStyle: TextStyle(color: textSecondary, fontSize: 12),
          filled: true,
          fillColor: surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
        );

    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 20,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: Column(
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.auto_awesome_motion_rounded, color: AppTheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'AI 2D Motion Studio',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                ),
              ),
              IconButton(
                icon: Icon(Icons.close_rounded, color: textSecondary),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_activeJob != null) ...[
                    _SameScreenJobTracker(
                      job: _activeJob!,
                      projectId: widget.projectId,
                      surface: surface,
                      border: border,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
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
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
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
                          selectedColor: acc.isQuotaActivelyExhausted ? AppTheme.warning : AppTheme.primary,
                          backgroundColor: surface,
                          side: BorderSide(color: selected ? AppTheme.primary : border),
                          labelStyle: TextStyle(
                            color: selected ? Colors.white : textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        );
                      }).toList(),
                    ),
                    if (widget.snapshot.accountFor(_selectedProvider).isQuotaActivelyExhausted) ...[
                      const SizedBox(height: 10),
                      _QuotaWarningBanner(
                        account: widget.snapshot.accountFor(_selectedProvider),
                        textPrimary: textPrimary,
                        onReconnect: () async {
                          final nav = Navigator.of(context);
                          final linked = await AgentConnectFlowSheet.show(
                            context,
                            provider: _selectedProvider,
                            projectId: widget.projectId ?? ref.read(activeVideoAgentProjectIdProvider),
                          );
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
                    const SizedBox(height: 12),
                    TextField(
                      controller: _promptController,
                      maxLines: 3,
                      style: TextStyle(color: textPrimary, fontSize: 13.5),
                      decoration: fieldDeco(
                        'Prompt',
                        hint: 'Describe your video scenes, hook, motion graphics, or 3D objects...',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: _aspectRatio,
                            isExpanded: true,
                            dropdownColor: surface,
                            style: TextStyle(color: textPrimary, fontSize: 13),
                            decoration: fieldDeco('Aspect Ratio'),
                            items: const [
                              DropdownMenuItem(value: '9:16', child: Text('9:16 (Reels/Shorts)', overflow: TextOverflow.ellipsis)),
                              DropdownMenuItem(value: '16:9', child: Text('16:9 (YouTube)', overflow: TextOverflow.ellipsis)),
                              DropdownMenuItem(value: '1:1', child: Text('1:1 (Square)', overflow: TextOverflow.ellipsis)),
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
                            isExpanded: true,
                            dropdownColor: surface,
                            style: TextStyle(color: textPrimary, fontSize: 13),
                            decoration: fieldDeco('Target Length'),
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

                    // Style Dropdown + Skills Dropdown side-by-side
                    Consumer(
                      builder: (_, ref, _) {
                        final rawStyles = ref.watch(videoAgentStylesProvider).valueOrNull ?? const <VideoAgentEditingStyle>[];
                        final visibleStyles = rawStyles
                            .where((s) => !s.name.toLowerCase().contains('dark cyan'))
                            .toList();

                        if (!_appliedDefaultStyle && rawStyles.isNotEmpty) {
                          _appliedDefaultStyle = true;
                          final def = visibleStyles.where((s) => s.isDefault).firstOrNull;
                          if (def != null) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) _applyCustomStyle(def);
                            });
                          }
                        }

                        final currentStyleValue = _selectedCustomStyle != null &&
                                visibleStyles.any((s) => s.id == _selectedCustomStyle!.id)
                            ? 'custom:${_selectedCustomStyle!.id}'
                            : 'preset:$_stylePreset';

                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  DropdownButtonFormField<String>(
                                    initialValue: currentStyleValue,
                                    isExpanded: true,
                                    dropdownColor: surface,
                                    style: TextStyle(color: textPrimary, fontSize: 13),
                                    decoration: fieldDeco('Editing Style'),
                                    items: [
                                      for (final entry in _builtInStylePresets)
                                        DropdownMenuItem(
                                          value: 'preset:${entry.$1}',
                                          child: Text(entry.$2, overflow: TextOverflow.ellipsis),
                                        ),
                                      for (final s in visibleStyles)
                                        DropdownMenuItem(
                                          value: 'custom:${s.id}',
                                          child: Text('My: ${s.name}', overflow: TextOverflow.ellipsis),
                                        ),
                                      const DropdownMenuItem(
                                        value: '__manage__',
                                        child: Text('+ Manage / Create Style...', style: TextStyle(fontWeight: FontWeight.w600)),
                                      ),
                                    ],
                                    onChanged: (val) async {
                                      if (val == null) return;
                                      if (val == '__manage__') {
                                        final picked = await EditingStylesManagerSheet.show(
                                          context,
                                          selectedStyleId: _selectedCustomStyle?.id,
                                        );
                                        ref.invalidate(videoAgentStylesProvider);
                                        if (picked != null && mounted) _applyCustomStyle(picked);
                                        return;
                                      }
                                      if (val.startsWith('custom:')) {
                                        final id = val.substring(7);
                                        final found = visibleStyles.where((s) => s.id == id).firstOrNull;
                                        if (found != null) _applyCustomStyle(found);
                                      } else if (val.startsWith('preset:')) {
                                        final preset = val.substring(7);
                                        setState(() {
                                          _selectedCustomStyle = null;
                                          _stylePreset = preset;
                                          if (preset == '3d_studio') {
                                            _selectedSkillIds = {
                                              ..._selectedSkillIds,
                                              'builtin:3d-pbr-cinematic-engine',
                                            };
                                          }
                                        });
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: InkWell(
                                onTap: () async {
                                  final picked = await SkillsPickerSheet.show(
                                    context,
                                    initialSelectedIds: _selectedSkillIds,
                                  );
                                  if (picked != null && mounted) {
                                    setState(() => _selectedSkillIds = picked);
                                  }
                                },
                                borderRadius: BorderRadius.circular(12),
                                child: InputDecorator(
                                  decoration: fieldDeco('Editing Skills').copyWith(
                                    suffixIcon: Icon(Icons.arrow_drop_down_rounded, color: textSecondary),
                                  ),
                                  child: Text(
                                    '6 Base + ${_selectedSkillIds.length}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: textPrimary, fontSize: 13),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),

                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: _voiceMode,
                            isExpanded: true,
                            dropdownColor: surface,
                            style: TextStyle(color: textPrimary, fontSize: 13),
                            decoration: fieldDeco('Voiceover'),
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
                              dropdownColor: surface,
                              style: TextStyle(color: textPrimary, fontSize: 13),
                              decoration: fieldDeco('Voice Actor'),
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
                        style: TextStyle(color: textPrimary, fontSize: 12.5),
                        decoration: fieldDeco(
                          'Gemini Voice Mood (optional)',
                          hint: 'e.g. calm confident narrator, punchy energetic hook',
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _uploading || _submitting ? null : _pickAttachments,
                        icon: _uploading
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : Icon(Icons.attach_file_rounded, size: 18, color: AppTheme.success),
                        label: Text(
                          _uploading
                              ? 'Uploading (${(_uploadFraction * 100).round()}%)...'
                              : 'Attach Videos / Images / Voice (${_attachments.length})',
                          style: TextStyle(color: textPrimary),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: border),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                    if (_uploading) ...[
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: _uploadFraction > 0 ? _uploadFraction : null,
                          minHeight: 4,
                          backgroundColor: border,
                          color: AppTheme.success,
                        ),
                      ),
                    ],
                      Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Limits: 3 videos (300 MB ea) · 10 images (2 MB ea) · 5 audio (10 MB ea)',
                        style: TextStyle(fontSize: 11, color: textSecondary),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _enhanceMedia ? AppTheme.primary.withValues(alpha: 0.45) : border,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.auto_fix_high_rounded,
                                size: 18,
                                color: _enhanceMedia ? AppTheme.primary : textSecondary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Auto Enhance, Upscale & Voice Clean',
                                      style: TextStyle(
                                        color: textPrimary,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      _enhanceMedia
                                          ? 'Upscale video, remove voice noise & balance beauty'
                                          : 'Off — keep original footage quality & raw audio',
                                      style: TextStyle(color: textSecondary, fontSize: 11),
                                    ),
                                  ],
                                ),
                              ),
                              Switch.adaptive(
                                key: const Key('videoAgent.enhanceToggle'),
                                value: _enhanceMedia,
                                activeTrackColor: AppTheme.primary,
                                onChanged: (val) => setState(() => _enhanceMedia = val),
                              ),
                            ],
                          ),
                          if (_enhanceMedia) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Text(
                                  'Upscale:',
                                  style: TextStyle(color: textSecondary, fontSize: 11.5, fontWeight: FontWeight.w500),
                                ),
                                const SizedBox(width: 8),
                                ChoiceChip(
                                  key: const Key('videoAgent.upscale1080p'),
                                  label: const Text('1080p HD'),
                                  selected: _upscaleQuality == 'hd_1080',
                                  onSelected: (_) => setState(() => _upscaleQuality = 'hd_1080'),
                                  selectedColor: AppTheme.primary,
                                  backgroundColor: bg,
                                  side: BorderSide(color: _upscaleQuality == 'hd_1080' ? AppTheme.primary : border),
                                  labelStyle: TextStyle(
                                    color: _upscaleQuality == 'hd_1080' ? Colors.white : textPrimary,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                                const SizedBox(width: 6),
                                ChoiceChip(
                                  key: const Key('videoAgent.upscale2k'),
                                  label: const Text('2K QHD'),
                                  selected: _upscaleQuality == 'uhd_2k',
                                  onSelected: (_) => setState(() => _upscaleQuality = 'uhd_2k'),
                                  selectedColor: AppTheme.primary,
                                  backgroundColor: bg,
                                  side: BorderSide(color: _upscaleQuality == 'uhd_2k' ? AppTheme.primary : border),
                                  labelStyle: TextStyle(
                                    color: _upscaleQuality == 'uhd_2k' ? Colors.white : textPrimary,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                              ],
                            ),
                          ],
                        ],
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
                            label: Text(
                              '${a.category.toUpperCase()}: ${a.filename}',
                              style: TextStyle(fontSize: 11, color: textPrimary),
                            ),
                            backgroundColor: surface,
                            deleteIconColor: textSecondary,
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
                                label: Text(label, style: TextStyle(fontSize: 11, color: textPrimary)),
                                backgroundColor: surface,
                                deleteIconColor: textSecondary,
                                onDeleted: () => setState(() => _selectedSkillIds.remove(id)),
                              );
                            }).toList(),
                          );
                        },
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
                    ],
                  ],
                ],
              ),
            ),
          ),
          if (_activeJob == null) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                onPressed: _submitting ? null : _submit,
                icon: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.cloud_upload_rounded),
                label: Text(
                  _submitting ? 'Starting...' : 'Create Video',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SameScreenJobTracker extends ConsumerWidget {
  const _SameScreenJobTracker({
    required this.job,
    required this.onNewPrompt,
    required this.onJobUpdated,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    this.projectId,
  });

  final VideoRenderJob job;
  final VoidCallback onNewPrompt;
  final ValueChanged<VideoRenderJob> onJobUpdated;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final String? projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = job.isCompleted
        ? AppTheme.success
        : job.isFailed
            ? (job.isQuotaExhausted ? AppTheme.warning : AppTheme.error)
            : AppTheme.primary;
    final pct = job.progressPercent.clamp(0, 100);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: surface,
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
                  if (job.isActive)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$pct%',
                        style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                job.prompt,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: textPrimary, fontSize: 12.5),
              ),
              if (job.isActive) ...[
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: pct > 0 ? pct / 100.0 : null,
                    backgroundColor: border,
                    color: color,
                    minHeight: 6,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  job.progressMessage != null && job.progressMessage!.trim().isNotEmpty
                      ? humanizeTechnicalText(job.progressMessage!)
                      : 'Creating your video...',
                  style: TextStyle(color: textSecondary, fontSize: 12),
                ),
              ],
              if (job.isFailed && job.errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(errorText(job.errorMessage!), style: TextStyle(color: AppTheme.error, fontSize: 12.5)),
              ],
              if (job.canContinue) ...[
                const SizedBox(height: 12),
                Builder(
                  builder: (_) {
                    final isResuming = ref.watch(isActionInFlightProvider(jobResumeActionKey(job.id)));
                    return SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: ElevatedButton.icon(
                        onPressed: isResuming
                            ? null
                            : () async {
                                final optimistic = job.copyWith(
                                  status: 'QUEUED',
                                  progressPercent: job.progressPercent < 5 ? 5 : job.progressPercent,
                                  progressMessage: 'Resuming from checkpoint...',
                                  clearError: true,
                                );
                                onJobUpdated(optimistic);
                                final resumed = await resumeOrSwitchAccountForJob(context, ref, job);
                                if (resumed != null) {
                                  onJobUpdated(resumed);
                                } else {
                                  onJobUpdated(job);
                                }
                              },
                        icon: isResuming
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                              )
                            : Icon(job.isQuotaExhausted ? Icons.swap_horiz_rounded : Icons.play_circle_filled_rounded),
                        label: Text(
                          isResuming
                              ? 'Resuming...'
                              : job.isQuotaExhausted
                                  ? (job.hasSourceBundle ? 'Switch Account & Continue' : 'Switch Account & Retry')
                                  : (job.hasSourceBundle ? 'Continue From Checkpoint' : 'Retry Video'),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.warning,
                          foregroundColor: Colors.black,
                        ),
                      ),
                    );
                  },
                ),
              ],
                  if (job.isCompleted && job.outputVideoUrl != null) ...[
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: () => VideoRenderPlayerScreen.open(context, job),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Watch Video Now', style: TextStyle(fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.success,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => downloadVideoToGallery(context, job, ref: ref),
                        icon: const Icon(Icons.download_rounded, size: 17),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Download', maxLines: 1, softWrap: false),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: textPrimary,
                          minimumSize: const Size(0, 42),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => openSocialPostWithVideo(context, job, projectId: projectId),
                        icon: Icon(Icons.send_rounded, size: 17, color: AppTheme.primary),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Post Social', maxLines: 1, softWrap: false),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.primary,
                          minimumSize: const Size(0, 42),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        ),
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
          label: const Text('Create Another Video'),
        ),
      ],
    );
  }
}

class _QuotaWarningBanner extends StatelessWidget {
  const _QuotaWarningBanner({
    required this.account,
    required this.textPrimary,
    required this.onReconnect,
    required this.onOpenSettings,
  });

  final VideoAgentAccount account;
  final Color textPrimary;
  final VoidCallback onReconnect;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final resetLabel = account.quotaResetLabel;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.warning.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: AppTheme.warning, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${account.provider.displayName} credits exhausted'
                  '${resetLabel != null ? ' · Resets in $resetLabel' : ''}',
                  style: TextStyle(color: AppTheme.warning, fontSize: 12.5, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Switch to another engine or link a fresh ID so your next render starts immediately.',
            style: TextStyle(color: textPrimary, fontSize: 11.5),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: onReconnect,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.warning,
                  side: BorderSide(color: AppTheme.warning),
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                child: const Text('Link New ID', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 12)),
              ),
              TextButton(
                onPressed: onOpenSettings,
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.primary,
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                child: const Text('View Credits', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
