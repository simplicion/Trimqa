import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../../core/billing/plan_access_guard.dart';
import '../../../core/config/app_config.dart';
import '../../../core/state/optimistic_ui.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/vault_item.dart';
import '../../library/library_asset_picker_sheet.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'character_studio_sheet.dart';
import 'skills_picker_sheet.dart';

/// Type alias emphasizing the evolved Reel-format Templates manager.
typedef TemplatesBottomSheet = EditingStylesManagerSheet;
typedef CustomTemplateEditorSheet = EditingStyleEditorSheet;

String? _resolveFullMediaUrl(String? raw) {
  final s = raw?.trim() ?? '';
  if (s.isEmpty) return null;
  if (s.startsWith('http://') || s.startsWith('https://')) return s;
  final base = AppConfig.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
  return s.startsWith('/') ? '$base$s' : '$base/$s';
}

Color _modeAccent(String renderMode) {
  switch (renderMode.toLowerCase()) {
    case '3d':
      return const Color(0xFF8B5CF6);
    case 'normal':
      return const Color(0xFF10B981);
    default:
      return AppTheme.primary;
  }
}

/// Reel-format Templates selector & Custom Template manager.
class EditingStylesManagerSheet extends ConsumerStatefulWidget {
  const EditingStylesManagerSheet({super.key, this.selectedStyleId});

  final String? selectedStyleId;

  static Future<VideoAgentEditingStyle?> show(BuildContext context, {String? selectedStyleId}) {
    return showModalBottomSheet<VideoAgentEditingStyle>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => EditingStylesManagerSheet(selectedStyleId: selectedStyleId),
    );
  }

  @override
  ConsumerState<EditingStylesManagerSheet> createState() => _EditingStylesManagerSheetState();
}

class _EditingStylesManagerSheetState extends ConsumerState<EditingStylesManagerSheet> {
  String _search = '';
  String _tierFilter = 'all'; // 'all' | 'custom' | 'normal' | '2d' | '3d'

  Future<void> _selectTemplate(VideoAgentEditingStyle s) async {
    if (s.renderMode.toLowerCase() == '3d' && !hasPlanFeature(ref, 'video_3d')) {
      final ok = await guardPlanFeature(
        context,
        ref,
        featureKey: 'video_3d',
        title: '3D Templates Locked',
        message: '3D AI Studio templates unlock on Creator (₹999/mo) and Pro (₹1,499/mo).',
      );
      if (!ok || !mounted) return;
    }
    if (mounted) Navigator.of(context).pop(s);
  }

