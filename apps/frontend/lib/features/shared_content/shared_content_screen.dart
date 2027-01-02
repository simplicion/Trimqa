import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/content_languages.dart';
import '../../core/native_engine/pro_templates_catalog.dart';
import '../../core/providers.dart';
import '../../core/routing/app_navigation.dart';
import '../../core/services/active_tasks_service.dart';
import '../../core/services/install_referrer_service.dart';
import '../../core/share/share_intake_service.dart';
import '../../core/state/optimistic_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/audit_timestamps.dart';
import '../../core/widgets/ai_command_edit_bar.dart';
import '../../core/widgets/common.dart';
import '../projects/project_provider.dart';
import '../capture/teleprompter_setup_sheet.dart';
import '../planner/carousel_sheet.dart';
import '../video_agent/providers/video_agent_providers.dart';
import 'carousel_slide_renderer.dart';
import 'carousel_template_picker_sheet.dart';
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

/// Live badge count for the Home screen `Shared Content` tile (processing + ready-unrepurposed items).
final sharedContentBadgeCountProvider = FutureProvider.autoDispose
    .family<int, String>((ref, projectId) async {
  try {
    final items = await ref.watch(sharedContentListProvider(projectId).future);
    return items.where((i) => i.isProcessing || (i.status == 'ready' && i.outputs.isEmpty)).length;
  } catch (_) {
    return 0;
  }
});

class SharedContentTab extends ConsumerStatefulWidget {
  const SharedContentTab({super.key, required this.projectId});
  final String projectId;

  @override
  ConsumerState<SharedContentTab> createState() => _SharedContentTabState();
}

class _SharedContentTabState extends ConsumerState<SharedContentTab> {
  final TextEditingController _searchCtl = TextEditingController();
  String _search = '';
  String _platform = 'all';
  String _status = 'all';
  bool _selectMode = false;
  final Set<String> _selectedIds = {};
  bool _deleting = false;
  Timer? _pollTimer;

  @override
  void dispose() {
    _pollTimer?.cancel();
    _searchCtl.dispose();
    super.dispose();
  }

