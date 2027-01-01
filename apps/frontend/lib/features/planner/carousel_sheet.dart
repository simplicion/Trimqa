import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/routing/app_navigation.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/poll_backoff.dart';
import '../../core/widgets/common.dart';
import '../../data/models/autopilot.dart';
import '../library/vault_provider.dart';
import '../shared_content/carousel_jobs_provider.dart';
import '../shared_content/carousel_template_picker_sheet.dart';
import '../shared_content/carousel_v2_models.dart';

/// Designs carousel slides for a calendar piece or post via Carousel Engine v2 (CLI Swarm +
/// Playwright Chromium PNGs & vector PDF), with automatic fallback to legacy WS3 job API if needed.
Future<void> showCarouselSheet(
  BuildContext context, {
  required String projectId,
  String? pieceId,
  String? postId,
  String? title,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceElevated,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.9,
        child: CarouselSheet(projectId: projectId, pieceId: pieceId, postId: postId, title: title),
      ),
    );

class CarouselSheet extends ConsumerStatefulWidget {
  const CarouselSheet({super.key, required this.projectId, this.pieceId, this.postId, this.title, this.pollInterval});
  final String projectId;
  final String? pieceId;
  final String? postId;
  final String? title;

  /// Test hook; defaults to 2 s.
  final Duration? pollInterval;

  @override
  ConsumerState<CarouselSheet> createState() => _CarouselSheetState();
}

class _CarouselSheetState extends ConsumerState<CarouselSheet> {
  String _format = 'portrait';
  bool _useStockPhotos = true;
  bool _useCutouts = true;
  bool _usePanoramic = true;
  bool _useBrandIdentity = true;
  CarouselTemplateV2? _selectedTemplate;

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
    Future.microtask(() {
      final existing = ref.read(carouselJobsProvider.notifier).latestForPieceOrPost(
            pieceId: widget.pieceId,
            postId: widget.postId,
          );
      if (existing != null && existing.projectId == widget.projectId && mounted) {
        setState(() => _session = existing.session);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _pickTemplate() async {
    final picked = await showCarouselTemplatePickerV2(
      context,
      currentTemplateId: _selectedTemplate?.id,
      sampleHeadline: widget.title?.isNotEmpty == true ? widget.title! : 'Stop losing viewers in 2 seconds',
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedTemplate = picked;
        if (picked.aspectRatio == '1:1') _format = 'square';
        _usePanoramic = picked.supportsPanoramic;
        _useCutouts = picked.supportsCutouts;
      });
    }
  }

  Future<void> _start({bool stockPhotos = true}) async {
    setState(() {
      _starting = true;
      _error = null;
      _session = null;
      _legacyJob = null;
    });

    try {
      final session = await CarouselV2Api.startRenderSession(
        ref,
        projectId: widget.projectId,
        topicOrPrompt: widget.title?.isNotEmpty == true ? widget.title! : 'High-retention creator carousel',
        mode: widget.pieceId != null ? 'calendar' : 'topic',
        templateId: _selectedTemplate?.id,
        format: _format,
        slideCount: _selectedTemplate?.slideCountDefault ?? 6,
        useStockPhotos: stockPhotos && _useStockPhotos,
        useCutouts: _useCutouts,
        usePanoramic: _usePanoramic,
        useBrandIdentity: _useBrandIdentity,
        pieceId: widget.pieceId,
        postId: widget.postId,
      );
      if (!mounted) return;
      ref.read(carouselJobsProvider.notifier).trackSession(
            projectId: widget.projectId,
            title: widget.title?.isNotEmpty == true ? widget.title! : 'Carousel',
            session: session,
            pieceId: widget.pieceId,
            postId: widget.postId,
          );
      setState(() {
        _session = session;
        _starting = false;
      });
      return;
    } catch (_) {
      // Fallback to legacy WS3 creative endpoint (also preserves mock unit tests that stub startCreative).
    }

    try {
      final job = await ref.read(socialApiProvider).startCreative(
            widget.projectId,
            pieceId: widget.pieceId,
            postId: widget.postId,
            format: _format,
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
      final instruction = await showDialog<String>(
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

  List<Widget> _setup(BuildContext context) => [
        ListTile(
          key: const Key('carouselSheet.pickTemplateBtn'),
          tileColor: AppTheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: AppTheme.borderSubtle),
          ),
          leading: Icon(Icons.view_carousel_rounded, color: AppTheme.primary),
          title: Text(_selectedTemplate?.name ?? 'Choose Template'),
          subtitle: _selectedTemplate != null
              ? Text(
                  '${_selectedTemplate!.category} · ${_selectedTemplate!.slideCountDefault} slides',
                  style: const TextStyle(fontSize: 12),
                )
              : null,
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _pickTemplate,
        ),
        const SizedBox(height: 14),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'portrait', label: Text('Portrait 4:5')),
            ButtonSegment(value: 'square', label: Text('Square 1:1')),
          ],
          selected: {_format},
          onSelectionChanged: (s) => setState(() => _format = s.first),
        ),
        const SizedBox(height: 10),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Use Free Stock Photos (Pexels / Pixabay)', style: TextStyle(fontSize: 13.5)),
          value: _useStockPhotos,
          onChanged: (v) => setState(() => _useStockPhotos = v),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Transparent Subject Cutouts', style: TextStyle(fontSize: 13.5)),
          value: _useCutouts,
          onChanged: (v) => setState(() => _useCutouts = v),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Panoramic Seamless Bridge Slides', style: TextStyle(fontSize: 13.5)),
          value: _usePanoramic,
          onChanged: (v) => setState(() => _usePanoramic = v),
        ),
        CheckboxListTile(
          key: const Key('carouselSheet.useBrandIdentityCheckbox'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          activeColor: AppTheme.primary,
          controlAffinity: ListTileControlAffinity.trailing,
          title: const Text('Brand Identity', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          subtitle: Text(
            _selectedTemplate != null
                ? 'Template selected — uses template colors instead of brand colors'
                : _useBrandIdentity
                    ? 'Uses brand colors & language unless prompt specifies colors'
                    : 'Off — using prompt / default styling only',
            style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
          ),
          value: _useBrandIdentity,
          onChanged: (v) => setState(() => _useBrandIdentity = v ?? true),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppTheme.borderSubtle),
          ),
          child: Row(
            children: [
              Icon(Icons.photo_library_outlined, size: 16, color: AppTheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Photos: Pexels, Pixabay, Openverse & Your Library (No AI image gen)',
                  style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ElevatedButton.icon(
          key: const Key('carouselSheet.generateBtn'),
          onPressed: _start,
          icon: const Icon(Icons.auto_awesome_rounded),
          label: const Text('Design slides'),
        ),
      ];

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
        childAspectRatio: _format == 'square' ? 0.82 : 0.68,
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
