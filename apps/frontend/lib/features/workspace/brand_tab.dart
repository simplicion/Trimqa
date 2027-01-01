import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/audit_timestamps.dart';
import '../../core/widgets/common.dart';
import '../../data/models/brand_voice.dart';
import '../../data/models/project.dart';
import '../projects/brand_voice_form.dart';
import '../projects/project_provider.dart';

/// Brand identity editor (Project name, visual styling, languages, and strategy/voice).
class BrandTab extends ConsumerWidget {
  const BrandTab({super.key, required this.project});
  final Project project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AsyncBody<BrandVoice>(
      value: ref.watch(brandVoiceProvider(project.id)),
      onRetry: () => ref.invalidate(brandVoiceProvider(project.id)),
      builder: (voice) => _BrandEditor(project: project, initial: voice),
    );
  }
}

class _BrandEditor extends ConsumerStatefulWidget {
  const _BrandEditor({required this.project, required this.initial});
  final Project project;
  final BrandVoice initial;

  @override
  ConsumerState<_BrandEditor> createState() => _BrandEditorState();
}

class _BrandEditorState extends ConsumerState<_BrandEditor> {
  late BrandVoice _voice = widget.initial;
  late final TextEditingController _projectNameCtl = TextEditingController(text: widget.project.name);
  bool _dirty = false;
  bool _saving = false;

  @override
  void didUpdateWidget(covariant _BrandEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.project.name != widget.project.name && !_dirty) {
      _projectNameCtl.text = widget.project.name;
    }
  }

  @override
  void dispose() {
    _projectNameCtl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final nextName = _projectNameCtl.text.trim();
    if (nextName.isEmpty) {
      showError(context, 'Project name cannot be empty');
      return;
    }
    setState(() => _saving = true);
    final api = ref.read(socialApiProvider);
    final nameChanged = nextName != widget.project.name;
    if (nameChanged) {
      final renameOutcome = await guarded(
        context,
        () => api.updateProject(widget.project.id, {'name': nextName}),
      );
      if (!mounted) return;
      if (renameOutcome == null) {
        setState(() => _saving = false);
        return;
      }
      if (!renameOutcome.queued) {
        ref.invalidate(projectDetailProvider(widget.project.id));
        ref.invalidate(projectListProvider);
        ref.invalidate(allProjectsProvider);
      }
    }
    final outcome = await guarded(context, () => api.saveBrandVoice(widget.project.id, _voice));
    if (!mounted) return;
    setState(() => _saving = false);
    if (outcome == null) return;
    setState(() => _dirty = false);
    showMutation(context, outcome, 'Brand identity saved');
    if (!outcome.queued) ref.invalidate(brandVoiceProvider(widget.project.id));
  }

  Future<void> _uploadLogo() async {
    final picker = ImagePicker();
    final file = await picker.pickImage(source: ImageSource.gallery);
    if (file == null || !mounted) return;

    setState(() => _saving = true);
    final url = await guarded(
      context,
      () => ref.read(socialApiProvider).uploadBrandLogo(widget.project.id, file.path),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (url != null) {
      setState(() {
        _voice = _voice.copyWith(logoUrl: url);
        _dirty = true;
      });
      showSuccess(context, 'Profile picture uploaded and saved');
      ref.invalidate(brandVoiceProvider(widget.project.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 110), children: [
      if (_voice.isUnsaved)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: StatusChip(
            label: 'Not saved yet: using defaults',
            color: AppTheme.warning,
            icon: Icons.info_rounded,
          ),
        ),
      if (!_voice.isUnsaved)
        AuditMicroLine(
          padding: const EdgeInsets.only(bottom: 6),
          fontSize: 10,
          text: buildAuditSummary(
            createdAt: _voice.createdAt,
            updatedAt: _voice.updatedAt,
            createdVerb: 'Created',
            updatedVerb: 'Edited',
          ),
        ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.borderSubtle),
        ),
        child: TextField(
          key: const Key('brand.projectNameField'),
          controller: _projectNameCtl,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
          onChanged: (_) {
            if (!_dirty) setState(() => _dirty = true);
          },
          decoration: fieldDecoration('Project Name', hint: 'e.g. Acme Studio').copyWith(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),
      ),
      BrandVoiceForm(
        initial: _voice,
        showOptionalIdentityFields: true,
        onUploadLogo: _uploadLogo,
        onChanged: (v) => setState(() {
          _voice = v;
          _dirty = true;
        }),
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: 42,
        child: ElevatedButton(
          onPressed: _saving || !_dirty ? null : _save,
          child: _saving
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Save brand identity', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
        ),
      ),
    ]);
  }
}