  InputDecoration _dropdownDecoration(String label) => InputDecoration(
        labelText: label,
        labelStyle: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        filled: true,
        fillColor: AppTheme.surfaceElevated,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppTheme.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppTheme.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppTheme.primary.withValues(alpha: 0.7)),
        ),
      );

  Future<void> _deleteSelectedItems() async {
    if (_selectedIds.isEmpty) return;
    final count = _selectedIds.length;
    final ok = await confirm(
      context,
      title: 'Delete $count shared ${count == 1 ? 'item' : 'items'}?',
      message: 'Selected shared links and repurposed outputs will be permanently deleted.',
      action: 'Delete ($count)',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _deleting = true);
    try {
      final api = ref.read(apiClientProvider);
      final ids = _selectedIds.toList();
      final res = await api.post(
        '/api/v1/social-media/shared-content/bulk-delete',
        body: {'projectId': widget.projectId, 'ids': ids},
      );
      final deleted = (res['deletedCount'] as num?)?.toInt() ?? ids.length;
      _selectedIds.clear();
      _selectMode = false;
      ref.invalidate(sharedContentListProvider(widget.projectId));
      ref.invalidate(projectDashboardProvider(widget.projectId));
      if (mounted) showSuccess(context, 'Deleted $deleted shared ${deleted == 1 ? 'item' : 'items'}');
    } catch (e) {
      if (mounted) showError(context, 'Could not delete selected items: ${errorText(e)}');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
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
    String url = '';
    String text = '';
    bool? ok;
    try {
      ok = await showModalBottomSheet<bool>(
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
      url = urlCtl.text.trim();
      text = textCtl.text.trim();
    } finally {
      urlCtl.dispose();
      textCtl.dispose();
    }
    if (ok != true || !mounted) return;
    if (url.isEmpty && text.isEmpty) return;

    ref.read(shareIntakeProvider).startInAppShare(
          projectId: widget.projectId,
          payload: IncomingSharePayload(url: url.isEmpty ? null : url, text: text.isEmpty ? null : text),
        );
  }

  @override
  Widget build(BuildContext context) {
    final asyncItems = ref.watch(sharedContentListProvider(widget.projectId));
    final allItems = asyncItems.valueOrNull ?? const <SharedContentItem>[];
    final filteredPreview = _filterItems(allItems);
    final selectableIds = filteredPreview.map((i) => i.id).toList();
    final allSelected =
        selectableIds.isNotEmpty && selectableIds.every(_selectedIds.contains);

    return Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Column(
                children: [
                  TextField(
                    key: const Key('shared.searchInput'),
                    controller: _searchCtl,
                    style: const TextStyle(fontSize: 13.5),
                    onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
                    decoration: searchFieldDecoration(
                      'Search shared content',
                      showClear: _search.isNotEmpty,
                      onClear: () {
                        _searchCtl.clear();
                        setState(() => _search = '');
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: const Key('shared.platformDropdown'),
                          initialValue: _platform,
                          isExpanded: true,
                          style: TextStyle(fontSize: 12.5, color: AppTheme.textPrimary),
                          decoration: _dropdownDecoration('Platform'),
                          items: const [
                            DropdownMenuItem(value: 'all', child: Text('All Platforms')),
                            DropdownMenuItem(value: 'youtube', child: Text('YouTube')),
                            DropdownMenuItem(value: 'instagram', child: Text('Instagram')),
                            DropdownMenuItem(value: 'facebook', child: Text('Facebook')),
                            DropdownMenuItem(value: 'linkedin', child: Text('LinkedIn')),
                          ],
                          onChanged: (v) => setState(() => _platform = v ?? 'all'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: const Key('shared.statusDropdown'),
                          initialValue: _status,
                          isExpanded: true,
                          style: TextStyle(fontSize: 12.5, color: AppTheme.textPrimary),
                          decoration: _dropdownDecoration('Status'),
                          items: const [
                            DropdownMenuItem(value: 'all', child: Text('All Status')),
                            DropdownMenuItem(value: 'processing', child: Text('Processing')),
                            DropdownMenuItem(value: 'ready', child: Text('Ready')),
                            DropdownMenuItem(value: 'repurposed', child: Text('Repurposed')),
                            DropdownMenuItem(value: 'awaiting_vision_bridge', child: Text('Bridge')),
                            DropdownMenuItem(value: 'failed', child: Text('Failed')),
                          ],
                          onChanged: (v) => setState(() => _status = v ?? 'all'),
                        ),
                      ),
                    ],
                  ),
                  if (_selectMode) ...[
                    const SizedBox(height: 8),
                    Container(
                      key: const Key('shared.selectionBar'),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextButton(
                                    key: const Key('shared.selectAllBtn'),
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                                    ),
                                    onPressed: _deleting
                                        ? null
                                        : () => setState(() {
                                              if (allSelected) {
                                                _selectedIds.removeAll(selectableIds);
                                              } else {
                                                _selectedIds.addAll(selectableIds);
                                              }
                                            }),
                                    child: Text(
                                      allSelected ? 'Deselect' : 'All (${selectableIds.length})',
                                      maxLines: 1,
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                                    ),
                                    onPressed: _deleting
                                        ? null
                                        : () => setState(() {
                                              _selectMode = false;
                                              _selectedIds.clear();
                                            }),
                                    child: const Text('Cancel', style: TextStyle(fontSize: 12.5)),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          FilledButton.icon(
                            key: const Key('shared.bulkDeleteBtn'),
                            onPressed: (_selectedIds.isEmpty || _deleting)
                                ? null
                                : _deleteSelectedItems,
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.error,
                              foregroundColor: Colors.white,
                              visualDensity: VisualDensity.compact,
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            ),
                            icon: const Icon(Icons.delete_outline_rounded, size: 15),
                            label: Text(
                              _deleting ? 'Deleting...' : 'Delete (${_selectedIds.length})',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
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
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    _ensurePolling(items);
                    final notifier = ref.read(activeTasksProvider.notifier);
                    for (final it in items) {
                      if (it.isProcessing) {
                        notifier.upsert(ActiveTaskItem(
                          id: 'shared:${it.id}',
                          kind: 'shared_content',
                          projectId: widget.projectId,
                          title: it.title ?? 'Shared ${it.platformLabel} post',
                          stage: it.stage.isNotEmpty ? it.stage : 'Analyzing post…',
                          progress: it.progress,
                          status: ActiveTaskStatus.running,
                          updatedAt: DateTime.now(),
                          route: '/projects/${widget.projectId}/shared_content',
                        ));
                      } else if (it.status == 'ready') {
                        notifier.complete('shared:${it.id}', stage: 'Ready to repurpose');
                      } else if (it.status == 'failed') {
                        notifier.fail('shared:${it.id}', it.errorMessage ?? 'Analysis failed');
                      }
                    }
                  });
                  final filtered = _filterItems(items);

                  if (filtered.isEmpty) {
                    return RefreshIndicator(
                      onRefresh: () async => ref.invalidate(sharedContentListProvider(widget.projectId)),
                      child: ListView(
                        padding: const EdgeInsets.all(24),
                        children: [
                          const SizedBox(height: 48),
                          EmptyView(
                            icon: Icons.share_rounded,
                            title: items.isEmpty ? 'No shared content yet' : 'No matching shared content',
                            message: items.isEmpty
                                ? 'Tap Share inside LinkedIn, Instagram, YouTube, or Facebook and choose Trimqa — or tap + Add Link below.'
                                : 'Try clearing your search or changing Platform / Status filters.',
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
                          selectable: _selectMode,
                          selected: _selectedIds.contains(item.id),
                          onSelectedChanged: (sel) => setState(() {
                            if (sel) {
                              _selectedIds.add(item.id);
                            } else {
                              _selectedIds.remove(item.id);
                            }
                          }),
                          onLongPress: () => setState(() {
                            _selectMode = true;
                            _selectedIds.add(item.id);
                          }),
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

  List<SharedContentItem> _filterItems(List<SharedContentItem> items) => items.where((i) {
        if (_platform != 'all' && i.sourcePlatform != _platform) return false;
        if (_status == 'processing' && !i.isProcessing) return false;
        if (_status == 'repurposed' && i.outputs.isEmpty) return false;
        if (_status != 'all' &&
            _status != 'processing' &&
            _status != 'repurposed' &&
            i.status != _status) {
          return false;
        }
        if (_search.isNotEmpty) {
          final haystack =
              '${i.title ?? ''} ${i.authorHandle ?? ''} ${i.rawSharedText ?? ''} ${i.sourceUrl ?? ''} ${i.platformLabel} ${i.formatLabel}'
                  .toLowerCase();
          if (!haystack.contains(_search)) return false;
        }
        return true;
      }).toList();
}

class _SharedItemCard extends StatelessWidget {
  const _SharedItemCard({
    required this.item,
    required this.onTap,
    this.selectable = false,
    this.selected = false,
    this.onSelectedChanged,
    this.onLongPress,
  });
  final SharedContentItem item;
  final VoidCallback onTap;
  final bool selectable;
  final bool selected;
  final ValueChanged<bool>? onSelectedChanged;
  final VoidCallback? onLongPress;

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
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? AppTheme.primary : AppTheme.borderSubtle,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: selectable ? () => onSelectedChanged?.call(!selected) : onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              if (selectable) ...[
                Checkbox(
                  value: selected,
                  onChanged: (v) => onSelectedChanged?.call(v == true),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                const SizedBox(width: 6),
              ],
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
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Flexible(
                          child: _Tag(label: '${item.platformLabel} · ${item.formatLabel}', color: AppTheme.textMuted),
                        ),
                        const SizedBox(width: 6),
                        _Tag(label: statusLabel, color: statusColor),
                      ],
                    ),
                    AuditMicroLine(
                      padding: const EdgeInsets.only(top: 5),
                      fontSize: 9.5,
                      text: buildAuditSummary(
                        createdAt: item.createdAt,
                        updatedAt: item.updatedAt,
                        createdVerb: 'Saved',
                        updatedVerb: 'Updated',
                      ),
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
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color),
        ),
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
  String _scriptAngle = 'Direct Take';
  String _topicMode = 'keep_original'; // keep_original (default) | adapt_to_brand
  ContentLanguageSpec? _overrideLanguage;
  bool _showSourceText = false;

  @override
  void initState() {
    super.initState();
    _syncFrom(widget.initialItem);
  }

  @override
  void didUpdateWidget(covariant SharedContentDetailSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialItem.id != widget.initialItem.id ||
        oldWidget.initialItem.status != widget.initialItem.status ||
        oldWidget.initialItem.progress != widget.initialItem.progress ||
        oldWidget.initialItem.outputs.length != widget.initialItem.outputs.length) {
      _syncFrom(widget.initialItem);
    }
  }

  void _syncFrom(SharedContentItem item) {
    _item = item;
    _carouselSlides = ((item.analysis?['recommendedSlideCount'] as num?)?.toInt() ?? 6).clamp(3, 10);
  }

  Future<void> _reloadItem() async {
    try {
      final res = await ref.read(apiClientProvider).get(
        '/api/v1/social-media/shared-content/${_item.id}',
        query: {'projectId': _item.projectId},
      );
      if (res['item'] is Map && mounted) {
        setState(() => _syncFrom(SharedContentItem.fromJson(Map<String, dynamic>.from(res['item'] as Map))));
        widget.onChanged();
      }
    } catch (_) {}
  }

  Future<void> _deleteItem() async {
    final ok = await confirm(
      context,
      title: 'Delete shared item?',
      message: 'This removes the imported post and its repurposed drafts.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await ref.read(inFlightActionsProvider.notifier).runExclusive(
      'shared:delete:${_item.id}',
      () async {
        try {
          await ref.read(apiClientProvider).delete(
            '/api/v1/social-media/shared-content/${_item.id}?projectId=${Uri.encodeComponent(_item.projectId)}',
          );
          widget.onChanged();
          if (mounted) Navigator.of(context).pop();
        } catch (e) {
          if (mounted) showError(context, 'Delete failed: $e');
        }
      },
    );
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
          'topicMode': _topicMode,
          'slideCount': ?slideCount,
          'angle': ?angle,
          if (_overrideLanguage != null) 'language': _overrideLanguage!.toJson(),
        },
      );
      await _reloadItem();
      if (res['output'] is Map && mounted) {
        final out = SharedContentOutput.fromJson(Map<String, dynamic>.from(res['output'] as Map));
        _openOutputViewer(out);
      }
    } catch (e) {
      if (mounted) {
        showError(context, 'Repurpose failed: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _launch2dVideoFromScript({
    String? title,
    String? hook,
    String? script,
    String? artDirection,
    int? durationSec,
  }) {
    final cleanTitle = (title ?? _item.title ?? '').trim();
    final cleanHook = (hook ?? '').trim();
    final cleanScript = (script ?? '').trim();
    final cleanArt = (artDirection ?? '').trim();
    final prompt = [
      if (cleanTitle.isNotEmpty) 'Create an AI video for: $cleanTitle',
      if (cleanHook.isNotEmpty) 'Hook: $cleanHook',
      if (cleanScript.isNotEmpty) 'Script:\n$cleanScript',
      if (cleanArt.isNotEmpty) 'Visual direction:\n$cleanArt',
    ].join('\n\n');
    open2dAnimationFlow(
      context,
      ref,
      projectId: _item.projectId,
      initialPrompt: prompt.isNotEmpty ? prompt : null,
      initialDurationSec: durationSec ?? 60,
    );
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
    final ctlText = TextEditingController(text: out.payload['script']?.toString() ?? '');
    final hook = out.payload['hook']?.toString() ?? '';
    String? prevScriptBackup;
    bool saving = false;

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.80,
          maxChildSize: 0.96,
          builder: (_, scrollCtl) => ListView(
            controller: scrollCtl,
            padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(ctx).viewInsets.bottom + 28),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(out.title ?? 'Repurposed Script',
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                        AuditMicroLine(
                          showIcon: false,
                          padding: const EdgeInsets.only(top: 2),
                          fontSize: 10,
                          text: buildAuditSummary(
                            createdAt: out.createdAt ?? out.updatedAt,
                            updatedAt: out.updatedAt,
                            createdVerb: 'Generated',
                            updatedVerb: 'Updated',
                          ),
                        ),
                      ],
                    ),
                  ),
                  AiCommandEditBar(
                    projectId: _item.projectId,
                    contentType: 'video_script',
                    getCurrentContent: () => {
                      'title': out.title ?? _item.title ?? 'Script',
                      'hook': hook,
                      'script': ctlText.text,
                      'lines': ctlText.text.split(RegExp(r'\n+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
                    },
                    canUndo: prevScriptBackup != null,
                    onUndo: () {
                      if (prevScriptBackup != null) {
                        setSheetState(() {
                          ctlText.text = prevScriptBackup!;
                          prevScriptBackup = null;
                        });
                      }
                    },
                    onTransformed: (updated, _) async {
                      final nextScript = updated['script']?.toString().trim();
                      if (nextScript != null && nextScript.isNotEmpty) {
                        prevScriptBackup = ctlText.text;
                        setSheetState(() => ctlText.text = nextScript);
                        try {
                          await ref.read(apiClientProvider).patch(
                            '/api/v1/social-media/shared-content/${_item.id}/outputs/${out.id}',
                            body: {'script': nextScript},
                          );
                          await _reloadItem();
                        } catch (_) {}
                      }
                    },
                  ),
                  const SizedBox(width: 4),
                  TextButton.icon(
                    key: const Key('shared.saveScript'),
                    onPressed: saving
                        ? null
                        : () async {
                            setSheetState(() => saving = true);
                            try {
                              await ref.read(apiClientProvider).patch(
                                '/api/v1/social-media/shared-content/${_item.id}/outputs/${out.id}',
                                body: {'script': ctlText.text},
                              );
                              await _reloadItem();
                              if (ctx.mounted) {
                                showSuccess(ctx, 'Script saved');
                              }
                            } catch (e) {
                              if (ctx.mounted) {
                                showError(ctx, 'Save failed: $e');
                              }
                            } finally {
                              if (ctx.mounted) setSheetState(() => saving = false);
                            }
                          },
                    icon: const Icon(Icons.save_rounded, size: 18),
                    label: Text(saving ? 'Saving...' : 'Save'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('shared.scriptField'),
                controller: ctlText,
                maxLines: 10,
                minLines: 6,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
                style: const TextStyle(fontSize: 14.5, height: 1.5),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: ctlText.text));
                        showSuccess(ctx, 'Script copied');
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
                          prefillScript: ctlText.text,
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
                  final scriptBody = ctlText.text;
                  Navigator.of(ctx).pop();
                  _launch2dVideoFromScript(
                    title: out.title ?? _item.title,
                    hook: hook,
                    script: scriptBody,
                    durationSec: (out.payload['estimatedDurationSec'] as num?)?.toInt(),
                  );
                },
                icon: const Icon(Icons.auto_awesome_motion_rounded, size: 18),
                label: const Text('Create AI Video'),
              ),
            ],
          ),
        ),
      ),
    ).whenComplete(ctlText.dispose);
  }

  void _openCarouselViewer(SharedContentOutput out) {
    final slidesRaw = out.payload['slides'];
    List<Map> slides = slidesRaw is List ? slidesRaw.whereType<Map>().map((e) => Map.from(e)).toList() : <Map>[];
    String caption = out.payload['caption']?.toString() ?? '';
    String titleText = out.title ?? 'Generated Carousel';
    List<Map>? prevSlidesBackup;
    final activeProj = ref.read(activeProjectProvider).valueOrNull;
    final brandVoice = ref.read(brandVoiceProvider(_item.projectId)).valueOrNull;
    final carouselLang = brandVoice?.contentLanguages.carousel;
    final isRtlCarousel = carouselLang?.isRtl ?? false;
    final initialDesignMap = out.payload['designSpec'];
    CarouselDesignSpec activeDesign = initialDesignMap is Map
        ? CarouselDesignSpec.fromJson(Map<String, dynamic>.from(initialDesignMap)).copyWith(rtl: isRtlCarousel)
        : CarouselDesignSpec.presets.first.copyWith(
            creatorName: (activeProj?.name ?? '').trim().isNotEmpty ? activeProj!.name.trim() : null,
            rtl: isRtlCarousel,
          );
    final designPromptCtl = TextEditingController(text: activeDesign.userPrompt ?? '');
    bool useBrandIdentity = true;
    bool selectedTemplate = false;
    List<String> slidePaths = [];
    List<RenderedCarouselSlide> persistedSlides = List<RenderedCarouselSlide>.of(out.renderedSlides);
    bool rendering = false;
    bool creatingPost = false;

    Future<void> renderSlidesWithSpec(StateSetter setSheetState, BuildContext ctx, CarouselDesignSpec spec) async {
      setSheetState(() => rendering = true);
      final taskId = 'carousel:${out.id}';
      final tasks = ref.read(activeTasksProvider.notifier);
      try {
        final brandName = (spec.creatorName ?? activeProj?.name ?? '').trim();
        final resolvedSpec = spec.copyWith(
          creatorName: brandName.isNotEmpty ? brandName : null,
          rtl: isRtlCarousel,
        );
        final generated = await generateCarouselSlideFiles(
          outputId: out.id,
          slides: slides,
          designSpec: resolvedSpec,
          brandLabel: brandName.isNotEmpty ? brandName.toUpperCase() : 'TRIMQA',
          accent: resolvedSpec.accent,
          onSlideProgress: (cur, total) {
            tasks.upsert(ActiveTaskItem(
              id: taskId,
              kind: 'carousel_render',
              projectId: _item.projectId,
              title: 'Rendering Carousel Slides (4:5 JPEG)',
              stage: 'Slide $cur of $total',
              progress: ((cur / total.clamp(1, 20)) * 100).round(),
              status: ActiveTaskStatus.running,
              updatedAt: DateTime.now(),
            ));
          },
        );
        if (ctx.mounted) setSheetState(() => slidePaths = generated);

        // Persist rendered slides to Cloudflare R2 and automatically replace old R2 objects
        if (generated.isNotEmpty) {
          tasks.upsert(ActiveTaskItem(
            id: taskId,
            kind: 'carousel_render',
            projectId: _item.projectId,
            title: 'Saving Carousel Slides to Cloud',
            stage: 'Uploading ${generated.length} slides...',
            progress: 92,
            status: ActiveTaskStatus.running,
            updatedAt: DateTime.now(),
          ));
          try {
            final encodedSlides = <Map<String, dynamic>>[];
            for (var i = 0; i < generated.length; i++) {
              final bytes = await File(generated[i]).readAsBytes();
              encodedSlides.add({
                'index': i + 1,
                'mimeType': 'image/jpeg',
                'imageBase64': base64Encode(bytes),
              });
            }
            final uploadRes = await ref.read(apiClientProvider).post(
              '/api/v1/social-media/shared-content/${_item.id}/outputs/${out.id}/carousel-media',
              body: {
                'slides': encodedSlides,
                'designSpec': resolvedSpec.toJson(),
              },
            );
            final rawUploaded = uploadRes['renderedSlides'];
            if (rawUploaded is List && ctx.mounted) {
              setSheetState(() {
                persistedSlides = rawUploaded
                    .whereType<Map>()
                    .map((e) => RenderedCarouselSlide.fromJson(Map<String, dynamic>.from(e)))
                    .where((s) => s.url.isNotEmpty)
                    .toList();
              });
            }
            await _reloadItem();
          } catch (_) {
            // Keep local rendered files usable in Post Composer even if R2 upload fails offline.
          }
        }
        tasks.complete(taskId, stage: '${generated.length} slides saved');
      } catch (e) {
        tasks.fail(taskId, e.toString());
        if (ctx.mounted) showError(ctx, 'Slide export failed: $e');
      } finally {
        if (ctx.mounted) setSheetState(() => rendering = false);
      }
    }

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.90,
          maxChildSize: 0.96,
          builder: (_, ctl) {
            final previewCount = slidePaths.isNotEmpty ? slidePaths.length : persistedSlides.length;
            return ListView(
              controller: ctl,
              padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(ctx).viewInsets.bottom + 28),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(titleText, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    ),
                    AiCommandEditBar(
                      projectId: _item.projectId,
                      contentType: 'carousel',
                      hintText: 'Ask AI: "Convert slides to Hinglish", "Add proof", "Shorter"...',
                      getCurrentContent: () => {
                        'title': titleText,
                        'caption': caption,
                        'slideCount': slides.length,
                        'slides': slides,
                      },
                      canUndo: prevSlidesBackup != null,
                      onUndo: () {
                        if (prevSlidesBackup != null) {
                          setSheetState(() {
                            slides = prevSlidesBackup!;
                            prevSlidesBackup = null;
                          });
                        }
                      },
                      onTransformed: (updated, _) async {
                        final nextSlides = updated['slides'];
                        if (nextSlides is List && nextSlides.length >= 3) {
                          prevSlidesBackup = slides.map((e) => Map.from(e)).toList();
                          final parsedSlides = nextSlides.whereType<Map>().map((e) => Map.from(e)).toList();
                          setSheetState(() {
                            slides = parsedSlides;
                            if (updated['title'] != null) titleText = updated['title'].toString();
                            if (updated['caption'] != null) caption = updated['caption'].toString();
                          });
                          try {
                            await ref.read(apiClientProvider).patch(
                              '/api/v1/social-media/shared-content/${_item.id}/outputs/${out.id}',
                              body: {'slides': parsedSlides, 'caption': caption, 'title': titleText},
                            );
                            await _reloadItem();
                          } catch (_) {}
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text('${slides.length} slides · 1080×1350 (4:5 JPEG)',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
                AuditMicroLine(
                  padding: const EdgeInsets.only(top: 3),
                  fontSize: 10,
                  text: buildAuditSummary(
                    createdAt: out.createdAt ?? out.updatedAt,
                    updatedAt: out.updatedAt,
                    createdVerb: 'Generated',
                    updatedVerb: 'Updated',
                  ),
                ),
                const SizedBox(height: 12),

                if (previewCount > 0) ...[
                  SizedBox(
                    height: 196,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: previewCount,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (_, i) => ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: slidePaths.isNotEmpty
                            ? Image.file(File(slidePaths[i]), width: 156, height: 196, fit: BoxFit.cover)
                            : Image.network(
                                persistedSlides[i].url,
                                width: 156,
                                height: 196,
                                fit: BoxFit.cover,
                                loadingBuilder: (_, child, progress) => progress == null
                                    ? child
                                    : Container(
                                        width: 156,
                                        height: 196,
                                        color: AppTheme.surfaceElevated,
                                        child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                                      ),
                                errorBuilder: (_, _, _) => Container(
                                  width: 156,
                                  height: 196,
                                  color: AppTheme.surfaceElevated,
                                  child: Icon(Icons.broken_image_outlined, color: AppTheme.textMuted),
                                ),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: activeDesign.accent,
                              shape: BoxShape.circle,
                              border: Border.all(color: activeDesign.background, width: 1.5),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              activeDesign.designSummary ?? activeDesign.presetId,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            key: const Key('shared.carouselTemplateBtn'),
                            onPressed: rendering
                                ? null
                                : () async {
                                    final firstSlide = slides.isNotEmpty ? slides.first : const {};
                                    final picked = await showCarouselTemplatePickerSheet(
                                      ctx,
                                      currentSpec: activeDesign,
                                      sampleHeadline: firstSlide['headline']?.toString() ?? titleText,
                                      sampleBody: firstSlide['body']?.toString() ??
                                          'Lead with tension, show proof fast, and keep every slide scannable.',
                                      brandLabel: (activeProj?.name ?? 'TRIMQA').trim().toUpperCase(),
                                    );
                                    if (picked != null && ctx.mounted) {
                                      setSheetState(() {
                                        selectedTemplate = true;
                                        activeDesign = picked.copyWith(rtl: isRtlCarousel);
                                      });
                                    }
                                  },
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 36),
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                            ),
                            icon: const Icon(Icons.dashboard_customize_outlined, size: 15),
                            label: const Text('Template', style: TextStyle(fontSize: 12.5)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Material(
                        type: MaterialType.transparency,
                        child: CheckboxListTile(
                          key: const Key('shared.carouselBrandIdentityCheckbox'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                          activeColor: AppTheme.primary,
                          controlAffinity: ListTileControlAffinity.trailing,
                          value: useBrandIdentity,
                          onChanged: rendering
                              ? null
                              : (v) => setSheetState(() => useBrandIdentity = v ?? true),
                          title: const Text(
                            'Brand Identity',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            selectedTemplate
                                ? 'Template selected — follows template theme & layout'
                                : useBrandIdentity
                                    ? 'Applies project niche, tone & language alongside prompt colors'
                                    : 'Off — customize palette & style in prompt',
                            style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('shared.carouselDesignPrompt'),
                        controller: designPromptCtl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          hintText: 'Optional styling command (include @handle or colors, e.g. "Swiss editorial, @creator, gold accent")',
                          isDense: true,
                        ),
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        key: const Key('shared.openCarouselStudioV2'),
                        onPressed: rendering
                            ? null
                            : () {
                                final slideLines = [
                                  for (int i = 0; i < slides.length; i++)
                                    'Slide ${i + 1}: ${slides[i]['headline'] ?? ''} ${slides[i]['body'] ?? ''}'.trim(),
                                ].where((l) => l.length > 8).join('\n');
                                Navigator.of(ctx).pop();
                                showCarouselSheet(
                                  context,
                                  projectId: _item.projectId,
                                  title: titleText,
                                  initialPrompt: slideLines.isNotEmpty ? slideLines : caption,
                                  initialMode: slideLines.isNotEmpty ? 'script' : 'topic',
                                );
                              },
                        icon: const Icon(Icons.view_carousel_rounded, size: 17),
                        label: const Text('Open Carousel Studio (Templates, Cutouts & PDF)'),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const Key('shared.generateSlideImages'),
                        onPressed: rendering || slides.isEmpty
                            ? null
                            : () async {
                                setSheetState(() => rendering = true);
                                CarouselDesignSpec specToUse = activeDesign;
                                final hasPrompt = designPromptCtl.text.trim().isNotEmpty;
                                if (hasPrompt || (!selectedTemplate && useBrandIdentity)) {
                                  try {
                                    final res = await ref.read(apiClientProvider).post(
                                      '/api/v1/social-media/shared-content/${_item.id}/outputs/${out.id}/design-carousel',
                                      body: {
                                        'prompt': designPromptCtl.text.trim(),
                                        'useBrandIdentity': useBrandIdentity,
                                        'templateSelected': selectedTemplate && !hasPrompt,
                                        'rtl': isRtlCarousel,
                                      },
                                    );
                                    if (res['designSpec'] is Map) {
                                      specToUse = CarouselDesignSpec.fromJson(
                                        Map<String, dynamic>.from(res['designSpec'] as Map),
                                      );
                                      if (ctx.mounted) setSheetState(() => activeDesign = specToUse);
                                    }
                                  } catch (_) {
                                    // Fall back to selected template if offline.
                                  }
                                }
                                if (ctx.mounted) await renderSlidesWithSpec(setSheetState, ctx, specToUse);
                              },
                        icon: rendering
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.auto_awesome_rounded, size: 17),
                        label: Text(
                          rendering
                              ? 'Rendering & saving slides...'
                              : previewCount > 0
                                  ? 'Regenerate Quick Preview ($previewCount)'
                                  : 'Quick Offline Preview (4:5)',
                        ),
                      ),
                    ],
                  ),
                ),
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
                          Text(s['headline']?.toString() ?? '',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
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
                  onPressed: creatingPost
                      ? null
                      : () async {
                          setSheetState(() => creatingPost = true);
                          String? linkedPostId = out.linkedPostId;
                          try {
                            if (linkedPostId == null) {
                              final created = await ref.read(apiClientProvider).post(
                                '/api/v1/social-media/shared-content/${_item.id}/outputs/${out.id}/create-post',
                                body: {},
                              );
                              if (created['post'] is Map) linkedPostId = (created['post'] as Map)['id']?.toString();
                              await _reloadItem();
                            }
                          } catch (_) {
                            // Still open composer with prefill even if offline/server draft creation skips
                          } finally {
                            if (ctx.mounted) setSheetState(() => creatingPost = false);
                          }
                          if (!ctx.mounted || !mounted) return;
                          Navigator.of(ctx).pop();
                          if (linkedPostId != null) {
                            context.push('/posts/$linkedPostId/edit');
                          } else {
                            context.push(
                              '/posts/new?projectId=${_item.projectId}',
                              extra: {
                                'title': titleText,
                                'content': caption,
                                'mediaType': 'carousel',
                                if (out.payload['carouselPdfUrl'] != null &&
                                    out.payload['carouselPdfUrl'].toString().trim().isNotEmpty)
                                  'carouselPdfUrl': out.payload['carouselPdfUrl'].toString(),
                                if (out.payload['carouselSessionId'] != null &&
                                    out.payload['carouselSessionId'].toString().trim().isNotEmpty)
                                  'carouselSessionId': out.payload['carouselSessionId'].toString(),
                                if (persistedSlides.isNotEmpty)
                                  'mediaUrls': [for (final s in persistedSlides) s.url]
                                else if (slidePaths.isNotEmpty)
                                  'localMediaPaths': slidePaths,
                              },
                            );
                          }
                        },
                  icon: const Icon(Icons.send_rounded, size: 18),
                  label: Text(out.linkedPostId != null ? 'Open Post Composer' : 'Create Post Draft'),
                ),
              ],
            );
          },
        ),
      ),
    ).whenComplete(designPromptCtl.dispose);
  }

  void _openBlueprintViewer(SharedContentOutput out) {
    final bp = out.payload;
    final art = bp['artDirection']?.toString() ?? '';
    String selectedTplId = bp['templateId']?.toString() ?? 'obsidian_minimal';
    final cardsRaw = bp['directionCards'];
    final cards = cardsRaw is List ? cardsRaw.whereType<Map>().toList() : <Map>[];
    final narration = bp['narrationLines'] is List
        ? (bp['narrationLines'] as List).map((e) => e.toString()).join('\n\n')
        : '';

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final tpl = ProTemplatesCatalog.templates.firstWhere(
            (t) => t.id == selectedTplId,
            orElse: () => ProTemplatesCatalog.templates.first,
          );
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.86,
            maxChildSize: 0.96,
            builder: (_, ctl) => ListView(
              controller: ctl,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
              children: [
                const Text('AI Video Direction Plan', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('${tpl.name} · ${cards.length} choreographed scenes',
                    style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w600, fontSize: 12.5)),
                AuditMicroLine(
                  padding: const EdgeInsets.only(top: 3),
                  fontSize: 10,
                  text: buildAuditSummary(
                    createdAt: out.createdAt ?? out.updatedAt,
                    updatedAt: out.updatedAt,
                    createdVerb: 'Generated',
                    updatedVerb: 'Updated',
                  ),
                ),
                const SizedBox(height: 10),
                // 20 Pro Template horizontal picker
                SizedBox(
                  height: 36,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: ProTemplatesCatalog.templates.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (_, i) {
                      final t = ProTemplatesCatalog.templates[i];
                      return ChoiceChip(
                        label: Text(t.name, style: const TextStyle(fontSize: 11.5)),
                        selected: t.id == selectedTplId,
                        onSelected: (_) => setSheetState(() => selectedTplId = t.id),
                      );
                    },
                  ),
                ),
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
                    _launch2dVideoFromScript(
                      title: _item.title ?? bp['title']?.toString(),
                      script: narration,
                      artDirection: art.isNotEmpty ? art : 'Style: ${tpl.name}',
                    );
                  },
                  icon: const Icon(Icons.movie_creation_rounded, size: 18),
                  label: const Text('Create AI Video'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  bool get _canRepurpose => _item.status == 'ready';

  Widget _buildScriptButton(SharedContentOutput? scriptOut, {required bool primary}) {
    final unlocked = _canRepurpose && !_busy;
    final onTap = !unlocked
        ? null
        : () {
            if (scriptOut != null) {
              _openScriptViewer(scriptOut);
            } else {
              final fmt = _scriptAngle == 'Tutorial' ? 'tutorial_script' : 'reel_script';
              _repurpose(fmt, angle: _scriptAngle);
            }
          };
    final icon = Icon(scriptOut != null ? Icons.visibility_rounded : Icons.auto_awesome_rounded);
    final label = Text(scriptOut != null ? 'View Script' : 'Repurpose as Reel Script');
    return primary
        ? FilledButton.icon(key: const Key('shared.action.script'), onPressed: onTap, icon: icon, label: label)
        : FilledButton.tonalIcon(key: const Key('shared.action.script'), onPressed: onTap, icon: icon, label: label);
  }

  Widget _buildCarouselButton(SharedContentOutput? carouselOut, {required bool primary}) {
    final unlocked = _canRepurpose && !_busy;
    final onTap = !unlocked
        ? null
        : () {
            if (carouselOut != null) {
              _openCarouselViewer(carouselOut);
            } else {
              _repurpose('carousel', slideCount: _carouselSlides);
            }
          };
    final icon = Icon(carouselOut != null ? Icons.view_carousel_rounded : Icons.auto_awesome_mosaic_rounded);
    final label = Text(carouselOut != null ? 'View Carousel' : 'Turn into Carousel ($_carouselSlides slides)');
    return primary
        ? FilledButton.icon(key: const Key('shared.action.carousel'), onPressed: onTap, icon: icon, label: label)
        : FilledButton.tonalIcon(key: const Key('shared.action.carousel'), onPressed: onTap, icon: icon, label: label);
  }

  Widget _buildTextPostButton(SharedContentOutput? textOut, {required bool primary}) {
    final unlocked = _canRepurpose && !_busy;
    final onTap = !unlocked
        ? null
        : () {
            if (textOut != null) {
              _openScriptViewer(textOut);
            } else {
              _repurpose('text_post');
            }
          };
    final icon = Icon(textOut != null ? Icons.visibility_outlined : Icons.article_rounded);
    final label = Text(textOut != null ? 'View Post Draft' : 'Turn into Text Post');
    return primary
        ? FilledButton.icon(key: const Key('shared.action.textPost'), onPressed: onTap, icon: icon, label: label)
        : OutlinedButton.icon(key: const Key('shared.action.textPost'), onPressed: onTap, icon: icon, label: label);
  }

  Widget _buildProcessingTimeline() {
    const steps = ['queued', 'extracting', 'analyzing', 'ready'];
    final currentIdx = switch (_item.status) {
      'queued' => 0,
      'extracting' => 1,
      'analyzing' || 'awaiting_vision_bridge' => 2,
      'ready' => 3,
      _ => 0,
    };
    return Row(
      children: [
        for (var i = 0; i < steps.length; i++) ...[
          Icon(
            i <= currentIdx ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
            size: 16,
            color: i <= currentIdx ? AppTheme.primary : AppTheme.textMuted,
          ),
          const SizedBox(width: 4),
          Text(
            steps[i][0].toUpperCase() + steps[i].substring(1),
            style: TextStyle(
              fontSize: 11,
              fontWeight: i == currentIdx ? FontWeight.w700 : FontWeight.w500,
              color: i <= currentIdx ? AppTheme.primary : AppTheme.textMuted,
            ),
          ),
          if (i < steps.length - 1) const Expanded(child: Divider(indent: 6, endIndent: 6)),
        ],
      ],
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
    final hasSourceText = (_item.transcript?.isNotEmpty == true) || _item.slideTexts.isNotEmpty;

    // Smart format-aware primary ordering
    final primaryActions = switch (_item.sourceFormat) {
      'carousel' => [
          _buildCarouselButton(carouselOut, primary: true),
          const SizedBox(height: 8),
          _buildScriptButton(scriptOut, primary: false),
          const SizedBox(height: 8),
          _buildTextPostButton(textOut, primary: false),
        ],
      'text_post' => [
          _buildTextPostButton(textOut, primary: true),
          const SizedBox(height: 8),
          _buildScriptButton(scriptOut, primary: false),
          const SizedBox(height: 8),
          _buildCarouselButton(carouselOut, primary: false),
        ],
      _ => [
          _buildScriptButton(scriptOut, primary: true),
          const SizedBox(height: 8),
          _buildCarouselButton(carouselOut, primary: false),
          const SizedBox(height: 8),
          _buildTextPostButton(textOut, primary: false),
        ],
    };

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.82,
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
                if (_item.thumbnailUrl != null && _item.thumbnailUrl!.isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(
                      _item.thumbnailUrl!,
                      width: 36,
                      height: 36,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Icon(_item.platformIcon, color: AppTheme.primary),
                    ),
                  ),
                  const SizedBox(width: 10),
                ] else ...[
                  Icon(_item.platformIcon, color: AppTheme.primary),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${_item.platformLabel} · ${_item.formatLabel}',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                      if (_item.authorHandle != null && _item.authorHandle!.isNotEmpty)
                        Text(_item.authorHandle!, style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted)),
                    ],
                  ),
                ),
                if (_item.sourceUrl != null && _item.sourceUrl!.isNotEmpty)
                  IconButton(
                    tooltip: 'Open Original',
                    onPressed: () => launchUrl(Uri.parse(_item.sourceUrl!), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.open_in_new_rounded, size: 19),
                  ),
                IconButton(
                  tooltip: 'Share smart link',
                  onPressed: () => ShareLinkHelper.shareTarget(
                    context: context,
                    ref: ref,
                    targetType: 'shared_content',
                    targetId: _item.id,
                    title: _item.title ?? 'Shared ${_item.platformLabel} breakdown',
                    subtitle: '${_item.platformLabel} · ${_item.formatLabel}',
                    previewImageUrl: _item.thumbnailUrl,
                    fallbackShareText: _item.sourceUrl,
                  ),
                  icon: const Icon(Icons.share_rounded, size: 19),
                ),
                IconButton(
                  key: const Key('shared.delete'),
                  tooltip: 'Delete Item',
                  onPressed: _deleteItem,
                  icon: Icon(Icons.delete_outline_rounded, size: 20, color: AppTheme.error),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _item.title ?? 'Shared Content',
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            AuditMicroLine(
              padding: const EdgeInsets.only(top: 4),
              fontSize: 10,
              text: buildAuditSummary(
                createdAt: _item.createdAt,
                updatedAt: _item.updatedAt,
                createdVerb: 'Saved',
                updatedVerb: 'Updated',
              ),
            ),
            const SizedBox(height: 12),

            if (_item.isProcessing) ...[
              _buildProcessingTimeline(),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: _item.progress > 0 ? _item.progress / 100.0 : null),
              const SizedBox(height: 14),
            ],

            if (_item.status == 'failed') ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.error.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _item.errorMessage?.isNotEmpty == true
                          ? _item.errorMessage!
                          : 'Processing failed. Retry to re-run extraction and analysis.',
                      style: TextStyle(fontSize: 13, color: AppTheme.error),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('shared.retry'),
                      onPressed: _busy || ref.watch(isActionInFlightProvider('shared:retry:${_item.id}'))
                          ? null
                          : () async {
                              await ref.read(inFlightActionsProvider.notifier).runExclusive(
                                'shared:retry:${_item.id}',
                                () async {
                                  final prevItem = _item;
                                  setState(() {
                                    _item = _item.copyWith(
                                      status: 'queued',
                                      stage: 'Queued',
                                      progress: 12,
                                      clearError: true,
                                    );
                                  });
                                  try {
                                    await ref.read(apiClientProvider).post(
                                      '/api/v1/social-media/shared-content/${_item.id}/retry',
                                      body: {},
                                    );
                                    await _reloadItem();
                                  } catch (e) {
                                    if (mounted) {
                                      setState(() => _item = prevItem);
                                      if (context.mounted) {
                                        showError(context, 'Retry failed: $e');
                                      }
                                    } else {
                                      showGlobalError('Retry failed: ${errorText(e)}');
                                    }
                                  }
                                },
                              );
                            },
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Retry Analysis'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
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
              const SizedBox(height: 10),
            ],

            if (hasSourceText) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _showSourceText = !_showSourceText),
                  icon: Icon(_showSourceText ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
                  label: Text(_showSourceText ? 'Hide Transcript / Slides' : 'Show Transcript / Slides'),
                ),
              ),
              if (_showSourceText)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SelectableText(
                    [
                      if (_item.transcript?.isNotEmpty == true) _item.transcript!,
                      ..._item.slideTexts,
                    ].join('\n\n---\n\n'),
                    style: const TextStyle(fontSize: 12.5, height: 1.45),
                  ),
                ),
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

            Text(
              _topicMode == 'keep_original' ? 'Repurpose & Improve' : 'Repurpose for Your Brand',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
            const SizedBox(height: 8),

            // Topic Mode toggle (default = Keep Original Topic so unrelated reels never get hijacked into the project niche)
            SegmentedButton<String>(
              key: const Key('shared.topicMode'),
              segments: const [
                ButtonSegment(
                  value: 'keep_original',
                  label: Text('Keep Original', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 12)),
                ),
                ButtonSegment(
                  value: 'adapt_to_brand',
                  label: Text('Adapt to Me', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 12)),
                ),
              ],
              selected: {_topicMode},
              onSelectionChanged: (s) => setState(() => _topicMode = s.first),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: ActionChip(
                key: const Key('shared.outputLang'),
                avatar: Icon(Icons.translate_rounded, size: 15, color: AppTheme.primary),
                label: Text(
                  _overrideLanguage != null
                      ? 'Language: ${_overrideLanguage!.displayLabel}'
                      : 'Language: Project default',
                  style: const TextStyle(fontSize: 12),
                ),
                onPressed: () async {
                  final picked = await showContentLanguagePickerSheet(
                    context,
                    title: 'Output Language for This Repurpose',
                    initial: _overrideLanguage ?? ContentLanguageSpec.english,
                  );
                  if (picked != null && mounted) setState(() => _overrideLanguage = picked);
                },
              ),
            ),
            const SizedBox(height: 8),

            // Angle selector for video/tutorial script generation
            if (scriptOut == null) ...[
              Wrap(
                spacing: 8,
                children: [
                  for (final a in const ['Direct Take', 'Tutorial', 'Contrarian'])
                    ChoiceChip(
                      label: Text(a, style: const TextStyle(fontSize: 12)),
                      selected: _scriptAngle == a,
                      onSelected: (_) => setState(() => _scriptAngle = a),
                    ),
                ],
              ),
              const SizedBox(height: 6),
            ],

            // Slide count selector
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

            if (!_canRepurpose)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Icon(Icons.hourglass_top_rounded, size: 15, color: AppTheme.textMuted),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _item.status == 'failed'
                            ? 'Analysis failed. Retry above before repurposing.'
                            : 'Preparing content — repurpose options unlock when status is Ready.',
                        style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                      ),
                    ),
                  ],
                ),
              ),

            ...primaryActions,

            if (scriptOut != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('shared.action.2d'),
                onPressed: _busy
                    ? null
                    : () {
                        if (videoOut != null) {
                          final remoteUrl = videoOut.payload['videoUrl']?.toString() ??
                              videoOut.payload['outputVideoUrl']?.toString();
                          if (remoteUrl != null && remoteUrl.trim().isNotEmpty) {
                            launchUrl(Uri.parse(remoteUrl.trim()), mode: LaunchMode.externalApplication);
                          } else {
                            navigateToAppRoute(context, '/studio');
                          }
                        } else if (bpOut != null) {
                          _openBlueprintViewer(bpOut);
                        } else {
                          _launch2dVideoFromScript(
                            title: scriptOut.title ?? _item.title,
                            hook: scriptOut.payload['hook']?.toString(),
                            script: scriptOut.payload['script']?.toString(),
                            durationSec: (scriptOut.payload['estimatedDurationSec'] as num?)?.toInt(),
                          );
                        }
                      },
                icon: Icon(videoOut != null
                    ? Icons.video_library_rounded
                    : bpOut != null
                        ? Icons.play_circle_outline_rounded
                        : Icons.auto_awesome_motion_rounded),
                label: Text(videoOut != null
                    ? 'View AI Video'
                    : bpOut != null
                        ? 'View Animation Plan'
                        : 'Create AI Video'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
