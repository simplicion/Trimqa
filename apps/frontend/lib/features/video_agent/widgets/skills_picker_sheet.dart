import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/optimistic_ui.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'character_studio_sheet.dart';

/// Searchable bottom sheet for selecting built-in + private custom AI skills compatible with chosen content types.
class SkillsPickerSheet extends ConsumerStatefulWidget {
  const SkillsPickerSheet({
    super.key,
    required this.initialSelectedIds,
    this.compatibleContentTypes,
    this.enableCharacterSelection = false,
    this.selectedCharacter,
    this.onCharacterChanged,
  });

  final Set<String> initialSelectedIds;
  final Set<String>? compatibleContentTypes;
  final bool enableCharacterSelection;
  final VideoAgentCharacter? selectedCharacter;
  final ValueChanged<VideoAgentCharacter?>? onCharacterChanged;

  static Future<Set<String>?> show(
    BuildContext context, {
    required Set<String> initialSelectedIds,
    Set<String>? compatibleContentTypes,
    bool enableCharacterSelection = false,
    VideoAgentCharacter? selectedCharacter,
    ValueChanged<VideoAgentCharacter?>? onCharacterChanged,
  }) {
    return showModalBottomSheet<Set<String>>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => SkillsPickerSheet(
        initialSelectedIds: initialSelectedIds,
        compatibleContentTypes: compatibleContentTypes,
        enableCharacterSelection: enableCharacterSelection,
        selectedCharacter: selectedCharacter,
        onCharacterChanged: onCharacterChanged,
      ),
    );
  }

  @override
  ConsumerState<SkillsPickerSheet> createState() => _SkillsPickerSheetState();
}

class _SkillsPickerSheetState extends ConsumerState<SkillsPickerSheet> {
  final _searchCtrl = TextEditingController();
  late Set<String> _selectedIds;
  late VideoAgentCharacter? _selectedCharacter = widget.selectedCharacter;
  String _selectedCategory = 'all';
  String _query = '';

