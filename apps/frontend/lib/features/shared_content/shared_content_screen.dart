import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/native_engine/pro_templates_catalog.dart';
import '../../core/providers.dart';
import '../../core/share/share_intake_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../studio/ai_2d_creator_sheet.dart';
import '../studio/teleprompter_setup_sheet.dart';
import 'shared_content_models.dart';

final sharedContentListProvider = FutureProvider.autoDispose
    .family<List<SharedContentItem>, String>((ref, projectId) async {
  final api = ref.read(apiClientProvider);
  final res = await api.get('/api/v1/social-media/shared-content', query: {'projectId': projectId});
  final raw = res['items'];
  if (raw is! List) return const [];
  return raw
      .whereType<Map>()
      .map((e) => SharedContentItem.fromJson(Map<String, dynamic>.from(e)))
      .toList();
});

class SharedContentTab extends ConsumerStatefulWidget {
  const SharedContentTab({super.key, required this.projectId});
  final String projectId;

  @override
  ConsumerState<SharedContentTab> createState() => _SharedContentTabState();
}

class _SharedContentTabState extends ConsumerState<SharedContentTab> {
  String _platform = 'all';
  String _status = 'all';
  Timer? _pollTimer;

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  void _ensurePolling(List<SharedContentItem> items) {
    final busy = items.any((i) => i.isProcessing);
    if (busy && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        if (mounted) ref.invalidate(sharedContentListProvider(widget.projectId));
      });
    } else if (!busy && _pollTimer != null) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _showAddSharedSheet() async {
    final urlCtl = TextEditingController();
    final textCtl = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Add Shared Post or Link', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              'Paste a YouTube, Instagram, Facebook, or LinkedIn link — or share directly from those apps into Trimqa.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const Key('shared.addUrl'),
              controller: urlCtl,
              decoration: const InputDecoration(
                labelText: 'Post / Reel / Video URL',
                hintText: 'https://www.instagram.com/reel/...',
                prefixIcon: Icon(Icons.link_rounded),
              ),
              keyboardType: TextInputType.url,
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('shared.addText'),
              controller: textCtl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Caption or post text (optional)',
                hintText: 'Paste LinkedIn post or caption for best results...',
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('shared.submit'),
              onPressed: () => Navigator.of(ctx).pop(true),
              icon: const Icon(Icons.bolt_rounded),
              label: const Text('Import & Analyze'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final url = urlCtl.text.trim();
    final text = textCtl.text.trim();
    if (url.isEmpty && text.isEmpty) return;

    try {
      await ref.read(shareIntakeProvider).ingest(
            projectId: widget.projectId,
            payload: IncomingSharePayload(url: url.isEmpty ? null : url, text: text.isEmpty ? null : text),
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Shared content queued for analysis.')),
        );
        ref.invalidate(sharedContentListProvider(widget.projectId));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not import link: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final asyncItems = ref.watch(sharedContentListProvider(widget.projectId));

    return Stack(
      children: [
        Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Row(
                children: [
                  for (final p in const [
                    ('all', 'All'),
                    ('youtube', 'YouTube'),
                    ('instagram', 'Instagram'),
                    ('facebook', 'Facebook'),
                    ('linkedin', 'LinkedIn'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(p.$2),
                        selected: _platform == p.$1,
                        onSelected: (_) => setState(() => _platform = p.$1),
                      ),
                    ),
                ],
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  for (final s in const [
                    ('all', 'Any status'),
                    ('ready', 'Ready'),
                    ('repurposed', 'Repurposed'),
                    ('awaiting_vision_bridge', 'Bridge'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        label: Text(s.$2),
                        selected: _status == s.$1,
                        onSelected: (_) => setState(() => _status = s.$1),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: asyncItems.when(
                loading: () => const Center(child: LoadingView()),
                error: (e, _) => ErrorView(
                  error: e,
                  onRetry: () => ref.invalidate(sharedContentListProvider(widget.projectId)),
                ),
                data: (items) {
                  WidgetsBinding.instance.addPostFrameCallback((_) => _ensurePolling(items));
                  final filtered = items.where((i) {
                    if (_platform != 'all' && i.sourcePlatform != _platform) return false;
                    if (_status == 'repurposed' && i.outputs.isEmpty) return false;
                    if (_status != 'all' && _status != 'repurposed' && i.status != _status) return false;
                    return true;
                  }).toList();

                  if (filtered.isEmpty) {
                    return RefreshIndicator(
                      onRefresh: () async => ref.invalidate(sharedContentListProvider(widget.projectId)),
                      child: ListView(
                        padding: const EdgeInsets.all(24),
                        children: [
                          const SizedBox(height: 48),
                          EmptyView(
                            icon: Icons.share_rounded,
                            title: 'No shared content yet',
                            message: 'Tap Share inside LinkedIn, Instagram, YouTube, or Facebook and choose Trimqa — or tap + Add Link below.',
                          ),
                        ],
                      ),
                    );
                  }

                  return RefreshIndicator(
                    onRefresh: () async => ref.invalidate(sharedContentListProvider(widget.projectId)),
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (ctx, idx) {
                        final item = filtered[idx];
                        return _SharedItemCard(
                          item: item,
                          onTap: () => showSharedContentDetailSheet(
                            ctx,
                            item: item,
                            onChanged: () => ref.invalidate(sharedContentListProvider(widget.projectId)),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        Positioned(
          right: 16,
          bottom: 20,
          child: FloatingActionButton.extended(
            key: const Key('shared.fabAdd'),
            onPressed: _showAddSharedSheet,
            icon: const Icon(Icons.add_link_rounded),
            label: const Text('Add Link'),
          ),
        ),
      ],
    );
  }
}

class _SharedItemCard extends StatelessWidget {
  const _SharedItemCard({required this.item, required this.onTap});
  final SharedContentItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final statusColor = switch (item.status) {
      'ready' => AppTheme.success,
      'failed' => AppTheme.error,
      'awaiting_vision_bridge' => AppTheme.warning,
      _ => AppTheme.primary,
    };
    final statusLabel = switch (item.status) {
      'ready' => item.outputs.isNotEmpty ? '${item.outputs.length} Output${item.outputs.length == 1 ? '' : 's'}' : 'Ready',
      'awaiting_vision_bridge' => 'Visual Bridge',
      'failed' => 'Failed',
      _ => 'Processing ${item.progress}%',
    };

    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: item.thumbnailUrl != null && item.thumbnailUrl!.isNotEmpty
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.network(
                          item.thumbnailUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Icon(item.platformIcon, color: AppTheme.primary),
                        ),
                      )
                    : Icon(item.platformIcon, color: AppTheme.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title?.isNotEmpty == true ? item.title! : 'Shared ${item.platformLabel} ${item.formatLabel}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _Tag(label: '${item.platformLabel} · ${item.formatLabel}', color: AppTheme.textMuted),
                        _Tag(label: statusLabel, color: statusColor),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
      );
}

Future<void> showSharedContentDetailSheet(
  BuildContext context, {
  required SharedContentItem item,
  required VoidCallback onChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => SharedContentDetailSheet(initialItem: item, onChanged: onChanged),
  );
}

class SharedContentDetailSheet extends ConsumerStatefulWidget {
  const SharedContentDetailSheet({super.key, required this.initialItem, required this.onChanged});
  final SharedContentItem initialItem;
  final VoidCallback onChanged;

  @override
  ConsumerState<SharedContentDetailSheet> createState() => _SharedContentDetailSheetState();
}

class _SharedContentDetailSheetState extends ConsumerState<SharedContentDetailSheet> {
  late SharedContentItem _item;
  bool _busy = false;
  String _busyLabel = '';
  int _carouselSlides = 6;

  @override
  void initState() {
    super.initState();
    _item = widget.initialItem;
    _carouselSlides = ((_item.analysis?['recommendedSlideCount'] as num?)?.toInt() ?? 6).clamp(3, 10);
  }

  @override
  void didUpdateWidget(covariant SharedContentDetailSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialItem.id != widget.initialItem.id ||
        oldWidget.initialItem.outputs.length != widget.initialItem.outputs.length) {
      _item = widget.initialItem;
      _carouselSlides = ((_item.analysis?['recommendedSlideCount'] as num?)?.toInt() ?? 6).clamp(3, 10);
    }
  }

  Future<void> _reloadItem() async {
    try {
      final res = await ref.read(apiClientProvider).get('/api/v1/social-media/shared-content/${_item.id}');
      if (res['item'] is Map && mounted) {
        setState(() => _item = SharedContentItem.fromJson(Map<String, dynamic>.from(res['item'] as Map)));
        widget.onChanged();
      }
    } catch (_) {}
  }

  Future<void> _repurpose(String targetFormat, {int? slideCount, String? angle}) async {
    setState(() {
      _busy = true;
      _busyLabel = switch (targetFormat) {
        'carousel' => 'Creating carousel...',
        'tutorial_script' => 'Writing tutorial script...',
        'text_post' => 'Drafting post...',
        _ => 'Writing Reel script...',
      };
    });
    try {
      final res = await ref.read(apiClientProvider).post(
        '/api/v1/social-media/shared-content/${_item.id}/repurpose',
        body: {
          'targetFormat': targetFormat,
          'slideCount': ?slideCount,
          'angle': ?angle,
        },
      );
      await _reloadItem();
      if (res['output'] is Map && mounted) {
        final out = SharedContentOutput.fromJson(Map<String, dynamic>.from(res['output'] as Map));
        _openOutputViewer(out);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Repurpose failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choreograph2d(SharedContentOutput scriptOut) async {
    setState(() {
      _busy = true;
      _busyLabel = '2D Director planning scenes...';
    });
    try {
      final res = await ref.read(apiClientProvider).post(
        '/api/v1/social-media/shared-content/${_item.id}/outputs/${scriptOut.id}/choreograph-2d',
        body: {'aspectRatio': '9:16'},
      );
      await _reloadItem();
      if (res['output'] is Map && mounted) {
        final bpOut = SharedContentOutput.fromJson(Map<String, dynamic>.from(res['output'] as Map));
        _openBlueprintViewer(bpOut);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('2D Director failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openOutputViewer(SharedContentOutput out) {
    if (out.outputType == 'carousel') {
      _openCarouselViewer(out);
    } else if (out.outputType == 'blueprint_2d') {
      _openBlueprintViewer(out);
    } else {
      _openScriptViewer(out);
    }
  }

  void _openScriptViewer(SharedContentOutput out) {
    final script = out.payload['script']?.toString() ?? '';
    final hook = out.payload['hook']?.toString() ?? '';
    final existingBp = _item.latestBlueprint2d;
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        maxChildSize: 0.95,
        builder: (_, ctl) => ListView(
          controller: ctl,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          children: [
            Text(out.title ?? 'Repurposed Script', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(script, style: const TextStyle(fontSize: 14.5, height: 1.5)),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: script));
                      ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Script copied')));
                    },
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('Copy'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    key: const Key('shared.shootVideo'),
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      showTeleprompterSetupSheet(
                        context,
                        projectId: _item.projectId,
                        prefillScript: script,
                        prefillHook: hook,
                      );
                    },
                    icon: const Icon(Icons.videocam_rounded, size: 18),
                    label: const Text('Shoot Video'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              key: const Key('shared.make2d'),
              onPressed: () {
                Navigator.of(ctx).pop();
                if (existingBp != null) {
                  _openBlueprintViewer(existingBp);
                } else {
                  _choreograph2d(out);
                }
              },
              icon: const Icon(Icons.auto_awesome_motion_rounded, size: 18),
              label: Text(existingBp != null ? 'View 2D Animation Plan' : 'Make with 2D Animator'),
            ),
          ],
        ),
      ),
    );
  }

  void _openCarouselViewer(SharedContentOutput out) {
    final slidesRaw = out.payload['slides'];
    final slides = slidesRaw is List ? slidesRaw.whereType<Map>().toList() : <Map>[];
    final caption = out.payload['caption']?.toString() ?? '';
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.82,
        maxChildSize: 0.96,
        builder: (_, ctl) => ListView(
          controller: ctl,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          children: [
            Text(out.title ?? 'Generated Carousel', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('${slides.length} slides ready for posting', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
            const SizedBox(height: 12),
            for (final s in slides)
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('SLIDE ${s['index']} · ${(s['role'] ?? 'value').toString().toUpperCase()}',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.primary)),
                      const SizedBox(height: 4),
                      Text(s['headline']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                      if ((s['body'] ?? '').toString().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(s['body'].toString(), style: const TextStyle(fontSize: 13.5, height: 1.4)),
                      ],
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const Key('shared.createCarouselPost'),
              onPressed: () {
                Navigator.of(ctx).pop();
                context.push(
                  '/posts/new?projectId=${_item.projectId}',
                  extra: {
                    'prefill': {
                      'title': out.title ?? _item.title ?? 'Carousel',
                      'caption': caption,
                      'mediaType': 'carousel',
                    },
                  },
                );
              },
              icon: const Icon(Icons.send_rounded, size: 18),
              label: const Text('Create Post Draft'),
            ),
          ],
        ),
      ),
    );
  }

  void _openBlueprintViewer(SharedContentOutput out) {
    final bp = out.payload;
    final art = bp['artDirection']?.toString() ?? '';
    final tplId = bp['templateId']?.toString() ?? 'obsidian_minimal';
    final cardsRaw = bp['directionCards'];
    final cards = cardsRaw is List ? cardsRaw.whereType<Map>().toList() : <Map>[];
    final narration = bp['narrationLines'] is List
        ? (bp['narrationLines'] as List).map((e) => e.toString()).join('\n\n')
        : '';
    final tpl = ProTemplatesCatalog.templates.firstWhere(
      (t) => t.id == tplId,
      orElse: () => ProTemplatesCatalog.templates.first,
    );

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        maxChildSize: 0.96,
        builder: (_, ctl) => ListView(
          controller: ctl,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          children: [
            const Text('2D Animation Direction Plan', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('Template: ${tpl.name} · ${cards.length} choreographed scenes',
                style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w600, fontSize: 12.5)),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(art, style: const TextStyle(fontSize: 13.5, height: 1.45)),
            ),
            const SizedBox(height: 12),
            for (final c in cards)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Scene ${c['sceneIndex']} · ${c['easing']} · SFX: ${c['sfx']}',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.primary)),
                      const SizedBox(height: 4),
                      Text(c['cardVisuals']?.toString() ?? '', style: const TextStyle(fontSize: 13)),
                      const SizedBox(height: 2),
                      Text(c['motionChoreography']?.toString() ?? '',
                          style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('shared.launch2dRender'),
              onPressed: () {
                Navigator.of(ctx).pop();
                showAi2dCreatorSheet(
                  context,
                  projectId: _item.projectId,
                  initialPrompt: _item.title ?? bp['title']?.toString(),
                  initialScript: narration,
                  initialTemplateId: tplId,
                );
              },
              icon: const Icon(Icons.movie_creation_rounded, size: 18),
              label: const Text('Generate 2D Animated Video'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final analysis = _item.analysis;
    final scriptOut = _item.latestScript;
    final carouselOut = _item.latestCarousel;
    final textOut = _item.latestTextPost;
    final bpOut = _item.latestBlueprint2d;
    final videoOut = _item.latestVideo2d;
    final whyList = analysis?['whyItWorks'] is List
        ? (analysis!['whyItWorks'] as List).map((e) => e.toString()).toList()
        : const <String>[];

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.80,
        maxChildSize: 0.96,
        minChildSize: 0.45,
        builder: (_, ctl) => ListView(
          controller: ctl,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(color: Colors.grey.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(99)),
              ),
            ),
            Row(
              children: [
                Icon(_item.platformIcon, color: AppTheme.primary),
                const SizedBox(width: 8),
                Text('${_item.platformLabel} · ${_item.formatLabel}',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                const Spacer(),
                if (_item.sourceUrl != null && _item.sourceUrl!.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri.parse(_item.sourceUrl!), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('Open'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _item.title ?? 'Shared Content',
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),

            if (_item.isProcessing) ...[
              LinearProgressIndicator(value: _item.progress > 0 ? _item.progress / 100.0 : null),
              const SizedBox(height: 8),
              Text('Analyzing post (${_item.stage.replaceAll('_', ' ')})...', style: TextStyle(color: AppTheme.textMuted)),
              const SizedBox(height: 14),
            ],

            if (_item.status == 'awaiting_vision_bridge') ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.warning.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Waiting for Visual Bridge analysis (${_item.extractedFrameCount} keyframes extracted). Inject ShotLog JSON or switch SHARED_VISION_MODE=auto.',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(height: 12),
            ],

            if (analysis != null) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text('Post Breakdown', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        const Spacer(),
                        _Tag(label: 'Hook ${analysis['hookScore'] ?? 0}/100', color: AppTheme.primary),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(analysis['summary']?.toString() ?? '', style: const TextStyle(fontSize: 13.5, height: 1.4)),
                    if (whyList.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      for (final w in whyList)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text('• $w', style: TextStyle(fontSize: 12.5, color: AppTheme.textMuted)),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            if (_busy) ...[
              Row(
                children: [
                  const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 10),
                  Text(_busyLabel, style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
              const SizedBox(height: 14),
            ],

            const Text('Repurpose for Your Brand', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 10),

            // Stateful primary Reel / Tutorial Script button (flips to View Script once generated!)
            FilledButton.icon(
              key: const Key('shared.action.script'),
              onPressed: _busy
                  ? null
                  : () {
                      if (scriptOut != null) {
                        _openScriptViewer(scriptOut);
                      } else {
                        _repurpose('reel_script');
                      }
                    },
              icon: Icon(scriptOut != null ? Icons.visibility_rounded : Icons.auto_awesome_rounded),
              label: Text(scriptOut != null ? 'View Script' : 'Repurpose as Reel Script'),
            ),
            const SizedBox(height: 8),

            // Slide count selector + Stateful Carousel button
            if (carouselOut == null)
              Row(
                children: [
                  const Text('Slides:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  Expanded(
                    child: Slider(
                      min: 3,
                      max: 10,
                      divisions: 7,
                      value: _carouselSlides.toDouble(),
                      label: '$_carouselSlides',
                      onChanged: (v) => setState(() => _carouselSlides = v.round()),
                    ),
                  ),
                  Text('$_carouselSlides', style: const TextStyle(fontWeight: FontWeight.w700)),
                ],
              ),
            FilledButton.tonalIcon(
              key: const Key('shared.action.carousel'),
              onPressed: _busy
                  ? null
                  : () {
                      if (carouselOut != null) {
                        _openCarouselViewer(carouselOut);
                      } else {
                        _repurpose('carousel', slideCount: _carouselSlides);
                      }
                    },
              icon: Icon(carouselOut != null ? Icons.view_carousel_rounded : Icons.auto_awesome_mosaic_rounded),
              label: Text(carouselOut != null ? 'View Carousel' : 'Turn into Carousel ($_carouselSlides slides)'),
            ),
            const SizedBox(height: 8),

            OutlinedButton.icon(
              key: const Key('shared.action.textPost'),
              onPressed: _busy
                  ? null
                  : () {
                      if (textOut != null) {
                        _openScriptViewer(textOut);
                      } else {
                        _repurpose('text_post');
                      }
                    },
              icon: Icon(textOut != null ? Icons.visibility_outlined : Icons.article_rounded),
              label: Text(textOut != null ? 'View Post Draft' : 'Turn into Text Post'),
            ),

            if (scriptOut != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('shared.action.2d'),
                onPressed: _busy
                    ? null
                    : () {
                        if (videoOut != null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('2D video attached and ready in Studio.')),
                          );
                        } else if (bpOut != null) {
                          _openBlueprintViewer(bpOut);
                        } else {
                          _choreograph2d(scriptOut);
                        }
                      },
                icon: Icon(bpOut != null ? Icons.play_circle_outline_rounded : Icons.auto_awesome_motion_rounded),
                label: Text(videoOut != null
                    ? 'View 2D Video'
                    : bpOut != null
                        ? 'View 2D Animation Plan'
                        : 'Make with 2D Animator'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
