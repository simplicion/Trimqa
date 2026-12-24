import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';
import 'skills_picker_sheet.dart';

/// Composer bottom sheet for queuing a server-side 2D animation video render.
class Create2dVideoSheet extends ConsumerStatefulWidget {
  const Create2dVideoSheet({
    super.key,
    required this.snapshot,
    this.projectId,
    this.calendarPieceId,
    this.initialPrompt,
  });

  final VideoAgentAccountsSnapshot snapshot;
  final String? projectId;
  final String? calendarPieceId;
  final String? initialPrompt;

  static Future<VideoRenderJob?> show(
    BuildContext context, {
    required VideoAgentAccountsSnapshot snapshot,
    String? projectId,
    String? calendarPieceId,
    String? initialPrompt,
  }) {
    return showModalBottomSheet<VideoRenderJob>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Create2dVideoSheet(
        snapshot: snapshot,
        projectId: projectId,
        calendarPieceId: calendarPieceId,
        initialPrompt: initialPrompt,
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
  String _stylePreset = 'kinetic_explainer';
  Set<String> _selectedSkillIds = {};
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selectedProvider = widget.snapshot.defaultProvider ?? VideoAgentProvider.claudeCode;
    _promptController = TextEditingController(text: widget.initialPrompt ?? '');
  }

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }

  Future<void> _switchOrConnect(VideoAgentProvider provider) async {
    final acc = widget.snapshot.accountFor(provider);
    if (!acc.connected) {
      final linked = await AgentConnectFlowSheet.show(context, provider: provider);
      if (linked == true) {
        ref.invalidate(videoAgentAccountsProvider);
        setState(() => _selectedProvider = provider);
      }
      return;
    }
    setState(() => _selectedProvider = provider);
  }

  Future<void> _submit() async {
    final prompt = _promptController.text.trim();
    if (prompt.length < 5) {
      setState(() => _error = 'Describe the 2D animation you want to create.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final job = await ref.read(videoAgentApiProvider).createJob(
            prompt: prompt,
            provider: _selectedProvider,
            projectId: widget.projectId,
            calendarPieceId: widget.calendarPieceId,
            skillIds: _selectedSkillIds.toList(),
            instructions: {
              'aspectRatio': _aspectRatio,
              'durationSec': _durationSec,
              'style': _stylePreset,
            },
          );
      ref.invalidate(videoRenderJobsProvider);
      if (mounted) Navigator.of(context).pop(job);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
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
                const Icon(Icons.animation_rounded, color: Color(0xFF38BDF8)),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Create 2D Animation Video',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white54),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // Engine selector chips
            Wrap(
              spacing: 8,
              children: VideoAgentProvider.values.map((p) {
                final selected = p == _selectedProvider;
                final connected = widget.snapshot.accountFor(p).connected;
                return ChoiceChip(
                  label: Text(connected ? p.displayName : '${p.displayName} (Link)'),
                  selected: selected,
                  onSelected: (_) => _switchOrConnect(p),
                  selectedColor: const Color(0xFF2563EB),
                  labelStyle: TextStyle(
                    color: selected ? Colors.white : Colors.grey.shade300,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  backgroundColor: const Color(0xFF1E293B),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _promptController,
              maxLines: 4,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'e.g. Create a 30s explainer reel with animated charts showing why hook retention doubles in the first 3 seconds...',
                hintStyle: TextStyle(color: Colors.grey.shade500, fontSize: 13),
                filled: true,
                fillColor: const Color(0xFF1E293B),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _aspectRatio,
                    dropdownColor: const Color(0xFF1E293B),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: 'Aspect Ratio',
                      labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                    items: const [
                      DropdownMenuItem(value: '9:16', child: Text('9:16 (Reels/Shorts)')),
                      DropdownMenuItem(value: '16:9', child: Text('16:9 (YouTube)')),
                      DropdownMenuItem(value: '1:1', child: Text('1:1 (Square)')),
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
                    dropdownColor: const Color(0xFF1E293B),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: 'Target Length',
                      labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                    items: const [
                      DropdownMenuItem(value: 15, child: Text('15 seconds')),
                      DropdownMenuItem(value: 30, child: Text('30 seconds')),
                      DropdownMenuItem(value: 45, child: Text('45 seconds')),
                      DropdownMenuItem(value: 60, child: Text('60 seconds')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _durationSec = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: const [
                ('kinetic_explainer', 'Kinetic Explainer'),
                ('data_story', 'Animated Charts'),
                ('saas_demo', 'SaaS Product'),
                ('minimal_editorial', 'Editorial'),
              ].map((entry) {
                final selected = _stylePreset == entry.$1;
                return ChoiceChip(
                  label: Text(entry.$2),
                  selected: selected,
                  onSelected: (_) => setState(() => _stylePreset = entry.$1),
                  selectedColor: const Color(0xFF0EA5E9),
                  backgroundColor: const Color(0xFF1E293B),
                  labelStyle: TextStyle(color: selected ? Colors.black : Colors.grey.shade300, fontSize: 12),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final picked = await SkillsPickerSheet.show(
                    context,
                    initialSelectedIds: _selectedSkillIds,
                  );
                  if (picked != null && mounted) {
                    setState(() => _selectedSkillIds = picked);
                  }
                },
                icon: const Icon(Icons.auto_stories_rounded, size: 18, color: Color(0xFF38BDF8)),
                label: Text(
                  _selectedSkillIds.isEmpty
                      ? 'Select Editing Skills (5 base active)'
                      : 'Skills: ${_selectedSkillIds.length} selected + 5 base',
                  style: const TextStyle(color: Colors.white),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF38BDF8)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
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
                        label: Text(label, style: const TextStyle(fontSize: 11, color: Colors.white)),
                        backgroundColor: const Color(0xFF1E293B),
                        deleteIconColor: Colors.white70,
                        onDeleted: () => setState(() => _selectedSkillIds.remove(id)),
                      );
                    }).toList(),
                  );
                },
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: Color(0xFFF87171), fontSize: 12)),
            ],
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                onPressed: _submitting ? null : _submit,
                icon: _submitting
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.cloud_upload_rounded),
                label: Text(
                  _submitting ? 'Starting Render...' : 'Generate on Cloud Server',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