  Future<void> _setAsDefault(VideoAgentEditingStyle s) async {
    if (s.renderMode.toLowerCase() == '3d' && !hasPlanFeature(ref, 'video_3d')) {
      final ok = await guardPlanFeature(
        context,
        ref,
        featureKey: 'video_3d',
        title: '3D Templates Locked',
        message: '3D AI Studio templates unlock on Creator (₹999/mo) and Pro (₹1,499/mo).',
      );
      if (!ok || !mounted) return;
    }
    try {
      final projectKey = ref.read(activeVideoAgentProjectIdProvider) ?? '';
      final effectiveProjectId = projectKey.isNotEmpty ? projectKey : null;
      await ref.read(videoAgentApiProvider).setDefaultTemplate(
            s.id,
            projectId: effectiveProjectId,
          );
      ref.invalidate(videoAgentStylesProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('"${s.name}" set as your default template.')),
        );
      }
    } catch (e) {
      if (mounted) showError(context, 'Could not set default template: ${errorText(e)}');
    }
  }

  Future<void> _deleteCustomTemplate(VideoAgentEditingStyle s) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Template?'),
        content: Text('Delete "${s.name}" permanently from this project?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await ref.read(inFlightActionsProvider.notifier).runExclusive(
      'video_style:delete:${s.id}',
      () async {
        final projectKey = ref.read(activeVideoAgentProjectIdProvider) ?? '';
        final effectiveProjectId = projectKey.isNotEmpty ? projectKey : null;
        final overlay = ref.read(
          optimisticVideoStylesOverlayForProjectProvider(projectKey).notifier,
        );
        final epoch = overlay.markDeleted(s.id);
        try {
          await ref.read(videoAgentApiProvider).deleteStyle(s.id, projectId: effectiveProjectId);
          overlay.commitSuccess(s.id, epoch);
          ref.invalidate(videoAgentStylesProvider);
        } catch (e) {
          overlay.rollback(s.id, epoch);
          showGlobalError('Could not delete template: ${errorText(e)}');
        }
      },
    );
  }

  Future<void> _openPreview(VideoAgentEditingStyle s) async {
    final picked = await _TemplatePreviewPlayerSheet.show(
      context,
      template: s,
      onSetDefault: () => _setAsDefault(s),
    );
    if (picked != null && mounted) {
      await _selectTemplate(picked);
    }
  }

  Future<void> _showTemplateActions(VideoAgentEditingStyle s) async {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF18181B);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: bg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: textSecondary.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(2)),
            ),
            ListTile(
              title: Text(s.name, style: TextStyle(fontWeight: FontWeight.w700, color: textPrimary)),
              subtitle: Text('${s.renderModeLabel} Template${s.isOfficial ? " · Official" : " · Custom"}',
                  style: TextStyle(fontSize: 12, color: textSecondary)),
            ),
            const Divider(height: 1),
            if (s.previewVideoUrl != null && s.previewVideoUrl!.isNotEmpty)
              ListTile(
                key: Key('templates.action.preview.${s.id}'),
                leading: Icon(Icons.play_circle_fill_rounded, color: AppTheme.primary),
                title: Text('Preview Video', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openPreview(s);
                },
              ),
            ListTile(
              key: Key('templates.action.default.${s.id}'),
              leading: Icon(Icons.star_rounded, color: s.isDefault ? AppTheme.success : textSecondary),
              title: Text(
                s.isDefault ? 'Default Template (Active)' : 'Set as Default',
                style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                if (!s.isDefault) _setAsDefault(s);
              },
            ),
            if (!s.isOfficial) ...[
              ListTile(
                key: Key('templates.action.edit.${s.id}'),
                leading: Icon(Icons.edit_outlined, color: textSecondary),
                title: Text('Edit Custom Template', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600)),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final updated = await EditingStyleEditorSheet.show(context, existing: s);
                  if (updated != null && mounted) ref.invalidate(videoAgentStylesProvider);
                },
              ),
              ListTile(
                key: Key('templates.action.delete.${s.id}'),
                leading: Icon(Icons.delete_outline_rounded, color: AppTheme.error),
                title: Text('Delete Template', style: TextStyle(color: AppTheme.error, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _deleteCustomTemplate(s);
                },
              ),
            ],
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final asyncStyles = ref.watch(optimisticVideoStylesProvider);
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);
    final has3d = hasPlanFeature(ref, 'video_3d');

    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      padding: EdgeInsets.fromLTRB(18, 12, 18, MediaQuery.of(context).padding.bottom + 14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.auto_awesome_mosaic_rounded, color: AppTheme.primary),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Templates',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                    ),
                    Text(
                      'Tap to select · Hold or tap ⋮ to preview or set default',
                      style: TextStyle(fontSize: 11.5, color: textSecondary),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                key: const Key('templates.newCustomBtn'),
                onPressed: () async {
                  final created = await EditingStyleEditorSheet.show(context);
                  if (created != null && mounted) {
                    ref.invalidate(videoAgentStylesProvider);
                  }
                },
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Custom'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('templates.searchField'),
            onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
            style: TextStyle(color: textPrimary, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Search templates by name, mood, or mode...',
              hintStyle: TextStyle(color: textSecondary, fontSize: 12.5),
              prefixIcon: Icon(Icons.search_rounded, color: textSecondary, size: 19),
              filled: true,
              fillColor: surface,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final item in const [
                  ('all', 'All'),
                  ('custom', 'Custom'),
                  ('normal', 'Normal'),
                  ('2d', '2D Motion'),
                  ('3d', '3D Studio'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(item.$2, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                      selected: _tierFilter == item.$1,
                      onSelected: (_) => setState(() => _tierFilter = item.$1),
                      selectedColor: AppTheme.primary.withValues(alpha: 0.16),
                      side: BorderSide(
                        color: _tierFilter == item.$1 ? AppTheme.primary : border,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: asyncStyles.when(
              skipLoadingOnReload: true,
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Text('Could not load templates: ${errorText(err)}', style: TextStyle(color: textSecondary)),
              ),
              data: (styles) {
                final filtered = styles.where((s) {
                  if (s.name.toLowerCase().contains('dark cyan')) return false;
                  if (_tierFilter == 'custom' && s.isOfficial) return false;
                  if ((_tierFilter == 'normal' || _tierFilter == '2d' || _tierFilter == '3d') &&
                      s.renderMode.toLowerCase() != _tierFilter) {
                    return false;
                  }
                  if (_search.isNotEmpty) {
                    final hay = '${s.name} ${s.renderMode} ${s.description ?? ""} ${s.guidelinesPrompt} ${s.colorGuidelines ?? ""}'
                        .toLowerCase();
                    if (!hay.contains(_search)) return false;
                  }
                  return true;
                }).toList();

                final customList = filtered.where((s) => !s.isOfficial).toList();
                final officialList = filtered.where((s) => s.isOfficial).toList();

                if (filtered.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.auto_awesome_rounded, color: AppTheme.primary, size: 34),
                        const SizedBox(height: 8),
                        Text('No matching templates', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text(
                          'Tap "+ Custom" to create your own template.',
                          style: TextStyle(color: textSecondary, fontSize: 12),
                        ),
                      ],
                    ),
                  );
                }

                return CustomScrollView(
                  slivers: [
                    if (customList.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            'Your Custom Templates (${customList.length})',
                            style: TextStyle(color: textPrimary, fontSize: 13.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final s = customList[index];
                            final isSelected = s.id == widget.selectedStyleId;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _CustomTemplateCard(
                                template: s,
                                isSelected: isSelected,
                                locked3d: s.renderMode == '3d' && !has3d,
                                surface: surface,
                                border: border,
                                textPrimary: textPrimary,
                                textSecondary: textSecondary,
                                onTap: () => _selectTemplate(s),
                                onLongPress: () => _showTemplateActions(s),
                                onMorePressed: () => _showTemplateActions(s),
                              ),
                            );
                          },
                          childCount: customList.length,
                        ),
                      ),
                      const SliverToBoxAdapter(child: SizedBox(height: 8)),
                    ],
                    if (officialList.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(
                            'Official Reel Templates (${officialList.length})',
                            style: TextStyle(color: textPrimary, fontSize: 13.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      SliverGrid(
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.62, // 9:16 Reel poster proportion + concise footer
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final s = officialList[index];
                            final isSelected = s.id == widget.selectedStyleId;
                            return _OfficialReelTemplateCard(
                              template: s,
                              isSelected: isSelected,
                              locked3d: s.renderMode == '3d' && !has3d,
                              surface: surface,
                              border: border,
                              textPrimary: textPrimary,
                              textSecondary: textSecondary,
                              onTap: () => _selectTemplate(s),
                              onLongPress: () => _showTemplateActions(s),
                              onMorePressed: () => _showTemplateActions(s),
                              onPreviewPressed: () => _openPreview(s),
                            );
                          },
                          childCount: officialList.length,
                        ),
                      ),
                    ],
                    const SliverToBoxAdapter(child: SizedBox(height: 16)),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _OfficialReelTemplateCard extends StatelessWidget {
  const _OfficialReelTemplateCard({
    required this.template,
    required this.isSelected,
    required this.locked3d,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.onTap,
    required this.onLongPress,
    required this.onMorePressed,
    required this.onPreviewPressed,
  });

  final VideoAgentEditingStyle template;
  final bool isSelected;
  final bool locked3d;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMorePressed;
  final VoidCallback onPreviewPressed;

  @override
  Widget build(BuildContext context) {
    final accent = _modeAccent(template.renderMode);
    final thumbUrl = _resolveFullMediaUrl(template.previewThumbUrl);

    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('templates.card.${template.id}'),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSelected ? AppTheme.primary : border,
              width: isSelected ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            accent.withValues(alpha: 0.28),
                            const Color(0xFF09090B),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                    ),
                    if (thumbUrl != null)
                      Image.network(
                        thumbUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Center(
                          child: Icon(
                            template.renderMode == '3d'
                                ? Icons.view_in_ar_rounded
                                : Icons.play_circle_outline_rounded,
                            color: Colors.white.withValues(alpha: 0.72),
                            size: 34,
                          ),
                        ),
                      ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.45),
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.78),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (locked3d) ...[
                              const Icon(Icons.lock_rounded, size: 10, color: Colors.white),
                              const SizedBox(width: 3),
                            ],
                            Text(
                              template.renderModeLabel.toUpperCase(),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: IconButton(
                        key: Key('templates.more.${template.id}'),
                        icon: const Icon(Icons.more_vert_rounded, color: Colors.white, size: 18),
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black.withValues(alpha: 0.45),
                          padding: const EdgeInsets.all(4),
                          minimumSize: const Size(28, 28),
                        ),
                        onPressed: onMorePressed,
                      ),
                    ),
                    Positioned(
                      bottom: 8,
                      left: 8,
                      right: 8,
                      child: Row(
                        children: [
                          InkWell(
                            onTap: onPreviewPressed,
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.play_arrow_rounded, size: 13, color: Colors.white),
                                  SizedBox(width: 2),
                                  Text('Preview', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ),
                          ),
                          const Spacer(),
                          if (template.isDefault)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.success,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Text('Default', style: TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w700)),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            template.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (isSelected)
                          Icon(Icons.check_circle_rounded, size: 15, color: AppTheme.primary),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      template.description ?? template.guidelinesPrompt,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: textSecondary, fontSize: 10.5, height: 1.25),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CustomTemplateCard extends StatelessWidget {
  const _CustomTemplateCard({
    required this.template,
    required this.isSelected,
    required this.locked3d,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.onTap,
    required this.onLongPress,
    required this.onMorePressed,
  });

  final VideoAgentEditingStyle template;
  final bool isSelected;
  final bool locked3d;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMorePressed;

  @override
  Widget build(BuildContext context) {
    final accent = _modeAccent(template.renderMode);
    return InkWell(
      key: Key('templates.card.${template.id}'),
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? AppTheme.primary : border,
            width: isSelected ? 1.7 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: accent.withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (locked3d) ...[
                        Icon(Icons.lock_rounded, size: 10, color: accent),
                        const SizedBox(width: 3),
                      ],
                      Text(
                        template.renderModeLabel,
                        style: TextStyle(color: accent, fontSize: 10, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    template.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                ),
                if (template.isDefault)
                  Container(
                    margin: const EdgeInsets.only(right: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.success.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text('Default', style: TextStyle(color: AppTheme.success, fontSize: 10, fontWeight: FontWeight.w700)),
                  ),
                if (isSelected)
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: Icon(Icons.check_circle_rounded, size: 18, color: AppTheme.primary),
                  ),
                IconButton(
                  key: Key('templates.more.${template.id}'),
                  icon: Icon(Icons.more_vert_rounded, size: 18, color: textSecondary),
                  visualDensity: VisualDensity.compact,
                  onPressed: onMorePressed,
                ),
              ],
            ),
            Text(
              template.guidelinesPrompt,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: textSecondary, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                _MiniBadge(
                  icon: Icons.auto_stories_rounded,
                  label: '${template.defaultSkillIds.length} skills',
                  color: textSecondary,
                ),
                if (template.referenceAssets.isNotEmpty)
                  _MiniBadge(
                    icon: Icons.video_library_rounded,
                    label: '${template.referenceAssets.length} ref',
                    color: textSecondary,
                  ),
                if (template.linkedCharacterId != null && template.linkedCharacterId!.isNotEmpty)
                  _MiniBadge(
                    icon: Icons.face_retouching_natural_rounded,
                    label: 'Character',
                    color: AppTheme.primary,
                  ),
                _MiniBadge(
                  icon: Icons.verified_user_outlined,
                  label: template.useBrandIdentity ? 'Brand Identity On' : 'Template Only',
                  color: template.useBrandIdentity ? AppTheme.primary : textSecondary,
                ),
                if (template.hasCapsule || (template.learnedNotesMd != null && template.learnedNotesMd!.isNotEmpty))
                  _MiniBadge(
                    icon: Icons.psychology_rounded,
                    label: 'Memory learned',
                    color: AppTheme.success,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12.5, color: color),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w500)),
      ],
    );
  }
}

