import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';

/// Searchable bottom sheet for selecting built-in + private custom 2D video skills.
class SkillsPickerSheet extends ConsumerStatefulWidget {
  const SkillsPickerSheet({super.key, required this.initialSelectedIds});

  final Set<String> initialSelectedIds;

  static Future<Set<String>?> show(
    BuildContext context, {
    required Set<String> initialSelectedIds,
  }) {
    return showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SkillsPickerSheet(initialSelectedIds: initialSelectedIds),
    );
  }

  @override
  ConsumerState<SkillsPickerSheet> createState() => _SkillsPickerSheetState();
}

class _SkillsPickerSheetState extends ConsumerState<SkillsPickerSheet> {
  final _searchCtrl = TextEditingController();
  late Set<String> _selectedIds;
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

    final created = await showModalBottomSheet<VideoAgentSkill>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0F172A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Add Private Custom Skill',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
              ),
              const SizedBox(height: 6),
              Text(
                'This skill stays strictly in your own account and is never shared with other users.',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: nameCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: _inputDeco('Skill Name (e.g. Brand Kinetic Lower-Thirds)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: descCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: _inputDeco('Short description'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: bodyCtrl,
                maxLines: 5,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: _inputDeco(
                  'Instructions (Markdown)\ne.g. Use #0EA5E9 accent, bold Space Grotesk titles, fast 0.25s whoosh cuts...',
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
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.black,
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
                          );
                      if (ctx.mounted) Navigator.of(ctx).pop(skill);
                    } catch (e) {
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('Error: $e')));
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

  InputDecoration _inputDeco(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: Colors.grey.shade500, fontSize: 12.5),
        filled: true,
        fillColor: const Color(0xFF1E293B),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
      );

  @override
  Widget build(BuildContext context) {
    final asyncCatalog = ref.watch(videoAgentSkillsProvider);

    return Container(
      height: MediaQuery.of(context).size.height * 0.84,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
      decoration: const BoxDecoration(
        color: Color(0xFF0F172A),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.auto_stories_rounded, color: Color(0xFF38BDF8)),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Video Editing Skills',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                ),
              ),
              TextButton.icon(
                onPressed: _openCreateCustomSkill,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add Custom'),
                style: TextButton.styleFrom(foregroundColor: const Color(0xFF10B981)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            style: const TextStyle(color: Colors.white, fontSize: 13.5),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded, color: Colors.white54),
              hintText: 'Search skills (e.g. captions, hooks, blueprint, 1.25x)...',
              hintStyle: TextStyle(color: Colors.grey.shade500, fontSize: 12.5),
              filled: true,
              fillColor: const Color(0xFF1E293B),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: asyncCatalog.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Text('Could not load skills: $err', style: const TextStyle(color: Colors.white70)),
              ),
              data: (catalog) {
                final filtered = catalog.skills.where((s) {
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
                          _catChip('all', 'All'),
                          for (final c in catalog.categories) _catChip(c.id, c.label),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Text('No skills match your search.', style: TextStyle(color: Colors.grey.shade400)),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 6),
                              itemBuilder: (_, idx) {
                                final s = filtered[idx];
                                final checked = s.isBase || _selectedIds.contains(s.id);
                                return Material(
                                  color: const Color(0xFF1E293B),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: BorderSide(
                                      color: s.isBase
                                          ? const Color(0xFF38BDF8).withValues(alpha: 0.4)
                                          : checked
                                              ? const Color(0xFF10B981).withValues(alpha: 0.5)
                                              : Colors.transparent,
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
                                    activeColor: const Color(0xFF10B981),
                                    controlAffinity: ListTileControlAffinity.leading,
                                    title: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            s.name,
                                            style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                                          ),
                                        ),
                                        if (s.isBase)
                                          _badge('BASE', const Color(0xFF38BDF8))
                                        else if (s.isCustom)
                                          _badge('PRIVATE', const Color(0xFF10B981)),
                                      ],
                                    ),
                                    subtitle: Text(
                                      s.description,
                                      style: TextStyle(color: Colors.grey.shade400, fontSize: 11.5),
                                    ),
                                    secondary: s.isCustom
                                        ? IconButton(
                                            icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFF87171), size: 19),
                                            onPressed: () async {
                                              await ref.read(videoAgentApiProvider).deleteCustomSkill(s.id);
                                              _selectedIds.remove(s.id);
                                              ref.invalidate(videoAgentSkillsProvider);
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
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(
                'Apply Skills (${_selectedIds.length} extra + 5 base)',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _catChip(String id, String label) {
    final selected = _selectedCategory == id;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => setState(() => _selectedCategory = id),
        selectedColor: const Color(0xFF38BDF8),
        backgroundColor: const Color(0xFF1E293B),
        labelStyle: TextStyle(
          color: selected ? Colors.black : Colors.grey.shade300,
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
          color: color.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text, style: TextStyle(color: color, fontSize: 9.5, fontWeight: FontWeight.bold)),
      );
}