  @override
  void initState() {
    super.initState();
    _selectedIds = Set<String>.from(widget.initialSelectedIds);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openCreateCustomSkill() async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final bodyCtrl = TextEditingController();
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    InputDecoration inputDeco(String hint) => InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: textSecondary, fontSize: 12.5),
          filled: true,
          fillColor: surface,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
        );

    final created = await showModalBottomSheet<VideoAgentSkill>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: bg,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: border),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Add Private Custom Skill',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
              ),
              const SizedBox(height: 6),
              Text(
                'This skill stays strictly in your own account and is never shared with other users.',
                style: TextStyle(fontSize: 12, color: textSecondary),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: nameCtrl,
                style: TextStyle(color: textPrimary),
                decoration: inputDeco('Skill Name (e.g. Brand Kinetic Lower-Thirds)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: descCtrl,
                style: TextStyle(color: textPrimary),
                decoration: inputDeco('Short description'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: bodyCtrl,
                maxLines: 5,
                style: TextStyle(color: textPrimary, fontSize: 13),
                decoration: inputDeco(
                  'Instructions (Markdown)\ne.g. Use crisp white background, bold Space Grotesk titles, warm orange accent...',
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.save_rounded),
                  label: const Text('Save Private Skill', style: TextStyle(fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.success,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () async {
                    final name = nameCtrl.text.trim();
                    final body = bodyCtrl.text.trim();
                    if (name.length < 3 || body.length < 10) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(content: Text('Enter a name (3+ chars) and instructions (10+ chars).')),
                      );
                      return;
                    }
                    try {
                      final skill = await ref.read(videoAgentApiProvider).createCustomSkill(
                            name: name,
                            description: descCtrl.text.trim(),
                            instructionsMd: body,
                            projectId: ref.read(activeVideoAgentProjectIdProvider),
                          );
                      if (ctx.mounted) Navigator.of(ctx).pop(skill);
                    } catch (e) {
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(errorText(e))));
                      }
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    nameCtrl.dispose();
    descCtrl.dispose();
    bodyCtrl.dispose();

    if (created != null && mounted) {
      ref.invalidate(videoAgentSkillsProvider);
      setState(() => _selectedIds.add(created.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final asyncCatalog = ref.watch(optimisticVideoSkillsProvider);
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      padding: EdgeInsets.fromLTRB(18, 14, 18, MediaQuery.of(context).padding.bottom + 16),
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
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.auto_stories_rounded, color: AppTheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  (widget.compatibleContentTypes?.length == 1 && widget.compatibleContentTypes!.contains('carousel'))
                      ? 'Carousel Editing Skills'
                      : 'Video Editing Skills',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                ),
              ),
              TextButton.icon(
                onPressed: _openCreateCustomSkill,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add Custom'),
                style: TextButton.styleFrom(foregroundColor: AppTheme.success),
              ),
            ],
          ),
          if (widget.enableCharacterSelection) ...[
            const SizedBox(height: 8),
            InkWell(
              key: const Key('skillsPicker.characterSelector'),
              onTap: () async {
                final picked = await CharacterStudioSheet.show(
                  context,
                  selectedCharacterId: _selectedCharacter?.id,
                  selectionEnabled: true,
                );
                if (picked != null && mounted) {
                  setState(() => _selectedCharacter = picked);
                  widget.onCharacterChanged?.call(picked);
                }
              },
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _selectedCharacter != null
                        ? AppTheme.primary.withValues(alpha: 0.55)
                        : border,
                  ),
                ),
                child: Row(
                  children: [
                    if (_selectedCharacter != null)
                      CharacterRigAvatar(
                        visualSpec: _selectedCharacter!.visualSpecJson,
                        previewImageUrl: _selectedCharacter!.previewImageUrl,
                        size: 34,
                        borderRadius: 9,
                      )
                    else
                      Icon(Icons.face_retouching_natural_rounded, color: AppTheme.primary, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _selectedCharacter != null
                                ? 'Character: ${_selectedCharacter!.name}'
                                : 'Speaking Character (Optional)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                          Text(
                            _selectedCharacter != null
                                ? 'Lip-synced presenter in this video'
                                : 'Tap to pick, build, or edit a character presenter',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: textSecondary, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    if (_selectedCharacter != null)
                      IconButton(
                        tooltip: 'Clear Character',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(Icons.close_rounded, size: 18, color: textSecondary),
                        onPressed: () {
                          setState(() => _selectedCharacter = null);
                          widget.onCharacterChanged?.call(null);
                        },
                      )
                    else
                      Icon(Icons.chevron_right_rounded, color: AppTheme.primary),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          TextField(
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            style: TextStyle(color: textPrimary, fontSize: 13.5),
            decoration: InputDecoration(
              prefixIcon: Icon(Icons.search_rounded, color: textSecondary),
              hintText: (widget.compatibleContentTypes?.length == 1 && widget.compatibleContentTypes!.contains('carousel'))
                  ? 'Search carousel skills (hooks, layout, cutouts, QA)...'
                  : 'Search skills (e.g. captions, hooks, blueprint, 3D)...',
              hintStyle: TextStyle(color: textSecondary, fontSize: 12.5),
              filled: true,
              fillColor: surface,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: asyncCatalog.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Text('Could not load skills: $err', style: TextStyle(color: textSecondary)),
              ),
              data: (catalog) {
                final types = widget.compatibleContentTypes;
                final includesVideo = types == null || types.isEmpty || types.contains('video');
                final isCarouselOnly = types != null && types.length == 1 && types.contains('carousel');
                final videoOnlyCats = {'3d_cgi', '2d_animation', 'audio_voice', 'reel_engine'};
                bool isCompatibleSkill(VideoAgentSkill s) {
                  if (includesVideo || s.isCustom) return true;
                  if (isCarouselOnly) return s.category == 'carousel';
                  return !videoOnlyCats.contains(s.category);
                }

                final compatibleSkills = catalog.skills.where(isCompatibleSkill).toList();
                final visibleCategories = catalog.categories
                    .where((c) => includesVideo || (isCarouselOnly ? (c.id == 'carousel' || c.id == 'custom') : !videoOnlyCats.contains(c.id)))
                    .toList();

                final filtered = compatibleSkills.where((s) {
                  if (_selectedCategory != 'all') {
                    if (_selectedCategory == 'custom' && !s.isCustom) return false;
                    if (_selectedCategory != 'custom' && s.category != _selectedCategory) return false;
                  }
                  if (_query.isNotEmpty) {
                    final hay = '${s.name} ${s.description} ${s.tags.join(' ')} ${s.category}'.toLowerCase();
                    if (!hay.contains(_query)) return false;
                  }
                  return true;
                }).toList();

                return Column(
                  children: [
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _catChip('all', 'All', surface, border, textSecondary),
                          for (final c in visibleCategories) _catChip(c.id, c.label, surface, border, textSecondary),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Text('No skills match your search.', style: TextStyle(color: textSecondary)),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 6),
                              itemBuilder: (_, idx) {
                                final s = filtered[idx];
                                final checked = s.isBase || _selectedIds.contains(s.id);
                                return Material(
                                  color: surface,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: BorderSide(
                                      color: s.isBase
                                          ? AppTheme.primary.withValues(alpha: 0.4)
                                          : checked
                                              ? AppTheme.success.withValues(alpha: 0.6)
                                              : border,
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: CheckboxListTile(
                                    value: checked,
                                    onChanged: s.isBase
                                        ? null
                                        : (val) {
                                            setState(() {
                                              if (val == true) {
                                                _selectedIds.add(s.id);
                                              } else {
                                                _selectedIds.remove(s.id);
                                              }
                                            });
                                          },
                                    activeColor: AppTheme.success,
                                    checkColor: Colors.white,
                                    controlAffinity: ListTileControlAffinity.leading,
                                    title: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            s.name,
                                            style: TextStyle(color: textPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
                                          ),
                                        ),
                                        if (s.isBase)
                                          _badge('BASE', AppTheme.primary)
                                        else if (s.isCustom)
                                          _badge('PRIVATE', AppTheme.success),
                                      ],
                                    ),
                                    subtitle: Text(
                                      s.description,
                                      style: TextStyle(color: textSecondary, fontSize: 11.5),
                                    ),
                                    secondary: s.isCustom
                                        ? IconButton(
                                            icon: Icon(Icons.delete_outline_rounded, color: AppTheme.error, size: 19),
                                            onPressed: ref.watch(isActionInFlightProvider('video_skill:delete:${s.id}'))
                                                ? null
                                                : () async {
                                                      await ref.read(inFlightActionsProvider.notifier).runExclusive(
                                                      'video_skill:delete:${s.id}',
                                                      () async {
                                                        final projectKey = ref.read(activeVideoAgentProjectIdProvider) ?? '';
                                                        final effectiveProjectId = projectKey.isNotEmpty ? projectKey : null;
                                                        setState(() => _selectedIds.remove(s.id));
                                                        ref
                                                            .read(optimisticDeletedSkillIdsForProjectProvider(projectKey).notifier)
                                                            .update((prev) => {...prev, s.id});
                                                        try {
                                                          await ref.read(videoAgentApiProvider).deleteCustomSkill(
                                                                s.id,
                                                                projectId: effectiveProjectId,
                                                              );
                                                          ref.invalidate(videoAgentSkillsProvider);
                                                        } catch (e) {
                                                          ref
                                                              .read(optimisticDeletedSkillIdsForProjectProvider(projectKey).notifier)
                                                              .update((prev) => {...prev}..remove(s.id));
                                                          showGlobalError('Could not delete skill: ${errorText(e)}');
                                                        }
                                                      },
                                                    );
                                                  },
                                          )
                                        : null,
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton(
              onPressed: () => Navigator.of(context).pop(_selectedIds),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(
                (widget.compatibleContentTypes?.length == 1 && widget.compatibleContentTypes!.contains('carousel'))
                    ? 'Apply Skills (${_selectedIds.length} selected)'
                    : 'Apply Skills (${_selectedIds.length} extra + 6 base)',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _catChip(String id, String label, Color surface, Color border, Color textSecondary) {
    final selected = _selectedCategory == id;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => setState(() => _selectedCategory = id),
        selectedColor: AppTheme.primary,
        backgroundColor: surface,
        side: BorderSide(color: selected ? AppTheme.primary : border),
        labelStyle: TextStyle(
          color: selected ? Colors.white : textSecondary,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _badge(String text, Color color) => Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text, style: TextStyle(color: color, fontSize: 9.5, fontWeight: FontWeight.bold)),
      );
}