/// Playable Real Video Preview Bottom Sheet for Official & Reference Templates.
class _TemplatePreviewPlayerSheet extends StatefulWidget {
  const _TemplatePreviewPlayerSheet({
    required this.template,
    required this.onSetDefault,
  });

  final VideoAgentEditingStyle template;
  final Future<void> Function() onSetDefault;

  static Future<VideoAgentEditingStyle?> show(
    BuildContext context, {
    required VideoAgentEditingStyle template,
    required Future<void> Function() onSetDefault,
  }) {
    return showModalBottomSheet<VideoAgentEditingStyle>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.8),
      builder: (_) => _TemplatePreviewPlayerSheet(template: template, onSetDefault: onSetDefault),
    );
  }

  @override
  State<_TemplatePreviewPlayerSheet> createState() => _TemplatePreviewPlayerSheetState();
}

class _TemplatePreviewPlayerSheetState extends State<_TemplatePreviewPlayerSheet> {
  VideoPlayerController? _ctrl;
  String? _error;
  late bool _isDefault = widget.template.isDefault;
  bool _busyDefault = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final url = _resolveFullMediaUrl(widget.template.previewVideoUrl);
    if (url == null) {
      setState(() => _error = 'No video preview uploaded yet for this template.');
      return;
    }
    try {
      final ctrl = VideoPlayerController.networkUrl(Uri.parse(url));
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.play();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      ctrl.addListener(() {
        if (mounted) setState(() {});
      });
      setState(() => _ctrl = ctrl);
    } catch (e) {
      if (mounted) setState(() => _error = 'Preview unavailable: ${errorText(e)}');
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.template;
    final ctrl = _ctrl;
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.9),
      padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.of(context).padding.bottom + 18),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(color: textSecondary.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(t.name, style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.close_rounded, color: textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Flexible(
            child: AspectRatio(
              aspectRatio: 9 / 16,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(18),
                ),
                clipBehavior: Clip.antiAlias,
                child: _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
                        ),
                      )
                    : (ctrl == null || !ctrl.value.isInitialized)
                        ? const Center(child: CircularProgressIndicator())
                        : GestureDetector(
                            onTap: () => ctrl.value.isPlaying ? ctrl.pause() : ctrl.play(),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                VideoPlayer(ctrl),
                                if (!ctrl.value.isPlaying)
                                  Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                                    child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 36),
                                  ),
                              ],
                            ),
                          ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            t.description ?? t.guidelinesPrompt,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _busyDefault
                    ? null
                    : () async {
                        setState(() => _busyDefault = true);
                        await widget.onSetDefault();
                        if (mounted) {
                          setState(() {
                            _isDefault = true;
                            _busyDefault = false;
                          });
                        }
                      },
                icon: Icon(_isDefault ? Icons.star_rounded : Icons.star_outline_rounded,
                    size: 17, color: _isDefault ? AppTheme.primary : null),
                label: Text(_isDefault ? 'Default ✓' : 'Default'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(context).pop(t),
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text('Use This Template'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Unified Custom Template Creator / Editor Sheet:
/// Combines Mode Tier (Normal | 2D | 3D), Guidelines & Colors Prompt, Brand Identity Toggle,
/// Reference Media, Skills, Linked Speaking Character, Voiceover, Aspect Ratio & All Production Toggles.
class EditingStyleEditorSheet extends ConsumerStatefulWidget {
  const EditingStyleEditorSheet({super.key, this.existing});
  final VideoAgentEditingStyle? existing;

  static Future<VideoAgentEditingStyle?> show(BuildContext context, {VideoAgentEditingStyle? existing}) {
    return showModalBottomSheet<VideoAgentEditingStyle>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => EditingStyleEditorSheet(existing: existing),
    );
  }

  @override
  ConsumerState<EditingStyleEditorSheet> createState() => _EditingStyleEditorSheetState();
}

class _EditingStyleEditorSheetState extends ConsumerState<EditingStyleEditorSheet> {
  late final TextEditingController _nameCtl;
  late final TextEditingController _guidelinesCtl;
  late final TextEditingController _colorsCtl;
  late final TextEditingController _voiceStyleCtl;

  late String _renderMode; // 'normal' | '2d' | '3d'
  late bool _useBrandIdentity;
  late final List<UploadedVideoAsset> _refs;
  late Set<String> _skillIds;
  String? _linkedCharacterId;
  VideoAgentCharacter? _linkedCharacter;

  late String _aspectRatio; // 'original' | '9:16' | '16:9' | '1:1'
  int? _durationSec;
  late String _voiceMode;
  late String _voiceId;
  late String _upscaleQuality;
  late bool _enhanceMedia;
  late bool _denoiseVoice;
  late bool _enhanceBeauty;
  late bool _stabilizeVolume;
  late bool _stabilizeVideo;
  late bool _useStockImages;
  late bool _useBackgroundMusic;
  late bool _useSoundEffects;
  late bool _useVideoEffects;
  late bool _isDefault;
  late Map<String, dynamic> _toolOverrides;
  bool _showToolOverrides = false;
  bool _uploading = false;
  bool _saving = false;
  String? _error;

  static const _normalBaseSkills = {
    'builtin:reel-silence-trim',
    'builtin:reel-caption-sync-engine',
    'builtin:reel-kinetic-captions',
  };
  static const _twoDBaseSkills = {
    'builtin:2d-animation',
    'builtin:gsap-deterministic-timelines',
    'builtin:reel-caption-sync-engine',
  };
  static const _threeDBaseSkills = {
    'builtin:3d-pbr-cinematic-engine',
    'builtin:3d-world-realism-shaders',
    'builtin:r3f-postprocessing-pipeline',
  };

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtl = TextEditingController(text: e?.name ?? '');
    _guidelinesCtl = TextEditingController(text: e?.guidelinesPrompt ?? '');
    _colorsCtl = TextEditingController(text: e?.colorGuidelines ?? '');
    _voiceStyleCtl = TextEditingController(text: e?.preferredVoiceStyle ?? '');
    _renderMode = (e?.renderMode ?? '2d').toLowerCase();
    _useBrandIdentity = e?.useBrandIdentity ?? true;
    _refs = List<UploadedVideoAsset>.from(e?.referenceAssets ?? const []);
    _skillIds = e != null && e.defaultSkillIds.isNotEmpty
        ? Set<String>.from(e.defaultSkillIds)
        : Set<String>.from(_twoDBaseSkills);
    _linkedCharacterId = e?.linkedCharacterId;
    _aspectRatio = e?.preferredAspectRatio ?? '9:16';
    _durationSec = e?.preferredDurationSec;
    _voiceMode = e?.preferredVoiceMode ?? 'ai_voice';
    _voiceId = (e?.preferredVoiceId != null && kAllowedVideoVoiceIds.contains(e!.preferredVoiceId))
        ? e.preferredVoiceId!
        : 'auto';
    _upscaleQuality = e?.upscaleQuality ?? 'hd_1080';
    _enhanceMedia = e?.enhanceMedia ?? true;
    _denoiseVoice = e?.denoiseVoice ?? true;
    _enhanceBeauty = e?.enhanceBeauty ?? true;
    _stabilizeVolume = e?.stabilizeVolume ?? true;
    _stabilizeVideo = e?.stabilizeVideo ?? false;
    _useStockImages = e?.useStockImages ?? false;
    _useBackgroundMusic = e?.useBackgroundMusic ?? false;
    _useSoundEffects = e?.useSoundEffects ?? false;
    _useVideoEffects = e?.useVideoEffects ?? false;
    _isDefault = e?.isDefault ?? false;
    _toolOverrides = Map<String, dynamic>.from(e?.toolOverridesJson ?? const {});
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _guidelinesCtl.dispose();
    _colorsCtl.dispose();
    _voiceStyleCtl.dispose();
    super.dispose();
  }

  Future<void> _selectCapabilityMode(String mode) async {
    if (mode == _renderMode) return;
    if (mode == '3d') {
      final ok = await guardPlanFeature(
        context,
        ref,
        featureKey: 'video_3d',
        title: '3D Editing Tier Locked',
        message: '3D AI Studio templates unlock on Creator (₹999/mo) and Pro (₹1,499/mo).',
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      _renderMode = mode;
      final tierSwapSet = {
        ..._normalBaseSkills,
        ..._twoDBaseSkills,
        ..._threeDBaseSkills,
      };
      final preserved = _skillIds.where((id) {
        if (tierSwapSet.contains(id)) return false;
        if (mode != '3d' && (id.startsWith('builtin:3d-') || id.contains('r3f') || id.contains('rapier'))) {
          return false;
        }
        return true;
      }).toSet();
      final nextBase = switch (mode) {
        'normal' => _normalBaseSkills,
        '3d' => _threeDBaseSkills,
        _ => _twoDBaseSkills,
      };
      _skillIds = {...nextBase, ...preserved};
    });
  }

  Future<void> _pickReferences() async {
    if (_refs.length >= 6) {
      setState(() => _error = 'Max 6 reference files per template.');
      return;
    }
    final picked = await LibraryAssetPickerSheet.show(
      context,
      allowedTypes: const {VaultItemType.video, VaultItemType.image, VaultItemType.audio},
      multiSelect: true,
      title: 'Select Reference Media',
    );
    if (!mounted || picked == null || picked.isEmpty) return;

    setState(() {
      _uploading = true;
      _error = null;
    });
    try {
      for (final item in picked) {
        if (_refs.length >= 6) break;
        final spec = item.resolveUploadFileSpec();
        if (item.r2Key != null && item.r2Key!.isNotEmpty && item.r2Url != null && item.r2Url!.isNotEmpty) {
          if (mounted) {
            setState(() => _refs.add(UploadedVideoAsset(
                  key: item.r2Key!,
                  url: item.r2Url!,
                  category: item.type.name,
                  filename: spec.uploadFilename,
                  mimeType: item.mimeType ?? (item.type == VaultItemType.video ? 'video/mp4' : 'image/jpeg'),
                  sizeBytes: item.fileSizeBytes > 0 ? item.fileSizeBytes : 1024,
                )));
          }
          continue;
        }
        final path = item.localPath;
        if (path != null && path.isNotEmpty && await File(path).exists()) {
          final uploaded = await ref.read(videoAgentApiProvider).uploadAttachment(
                filePath: path,
                filename: spec.uploadFilename,
              );
          if (mounted) setState(() => _refs.add(uploaded));
        } else if (mounted) {
          setState(() => _error = '"${item.name}" is still uploading — pick once ready.');
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _save() async {
    final name = _nameCtl.text.trim();
    final guidelines = _guidelinesCtl.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Enter a template name (min 2 chars).');
      return;
    }
    if (guidelines.length < 8) {
      setState(() => _error = 'Describe the editing rules, pacing, captions, or visual layout.');
      return;
    }
    if (_renderMode == '3d' && !hasPlanFeature(ref, 'video_3d')) {
      final ok = await guardPlanFeature(
        context,
        ref,
        featureKey: 'video_3d',
        title: '3D Editing Tier Locked',
        message: '3D AI Studio templates unlock on Creator (₹999/mo) and Pro (₹1,499/mo).',
      );
      if (!ok || !mounted) return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final api = ref.read(videoAgentApiProvider);
      final effectiveProjectId = ref.read(activeVideoAgentProjectIdProvider);
      final colorPrompt = _colorsCtl.text.trim();
      final saved = widget.existing == null
          ? await api.createStyle(
              name: name,
              guidelinesPrompt: guidelines,
              colorGuidelines: colorPrompt.isEmpty ? null : colorPrompt,
              renderMode: _renderMode,
              referenceAssets: _refs,
              defaultSkillIds: _skillIds.toList(),
              linkedCharacterId: _linkedCharacterId,
              useBrandIdentity: _useBrandIdentity,
              preferredAspectRatio: _aspectRatio,
              preferredDurationSec: _durationSec,
              preferredVoiceMode: _voiceMode,
              preferredVoiceId: _voiceId,
              preferredVoiceStyle: _voiceStyleCtl.text.trim().isEmpty ? null : _voiceStyleCtl.text.trim(),
              upscaleQuality: _upscaleQuality,
              enhanceMedia: _enhanceMedia,
              denoiseVoice: _denoiseVoice,
              enhanceBeauty: _enhanceBeauty,
              stabilizeVolume: _stabilizeVolume,
              stabilizeVideo: _stabilizeVideo,
              useStockImages: _useStockImages,
              useBackgroundMusic: _useBackgroundMusic,
              useSoundEffects: _useSoundEffects,
              useVideoEffects: _useVideoEffects,
              toolOverridesJson: _toolOverrides,
              isDefault: _isDefault,
              projectId: effectiveProjectId,
            )
          : await api.updateStyle(
              styleId: widget.existing!.id,
              name: name,
              guidelinesPrompt: guidelines,
              colorGuidelines: colorPrompt,
              renderMode: _renderMode,
              referenceAssets: _refs,
              defaultSkillIds: _skillIds.toList(),
              linkedCharacterId: _linkedCharacterId,
              clearLinkedCharacter: _linkedCharacterId == null,
              useBrandIdentity: _useBrandIdentity,
              preferredAspectRatio: _aspectRatio,
              preferredDurationSec: _durationSec,
              clearPreferredDuration: _durationSec == null,
              preferredVoiceMode: _voiceMode,
              preferredVoiceId: _voiceId,
              preferredVoiceStyle: _voiceStyleCtl.text.trim(),
              upscaleQuality: _upscaleQuality,
              enhanceMedia: _enhanceMedia,
              denoiseVoice: _denoiseVoice,
              enhanceBeauty: _enhanceBeauty,
              stabilizeVolume: _stabilizeVolume,
              stabilizeVideo: _stabilizeVideo,
              useStockImages: _useStockImages,
              useBackgroundMusic: _useBackgroundMusic,
              useSoundEffects: _useSoundEffects,
              useVideoEffects: _useVideoEffects,
              toolOverridesJson: _toolOverrides,
              isDefault: _isDefault,
              projectId: effectiveProjectId,
            );
      if (mounted) Navigator.of(context).pop(saved);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final learned = widget.existing?.learnedNotesMd;
    final characters = ref.watch(videoAgentCharactersProvider).valueOrNull ?? const <VideoAgentCharacter>[];
    final linkedCharObj = _linkedCharacter ??
        (_linkedCharacterId != null
            ? characters.where((c) => c.id == _linkedCharacterId).firstOrNull
            : null);

    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);
    final has3d = hasPlanFeature(ref, 'video_3d');
    final billing = watchCreatorBilling(ref);
    final maxDur = billing?.effectiveMaxDurationSec ?? 180;

    InputDecoration deco(String hint, {String? label}) => InputDecoration(
          labelText: label,
          hintText: hint,
          labelStyle: TextStyle(color: textSecondary, fontSize: 12),
          hintStyle: TextStyle(color: textSecondary, fontSize: 12),
          filled: true,
          fillColor: surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
        );

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.92),
        padding: EdgeInsets.only(
          left: 18,
          right: 18,
          top: 14,
          bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 20,
        ),
        child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.auto_fix_high_rounded, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.existing == null ? 'Create Custom Template' : 'Edit Custom Template',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // 3-Way Editing Mode Toggle (Normal | 2D | 3D)
            Text('Editing Capability', style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: border)),
              child: Row(
                children: [
                  for (final opt in [
                    ('normal', 'Normal', Icons.flash_on_rounded, true),
                    ('2d', '2D Motion', Icons.auto_awesome_motion_rounded, true),
                    ('3d', '3D Studio', has3d ? Icons.view_in_ar_rounded : Icons.lock_outline_rounded, has3d),
                  ])
                    Expanded(
                      child: InkWell(
                        key: Key('templateEditor.mode.${opt.$1}'),
                        onTap: () => _selectCapabilityMode(opt.$1),
                        borderRadius: BorderRadius.circular(9),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          decoration: BoxDecoration(
                            color: _renderMode == opt.$1 ? _modeAccent(opt.$1).withValues(alpha: 0.16) : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: _renderMode == opt.$1 ? _modeAccent(opt.$1) : Colors.transparent,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(opt.$3, size: 15, color: _renderMode == opt.$1 ? _modeAccent(opt.$1) : textSecondary),
                              const SizedBox(width: 5),
                              Text(
                                opt.$2,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: _renderMode == opt.$1 ? textPrimary : textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            TextField(
              key: const Key('templateEditor.nameField'),
              controller: _nameCtl,
              style: TextStyle(color: textPrimary, fontSize: 14),
              decoration: deco('e.g. Dark Finance Bento / Instagram Clean', label: 'Template Name *'),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('templateEditor.guidelinesField'),
              controller: _guidelinesCtl,
              maxLines: 3,
              style: TextStyle(color: textPrimary, fontSize: 13),
              decoration: deco(
                'Typography, caption look, cut rhythm, camera punches, visual layout rules...',
                label: 'Editing Guidelines & Style Prompt *',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('templateEditor.colorsField'),
              controller: _colorsCtl,
              style: TextStyle(color: textPrimary, fontSize: 13),
              decoration: deco(
                'e.g. Obsidian #09090B canvas, #FFFFFF text, Warm Orange #EA580C accents',
                label: 'Template Colors Prompt (Optional)',
              ),
            ),
            const SizedBox(height: 10),

            // Brand Identity toggle inside Template!
            Material(
              color: surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: _useBrandIdentity ? AppTheme.primary.withValues(alpha: 0.45) : border),
              ),
              child: CheckboxListTile(
                key: const Key('templateEditor.brandIdentityCheckbox'),
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                activeColor: AppTheme.primary,
                value: _useBrandIdentity,
                onChanged: (v) => setState(() => _useBrandIdentity = v ?? true),
                title: Text('Use Project Brand Identity', style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600)),
                subtitle: Text(
                  _useBrandIdentity
                      ? 'Applies Project Name, Creator/Company, Niche, Tone, Language & Restrictions alongside this template'
                      : 'Off — follows only this template’s colors, guidelines & video prompt',
                  style: TextStyle(color: textSecondary, fontSize: 11),
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Reference Media
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.video_library_rounded, size: 17, color: AppTheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('Reference Media (${_refs.length}/6)',
                            style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700)),
                      ),
                      TextButton.icon(
                        onPressed: (_uploading || _saving || _refs.length >= 6) ? null : _pickReferences,
                        icon: _uploading
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.add_rounded, size: 17),
                        label: Text(_uploading ? 'Uploading…' : 'Add Reference', style: const TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  if (_refs.isEmpty)
                    Text('Optional: attach MP4/images to mimic exact visual rhythm.',
                        style: TextStyle(color: textSecondary, fontSize: 11))
                  else
                    for (var i = 0; i < _refs.length; i++)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(_refs[i].category == 'video' ? Icons.videocam_rounded : Icons.image_rounded,
                            size: 18, color: AppTheme.primary),
                        title: Text(_refs[i].filename, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: textPrimary, fontSize: 12)),
                        trailing: IconButton(
                          icon: Icon(Icons.close_rounded, size: 16, color: textSecondary),
                          onPressed: () => setState(() => _refs.removeAt(i)),
                        ),
                      ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // Skills & Linked Character
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () async {
                      final picked = await SkillsPickerSheet.show(context, initialSelectedIds: _skillIds);
                      if (picked != null && mounted) setState(() => _skillIds = picked);
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: border)),
                      child: Row(
                        children: [
                          Icon(Icons.auto_stories_rounded, size: 17, color: AppTheme.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Skills', style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600)),
                                Text('${_skillIds.length} active', style: TextStyle(color: textSecondary, fontSize: 11)),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, size: 17, color: textSecondary),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: () async {
                      final chosen = await CharacterStudioSheet.show(
                        context,
                        selectionEnabled: true,
                        selectedCharacterId: _linkedCharacterId,
                      );
                      if (mounted && chosen != null) {
                        setState(() {
                          _linkedCharacter = chosen;
                          _linkedCharacterId = chosen.id;
                        });
                      }
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: border)),
                      child: Row(
                        children: [
                          Icon(Icons.face_retouching_natural_rounded, size: 17, color: AppTheme.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Character', style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600)),
                                Text(
                                  linkedCharObj?.name ?? (_linkedCharacterId != null ? 'Linked' : 'None (Optional)'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: textSecondary, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          if (_linkedCharacterId != null)
                            InkWell(
                              onTap: () => setState(() {
                                _linkedCharacterId = null;
                                _linkedCharacter = null;
                              }),
                              child: Icon(Icons.close_rounded, size: 15, color: textSecondary),
                            )
                          else
                            Icon(Icons.chevron_right_rounded, size: 17, color: textSecondary),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Aspect Ratio & Script Duration
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: const {'original', '9:16', '16:9', '1:1'}.contains(_aspectRatio) ? _aspectRatio : '9:16',
                    isExpanded: true,
                    dropdownColor: surface,
                    style: TextStyle(color: textPrimary, fontSize: 12.5),
                    decoration: deco('', label: 'Aspect Ratio'),
                    items: const [
                      DropdownMenuItem(value: '9:16', child: Text('9:16 Reels/Shorts')),
                      DropdownMenuItem(value: 'original', child: Text('Original Clip')),
                      DropdownMenuItem(value: '16:9', child: Text('16:9 YouTube')),
                      DropdownMenuItem(value: '1:1', child: Text('1:1 Square')),
                    ],
                    onChanged: (v) => setState(() => _aspectRatio = v ?? '9:16'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<int?>(
                    initialValue: const [null, 15, 30, 60, 90, 120, 180].contains(_durationSec) ? _durationSec : null,
                    isExpanded: true,
                    dropdownColor: surface,
                    style: TextStyle(color: textPrimary, fontSize: 12.5),
                    decoration: deco('', label: 'Script Length (max ${maxDur}s)'),
                    items: [
                      const DropdownMenuItem<int?>(value: null, child: Text('Auto')),
                      for (final sec in const [15, 30, 60, 90, 120, 180])
                        DropdownMenuItem<int?>(
                          value: sec,
                          child: Text(sec > maxDur ? '${sec}s (Pro)' : '${sec}s'),
                        ),
                    ],
                    onChanged: (v) async {
                      if (v != null && v > maxDur) {
                        await showPlanUpgradeBottomSheet(
                          context,
                          ref,
                          title: 'Duration Locked',
                          message:
                              'Your current plan supports up to ${maxDur}s videos. Upgrade to Creator or Pro for 120s–180s renders.',
                          requiredPlanId: 'creator_1000',
                        );
                        return;
                      }
                      setState(() => _durationSec = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Voiceover & Actor (Smart Script-only note!)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Voiceover (Script Mode)', style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w700)),
                  Text('Video & Audio modes keep your recorded speech automatically.',
                      style: TextStyle(color: textSecondary, fontSize: 10.5)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: const {'ai_voice', 'silent'}.contains(_voiceMode) ? _voiceMode : 'ai_voice',
                          isExpanded: true,
                          dropdownColor: bg,
                          style: TextStyle(color: textPrimary, fontSize: 12.5),
                          decoration: deco('', label: 'Voiceover'),
                          items: const [
                            DropdownMenuItem(value: 'ai_voice', child: Text('AI Voice (Free)')),
                            DropdownMenuItem(value: 'silent', child: Text('Music / Silent')),
                          ],
                          onChanged: (v) => setState(() => _voiceMode = v ?? 'ai_voice'),
                        ),
                      ),
                      if (_voiceMode == 'ai_voice') ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: _voiceId,
                            isExpanded: true,
                            dropdownColor: bg,
                            style: TextStyle(color: textPrimary, fontSize: 12.5),
                            decoration: deco('', label: 'Voice Actor'),
                            items: kVideoAgentVoices
                                .map((v) => DropdownMenuItem(value: v.id, child: Text(v.label, overflow: TextOverflow.ellipsis)))
                                .toList(),
                            onChanged: (v) => setState(() => _voiceId = v ?? 'auto'),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (_voiceMode == 'ai_voice' && (_voiceId == 'auto' || _voiceId.startsWith('gemini_'))) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: _voiceStyleCtl,
                      style: TextStyle(color: textPrimary, fontSize: 12.5),
                      decoration: deco('e.g. Warm excited Hinglish mentor / Calm fast documentary', label: 'Gemini Voice Mood (Optional)'),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),

            // Quality, Clean Audio, Stabilize, Stock, BGM, SFX, VFX
            Material(
              color: surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: border),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                  Text('Enhancements & Effects', style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w700)),
                  SwitchListTile.adaptive(
                    key: const Key('templateEditor.enhanceMediaSwitch'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: _enhanceMedia,
                    onChanged: (v) => setState(() {
                      _enhanceMedia = v;
                      _enhanceBeauty = v;
                    }),
                    title: Text('Upscale & Beauty Polish', style: TextStyle(color: textPrimary, fontSize: 12.5)),
                    secondary: SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'hd_1080', label: Text('1080p', style: TextStyle(fontSize: 10.5))),
                        ButtonSegment(value: 'uhd_2k', label: Text('2K', style: TextStyle(fontSize: 10.5))),
                      ],
                      selected: {_upscaleQuality},
                      onSelectionChanged: _enhanceMedia ? (s) => setState(() => _upscaleQuality = s.first) : null,
                    ),
                  ),
                  SwitchListTile.adaptive(
                    key: const Key('templateEditor.denoiseVoiceSwitch'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: _denoiseVoice,
                    onChanged: (v) => setState(() => _denoiseVoice = v),
                    title: Text('Clean Audio (Denoise Voice)', style: TextStyle(color: textPrimary, fontSize: 12.5)),
                  ),
                  SwitchListTile.adaptive(
                    key: const Key('templateEditor.stabilizeVolumeSwitch'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: _stabilizeVolume,
                    onChanged: (v) => setState(() => _stabilizeVolume = v),
                    title: Text('Auto Volume (-14 LUFS)', style: TextStyle(color: textPrimary, fontSize: 12.5)),
                  ),
                  SwitchListTile.adaptive(
                    key: const Key('templateEditor.stabilizeVideoSwitch'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: _stabilizeVideo,
                    onChanged: (v) => setState(() => _stabilizeVideo = v),
                    title: Text('Stabilize Shaky Clips (Video Mode)', style: TextStyle(color: textPrimary, fontSize: 12.5)),
                  ),
                  const Divider(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilterChip(
                        label: const Text('Stock Images', style: TextStyle(fontSize: 11.5)),
                        selected: _useStockImages,
                        onSelected: (v) => setState(() => _useStockImages = v),
                      ),
                      FilterChip(
                        label: const Text('Background Music', style: TextStyle(fontSize: 11.5)),
                        selected: _useBackgroundMusic,
                        onSelected: (v) => setState(() => _useBackgroundMusic = v),
                      ),
                      FilterChip(
                        label: const Text('Sound Effects', style: TextStyle(fontSize: 11.5)),
                        selected: _useSoundEffects,
                        onSelected: (v) => setState(() => _useSoundEffects = v),
                      ),
                      FilterChip(
                        label: const Text('Video FX / Punches', style: TextStyle(fontSize: 11.5)),
                        selected: _useVideoEffects,
                        onSelected: (v) => setState(() => _useVideoEffects = v),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            ),
            const SizedBox(height: 8),

            // Optional Collapsed Tool Overrides (Auto by Director)
            InkWell(
              onTap: () => setState(() => _showToolOverrides = !_showToolOverrides),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Icon(Icons.build_circle_outlined, size: 16, color: textSecondary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Engine Tool Access: ${_toolOverrides.isEmpty ? "Auto (AI Director Decides)" : "${_toolOverrides.length} custom rules"}',
                        style: TextStyle(color: textSecondary, fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Icon(_showToolOverrides ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: textSecondary),
                  ],
                ),
              ),
            ),
            if (_showToolOverrides)
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: border)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tap to cycle: Auto -> Allow -> Block',
                      style: TextStyle(color: textSecondary, fontSize: 10.5),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final item in [
                          ('auto_editor', 'Silence Jump-Cut'),
                          ('hyperframes', 'Vector Callout Cards'),
                          ('gsap', 'GSAP Timelines'),
                          ('manim', 'Manim Math'),
                          ('openverse', 'Openverse Stock'),
                          if (_renderMode == '3d') ('blender', 'Blender 3D'),
                        ])
                          Builder(builder: (_) {
                            final stateVal = _toolOverrides[item.$1];
                            final isAllow = stateVal == true;
                            final isBlock = stateVal == false;
                            return FilterChip(
                              key: Key('templateEditor.toolOverride.${item.$1}'),
                              avatar: Icon(
                                isAllow
                                    ? Icons.check_circle_rounded
                                    : isBlock
                                        ? Icons.block_rounded
                                        : Icons.auto_awesome_rounded,
                                size: 14,
                                color: isBlock ? AppTheme.error : (isAllow ? AppTheme.primary : textSecondary),
                              ),
                              label: Text(
                                '${item.$2}${isAllow ? " (On)" : isBlock ? " (Off)" : ""}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isBlock ? AppTheme.error : textPrimary,
                                ),
                              ),
                              selected: isAllow || isBlock,
                              selectedColor: (isBlock ? AppTheme.error : AppTheme.primary).withValues(alpha: 0.14),
                              onSelected: (_) => setState(() {
                                if (stateVal == null) {
                                  _toolOverrides[item.$1] = true;
                                } else if (stateVal == true) {
                                  _toolOverrides[item.$1] = false;
                                } else {
                                  _toolOverrides.remove(item.$1);
                                }
                              }),
                            );
                          }),
                      ],
                    ),
                  ],
                ),
              ),

            SwitchListTile(
              value: _isDefault,
              onChanged: (v) => setState(() => _isDefault = v),
              contentPadding: EdgeInsets.zero,
              activeTrackColor: AppTheme.primary,
              title: Text('Set as default template', style: TextStyle(color: textPrimary, fontSize: 13)),
            ),
            if ((learned != null && learned.isNotEmpty) || widget.existing?.hasCapsule == true) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: border)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text('Template Memory (Auto-Learned)',
                              style: TextStyle(color: textPrimary, fontSize: 11.5, fontWeight: FontWeight.w700)),
                        ),
                        if ((widget.existing?.usageCount ?? 0) > 0)
                          Text('${widget.existing!.usageCount} renders cached',
                              style: TextStyle(color: AppTheme.success, fontSize: 10.5, fontWeight: FontWeight.w600)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      (learned != null && learned.isNotEmpty)
                          ? learned
                          : 'Private workspace capsule active — reusable scenes & visual tokens synced for fast repeat renders.',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: textSecondary, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
            if (_error != null) ...[
              Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
              const SizedBox(height: 8),
            ],
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                key: const Key('templateEditor.saveBtn'),
                onPressed: _saving ? null : _save,
                icon: const Icon(Icons.save_rounded),
                label: Text(_saving ? 'Saving Template...' : 'Save Template'),
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary, foregroundColor: Colors.white),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
