import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/billing/plan_access_guard.dart';
import '../../core/media/social_media_image_prep.dart';
import '../../core/native_engine/media_engine_service.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/ai_command_edit_bar.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../data/models/engagement_rule.dart';
import '../../data/models/platform.dart';
import '../../data/models/project.dart';
import '../../data/models/social_account.dart';
import '../../data/models/social_post.dart';
import '../../data/models/vault_item.dart';
import '../library/library_asset_picker_sheet.dart';
import '../projects/project_provider.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/video_job_actions.dart';
import 'platform_post_preview.dart';
import 'post_providers.dart';

/// Single-screen post composer with a final Schedule & Auto-DM Bottom Sheet.
class PostComposerScreen extends ConsumerWidget {
  const PostComposerScreen({
    super.key,
    this.postId,
    this.projectId,
    this.date,
    this.calendarId,
    this.pieceId,
    this.prefill,
  });

  final String? postId;
  final String? projectId;
  final DateTime? date;
  final String? calendarId;
  final String? pieceId;

  /// Initial caption/title/hook, e.g. from a calendar piece, video studio export, or content idea.
  final Json? prefill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (postId != null) {
      final post = ref.watch(postDetailProvider(postId!));
      return Scaffold(
        appBar: AppBar(title: const Text('Edit post')),
        body: AsyncBody<SocialPost>(
          value: post,
          onRetry: () => ref.invalidate(postDetailProvider(postId!)),
          builder: (p) => _ProjectLoader(
            projectId: p.projectId,
            builder: (project) => _ComposerForm(project: project, existing: p),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('New post')),
      body: _ProjectLoader(
        projectId: projectId ?? ref.watch(activeProjectProvider).valueOrNull?.id,
        builder: (project) => _ComposerForm(
          project: project,
          date: date,
          calendarId: calendarId,
          pieceId: pieceId,
          prefill: prefill ?? {},
        ),
      ),
    );
  }
}

class _ProjectLoader extends ConsumerWidget {
  const _ProjectLoader({required this.projectId, required this.builder});
  final String? projectId;
  final Widget Function(Project? project) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = projectId;
    if (id == null) return builder(null);
    return AsyncBody<ProjectDetail>(
      value: ref.watch(projectDetailProvider(id)),
      onRetry: () => ref.invalidate(projectDetailProvider(id)),
      builder: (d) => builder(d.project),
    );
  }
}

class _ComposerForm extends ConsumerStatefulWidget {
  const _ComposerForm({
    required this.project,
    this.existing,
    this.date,
    this.calendarId,
    this.pieceId,
    this.prefill = const {},
  });

  final Project? project;
  final SocialPost? existing;
  final DateTime? date;
  final String? calendarId;
  final String? pieceId;
  final Json prefill;

  @override
  ConsumerState<_ComposerForm> createState() => _ComposerFormState();
}

class _ComposerFormState extends ConsumerState<_ComposerForm> {
  late final SocialPost? _p = widget.existing;

  late final _title = TextEditingController(
    text: _p?.title ??
        (() {
          final pre = jStr(widget.prefill['title']) ?? '';
          return looksLikeRenderDirectivePrompt(pre) ? '' : pre;
        })(),
  );
  late final _content = TextEditingController(
    text: _p?.content ??
        (() {
          final pre = jStr(widget.prefill['content']) ?? '';
          return looksLikeRenderDirectivePrompt(pre) ? '' : pre;
        })(),
  );
  late final _hook = TextEditingController(text: _p?.hook ?? jStr(widget.prefill['hook']) ?? '');
  late final _firstComment = TextEditingController(text: _p?.firstComment ?? '');
  Map<String, String>? _prevCaptionBackup;
  bool _generatingSocialCopy = false;
  bool _userEditedTitle = false;
  bool _userEditedCaption = false;
  late DateTime? _scheduledFor = _p?.scheduledFor ?? widget.date;
  static const String _visibility = 'public';

  late final Set<SocialPlatform> _platforms = {
    ...?_p?.platforms,
    ...jStrList(widget.prefill['platforms']).map(SocialPlatform.parse).where((p) => p != SocialPlatform.unknown),
  };

  late final Map<SocialPlatform, String> _platformFormat = {
    for (final v in _p?.variants ?? const <PostVariant>[])
      if (v.platformMeta['format'] != null)
        v.platform: v.platformMeta['format'].toString()
      else if (v.platformMeta['isShort'] == true)
        v.platform: 'short'
      else if (v.platformMeta['instagramFormat'] != null)
        v.platform: v.platformMeta['instagramFormat'].toString()
      else if (v.platformMeta['facebookFormat'] != null)
        v.platform: v.platformMeta['facebookFormat'].toString(),
  };

  late final Map<SocialPlatform, TextEditingController> _variantText = {
    for (final v in _p?.variants ?? const <PostVariant>[]) v.platform: TextEditingController(text: v.customContent ?? ''),
  };

  late final Map<SocialPlatform, TextEditingController> _variantTitle = {
    for (final v in _p?.variants ?? const <PostVariant>[])
      if (v.platformMeta['title'] != null) v.platform: TextEditingController(text: v.platformMeta['title'].toString()),
  };

  late final Map<SocialPlatform, String?> _selectedAccount = {
    for (final v in _p?.variants ?? const <PostVariant>[])
      if (v.socialAccountId != null) v.platform: v.socialAccountId,
  };

  late final List<String> _mediaUrls = [...?_p?.mediaUrls, ...jStrList(widget.prefill['mediaUrls'])];

