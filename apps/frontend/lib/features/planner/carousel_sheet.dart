import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/routing/app_navigation.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/poll_backoff.dart';
import '../../core/widgets/common.dart';
import '../../data/models/autopilot.dart';
import '../../data/models/vault_item.dart';
import '../library/library_asset_picker_sheet.dart';
import '../library/vault_provider.dart';
import '../shared_content/carousel_jobs_provider.dart';
import '../shared_content/carousel_template_picker_sheet.dart';
import '../shared_content/carousel_v2_models.dart';
import '../video_agent/models/video_agent_models.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/cli_agents_sheet.dart';

/// Carousel Studio sheet: 3 clean decisions (Mode + Engine -> Topic/Script + Media -> Template),
/// backed by Carousel Engine v2 + Compiled Fast-Path Runtime + Private Capsules.
Future<void> showCarouselSheet(
  BuildContext context, {
  required String projectId,
  String? pieceId,
  String? postId,
  String? title,
  String? initialPrompt,
  String? initialMode,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceElevated,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.9,
        child: CarouselSheet(
          projectId: projectId,
          pieceId: pieceId,
          postId: postId,
          title: title,
          initialPrompt: initialPrompt,
          initialMode: initialMode,
        ),
      ),
    );

class CarouselSheet extends ConsumerStatefulWidget {
  const CarouselSheet({
    super.key,
    required this.projectId,
    this.pieceId,
    this.postId,
    this.title,
    this.initialPrompt,
    this.initialMode,
    this.pollInterval,
  });

  final String projectId;
  final String? pieceId;
  final String? postId;
  final String? title;
  final String? initialPrompt;
  final String? initialMode;

  /// Test hook; defaults to 2 s.
  final Duration? pollInterval;

  @override
  ConsumerState<CarouselSheet> createState() => _CarouselSheetState();
}

class _CarouselSheetState extends ConsumerState<CarouselSheet> {
  String _mode = 'topic'; // 'topic' | 'script'
  VideoAgentProvider? _selectedProvider;
  CarouselTemplateV2? _selectedTemplate;
  late final TextEditingController _promptCtl;
  final List<_AttachedCarouselPhoto> _attachedPhotos = [];
  bool _uploadingPhotos = false;

  // V2 session or legacy CreativeJob
  CarouselRenderSessionV2? _session;
  CreativeJob? _legacyJob;
  Object? _error;
  bool _starting = false;
  int? _regenerating;
  Timer? _timer;
  int _polls = 0;

