import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'skills_picker_sheet.dart';

/// Unlimited personal Editing Styles manager & selector.
/// Users can create custom styles with prompt guidelines, reference MP4 videos,
/// default skills, and automatic AI-learned style memory.
class EditingStylesManagerSheet extends ConsumerStatefulWidget {
  const EditingStylesManagerSheet({super.key, this.selectedStyleId});

  final String? selectedStyleId;

  static Future<VideoAgentEditingStyle?> show(BuildContext context, {String? selectedStyleId}) {
    return showModalBottomSheet<VideoAgentEditingStyle>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => EditingStylesManagerSheet(selectedStyleId: selectedStyleId),
    );
  }

  @override
  ConsumerState<EditingStylesManagerSheet> createState() => _EditingStylesManagerSheetState();
}

class _EditingStylesManagerSheetState extends ConsumerState<EditingStylesManagerSheet> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final asyncStyles = ref.watch(videoAgentStylesProvider);

    return Container(
      height: MediaQuery.of(context).size.height * 0.84,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      decoration: const BoxDecoration(
        color: Color(0xFF0F172A),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.palette_rounded, color: Color(0xFF38BDF8)),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'My Editing Styles & References',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white54),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          Text(
            'Create unlimited custom styles with prompt guidelines & reference MP4 videos. AI learns your style as you render.',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Search my styles...',
                    hintStyle: TextStyle(color: Colors.grey.shade500),
                    prefixIcon: const Icon(Icons.search_rounded, color: Colors.white54, size: 19),
                    filled: true,
                    fillColor: const Color(0xFF1E293B),
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                onPressed: () async {
                  final created = await EditingStyleEditorSheet.show(context);
                  if (created != null) {
                    ref.invalidate(videoAgentStylesProvider);
                  }
                },
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('New Style'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: asyncStyles.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Text('Could not load editing styles: $err', style: const TextStyle(color: Colors.white70)),
              ),
              data: (styles) {
                final filtered = _search.isEmpty
                    ? styles
                    : styles
                        .where((s) => '${s.name} ${s.description ?? ""} ${s.guidelinesPrompt}'
                            .toLowerCase()
                            .contains(_search))
                        .toList();

                if (filtered.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.auto_awesome_rounded, color: Color(0xFF38BDF8), size: 36),
                          const SizedBox(height: 10),
                          const Text(
                            'No custom editing styles yet',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Tap "New Style" to upload reference MP4 videos and save your exact editing instructions.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.grey.shade400, fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, idx) {
                    final s = filtered[idx];
                    final isSelected = s.id == widget.selectedStyleId;
                    return InkWell(
                      onTap: () => Navigator.of(context).pop(s),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isSelected ? const Color(0xFF38BDF8) : Colors.white10,
                            width: isSelected ? 1.5 : 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    s.name,
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14.5),
                                  ),
                                ),
                                if (s.isDefault)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF10B981).withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: const Text('Default', style: TextStyle(color: Color(0xFF34D399), fontSize: 10.5)),
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 18, color: Colors.white70),
                                  tooltip: 'Edit style',
                                  onPressed: () async {
                                    final updated = await EditingStyleEditorSheet.show(context, existing: s);
                                    if (updated != null) ref.invalidate(videoAgentStylesProvider);
                                  },
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFF87171)),
                                  tooltip: 'Delete style',
                                  onPressed: () async {
                                    await ref.read(videoAgentApiProvider).deleteStyle(s.id);
                                    ref.invalidate(videoAgentStylesProvider);
                                  },
                                ),
                              ],
                            ),
                            Text(
                              s.guidelinesPrompt,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: Colors.grey.shade300, fontSize: 12),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                _MiniBadge(
                                  icon: Icons.video_library_rounded,
                                  label: '${s.referenceAssets.length} ref files',
                                ),
                                _MiniBadge(
                                  icon: Icons.repeat_rounded,
                                  label: '${s.usageCount} uses',
                                ),
                                if (s.learnedNotesMd != null && s.learnedNotesMd!.isNotEmpty)
                                  const _MiniBadge(
                                    icon: Icons.psychology_rounded,
                                    label: 'Memory learned',
                                    color: Color(0xFF38BDF8),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.icon, required this.label, this.color});
  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Colors.grey.shade400;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: c),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(color: c, fontSize: 11)),
      ],
    );
  }
}

/// Modal editor to create or edit an Editing Style with MP4 reference uploads + guidelines + default skills.
class EditingStyleEditorSheet extends ConsumerStatefulWidget {
  const EditingStyleEditorSheet({super.key, this.existing});
  final VideoAgentEditingStyle? existing;

  static Future<VideoAgentEditingStyle?> show(BuildContext context, {VideoAgentEditingStyle? existing}) {
    return showModalBottomSheet<VideoAgentEditingStyle>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => EditingStyleEditorSheet(existing: existing),
    );
  }

  @override
  ConsumerState<EditingStyleEditorSheet> createState() => _EditingStyleEditorSheetState();
}

class _EditingStyleEditorSheetState extends ConsumerState<EditingStyleEditorSheet> {
  late final TextEditingController _nameCtl;
  late final TextEditingController _guidelinesCtl;
  late final List<UploadedVideoAsset> _refs;
  late Set<String> _skillIds;
  late bool _isDefault;
  bool _uploading = false;
  bool _saving = false;
  String? _error;