  static bool _isVideoUrl(String url) {
    final lower = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.m4v') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.mkv') ||
        lower.contains('/video/') ||
        lower.contains('video=true') ||
        lower.contains('format=video');
  }

  /// Automatically deduces media type from attached files:
  /// - 0 files: 'text' (or prefill/existing if editing)
  /// - 1 video file: 'video'
  /// - 1 image file: 'image'
  /// - 2+ files (photos or mixed video + photos): 'carousel'
  String get _detectedMediaType {
    if (_mediaUrls.isEmpty) {
      return _p?.mediaType ?? jStr(widget.prefill['mediaType']) ?? 'video';
    }
    final hasVideo = _mediaUrls.any(_isVideoUrl);
    if (_mediaUrls.length == 1) {
      return hasVideo ? 'video' : 'image';
    }
    return 'carousel';
  }

  String get _mediaType => _detectedMediaType;

  bool get _hasAnyVideo => _mediaUrls.any(_isVideoUrl) || (_mediaUrls.isEmpty && _detectedMediaType == 'video');
  bool get _isImageOnly => _mediaUrls.isNotEmpty && !_mediaUrls.any(_isVideoUrl);

  bool _isFormatSupportedForMedia(SocialPlatform platform, String formatId) {
    if (_isImageOnly) {
      return switch (platform) {
        SocialPlatform.youtube => formatId == 'community',
        SocialPlatform.instagram => formatId == 'post' || formatId == 'story',
        SocialPlatform.facebook => formatId == 'post',
        SocialPlatform.linkedin => true,
        _ => true,
      };
    }
    return true;
  }

  String _effectiveFormatFor(SocialPlatform platform) {
    final configured = _platformFormat[platform];
    if (configured != null && _isFormatSupportedForMedia(platform, configured)) return configured;
    final m = _detectedMediaType;
    switch (platform) {
      case SocialPlatform.youtube:
        return m == 'video' ? 'short' : (m == 'image' || m == 'carousel' || m == 'text' ? 'community' : 'video');
      case SocialPlatform.instagram:
        return m == 'video' ? 'reel' : 'post';
      case SocialPlatform.facebook:
        return m == 'video' ? 'reel' : 'post';
      default:
        return 'post';
    }
  }

  String _formatDisplayName(SocialPlatform platform, String format) {
    switch (platform) {
      case SocialPlatform.youtube:
        return format == 'short' ? 'Short' : format == 'community' ? 'Community' : 'Video';
      case SocialPlatform.instagram:
        return format == 'reel' ? 'Reel' : format == 'story' ? 'Story' : 'Post';
      case SocialPlatform.facebook:
        return format == 'reel' ? 'Reel' : 'Post';
      default:
        return 'Post';
    }
  }
  bool _saving = false;
  double? _uploadProgress;

  // 180 Engagement Automation (Auto DM & Comment)
  bool _enableEngagement = false;
  String? _selectedRuleId;
  EngagementRule? _existingFunnel;
  List<EngagementRule> _projectRules = const [];
  bool _loadingRules = false;

  static String mimeTypeForPath(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.heic') || lower.endsWith('.heif')) return 'image/heic';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.webm')) return 'video/webm';
    return 'video/mp4';
  }

  @override
  void initState() {
    super.initState();
    if (_p != null) _loadExistingFunnel(_p.id);
    _loadProjectRules();
    final videoJobId = jStr(widget.prefill['videoJobId']);
    final prefillHadDirective = looksLikeRenderDirectivePrompt(jStr(widget.prefill['title'])) ||
        looksLikeRenderDirectivePrompt(jStr(widget.prefill['content']));
    if (_p == null &&
        videoJobId != null &&
        videoJobId.isNotEmpty &&
        (prefillHadDirective || _title.text.trim().isEmpty || _content.text.trim().isEmpty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _generateVideoSocialCopy(videoJobId, force: prefillHadDirective);
      });
    }
    // Opened from a Studio export or Shared Content Carousel slide generator.
    final multiLocal = jStrList(widget.prefill['localMediaPaths']);
    final singleLocal = jStr(widget.prefill['localMediaPath']);
    final pendingPaths = multiLocal.isNotEmpty
        ? multiLocal
        : (singleLocal != null && singleLocal.isNotEmpty ? [singleLocal] : const <String>[]);
    if (_p == null && pendingPaths.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        double? lockedAspect;
        for (final path in pendingPaths) {
          if (!mounted) break;
          final uploaded = await _uploadLocal(
            XFile(path, mimeType: mimeTypeForPath(path)),
            forceAspect: pendingPaths.length > 1 ? (lockedAspect ?? SocialMediaImagePrep.defaultCarouselAspect) : null,
          );
          lockedAspect ??= uploaded?.aspectRatio;
        }
      });
    }
  }

  Future<void> _generateVideoSocialCopy(String videoJobId, {bool force = false}) async {
    if (!mounted || _generatingSocialCopy) return;
    setState(() => _generatingSocialCopy = true);
    try {
      final pid = widget.project?.id ?? jStr(widget.prefill['projectId']);
      final copy = await ref.read(videoAgentApiProvider).generateSocialCopy(
            videoJobId,
            projectId: pid,
            force: force,
          );
      if (!mounted) return;
      setState(() {
        if ((force || (!_userEditedTitle && _title.text.trim().isEmpty)) && copy.title.isNotEmpty) {
          _title.text = copy.title;
        }
        if ((force || (!_userEditedCaption && _content.text.trim().isEmpty)) && copy.caption.isNotEmpty) {
          _content.text = copy.caption;
        }
      });
    } catch (_) {
      // Non-fatal: creator can type or tap AI bar manually
    } finally {
      if (mounted) setState(() => _generatingSocialCopy = false);
    }
  }

  Future<void> _loadProjectRules() async {
    final pid = widget.project?.id;
    if (pid == null) return;
    if (mounted) setState(() => _loadingRules = true);
    try {
      final rules = await ref.read(socialApiProvider).listEngagementRules(projectId: pid);
      if (!mounted) return;
      setState(() {
        _projectRules = rules;
        _loadingRules = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingRules = false);
    }
  }

  Future<void> _loadExistingFunnel(String postId) async {
    try {
      final rules = await ref.read(socialApiProvider).listEngagementRules(postId: postId);
      final rule = rules.where((r) => r.postId == postId).firstOrNull;
      if (rule == null || !mounted) return;
      setState(() {
        _existingFunnel = rule;
        _selectedRuleId = rule.id;
        _enableEngagement = rule.status == 'active';
      });
    } catch (_) {}
  }

  /// Attaches or pauses the chosen Auto-DM & Comment automation for [postId].
  Future<Object?> _syncFunnel(String postId, String? projectId) async {
    final api = ref.read(socialApiProvider);
    final existing = _existingFunnel;
    try {
      if (!_enableEngagement) {
        if (existing != null && existing.status == 'active') {
          await api.updateEngagementRule(existing.id, {'status': 'paused'});
        }
        return null;
      }
      final chosenId = _selectedRuleId ?? existing?.id;
      if (chosenId != null && chosenId.isNotEmpty) {
        await api.updateEngagementRule(chosenId, {
          'postId': postId,
          'platformMediaId': null,
          'status': 'active',
        });
      }
      return null;
    } catch (e) {
      return e;
    }
  }

  Set<SocialPlatform> _publishedPlatformsForCurrentVideo() {
    final vid = _mediaUrls.where(_isVideoUrl).firstOrNull?.split('?').first.trim();
    final pid = widget.project?.id ?? _p?.projectId;
    if (vid == null || vid.isEmpty || pid == null) return const {};
    final posts = ref.read(projectPostsProvider(PostQuery(projectId: pid))).valueOrNull ?? const <SocialPost>[];
    final published = <SocialPlatform>{};
    for (final existing in posts) {
      if (_p != null && existing.id == _p.id) continue;
      final ev = (existing.finalVideoUrl ?? existing.mediaUrls.where(_isVideoUrl).firstOrNull ?? '')
          .split('?')
          .first
          .trim();
      if (ev != vid) continue;
      for (final v in existing.variants) {
        if (v.status == 'published' || v.status == 'delivered') {
          published.add(v.platform);
        }
      }
    }
    return published;
  }

  @override
  void dispose() {
    for (final c in [
      _title,
      _content,
      _hook,
      _firstComment,
      ..._variantText.values,
      ..._variantTitle.values,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<DateTime?> _pickScheduleOnSheet(StateSetter sheetSetState) async {
    final ok = await guardPlanFeature(
      context,
      ref,
      featureKey: 'auto_post',
      title: 'Direct Auto-Posting & Scheduling Locked',
      message:
          'Direct scheduling and auto-publishing unlock on Creator (₹999/mo) and Pro (₹1,499/mo). You can still save drafts and share manually.',
    );
    if (!ok || !mounted) return null;
    final now = DateTime.now();
    final initial = _scheduledFor ?? now.add(const Duration(days: 1));
    final d = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 730)),
    );
    if (d == null || !mounted) return null;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (t == null || !mounted) return null;
    final next = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    setState(() => _scheduledFor = next);
    sheetSetState(() {});
    return next;
  }

  Future<void> _showMediaPickerSheet() async {
    final picker = ImagePicker();
    showModalBottomSheet<void>(
      context: context,
    useRootNavigator: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Add Media',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 4),
              Text(
                'Upload photos or video. System automatically detects formats & carousels.',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 16),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                tileColor: AppTheme.surface,
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppTheme.success.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.folder_copy_rounded, color: AppTheme.success),
                ),
                title: const Text('Select from Library', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: const Text('Attach photos & videos from your local Library', style: TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final selected = await LibraryAssetPickerSheet.show(
                    context,
                    allowedTypes: const {VaultItemType.image, VaultItemType.video},
                    multiSelect: true,
                    title: 'Select Post Media from Library',
                  );
                  if (!mounted || selected == null || selected.isEmpty) return;
                  for (final it in selected) {
                    if (!mounted) return;
                    final cloudUrl = (it.r2Url != null && it.r2Url!.isNotEmpty)
                        ? it.r2Url!
                        : (it.hlsMasterUrl != null && it.hlsMasterUrl!.isNotEmpty ? it.hlsMasterUrl! : null);
                    if (cloudUrl != null) {
                      setState(() => _mediaUrls.add(cloudUrl));
                    } else if (it.localPath != null && it.localPath!.isNotEmpty) {
                      await _uploadLocal(XFile(it.localPath!, name: it.resolveUploadFileSpec().uploadFilename));
                    }
                  }
                },
              ),
              const SizedBox(height: 8),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                tileColor: AppTheme.surface,
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.photo_library_rounded, color: AppTheme.primary),
                ),
                title: const Text('Photos & Images', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: const Text('Select single photo or multiple images for a carousel', style: TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final List<XFile> files = await picker.pickMultiImage();
                  if (files.isEmpty || !mounted) return;
                  double? lockedAspect;
                  final isMulti = files.length > 1 || _mediaUrls.isNotEmpty;
                  for (final f in files) {
                    if (!mounted) return;
                    final prep = await _uploadLocal(
                      f,
                      forceAspect: isMulti ? (lockedAspect ?? SocialMediaImagePrep.defaultCarouselAspect) : null,
                    );
                    lockedAspect ??= prep?.aspectRatio;
                  }
                },
              ),
              const SizedBox(height: 8),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                tileColor: AppTheme.surface,
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppTheme.accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.videocam_rounded, color: AppTheme.accent),
                ),
                title: const Text('Video', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: const Text('Reels, Shorts, long-form videos, or video carousels', style: TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final XFile? file = await picker.pickVideo(source: ImageSource.gallery);
                  if (file == null || !mounted) return;
                  await _uploadLocal(file);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Uploads one local file (picked, or the video/carousel just exported) and attaches it to the post.
  /// Images are automatically converted to compliant JPEG within `[4:5, 1.91:1]` (and harmonized to slide 1
  /// for carousels) so Instagram, Facebook, and LinkedIn accept them cleanly.
  Future<PreparedSocialImage?> _uploadLocal(XFile file, {double? forceAspect}) async {
    setState(() => _uploadProgress = 0);
    PreparedSocialImage? prepared;
    String? tempCompressedPath;
    String targetPath = file.path;
    String targetName = file.name;
    List<int>? bytes;
    try {
      if (kIsWeb) {
        bytes = await file.readAsBytes();
        if (!mounted) return null;
      } else if (SocialMediaImagePrep.isImagePath(file.path)) {
        prepared = await SocialMediaImagePrep.prepareForUpload(
          file.path,
          forceAspect: forceAspect,
        );
        targetPath = prepared.path;
        targetName = targetPath.split(RegExp(r'[/\\]')).lastOrNull ?? file.name;
      } else if (RegExp(r'\.(mp4|mov|m4v|webm|mkv|3gp)$', caseSensitive: false).hasMatch(file.path)) {
        final srcFile = File(file.path);
        const maxScheduleVideoBytes = 50 * 1024 * 1024;
        if (await srcFile.exists() && await srcFile.length() > maxScheduleVideoBytes) {
          final tmpDir = await getTemporaryDirectory();
          final outPath = '${tmpDir.path}/trimqa_sched_${DateTime.now().microsecondsSinceEpoch}.mp4';
          final comp = await MediaEngineService.compressVideoForUpload(
            sourcePath: file.path,
            destPath: outPath,
            maxBytes: 48 * 1024 * 1024,
            maxChunks: 1,
            onProgress: (p) {
              if (mounted) setState(() => _uploadProgress = (p * 0.45).clamp(0.0, 0.45));
            },
          );
          if (comp.paths.isNotEmpty) {
            tempCompressedPath = comp.paths.first;
            targetPath = comp.paths.first;
            targetName = targetName.replaceAll(RegExp(r'\.[^.]+$'), '.mp4');
          }
        }
      }
      if (!mounted) return null;
      final url = await guarded(
        context,
        () => ref.read(socialApiProvider).uploadFile(
          targetPath,
          fileBytes: bytes,
          filename: targetName,
          onProgress: (s, t) {
            if (mounted && t > 0) {
              final uploadFrac = s / t;
              final scaled = tempCompressedPath != null ? 0.45 + uploadFrac * 0.55 : uploadFrac;
              setState(() => _uploadProgress = scaled.clamp(0.0, 1.0));
            }
          },
        ),
      );
      if (!mounted) return null;
      setState(() {
        _uploadProgress = null;
        if (url != null) _mediaUrls.add(url);
      });
      return prepared;
    } finally {
      if (tempCompressedPath != null) {
        try {
          await File(tempCompressedPath).delete();
        } catch (_) {}
      }
      if (mounted && _uploadProgress != null) {
        setState(() => _uploadProgress = null);
      }
    }
  }

  List<String> _restrictedHits(List<String> forbidden) {
    final text = '${_title.text} ${_content.text} ${_hook.text}'.toLowerCase();
    return forbidden.where((w) => w.trim().isNotEmpty && text.contains(w.toLowerCase())).toList();
  }

  /// What was auto-copied into a platform's fields; an untouched copy keeps following the main title/caption.
  final Map<SocialPlatform, String> _copiedCaption = {};
  final Map<SocialPlatform, String> _copiedTitle = {};

  static String _clampYouTubeTitle(String raw) {
    final clean = raw.split(RegExp(r'\r?\n')).map((l) => l.trim()).firstWhere((l) => l.isNotEmpty, orElse: () => '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.length <= 100) return clean;
    final cut = clean.substring(0, 99);
    final sp = cut.lastIndexOf(' ');
    final prefix = sp >= 50 ? cut.substring(0, sp) : cut;
    return '${prefix.trimRight()}…';
  }

  /// The platform's own text, or null when it should inherit the main field (empty, or the untouched copy).
  String? _ownText(TextEditingController? c, String? copied, String main) {
    final v = c?.text.trim() ?? '';
    return v.isEmpty || v == main || v == copied ? null : v;
  }

  void _openPlatformCustomization(SocialPlatform platform) {
    final availableAccounts = (widget.project?.socialAccounts ?? [])
        .where((a) => a.platform == platform && a.isActive)
        .toList();
    if (availableAccounts.isEmpty) {
      _promptConnectPlatform(platform);
      return;
    }

    final captionCtrl = _variantText.putIfAbsent(platform, TextEditingController.new);
    // Refresh an untouched copy so the sheet shows the current main caption/title.
    if (_ownText(captionCtrl, _copiedCaption[platform], _content.text.trim()) == null && _content.text.trim().isNotEmpty) {
      captionCtrl.text = _content.text.trim();
      _copiedCaption[platform] = captionCtrl.text;
    }
    final titleCtrl = _variantTitle.putIfAbsent(platform, TextEditingController.new);
    if (_ownText(titleCtrl, _copiedTitle[platform], _title.text.trim()) == null && _title.text.trim().isNotEmpty) {
      titleCtrl.text = _title.text.trim();
      _copiedTitle[platform] = titleCtrl.text;
    }

    final currentAccId = _selectedAccount[platform] ??
        availableAccounts.where((a) => a.isDefault).firstOrNull?.id ??
        availableAccounts.firstOrNull?.id;

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _PlatformCustomizationSheet(
        platform: platform,
        globalTitle: _title.text.trim(),
        globalCaption: _content.text.trim(),
        customCaptionController: captionCtrl,
        customTitleController: titleCtrl,
        selectedFormat: _effectiveFormatFor(platform),
        detectedMediaType: _detectedMediaType,
        isImageOnly: _isImageOnly,
        hasAnyVideo: _hasAnyVideo,
        mediaCount: _mediaUrls.length,
        availableAccounts: availableAccounts,
        selectedAccountId: currentAccId,
        onAccountChanged: (newAccountId) {
          setState(() => _selectedAccount[platform] = newAccountId);
        },
        onFormatChanged: (newFormat) {
          setState(() => _platformFormat[platform] = newFormat);
        },
        onSaved: () {
          setState(() => _platforms.add(platform));
          Navigator.pop(ctx);
        },
        onRemoved: () {
          setState(() {
            _platforms.remove(platform);
            _platformFormat.remove(platform);
            _selectedAccount.remove(platform);
          });
          Navigator.pop(ctx);
        },
      ),
    );
  }

  Future<void> _promptConnectPlatform(SocialPlatform platform) async {
    final project = widget.project;
    final goConnect = await AppBottomSheet.show<bool>(
      context: context,
      title: 'Connect ${platform.label} first',
      icon: PlatformBrandIcon(platform: platform, size: 22),
      actionsBuilder: (sheetCtx) => [
        OutlinedButton(
          onPressed: () => Navigator.pop(sheetCtx, false),
          child: const Text('Cancel'),
        ),
        const SizedBox(width: 10),
        FilledButton(
          onPressed: () => Navigator.pop(sheetCtx, true),
          child: Text('Connect ${platform.label}'),
        ),
      ],
      child: Text(
        'No ${platform.label} account is connected to this workspace yet. Connect your ${platform.label} account to select and publish to it.',
        style: TextStyle(fontSize: 13.5, color: AppTheme.textSecondary, height: 1.45),
      ),
    );
    if (goConnect == true && mounted && project != null) {
      context.push('/projects/${project.id}/accounts');
    }
  }

  void _showPreview() {
    final accounts = widget.project?.socialAccounts ?? const <SocialAccount>[];
    final captionsMap = <SocialPlatform, String>{};
    final titlesMap = <SocialPlatform, String>{};
    final formatsMap = <SocialPlatform, String>{};
    final handlesMap = <SocialPlatform, String>{};

    for (final p in SocialPlatform.connectable) {
      final ownCap = _ownText(_variantText[p], _copiedCaption[p], _content.text.trim());
      if (ownCap != null) captionsMap[p] = ownCap;
      final ownTit = _ownText(_variantTitle[p], _copiedTitle[p], _title.text.trim());
      if (ownTit != null) titlesMap[p] = ownTit;
      formatsMap[p] = _effectiveFormatFor(p);
      final acc = accounts.where((a) => a.id == _selectedAccount[p]).firstOrNull ??
          accounts.where((a) => a.platform == p && a.isDefault).firstOrNull ??
          accounts.where((a) => a.platform == p).firstOrNull;
      if (acc != null) {
        handlesMap[p] = (acc.username != null && acc.username!.isNotEmpty) ? acc.username! : acc.accountName;
      }
    }

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.88,
        maxChildSize: 0.95,
        builder: (_, scroll) => SingleChildScrollView(
          controller: scroll,
          padding: const EdgeInsets.only(bottom: 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 10),
              const Center(child: AppSheetGrabHandle()),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    Icon(Icons.devices_rounded, color: AppTheme.primary),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('Live Cross-Platform Preview', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    ),
                  ],
                ),
              ),
              PlatformPostPreview(
                caption: _content.text,
                title: _title.text.isNotEmpty ? _title.text : null,
                mediaUrls: _mediaUrls,
                mediaType: _mediaType,
                selectedPlatform: _platforms.isNotEmpty ? _platforms.first : SocialPlatform.instagram,
                accountName: widget.project?.name ?? 'Your Account',
                platformCaptions: captionsMap,
                platformTitles: titlesMap,
                platformFormats: formatsMap,
                platformHandles: handlesMap,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_content.text.trim().isEmpty) {
      showError(context, 'The caption cannot be empty.');
      return;
    }
    if (_platforms.isEmpty) {
      showError(context, 'Please select at least one social channel to publish to.');
      return;
    }

    if (_scheduledFor != null) {
      final ok = await guardPlanFeature(
        context,
        ref,
        featureKey: 'auto_post',
        title: 'Direct Auto-Posting & Scheduling Locked',
        message:
            'Direct scheduling and auto-publishing unlock on Creator (₹999/mo) and Pro (₹1,499/mo). Clear the schedule to save as a draft instead.',
      );
      if (!ok || !mounted) return;
    }

    setState(() => _saving = true);
    final project = widget.project;
    final metadata = compact({
      ...?_p?.metadata,
      'hook': _hook.text.trim().isEmpty ? null : _hook.text.trim(),
      'visibility': _visibility,
      'firstComment': _firstComment.text.trim().isEmpty ? null : _firstComment.text.trim(),
      'carouselPdfUrl': _p?.metadata['carouselPdfUrl'] ?? jStr(widget.prefill['carouselPdfUrl']),
      'carouselSessionId': _p?.metadata['carouselSessionId'] ?? jStr(widget.prefill['carouselSessionId']),
    });

    final body = compact({
      'title': _title.text.trim().isEmpty ? null : _title.text.trim(),
      'content': _content.text.trim(),
      'mediaType': _mediaType,
      'mediaUrls': _mediaUrls,
      'scheduledFor': isoOrNull(_scheduledFor),
      'metadata': metadata,
      'variants': [
        for (final p in _platforms)
          PostVariant(
            platform: p,
            // '' = use the main caption (also when the platform copy was never edited).
            customContent: _ownText(_variantText[p], _copiedCaption[p], _content.text.trim()) ?? '',
            firstComment: metadata['firstComment'] as String?,
            socialAccountId: _selectedAccount[p],
            platformMeta: p == SocialPlatform.youtube
                    ? () {
                        final rawYtTitle = _ownText(_variantTitle[p], _copiedTitle[p], _title.text.trim()) != null
                            ? _variantTitle[p]!.text.trim()
                            : _title.text.trim();
                        final clampedTitle = rawYtTitle.isNotEmpty ? _clampYouTubeTitle(rawYtTitle) : null;
                        final fmt = _effectiveFormatFor(p);
                        return compact({
                          'title': clampedTitle,
                          'visibility': _visibility,
                          'format': fmt,
                          'isShort': fmt == 'short' ? true : null,
                        });
                      }()
                    : p == SocialPlatform.instagram
                        ? (_platformFormat[p] != null
                            ? <String, dynamic>{
                                'format': _platformFormat[p]!,
                                'instagramFormat': _platformFormat[p]!,
                              }
                            : const <String, dynamic>{})
                        : p == SocialPlatform.facebook
                            ? (_platformFormat[p] != null
                                ? <String, dynamic>{
                                    'format': _platformFormat[p]!,
                                    'facebookFormat': _platformFormat[p]!,
                                  }
                                : const <String, dynamic>{})
                            : const <String, dynamic>{},
          ).toCreateJson(),
      ],
      if (_p == null) ...{
        'projectId': project?.id,
        'calendarId': widget.calendarId,
        'calendarPieceId': widget.pieceId,
      },
    });

    final api = ref.read(socialApiProvider);
    final outcome = await guarded(context, () => _p == null ? api.createPost(body) : api.updatePost(_p.id, body));
    if (!mounted) return;
    setState(() => _saving = false);
    if (outcome == null) return;
    showMutation(context, outcome, _p == null ? 'Post created' : 'Post saved');
    if (project != null) ref.refreshProjectData(project.id);
    if (_p != null) {
      final funnelError = await _syncFunnel(_p.id, project?.id);
      if (!mounted) return;
      if (funnelError != null) showError(context, 'Post saved, but the comment automation was not: ${errorText(funnelError)}');
      ref.refreshPost(_p.id, projectId: project?.id);
      context.pop();
      return;
    }

    final created = jMapOrNull(outcome.data?['post']);
    final id = _p?.id ?? (created == null ? null : jStr(created['id']));

    if (id != null) {
      final funnelError = await _syncFunnel(id, project?.id);
      if (mounted && funnelError != null) {
        showError(context, 'Post created, but the comment automation was not: ${errorText(funnelError)}. Open the post to try again.');
      }
    }

    ref.invalidate(projectPostsProvider);
    if (!mounted) return;
    if (id != null && _p == null) {
      context.pushReplacement('/posts/$id');
    } else {
      context.pop();
    }
  }

  Widget _buildMediaStatusBadge() {
    if (_mediaUrls.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white10),
        ),
        child: Row(
          children: [
            Icon(Icons.auto_awesome_rounded, size: 14, color: AppTheme.textSecondary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Auto-detect: Attach photos or a video to automatically set post format.',
                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
            ),
          ],
        ),
      );
    }

    final type = _detectedMediaType;
    final isVideo = type == 'video';
    final isCarousel = type == 'carousel';

    final Color badgeColor = isVideo
        ? AppTheme.accent
        : isCarousel
            ? AppTheme.accentBlue
            : AppTheme.primary;
    final IconData badgeIcon = isVideo
        ? Icons.videocam_rounded
        : isCarousel
            ? Icons.view_carousel_rounded
            : Icons.image_rounded;
    final String label = isVideo
        ? 'Video detected (1 video) • Reels & Shorts: 9:16 · YT Video: 16:9'
        : isCarousel
            ? 'Carousel detected (${_mediaUrls.length} files) • Auto-fit 4:5 (1080×1350) JPEG for IG, FB & LI'
            : 'Single Photo detected • Auto-fit 4:5–1.91:1 JPEG for IG, FB & LI';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: badgeColor.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(badgeIcon, size: 16, color: badgeColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: badgeColor),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final project = widget.project;
    final accounts = project?.socialAccounts ?? [];
    final voice = project == null ? null : ref.watch(brandVoiceProvider(project.id)).valueOrNull;
    final hits = _restrictedHits(voice?.forbiddenWords ?? []);

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
            children: [
              if (project != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      Icon(Icons.folder_rounded, size: 16, color: AppTheme.textSecondary),
                      const SizedBox(width: 6),
                      Text(
                        'Project: ',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.textSecondary),
                      ),
                      Expanded(
                        child: Text(
                          project.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ),

                if (_generatingSocialCopy) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.primary),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Analyzing your video & writing SEO title + caption...',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // Post Title (Universal)
                TextField(
                  controller: _title,
                  onChanged: (_) => _userEditedTitle = true,
                  decoration: fieldDecoration(
                    'Title (internal & video title)',
                    hint: 'e.g. 5 AI Video Tricks That Tripled My Engagement',
                  ),
                ),
                const SizedBox(height: 12),

                // Main Caption (Universal)
                TextField(
                  controller: _content,
                  minLines: 5,
                  maxLines: 12,
                  onChanged: (_) {
                    _userEditedCaption = true;
                    setState(() {});
                  },
                  decoration: fieldDecoration(
                    'Caption *',
                    hint: 'Write your post caption or video description...',
                    helper: '${_content.text.characters.length} characters',
                  ),
                ),
                const SizedBox(height: 10),
                AiCommandEditBar(
                  projectId: widget.project?.id,
                  contentType: 'text_post',
                  hintText: 'Ask AI: "Write in Hinglish", "Shorten", "Better hook"...',
                  getCurrentContent: () => {
                    'title': _title.text,
                    'content': _content.text,
                  },
                  canUndo: _prevCaptionBackup != null,
                  onUndo: () {
                    final b = _prevCaptionBackup;
                    if (b != null) {
                      setState(() {
                        _title.text = b['title'] ?? '';
                        _content.text = b['content'] ?? '';
                        _prevCaptionBackup = null;
                      });
                    }
                  },
                  onTransformed: (updated, _) {
                    _prevCaptionBackup = {'title': _title.text, 'content': _content.text};
                    setState(() {
                      if (updated['title'] != null && updated['title'].toString().isNotEmpty) {
                        _title.text = updated['title'].toString();
                      }
                      if (updated['content'] != null) {
                        final tags = updated['hashtags'] is List ? (updated['hashtags'] as List).join(' ') : '';
                        _content.text = tags.isNotEmpty
                            ? '${updated['content'].toString().trim()}\n\n$tags'
                            : updated['content'].toString();
                      }
                    });
                  },
                ),

                if (hits.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  StatusChip(
                    label: 'Restricted brand words: ${hits.join(', ')}',
                    color: AppTheme.error,
                    icon: Icons.block_rounded,
                  ),
                ],

                if (voice != null && voice.defaultHashtags.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final h in voice.defaultHashtags)
                        ActionChip(
                          label: Text(h, style: const TextStyle(fontSize: 12)),
                          onPressed: () => setState(() => _content.text = '${_content.text.trimRight()} $h'),
                        ),
                    ],
                  ),
                ],

                const SizedBox(height: 16),

                // Media Attachment with Auto-Detection
                SectionHeader(
                  'Media Files',
                  trailing: TextButton.icon(
                    onPressed: _uploadProgress != null ? null : _showMediaPickerSheet,
                    icon: const Icon(Icons.add_photo_alternate_rounded, size: 16),
                    label: const Text('Add Media'),
                  ),
                ),
                const SizedBox(height: 4),
                _buildMediaStatusBadge(),
                const SizedBox(height: 8),
                for (final url in _mediaUrls)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(_isVideoUrl(url) ? Icons.movie_rounded : Icons.image_rounded, color: AppTheme.primary),
                    ),
                    title: Text(
                      Uri.tryParse(url)?.pathSegments.lastOrNull ?? url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => setState(() => _mediaUrls.remove(url)),
                    ),
                  ),
                if (_uploadProgress != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: LinearProgressIndicator(value: _uploadProgress),
                  ),

                const SizedBox(height: 16),

                // Channels & Customization Tiles
                SectionHeader(
                  'Target Channels',
                  trailing: TextButton.icon(
                    onPressed: _showPreview,
                    icon: const Icon(Icons.remove_red_eye_rounded, size: 16),
                    label: const Text('Live Preview'),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Select platforms to post to. Tap a channel to customize platform-specific title, description, or format (Reels, Shorts, Community).',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 12),

                // Connected Channels Only (adaptive width)
                () {
                  final connectedPlatforms = SocialPlatform.connectable
                      .where((p) => accounts.any((a) => a.platform == p && a.isActive))
                      .toList();
                  if (connectedPlatforms.isEmpty) {
                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.hub_rounded, color: AppTheme.primary, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'No social accounts connected on this project yet.',
                              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                            ),
                          ),
                          TextButton(
                            onPressed: widget.project == null
                                ? null
                                : () => context.push('/projects/${widget.project!.id}/accounts'),
                            child: const Text('Connect'),
                          ),
                        ],
                      ),
                    );
                  }
                  return Row(
                    children: [
                      for (final p in connectedPlatforms)
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(right: p == connectedPlatforms.last ? 0 : 6),
                            child: _ChannelTile(
                              platform: p,
                              isSelected: _platforms.contains(p),
                              isConnected: true,
                              account: accounts.where((a) => a.id == _selectedAccount[p]).firstOrNull ??
                                  accounts.where((a) => a.platform == p && a.isDefault).firstOrNull ??
                                  accounts.where((a) => a.platform == p).firstOrNull,
                              hasCustomOverride: _ownText(_variantText[p], _copiedCaption[p], _content.text.trim()) != null ||
                                  _ownText(_variantTitle[p], _copiedTitle[p], _title.text.trim()) != null,
                              formatLabel: _platforms.contains(p) ? _formatDisplayName(p, _effectiveFormatFor(p)) : null,
                              onToggle: () {
                                final locked = _publishedPlatformsForCurrentVideo().contains(p);
                                if (locked && !_platforms.contains(p)) {
                                  showError(context, 'This video has already been published on ${p.label}. Select another platform.');
                                  return;
                                }
                                if (_platforms.contains(p)) {
                                  setState(() {
                                    _platforms.remove(p);
                                    _platformFormat.remove(p);
                                  });
                                } else {
                                  setState(() => _platforms.add(p));
                                  _openPlatformCustomization(p);
                                }
                              },
                              onCustomize: () => _openPlatformCustomization(p),
                            ),
                          ),
                        ),
                    ],
                  );
                }(),

                const SizedBox(height: 28),

                // Primary Action -> Open Finalize Bottom Sheet
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: _openFinalizeBottomSheet,
                    icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                    label: Text(
                      _p != null ? 'Review & Save' : 'Next',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  void _openFinalizeBottomSheet() {
    if (_content.text.trim().isEmpty) {
      showError(context, 'The caption cannot be empty.');
      return;
    }
    if (_platforms.isEmpty) {
      showError(context, 'Select at least one social channel.');
      return;
    }
    final blocked = _publishedPlatformsForCurrentVideo().intersection(_platforms);
    if (blocked.isNotEmpty) {
      showError(
        context,
        'This video is already published on ${blocked.map((p) => p.label).join(', ')}. Deselect to publish to remaining platforms.',
      );
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, sheetSetState) {
          final project = widget.project;
          return SafeArea(
            child: Container(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(sheetCtx).size.height * 0.85),
              padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(sheetCtx).viewInsets.bottom + 20),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _p != null ? 'Save Post' : 'Finalize & Schedule',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 14),

                    // Option 1: Schedule
                    SectionCard(
                      onTap: () => _pickScheduleOnSheet(sheetSetState),
                      child: Row(
                        children: [
                          Icon(Icons.event_rounded, color: AppTheme.primary),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Schedule', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                                const SizedBox(height: 2),
                                Text(
                                  _scheduledFor == null ? 'Publish now' : fmtDateTime(_scheduledFor),
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                                ),
                              ],
                            ),
                          ),
                          if (_scheduledFor != null)
                            IconButton(
                              tooltip: 'Clear schedule',
                              icon: const Icon(Icons.clear_rounded),
                              onPressed: () {
                                setState(() => _scheduledFor = null);
                                sheetSetState(() {});
                              },
                            )
                          else
                            OutlinedButton(
                              onPressed: () => _pickScheduleOnSheet(sheetSetState),
                              child: const Text('Pick time'),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Option 2: Enable Auto-DM & Comment
                    SectionCard(
                      padding: const EdgeInsets.all(14),
                      borderColor: _enableEngagement ? AppTheme.primary.withValues(alpha: 0.5) : AppTheme.borderSubtle,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            value: _enableEngagement,
                            onChanged: (v) {
                              setState(() => _enableEngagement = v);
                              sheetSetState(() {});
                              if (v && _projectRules.isEmpty) {
                                _loadProjectRules().then((_) => sheetSetState(() {}));
                              }
                            },
                            title: const Text('Enable Auto-DM & Comment', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                            subtitle: const Text('Attach a saved automation rule to this post', style: TextStyle(fontSize: 11.5)),
                          ),
                          if (_enableEngagement) ...[
                            const Divider(height: 18),
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    'Select Automation',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
                                  ),
                                ),
                                if (project != null)
                                  TextButton.icon(
                                    onPressed: () async {
                                      await context.push('/projects/${project.id}/engagement');
                                      await _loadProjectRules();
                                      if (mounted) sheetSetState(() {});
                                    },
                                    icon: const Icon(Icons.add_rounded, size: 16),
                                    label: const Text('Create'),
                                  ),
                              ],
                            ),
                            if (_loadingRules)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 12),
                                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                              )
                            else if (_projectRules.isEmpty)
                              Text(
                                'No automation rules yet. Tap + Create to build one.',
                                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                              )
                            else
                              Column(
                                children: [
                                  for (final rule in _projectRules)
                                    InkWell(
                                      borderRadius: BorderRadius.circular(10),
                                      onTap: () {
                                        setState(() => _selectedRuleId = rule.id);
                                        sheetSetState(() {});
                                      },
                                      child: Container(
                                        margin: const EdgeInsets.only(bottom: 8),
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: _selectedRuleId == rule.id
                                              ? AppTheme.primary.withValues(alpha: 0.14)
                                              : AppTheme.surface,
                                          borderRadius: BorderRadius.circular(10),
                                          border: Border.all(
                                            color: _selectedRuleId == rule.id ? AppTheme.primary : AppTheme.borderSubtle,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              _selectedRuleId == rule.id
                                                  ? Icons.radio_button_checked_rounded
                                                  : Icons.radio_button_unchecked_rounded,
                                              size: 18,
                                              color: _selectedRuleId == rule.id ? AppTheme.primary : AppTheme.textSecondary,
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(rule.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                                  Text(
                                                    rule.triggerType == 'comment_any'
                                                        ? 'Replies to every comment + DM'
                                                        : 'Keywords: ${rule.triggerKeywords.join(', ')}',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: _saving
                          ? null
                          : () {
                              Navigator.pop(sheetCtx);
                              _save();
                            },
                      icon: const Icon(Icons.send_rounded, size: 18),
                      label: Text(_p != null
                          ? 'Save Changes'
                          : _scheduledFor != null
                              ? 'Schedule Post'
                              : 'Create Post'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ───────────────────────────────────────────
// Channel Selection & Customization Tile
// ───────────────────────────────────────────
// ───────────────────────────────────────────
// Channel Selection & Customization Tile
// ───────────────────────────────────────────
class _ChannelTile extends StatelessWidget {
  const _ChannelTile({
    required this.platform,
    required this.isSelected,
    this.isConnected = true,
    this.account,
    required this.hasCustomOverride,
    this.formatLabel,
    required this.onToggle,
    required this.onCustomize,
  });

  final SocialPlatform platform;
  final bool isSelected;
  final bool isConnected;
  final dynamic account;
  final bool hasCustomOverride;
  final String? formatLabel;
  final VoidCallback onToggle;
  final VoidCallback onCustomize;

  @override
  Widget build(BuildContext context) {
    final borderColor = !isConnected
        ? AppTheme.borderSubtle.withValues(alpha: 0.6)
        : isSelected
            ? platform.color
            : AppTheme.borderSubtle;
    final bgColor = !isConnected
        ? AppTheme.surface.withValues(alpha: 0.45)
        : isSelected
            ? platform.color.withValues(alpha: 0.16)
            : AppTheme.surfaceElevated;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onToggle,
        onLongPress: isConnected && isSelected ? onCustomize : null,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: borderColor,
              width: isSelected ? 1.5 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Opacity(
                    opacity: isConnected ? 1.0 : 0.42,
                    child: PlatformBrandIcon(platform: platform, size: 22),
                  ),
                  if (!isConnected)
                    Positioned(
                      right: -5,
                      top: -4,
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          shape: BoxShape.circle,
                          border: Border.all(color: AppTheme.borderSubtle),
                        ),
                        child: Icon(Icons.link_off_rounded, size: 9, color: AppTheme.textMuted),
                      ),
                    )
                  else if (isSelected)
                    Positioned(
                      right: -5,
                      top: -4,
                      child: InkWell(
                        onTap: onCustomize,
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: platform.color,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.tune_rounded, size: 9, color: Colors.white),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                platform.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: !isConnected
                      ? AppTheme.textMuted
                      : (isSelected ? Colors.white : AppTheme.textSecondary),
                ),
              ),
              if (isSelected && formatLabel != null) ...[
                const SizedBox(height: 2),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasCustomOverride) ...[
                      Container(
                        width: 5,
                        height: 5,
                        decoration: const BoxDecoration(
                          color: Color(0xFF10B981),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 3),
                    ],
                    Flexible(
                      child: Text(
                        formatLabel!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                          color: platform.color,
                        ),
                      ),
                    ),
                  ],
                ),
              ] else if (!isConnected) ...[
                const SizedBox(height: 2),
                Text(
                  'Connect',
                  maxLines: 1,
                  style: TextStyle(fontSize: 8.5, color: AppTheme.textMuted),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────────────────────────
// Platform Customization Bottom Sheet & Specifications
// ───────────────────────────────────────────
class _FormatOption {
  const _FormatOption({
    required this.id,
    required this.label,
    required this.icon,
    required this.description,
  });

  final String id;
  final String label;
  final IconData icon;
  final String description;
}

List<_FormatOption> _getPlatformFormatOptions(SocialPlatform platform) {
  switch (platform) {
    case SocialPlatform.youtube:
      return const [
        _FormatOption(
          id: 'short',
          label: 'Short',
          icon: Icons.bolt_rounded,
          description: 'Vertical 9:16 video under 3m. Auto-tags #shorts.',
        ),
        _FormatOption(
          id: 'video',
          label: 'Video',
          icon: Icons.videocam_rounded,
          description: 'Standard landscape (16:9) or regular YouTube video.',
        ),
        _FormatOption(
          id: 'community',
          label: 'Community',
          icon: Icons.forum_rounded,
          description: 'Text or image announcement for subscribers.',
        ),
      ];
    case SocialPlatform.instagram:
      return const [
        _FormatOption(
          id: 'reel',
          label: 'Reel',
          icon: Icons.movie_filter_rounded,
          description: 'Vertical 9:16 video for Reels feed & Explore recommendations.',
        ),
        _FormatOption(
          id: 'post',
          label: 'Post / Carousel',
          icon: Icons.view_carousel_rounded,
          description: 'Feed post with photo(s) or mixed photo & video carousel.',
        ),
        _FormatOption(
          id: 'story',
          label: 'Story',
          icon: Icons.auto_stories_rounded,
          description: '24-hour vertical photo or video story.',
        ),
      ];
    case SocialPlatform.facebook:
      return const [
        _FormatOption(
          id: 'reel',
          label: 'Reel',
          icon: Icons.movie_filter_rounded,
          description: 'Vertical short video (3s–90s) for Facebook Reels.',
        ),
        _FormatOption(
          id: 'post',
          label: 'Page Post',
          icon: Icons.feed_rounded,
          description: 'Standard Page post, photo album, or long video.',
        ),
      ];
    case SocialPlatform.linkedin:
      return const [
        _FormatOption(
          id: 'post',
          label: 'LinkedIn Post',
          icon: Icons.article_rounded,
          description: 'Universal post: text, single image, multi-image, or video.',
        ),
      ];
    default:
      return const [];
  }
}

bool _isFormatSupportedForMedia(
  String formatId, {
  required bool isImageOnly,
  required bool hasAnyVideo,
  required SocialPlatform platform,
}) {
  if (isImageOnly && (formatId == 'short' || formatId == 'video' || formatId == 'reel')) {
    return false;
  }
  if (hasAnyVideo && platform == SocialPlatform.youtube && formatId == 'community') {
    return false;
  }
  return true;
}

class _PlatformSpec {
  const _PlatformSpec({
    required this.name,
    required this.mediaTypes,
    required this.aspectRatios,
    required this.maxChars,
    this.maxTitleChars,
    required this.features,
    required this.guidelines,
  });

  final String name;
  final String mediaTypes;
  final String aspectRatios;
  final int maxChars;
  final int? maxTitleChars;
  final List<String> features;
  final String guidelines;

  static _PlatformSpec forPlatform(SocialPlatform platform, [String? format]) {
    switch (platform) {
      case SocialPlatform.instagram:
        if (format == 'reel') {
          return const _PlatformSpec(
            name: 'Instagram Reel',
            mediaTypes: 'Vertical Video (MP4 / MOV)',
            aspectRatios: '9:16 (3s–15 min)',
            maxChars: 2200,
            features: ['Up to 30 hashtags', 'Reels Explore distribution', 'First comment auto-delivery'],
            guidelines: 'Reels receive highest organic reach on Instagram. Use catchy audio and hook viewers in the first 3 seconds.',
          );
        } else if (format == 'story') {
          return const _PlatformSpec(
            name: 'Instagram Story',
            mediaTypes: 'Vertical Photo or Video',
            aspectRatios: '9:16 (Full-screen, 3–60s video)',
            maxChars: 2200,
            features: ['24-hour expiration', 'Direct message replies'],
            guidelines: 'Stories expire after 24 hours. Great for daily updates, behind-the-scenes, and announcements.',
          );
        }
        return const _PlatformSpec(
          name: 'Instagram Post / Carousel',
          mediaTypes: 'Single photo or 2–10 JPEG slides / videos (≤ 8 MB each)',
          aspectRatios: '4:5 (1080×1350) default · 1:1 · up to 1.91:1 (auto-fit)',
          maxChars: 2200,
          features: ['Auto JPEG & 4:5 ratio conversion', 'Up to 30 hashtags', 'First comment auto-delivery'],
          guidelines: 'Carousels require JPEG images sharing the same aspect ratio between 4:5 and 1.91:1. Trimqa converts and aligns slides automatically.',
        );

      case SocialPlatform.youtube:
        if (format == 'community') {
          return const _PlatformSpec(
            name: 'YouTube Community Post',
            mediaTypes: 'Images (JPEG / PNG) or Text only',
            aspectRatios: '1:1 (Square) or 16:9 Landscape',
            maxChars: 5000,
            features: ['Community tab shelf', 'Subscriber feed alerts', 'Photo polls / updates'],
            guidelines: 'Community posts keep your subscribers engaged between video uploads. Great for text discussions and announcements.',
          );
        } else if (format == 'short') {
          return const _PlatformSpec(
            name: 'YouTube Short',
            mediaTypes: 'Vertical Video (MP4 / MOV / WebM)',
            aspectRatios: '9:16 (Vertical) or 1:1, up to 3 mins',
            maxChars: 5000,
            maxTitleChars: 100,
            features: ['Auto-tagged #shorts', 'Shorts shelf recommendations', 'Title (max 100 chars)'],
            guidelines: 'YouTube Shorts hook viewers in the first 3 seconds. The #shorts hashtag is automatically appended.',
          );
        }
        return const _PlatformSpec(
          name: 'YouTube Video',
          mediaTypes: 'Video (MP4 / MOV / WebM)',
          aspectRatios: '16:9 (Landscape) or standard video',
          maxChars: 5000,
          maxTitleChars: 100,
          features: ['Title (max 100 chars)', 'Description chapters & timestamps', 'Privacy control'],
          guidelines: 'Title and thumbnail are crucial for search & algorithm CTR. Include keywords, links, and hashtags in description.',
        );

      case SocialPlatform.facebook:
        if (format == 'reel') {
          return const _PlatformSpec(
            name: 'Facebook Reel',
            mediaTypes: 'Vertical Video (MP4 / MOV, 3s–90s)',
            aspectRatios: '9:16 (1080×1920 Reels)',
            maxChars: 63206,
            features: ['Facebook Reels feed', 'Algorithm distribution'],
            guidelines: 'Reels are recommended to non-followers across Facebook for maximum organic audience growth.',
          );
        }
        return const _PlatformSpec(
          name: 'Facebook Page Post',
          mediaTypes: 'Photos (2–30 JPEG/PNG, ≤ 10 MB), Videos, or Status',
          aspectRatios: '4:5 (1080×1350), 1:1, 1.91:1, or 16:9 video',
          maxChars: 63206,
          maxTitleChars: 255,
          features: ['Page timeline', 'Photo albums', 'Link previews'],
          guidelines: 'Great for community discussions. Videos between 1-3 minutes and 4:5/1:1 photo albums perform exceptionally well.',
        );

      case SocialPlatform.linkedin:
        return const _PlatformSpec(
          name: 'LinkedIn',
          mediaTypes: 'Text, Image/Multi-image (2–20), Video (3s–30m), or PDF',
          aspectRatios: '4:5 (1080×1350), 1:1, 1.91:1, or 16:9',
          maxChars: 3000,
          maxTitleChars: 200,
          features: ['Professional headlines', 'Rich text formatting', '3-5 relevant hashtags'],
          guidelines: 'Focus on professional insights, career learnings, and business value. Spaced-out paragraphs improve read-through.',
        );


      default:
        return _PlatformSpec(
          name: platform.label,
          mediaTypes: 'Image, Video, or Text',
          aspectRatios: 'Standard',
          maxChars: 2200,
          features: const ['Cross-platform publishing'],
          guidelines: 'Customize your title and caption for this channel.',
        );
    }
  }
}

class _PlatformCustomizationSheet extends StatefulWidget {
  const _PlatformCustomizationSheet({
    required this.platform,
    required this.globalTitle,
    required this.globalCaption,
    required this.customCaptionController,
    required this.customTitleController,
    required this.selectedFormat,
    required this.detectedMediaType,
    required this.mediaCount,
    this.isImageOnly = false,
    this.hasAnyVideo = false,
    required this.onFormatChanged,
    required this.onSaved,
    required this.onRemoved,
    this.availableAccounts = const [],
    this.selectedAccountId,
    this.onAccountChanged,
  });

  final SocialPlatform platform;
  final String globalTitle;
  final String globalCaption;
  final TextEditingController customCaptionController;
  final TextEditingController customTitleController;
  final String selectedFormat;
  final String detectedMediaType;
  final int mediaCount;
  final bool isImageOnly;
  final bool hasAnyVideo;
  final ValueChanged<String> onFormatChanged;
  final VoidCallback onSaved;
  final VoidCallback onRemoved;
  final List<SocialAccount> availableAccounts;
  final String? selectedAccountId;
  final ValueChanged<String?>? onAccountChanged;

  @override
  State<_PlatformCustomizationSheet> createState() => _PlatformCustomizationSheetState();
}

class _PlatformCustomizationSheetState extends State<_PlatformCustomizationSheet> {
  late String _currentFormat = widget.selectedFormat;
  late String? _currentAccountId = widget.selectedAccountId;
  bool _hasManuallyChangedFormat = false;

  @override
  void initState() {
    super.initState();
    if (widget.customCaptionController.text.isEmpty && widget.globalCaption.isNotEmpty) {
      widget.customCaptionController.text = widget.globalCaption;
    }
    if (widget.customTitleController.text.isEmpty && widget.globalTitle.isNotEmpty) {
      widget.customTitleController.text = widget.globalTitle;
    }
    widget.customCaptionController.addListener(_onChanged);
    widget.customTitleController.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.customCaptionController.removeListener(_onChanged);
    widget.customTitleController.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final platform = widget.platform;
    final formatOptions = _getPlatformFormatOptions(platform);
    final spec = _PlatformSpec.forPlatform(platform, _currentFormat);
    final hasTitle = spec.maxTitleChars != null ||
        (platform == SocialPlatform.youtube && _currentFormat != 'community') ||
        platform == SocialPlatform.facebook ||
        platform == SocialPlatform.linkedin;

    final captionLength = widget.customCaptionController.text.characters.length;
    final isOverLimit = captionLength > spec.maxChars;
    final titleLength = widget.customTitleController.text.characters.length;
    final isTitleOverLimit = spec.maxTitleChars != null && titleLength > spec.maxTitleChars!;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      minChildSize: 0.5,
      builder: (ctx, scrollController) => SingleChildScrollView(
        controller: scrollController,
        padding: EdgeInsets.fromLTRB(18, 14, 18, MediaQuery.of(context).viewInsets.bottom + 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            // Sheet Header
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    gradient: platform == SocialPlatform.instagram
                        ? const LinearGradient(
                            colors: [
                              Color(0xFFF58529),
                              Color(0xFFDD2A7B),
                              Color(0xFF8134AF),
                              Color(0xFF515BD4),
                            ],
                            begin: Alignment.bottomLeft,
                            end: Alignment.topRight,
                          )
                        : null,
                    color: platform == SocialPlatform.instagram
                        ? null
                        : platform.color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(11),
                    border: platform == SocialPlatform.instagram
                        ? null
                        : Border.all(color: platform.color.withValues(alpha: 0.35)),
                  ),
                  child: Center(
                    child: PlatformBrandIcon(platform: platform, size: 22),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Customize for ${platform.label}',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      Text(
                        spec.mediaTypes,
                        style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Destination Account Selector
            if (widget.availableAccounts.length > 1 || _currentAccountId != null) ...[
              Row(
                children: [
                  const Text('Destination Account', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  if (widget.availableAccounts.length > 1) ...[
                    const SizedBox(width: 6),
                    Text('(${widget.availableAccounts.length} connected)', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Column(
                  children: [
                    for (final acc in widget.availableAccounts) ...[
                      Builder(
                        builder: (context) {
                          final effectiveId = _currentAccountId ??
                              (widget.availableAccounts.where((a) => a.isDefault).firstOrNull?.id ??
                                  widget.availableAccounts.first.id);
                          final isSelected = effectiveId == acc.id;
                          return InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              setState(() => _currentAccountId = acc.id);
                              widget.onAccountChanged?.call(acc.id);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    radius: 14,
                                    backgroundColor: platform.color.withValues(alpha: 0.2),
                                    foregroundImage: acc.profileImageUrl != null ? NetworkImage(acc.profileImageUrl!) : null,
                                    child: Text(
                                      acc.accountName.isNotEmpty ? acc.accountName[0].toUpperCase() : '?',
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                acc.accountName,
                                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (acc.isDefault) ...[
                                              const SizedBox(width: 6),
                                              StatusChip(label: 'DEFAULT', color: AppTheme.primary),
                                            ],
                                          ],
                                        ),
                                        if (acc.username != null)
                                          Text('@${acc.username}', style: const TextStyle(fontSize: 11, color: Colors.white70)),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                                    size: 18,
                                    color: isSelected ? platform.color : AppTheme.textMuted,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],

            // Publishing Format Selector (if platform has multiple format options)
            if (formatOptions.isNotEmpty) ...[
              const Text(
                'Publishing Format',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final opt in formatOptions)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Builder(
                          builder: (context) {
                            final supported = _isFormatSupportedForMedia(
                              opt.id,
                              isImageOnly: widget.isImageOnly,
                              hasAnyVideo: widget.hasAnyVideo,
                              platform: platform,
                            );
                            final isCurrent = _currentFormat == opt.id;
                            final activeColor = platform == SocialPlatform.instagram
                                ? const Color(0xFFDD2A7B)
                                : platform.color;
                            return InkWell(
                              onTap: supported
                                  ? () {
                                      setState(() {
                                        _currentFormat = opt.id;
                                        _hasManuallyChangedFormat = true;
                                      });
                                    }
                                  : () {
                                      showError(
                                        context,
                                        widget.isImageOnly
                                            ? '${opt.label} requires a video file.'
                                            : '${opt.label} supports text or images only.',
                                      );
                                    },
                              borderRadius: BorderRadius.circular(10),
                              child: Opacity(
                                opacity: supported ? 1.0 : 0.4,
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                                  decoration: BoxDecoration(
                                    color: isCurrent
                                        ? activeColor.withValues(alpha: 0.22)
                                        : AppTheme.surface,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isCurrent ? activeColor : AppTheme.borderSubtle,
                                      width: isCurrent ? 1.5 : 1,
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        opt.icon,
                                        size: 18,
                                        color: isCurrent ? activeColor : AppTheme.textSecondary,
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        opt.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                                          color: isCurrent ? Colors.white : AppTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                ],
              ),
              if (widget.isImageOnly && formatOptions.any((o) => o.id == 'reel' || o.id == 'short' || o.id == 'video')) ...[
                const SizedBox(height: 6),
                Text(
                  'Video-only formats are disabled because an image is attached.',
                  style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                ),
              ],
              const SizedBox(height: 14),
            ],

            // Optional Title Override
            if (hasTitle) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    platform == SocialPlatform.youtube
                        ? (_currentFormat == 'short' ? 'YouTube Shorts Title *' : 'YouTube Video Title *')
                        : '${platform.label} Title',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  if (spec.maxTitleChars != null)
                    Text(
                      '$titleLength / ${spec.maxTitleChars}',
                      style: TextStyle(
                        fontSize: 11,
                        color: isTitleOverLimit ? AppTheme.error : AppTheme.textSecondary,
                        fontWeight: isTitleOverLimit ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              TextField(
                controller: widget.customTitleController,
                decoration: fieldDecoration(
                  platform == SocialPlatform.youtube ? 'Video Title' : '${platform.label} Title',
                  hint: widget.globalTitle.isNotEmpty ? widget.globalTitle : 'Enter title for ${platform.label}',
                ),
              ),
              const SizedBox(height: 14),
            ],

            // Caption / Content Field
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  platform == SocialPlatform.youtube
                      ? (_currentFormat == 'community' ? 'Community Post Message' : 'Video Description')
                      : '${platform.label} Caption',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                Text(
                  '$captionLength / ${spec.maxChars}',
                  style: TextStyle(
                    fontSize: 11,
                    color: isOverLimit ? AppTheme.error : AppTheme.textSecondary,
                    fontWeight: isOverLimit ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            TextField(
              controller: widget.customCaptionController,
              minLines: 4,
              maxLines: 10,
              decoration: fieldDecoration(
                platform == SocialPlatform.youtube
                    ? (_currentFormat == 'community' ? 'Community Post Message' : 'YouTube Description')
                    : '${platform.label} Caption',
                hint: widget.globalCaption.isNotEmpty ? widget.globalCaption : 'Enter caption for ${platform.label}',
                helper: isOverLimit
                    ? 'Over the ${platform.label} character limit. Shorten it before publishing.'
                    : (widget.customCaptionController.text.trim() == widget.globalCaption.trim() && widget.globalCaption.isNotEmpty)
                        ? 'Pre-filled with your post description. Edit if you wish to customize.'
                        : null,
              ),
            ),
            const SizedBox(height: 18),

            // Official Instagram Handle Badge in Instagram Customization
            if (platform == SocialPlatform.instagram) ...[
              Builder(
                builder: (context) {
                  final activeAcc = widget.availableAccounts
                          .where((a) => a.id == _currentAccountId)
                          .firstOrNull ??
                      widget.availableAccounts.firstOrNull;
                  final handle = activeAcc?.username ?? activeAcc?.accountName;
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: const LinearGradient(
                        colors: [
                          Color(0x26F58529),
                          Color(0x26DD2A7B),
                          Color(0x268134AF),
                          Color(0x26515BD4),
                        ],
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                      ),
                      border: Border.all(
                        color: const Color(0xFFDD2A7B).withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      children: [
                        PlatformBrandIcon(platform: SocialPlatform.instagram, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            handle != null && handle.isNotEmpty
                                ? 'Posting as @${handle.replaceFirst('@', '')}'
                                : 'Instagram Official Publishing',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],

            // Actions
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: platform == SocialPlatform.instagram
                    ? const Color(0xFFDD2A7B)
                    : platform.color,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () {
                if (_hasManuallyChangedFormat) {
                  widget.onFormatChanged(_currentFormat);
                }
                widget.onSaved();
              },
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text('Save ${platform.label} Settings', style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.error,
                side: BorderSide(color: AppTheme.error.withValues(alpha: 0.3)),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: widget.onRemoved,
              icon: const Icon(Icons.delete_outline_rounded, size: 16),
              label: Text('Remove ${platform.label} from this post'),
            ),
          ],
        ),
      ),
    );
  }
}