  @override
  void initState() {
    super.initState();
    final seedPrompt = (widget.initialPrompt ?? widget.title ?? '').trim();
    if (widget.initialMode == 'script' || widget.initialMode == 'topic') {
      _mode = widget.initialMode!;
    } else if (RegExp(r'^Slide\s+\d+:', multiLine: true).hasMatch(seedPrompt)) {
      _mode = 'script';
    }
    _promptCtl = TextEditingController(text: seedPrompt);
    Future.microtask(() async {
      final existing = ref.read(carouselJobsProvider.notifier).latestForPieceOrPost(
            pieceId: widget.pieceId,
            postId: widget.postId,
          );
      if (existing != null && existing.projectId == widget.projectId && mounted) {
        setState(() => _session = existing.session);
      }
      try {
        final tpls = await ref.read(carouselTemplatesV2Provider.future);
        if (!mounted || _selectedTemplate != null) return;
        final def = tpls.templates.where((t) => t.isDefault).firstOrNull ??
            (tpls.defaultTemplateId != null
                ? tpls.templates.where((t) => t.id == tpls.defaultTemplateId).firstOrNull
                : null) ??
            tpls.templates.where((t) => t.isRecommended).firstOrNull ??
            tpls.templates.firstOrNull;
        if (def != null) setState(() => _selectedTemplate = def);
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _promptCtl.dispose();
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _pickTemplate() async {
    final titleText = widget.title?.isNotEmpty == true ? widget.title! : _promptCtl.text.trim();
    final picked = await showCarouselTemplatePickerV2(
      context,
      currentTemplateId: _selectedTemplate?.id,
      sampleHeadline: titleText.isNotEmpty ? titleText : 'Stop losing viewers in 2 seconds',
    );
    if (picked != null && mounted) {
      setState(() => _selectedTemplate = picked);
    }
  }

  Future<void> _attachPhotos() async {
    if (_attachedPhotos.length >= 6 || _uploadingPhotos) return;
    final remaining = 6 - _attachedPhotos.length;
    final picked = await LibraryAssetPickerSheet.show(
      context,
      allowedTypes: const {VaultItemType.image},
      multiSelect: true,
      maxSelection: remaining,
      title: 'Attach Photos to Slides (${_attachedPhotos.length}/6)',
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() => _uploadingPhotos = true);
    try {
      for (final item in picked.take(remaining)) {
        String? remote = item.r2Url?.isNotEmpty == true ? item.r2Url! : null;
        if (remote == null) {
          final activeFut = VaultItemsNotifier.activeUploadFor(item.id);
          if (activeFut != null) {
            final settled = await activeFut;
            if (settled.r2Url?.isNotEmpty == true) remote = settled.r2Url!;
          } else if (!kIsWeb &&
              item.localPath != null &&
              File(item.localPath!).existsSync()) {
            final bytes = await File(item.localPath!).readAsBytes();
            remote = await CarouselV2Api.uploadReferenceImageBytes(
              ref,
              projectId: widget.projectId,
              bytes: bytes,
              filename: item.name,
            );
          }
        }
        if (remote == null || _attachedPhotos.any((p) => p.url == remote)) continue;
        if (mounted) {
          setState(() {
            _attachedPhotos.add(_AttachedCarouselPhoto(id: item.id, name: item.name, url: remote!));
          });
        }
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _uploadingPhotos = false);
    }
  }

  Future<void> _attachDevicePhotos() async {
    if (_attachedPhotos.length >= 6 || _uploadingPhotos) return;
    final remaining = 6 - _attachedPhotos.length;
    final picker = ImagePicker();
    List<XFile> files = const [];
    try {
      files = await picker.pickMultiImage(limit: remaining, imageQuality: 92);
    } catch (e) {
      if (mounted) showError(context, e);
      return;
    }
    if (files.isEmpty || !mounted) return;
    setState(() => _uploadingPhotos = true);
    try {
      const maxBytes = 15 * 1024 * 1024;
      for (final xfile in files.take(remaining)) {
        final bytes = await xfile.readAsBytes();
        if (bytes.length > maxBytes) {
          if (mounted) {
            showError(context, '${xfile.name.isNotEmpty ? xfile.name : 'Selected photo'} exceeds the 15 MB upload limit.');
          }
          continue;
        }
        final url = await CarouselV2Api.uploadReferenceImageBytes(
          ref,
          projectId: widget.projectId,
          bytes: bytes,
          filename: xfile.name.isNotEmpty ? xfile.name : 'slide-photo.jpg',
        );
        if (url != null && mounted && !_attachedPhotos.any((p) => p.url == url)) {
          setState(() {
            _attachedPhotos.add(
              _AttachedCarouselPhoto(
                id: 'dev_${DateTime.now().millisecondsSinceEpoch}_${_attachedPhotos.length}',
                name: xfile.name.isNotEmpty ? xfile.name : 'Device Photo',
                url: url,
              ),
            );
          });
        }
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _uploadingPhotos = false);
    }
  }

  Future<void> _start({bool stockPhotos = true}) async {
    if (_uploadingPhotos) return;
    final promptText = _promptCtl.text.trim();
    final effectiveTopic = promptText.isNotEmpty
        ? promptText
        : (widget.title?.isNotEmpty == true ? widget.title! : 'High-retention creator carousel');

    setState(() {
      _starting = true;
      _error = null;
      _session = null;
      _legacyJob = null;
    });

    final tpl = _selectedTemplate;
    final effectiveFormat = tpl?.aspectRatio == '1:1' ? 'square' : 'portrait';
    final effectiveMode = widget.pieceId != null ? 'calendar' : _mode;

    try {
      final session = await CarouselV2Api.startRenderSession(
        ref,
        projectId: widget.projectId,
        topicOrPrompt: effectiveTopic,
        mode: effectiveMode,
        templateId: tpl?.id,
        renderTier: tpl?.renderTier,
        format: effectiveFormat,
        slideCount: tpl?.slideCountDefault,
        useStockPhotos: stockPhotos && (tpl?.useStockPhotos ?? true),
        useCutouts: tpl?.useCutouts,
        usePanoramic: tpl?.usePanoramic,
        useBrandIdentity: tpl?.useBrandIdentity,
        provider: _selectedProvider?.apiValue,
        attachedMediaUrls: [for (final p in _attachedPhotos) p.url],
        attachedAssetIds: [for (final p in _attachedPhotos) p.id],
        pieceId: widget.pieceId,
        postId: widget.postId,
      );
      if (!mounted) return;
      ref.read(carouselJobsProvider.notifier).trackSession(
            projectId: widget.projectId,
            title: widget.title?.isNotEmpty == true ? widget.title! : effectiveTopic,
            session: session,
            pieceId: widget.pieceId,
            postId: widget.postId,
          );
      setState(() {
        _session = session;
        _starting = false;
      });
      if (!session.isFinished) _schedule();
      return;
    } catch (e) {
      // Only fall back to legacy WS3 when V2 route is absent (404/501)
      final isMissingV2 = e is ApiException && (e.statusCode == 404 || e.statusCode == 501);
      if (!isMissingV2) {
        if (mounted) {
          setState(() {
            _error = e;
            _starting = false;
          });
        }
        return;
      }
    }

    try {
      final job = await ref.read(socialApiProvider).startCreative(
            widget.projectId,
            pieceId: widget.pieceId,
            postId: widget.postId,
            format: effectiveFormat,
            useImageModel: false,
            allowStockFallback: true,
          );
      if (!mounted) return;
      setState(() => _legacyJob = job);
      _schedule();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (_session != null) {
      if (_session!.isFinished) return;
      _timer = Timer(pollDelay(_polls++, override: widget.pollInterval), _poll);
      return;
    }
    if (_legacyJob == null || _legacyJob!.isFinished) return;
    _timer = Timer(pollDelay(_polls++, override: widget.pollInterval), _poll);
  }

  Future<void> _poll() async {
    if (_session != null) {
      try {
        final next = await CarouselV2Api.getRenderSession(
          ref,
          projectId: widget.projectId,
          sessionId: _session!.id,
        );
        if (!mounted) return;
        setState(() {
          _session = next;
          _error = null;
          _starting = false;
          if (next.isFinished) _regenerating = null;
        });
      } catch (e) {
        if (!mounted) return;
        setState(() => _error = e);
        if (e is ApiException && !e.isTransient) return;
      }
      _schedule();
      return;
    }

    final id = _legacyJob?.id;
    if (id == null) return;
    try {
      final job = await ref.read(socialApiProvider).getCreativeJob(widget.projectId, id);
      if (!mounted) return;
      setState(() {
        _legacyJob = job;
        _error = null;
        if (job.isFinished) _regenerating = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
      if (e is ApiException && !e.isTransient) return;
    }
    _schedule();
  }

  Future<void> _regenerate(int index) async {
    if (_session != null) {
      final ctl = TextEditingController(text: 'Make slide ${index + 1} punchier with cleaner contrast.');
      String? instruction;
      try {
        instruction = await showDialog<String>(
          context: context,
          builder: (dCtx) => AlertDialog(
            title: Text('Revise Slide ${index + 1}'),
            content: TextField(
              controller: ctl,
              maxLines: 3,
              decoration: const InputDecoration(hintText: 'Describe the change...'),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(dCtx).pop(), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.of(dCtx).pop(ctl.text.trim()), child: const Text('Regenerate')),
            ],
          ),
        );
      } finally {
        ctl.dispose();
      }
      if (instruction == null || instruction.isEmpty || !mounted) return;
      setState(() => _regenerating = index);
      try {
        final next = await CarouselV2Api.regenerateSlide(
          ref,
          projectId: widget.projectId,
          sessionId: _session!.id,
          index: index,
          instruction: instruction,
        );
        if (!mounted) return;
        if (next.isFinished) _regenerating = null;
        ref.read(carouselJobsProvider.notifier).trackSession(
              projectId: widget.projectId,
              title: widget.title?.isNotEmpty == true ? widget.title! : 'Carousel',
              session: next,
              pieceId: widget.pieceId,
              postId: widget.postId,
            );
        setState(() => _session = next);
        if (!next.isFinished) _schedule();
      } catch (e) {
        if (!mounted) return;
        setState(() => _regenerating = null);
        showError(context, e);
      }
      return;
    }

    final id = _legacyJob?.id;
    if (id == null) return;
    setState(() => _regenerating = index);
    try {
      final job = await ref.read(socialApiProvider).regenerateSlide(widget.projectId, id, index);
      if (!mounted) return;
      setState(() => _legacyJob = job);
      _schedule();
    } catch (e) {
      if (!mounted) return;
      setState(() => _regenerating = null);
      showError(context, e);
    }
  }

  bool get _imageModelMissing {
    final e = _error;
    return (e is ApiException && e.code == 'IMAGE_MODEL_NOT_CONFIGURED') ||
        _legacyJob?.errorCode == 'IMAGE_MODEL_NOT_CONFIGURED';
  }

  @override
  Widget build(BuildContext context) {
    final tracked = _session != null ? ref.watch(carouselJobsProvider)[_session!.id] : null;
    final s = tracked?.session ?? _session;
    final job = _legacyJob;
    final running = _starting || (s != null && !s.isFinished) || (job != null && !job.isFinished);
    final failed = _error != null || (s?.isFailed ?? false) || (job?.isFailed ?? false);
    final done = (s?.isCompleted ?? false) || (job?.isDone ?? false);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 10),
      const Center(child: AppSheetGrabHandle()),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: Row(children: [
          Expanded(
            child: Text(
              widget.title?.isNotEmpty == true ? widget.title! : 'Carousel Studio',
              style: Theme.of(context).textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ]),
      ),
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          if (s == null && job == null && !_starting && _error == null) ..._setup(context),
          if (running) _progress(context, s, job),
          if (failed) _failure(context, s, job),
          if (done) ..._result(context, s, job),
        ]),
      ),
    ]);
  }

  List<Widget> _setup(BuildContext context) {
    final accountsSnap = ref.watch(videoAgentAccountsProvider).valueOrNull;
    final activeProv = _selectedProvider ?? accountsSnap?.bestAvailableProvider;
    final tpl = _selectedTemplate;

    return [
      Row(
        children: [
          Expanded(
            flex: 3,
            child: SegmentedButton<String>(
              key: const Key('carouselSheet.modeToggle'),
              segments: const [
                ButtonSegment(value: 'topic', label: Text('Topic')),
                ButtonSegment(value: 'script', label: Text('Script')),
              ],
              selected: {_mode},
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: InkWell(
              key: const Key('carouselSheet.engineBtn'),
              borderRadius: BorderRadius.circular(12),
              onTap: () async {
                final picked = await CliAgentsManagerSheet.showSelector(
                  context,
                  projectId: widget.projectId,
                  selectedProvider: activeProv,
                );
                if (picked != null && mounted) {
                  setState(() => _selectedProvider = picked);
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Row(
                  children: [
                    Icon(
                      activeProv?.icon ?? Icons.bolt_rounded,
                      size: 16,
                      color: activeProv?.accentColor ?? AppTheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            activeProv?.shortLabel ?? (tpl?.renderTier == 'fast' ? 'Free Fast' : 'Auto Engine'),
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            activeProv != null
                                ? 'Connected'
                                : (tpl?.renderTier == 'fast' ? 'No credits' : 'Fallback ready'),
                            style: TextStyle(fontSize: 9.5, color: AppTheme.textSecondary),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('carouselSheet.promptField'),
        controller: _promptCtl,
        maxLines: 4,
        minLines: 2,
        decoration: InputDecoration(
          labelText: _mode == 'script' ? 'Slide-by-Slide Script / Copy' : 'Carousel Topic & Instructions',
          hintText: _mode == 'script'
              ? 'Paste your slide lines (Slide 1: ..., Slide 2: ...) or bullet outline...'
              : 'Describe what this carousel should teach, prove, or showcase...',
          alignLabelWithHint: true,
        ),
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          OutlinedButton.icon(
            key: const Key('carouselSheet.attachMediaBtn'),
            onPressed: _uploadingPhotos || _attachedPhotos.length >= 6 ? null : _attachPhotos,
            icon: _uploadingPhotos
                ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.folder_copy_outlined, size: 16),
            label: Text(
              _attachedPhotos.isEmpty
                  ? 'Library Photos (0/6)'
                  : 'Library (${_attachedPhotos.length}/6)',
              style: const TextStyle(fontSize: 12),
            ),
          ),
          OutlinedButton.icon(
            key: const Key('carouselSheet.attachDeviceBtn'),
            onPressed: _uploadingPhotos || _attachedPhotos.length >= 6 ? null : _attachDevicePhotos,
            icon: const Icon(Icons.add_photo_alternate_outlined, size: 16),
            label: const Text('From Device', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
      if (_attachedPhotos.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (int i = 0; i < _attachedPhotos.length; i++)
              Chip(
                avatar: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Image.network(
                    _attachedPhotos[i].url,
                    width: 22,
                    height: 22,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const Icon(Icons.image_outlined, size: 15),
                  ),
                ),
                label: Text(_attachedPhotos[i].name, style: const TextStyle(fontSize: 11)),
                onDeleted: () => setState(() => _attachedPhotos.removeAt(i)),
              ),
          ],
        ),
      ],
      const SizedBox(height: 12),
      ListTile(
        key: const Key('carouselSheet.pickTemplateBtn'),
        tileColor: AppTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: AppTheme.borderSubtle),
        ),
        leading: Icon(Icons.view_carousel_rounded, color: AppTheme.primary),
        title: Text(tpl?.name ?? 'Choose Template'),
        subtitle: tpl != null
            ? Text(
                '${tpl.renderTierLabel} · ${tpl.aspectRatio} · ${tpl.slideCountDefault} slides${tpl.isDefault ? ' · Default' : ''}',
                style: const TextStyle(fontSize: 12),
              )
            : const Text('Tap to pick Official or Custom Carousel Template', style: TextStyle(fontSize: 12)),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: _pickTemplate,
      ),
      const SizedBox(height: 16),
      ElevatedButton.icon(
        key: const Key('carouselSheet.generateBtn'),
        onPressed: _uploadingPhotos ? null : _start,
        icon: const Icon(Icons.auto_awesome_rounded),
        label: Text(
          tpl?.renderTier == 'fast' ? 'Generate Fast Carousel' : 'Design Carousel',
        ),
      ),
    ];
  }

  Widget _progress(BuildContext context, CarouselRenderSessionV2? s, CreativeJob? job) {
    final msg = s?.progressMessage.isNotEmpty == true
        ? s!.progressMessage
        : (job?.step.isNotEmpty == true ? job!.step : 'Starting Carousel Swarm...');
    final val = s != null ? (s.progressPercent / 100.0).clamp(0.05, 1.0) : job?.fraction;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(children: [
        Text(msg, style: Theme.of(context).textTheme.titleSmall, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        LinearProgressIndicator(value: val, minHeight: 6),
        const SizedBox(height: 12),
        Text(
          'Runs on Trimqa cloud worker — live progress appears in Content & Live Tasks, and final slides auto-save to Library.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        FilledButton.tonalIcon(
          key: const Key('carouselSheet.trackInContentBtn'),
          onPressed: () {
            final router = GoRouter.maybeOf(context);
            Navigator.of(context).pop();
            router?.push('/projects/${widget.projectId}/content');
          },
          icon: const Icon(Icons.article_rounded, size: 18),
          label: const Text('Run in Background · Track in Content'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('carouselSheet.trackInLibraryBtn'),
          onPressed: () {
            final router = GoRouter.maybeOf(context);
            final messenger = ScaffoldMessenger.maybeOf(context);
            Navigator.of(context).pop();
            navigateToLibraryFolder(
              context,
              ref,
              folderId: s?.libraryFolderId,
              router: router,
            );
            messenger?.showSnackBar(
              const SnackBar(
                content: Text('Designing carousel in background — slides will appear in Library & Content.'),
              ),
            );
          },
          icon: const Icon(Icons.folder_open_rounded, size: 18),
          label: const Text('Open Library'),
        ),
      ]),
    );
  }

  Widget _failure(BuildContext context, CarouselRenderSessionV2? s, CreativeJob? job) {
    if (_imageModelMissing) {
      return SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('No image model is set up for this workspace', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text('Design slides with free stock photos or clean typographic brand slides.'),
          const SizedBox(height: 12),
          ElevatedButton(onPressed: () => _start(stockPhotos: true), child: const Text('Use stock photos')),
          TextButton(onPressed: _start, child: const Text('Try again')),
        ]),
      );
    }
    if (s != null && s.isFailed) {
      return SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Carousel build failed', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(s.errorMessage ?? 'Please retry.'),
          const SizedBox(height: 12),
          ElevatedButton(onPressed: _start, child: const Text('Try again')),
        ]),
      );
    }
    if (job != null && job.isFailed) {
      return SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('The slides could not be designed', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(job.errorMessage ?? 'The server stopped at "${job.step}".'),
          const SizedBox(height: 12),
          ElevatedButton(onPressed: _start, child: const Text('Try again')),
        ]),
      );
    }
    return ErrorView(error: _error!, compact: true, onRetry: (_session == null && _legacyJob == null) ? _start : _poll);
  }

  List<Widget> _result(BuildContext context, CarouselRenderSessionV2? s, CreativeJob? job) {
    final urls = s != null ? s.slideUrls : (job?.slides.map((e) => e.url).toList() ?? const <String>[]);
    final pdfUrl = s?.pdfUrl;
    final squareResult = (s?.format ?? _selectedTemplate?.aspectRatio) == 'square' ||
        _selectedTemplate?.aspectRatio == '1:1';

    return [
      if (pdfUrl != null && pdfUrl.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FilledButton.tonalIcon(
            key: const Key('carouselSheet.openPdfBtn'),
            onPressed: () => launchUrl(Uri.parse(pdfUrl), mode: LaunchMode.externalApplication),
            icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
            label: const Text('Open LinkedIn Carousel PDF'),
          ),
        ),
      if (urls.isEmpty)
        EmptyView(icon: Icons.view_carousel_rounded, title: 'The server returned no slides.', actionLabel: 'Try again', onAction: _start),
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: squareResult ? 0.82 : 0.68,
        children: [
          for (int i = 0; i < urls.length; i++)
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.network(
                    urls[i],
                    cacheWidth: 720,
                    fit: BoxFit.cover,
                    semanticLabel: 'Slide ${i + 1}',
                    loadingBuilder: (_, child, p) => p == null ? child : Container(color: AppTheme.surface),
                    errorBuilder: (_, _, _) => Container(
                      color: AppTheme.surface,
                      alignment: Alignment.center,
                      child: const Icon(Icons.broken_image_rounded),
                    ),
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _regenerating == null ? () => _regenerate(i) : null,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(_regenerating == i ? 'Redesigning…' : 'Slide ${i + 1}: redo'),
              ),
            ]),
        ],
      ),
      const SizedBox(height: 12),
      Text(
        'Saved to a timestamped Library folder (${s?.libraryFolderId != null ? "ready in Library" : "saved to this piece"}).',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: FilledButton.tonalIcon(
              key: const Key('carouselSheet.openLibraryBtn'),
              onPressed: () {
                final router = GoRouter.maybeOf(context);
                ref.invalidate(vaultFoldersProvider);
                ref.invalidate(vaultItemsProvider);
                Navigator.of(context).pop();
                navigateToLibraryFolder(
                  context,
                  ref,
                  folderId: s?.libraryFolderId,
                  router: router,
                );
              },
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: const Text('Open Library'),
            ),
          ),
          if (urls.isNotEmpty) ...[
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                key: const Key('carouselSheet.createPostBtn'),
                onPressed: () {
                  final router = GoRouter.maybeOf(context);
                  Navigator.of(context).pop();
                  router?.push(
                    '/posts/new?projectId=${widget.projectId}',
                    extra: {
                      'title': widget.title?.isNotEmpty == true ? widget.title! : 'Carousel Post',
                      'mediaType': 'carousel',
                      'mediaUrls': urls,
                      if (s?.pdfUrl != null && s!.pdfUrl!.isNotEmpty) 'carouselPdfUrl': s.pdfUrl,
                      if (s?.id != null && s!.id.isNotEmpty) 'carouselSessionId': s.id,
                    },
                  );
                },
                icon: const Icon(Icons.send_rounded, size: 17),
                label: const Text('Create Post'),
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 6),
      TextButton(
        onPressed: () => setState(() {
          _session = null;
          _legacyJob = null;
        }),
        child: const Text('Design a new set'),
      ),
    ];
  }
}

class _AttachedCarouselPhoto {
  const _AttachedCarouselPhoto({required this.id, required this.name, required this.url});
  final String id;
  final String name;
  final String url;
}