  static const _allowedExts = [
    'mp4', 'mov', 'webm', 'mkv', 'm4v',
    'png', 'jpg', 'jpeg', 'webp',
    'mp3', 'wav', 'm4a', 'aac',
  ];

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtl = TextEditingController(text: e?.name ?? '');
    _guidelinesCtl = TextEditingController(text: e?.guidelinesPrompt ?? '');
    _refs = List<UploadedVideoAsset>.from(e?.referenceAssets ?? const []);
    _skillIds = Set<String>.from(e?.defaultSkillIds ?? const []);
    _isDefault = e?.isDefault ?? false;
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _guidelinesCtl.dispose();
    super.dispose();
  }

  Future<void> _pickReferences() async {
    if (_refs.length >= 6) {
      setState(() => _error = 'Max 6 reference files per editing style.');
      return;
    }
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: _allowedExts);
    if (files.isEmpty) return;

    setState(() {
      _uploading = true;
      _error = null;
    });
    try {
      for (final f in files) {
        if (_refs.length >= 6) break;
        final path = f.path;
        final bytes = path == null ? await f.readAsBytes() : null;
        final uploaded = await ref.read(videoAgentApiProvider).uploadAttachment(
              filePath: path ?? '',
              fileBytes: bytes,
              filename: f.name,
            );
        if (mounted) setState(() => _refs.add(uploaded));
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _save() async {
    final name = _nameCtl.text.trim();
    final guidelines = _guidelinesCtl.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Enter a style name (min 2 chars).');
      return;
    }
    if (guidelines.length < 8) {
      setState(() => _error = 'Describe the editing guidelines (colors, cuts, captions, vibe).');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final api = ref.read(videoAgentApiProvider);
      final saved = widget.existing == null
          ? await api.createStyle(
              name: name,
              guidelinesPrompt: guidelines,
              referenceAssets: _refs,
              defaultSkillIds: _skillIds.toList(),
              isDefault: _isDefault,
            )
          : await api.updateStyle(
              styleId: widget.existing!.id,
              name: name,
              guidelinesPrompt: guidelines,
              referenceAssets: _refs,
              defaultSkillIds: _skillIds.toList(),
              isDefault: _isDefault,
            );
      if (mounted) Navigator.of(context).pop(saved);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final learned = widget.existing?.learnedNotesMd;
    return Container(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 18,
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
                const Icon(Icons.auto_fix_high_rounded, color: Color(0xFF38BDF8)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.existing == null ? 'Create Editing Style' : 'Edit Style Profile',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white54),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _nameCtl,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Style Name',
                hintText: 'e.g. Dark Neon Fast Reels / My YouTube Explainer',
                hintStyle: TextStyle(color: Colors.grey.shade500, fontSize: 12.5),
                labelStyle: TextStyle(color: Colors.grey.shade400),
                filled: true,
                fillColor: const Color(0xFF1E293B),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _guidelinesCtl,
              maxLines: 4,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                labelText: 'Editing Guidelines & Rules',
                hintText: 'Describe typography, hex colors, caption placement, cut speed, SVG motion overlays, audio feel...',
                hintStyle: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                labelStyle: TextStyle(color: Colors.grey.shade400),
                filled: true,
                fillColor: const Color(0xFF1E293B),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _uploading || _saving ? null : _pickReferences,
                icon: _uploading
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.video_library_rounded, size: 18, color: Color(0xFF10B981)),
                label: Text(
                  _uploading
                      ? 'Uploading reference media...'
                      : 'Attach Reference MP4 Videos / Images (${_refs.length}/6)',
                  style: const TextStyle(color: Colors.white),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF10B981)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
            if (_refs.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _refs.asMap().entries.map((e) {
                  return InputChip(
                    label: Text(
                      '${e.value.category.toUpperCase()}: ${e.value.filename}',
                      style: const TextStyle(fontSize: 11, color: Colors.white),
                    ),
                    backgroundColor: const Color(0xFF1E293B),
                    deleteIconColor: Colors.white70,
                    onDeleted: () => setState(() => _refs.removeAt(e.key)),
                  );
                }).toList(),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final picked = await SkillsPickerSheet.show(context, initialSelectedIds: _skillIds);
                  if (picked != null && mounted) setState(() => _skillIds = picked);
                },
                icon: const Icon(Icons.auto_stories_rounded, size: 18, color: Color(0xFF38BDF8)),
                label: Text(
                  _skillIds.isEmpty
                      ? 'Default Skills for This Style (Optional)'
                      : '${_skillIds.length} Skills Linked to Style',
                  style: const TextStyle(color: Colors.white),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF38BDF8)),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                ),
              ),
            ),
            SwitchListTile(
              value: _isDefault,
              onChanged: (v) => setState(() => _isDefault = v),
              contentPadding: EdgeInsets.zero,
              activeTrackColor: const Color(0xFF2563EB),
              title: const Text('Use as my default editing style', style: TextStyle(color: Colors.white, fontSize: 13)),
            ),
            if (learned != null && learned.isNotEmpty) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF38BDF8).withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Auto-Learned Style Memory',
                      style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11.5, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      learned,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.grey.shade300, fontSize: 11),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (_error != null) ...[
              Text(_error!, style: const TextStyle(color: Color(0xFFF87171), fontSize: 12)),
              const SizedBox(height: 8),
            ],
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                onPressed: _saving ? null : _save,
                icon: const Icon(Icons.save_rounded),
                label: Text(_saving ? 'Saving Style...' : 'Save Editing Style'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
