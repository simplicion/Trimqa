import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/vault_item.dart';
import '../library/library_asset_picker_sheet.dart';
import '../projects/project_provider.dart';
import '../video_agent/models/video_agent_models.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/cli_agents_sheet.dart';
import 'carousel_jobs_provider.dart';
import 'carousel_v2_models.dart';

/// Opens the dedicated bottom sheet for building a custom generative carousel template
/// strictly from Library reference images (up to 5) and/or a style prompt.
/// Returns the created `CarouselRenderSessionV2` so callers can watch background completion
/// or inspect immediately.
Future<CarouselRenderSessionV2?> showCustomCarouselTemplateSheet(
  BuildContext context, {
  String? initialName,
  String? initialPrompt,
  List<String> initialReferenceUrls = const [],
}) {
  return showModalBottomSheet<CarouselRenderSessionV2>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.88,
      child: CustomCarouselTemplateSheet(
        initialName: initialName,
        initialPrompt: initialPrompt,
        initialReferenceUrls: initialReferenceUrls,
      ),
    ),
  );
}

class CustomCarouselTemplateSheet extends ConsumerStatefulWidget {
  const CustomCarouselTemplateSheet({
    super.key,
    this.initialName,
    this.initialPrompt,
    this.initialReferenceUrls = const [],
  });

  final String? initialName;
  final String? initialPrompt;
  final List<String> initialReferenceUrls;

  @override
  ConsumerState<CustomCarouselTemplateSheet> createState() => _CustomCarouselTemplateSheetState();
}

class _CustomCarouselTemplateSheetState extends ConsumerState<CustomCarouselTemplateSheet> {
  static const int _maxRefs = 5;

  late final TextEditingController _nameCtl;
  late final TextEditingController _promptCtl;
  String _customFormat = '4:5';
  VideoAgentProvider? _selectedProvider;
  final List<_CustomTemplateRef> _references = [];
  bool _submitting = false;
  String? _activeSessionId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtl = TextEditingController(text: widget.initialName ?? '');
    _promptCtl = TextEditingController(text: widget.initialPrompt ?? '');
    for (int i = 0; i < widget.initialReferenceUrls.length && i < _maxRefs; i++) {
      _references.add(
        _CustomTemplateRef(
          label: 'Ref ${i + 1}',
          remoteUrl: widget.initialReferenceUrls[i],
        ),
      );
    }
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _promptCtl.dispose();
    super.dispose();
  }

  Future<void> _pickLibraryReferences() async {
    if (_references.length >= _maxRefs) return;
    final remaining = _maxRefs - _references.length;
    final items = await LibraryAssetPickerSheet.show(
      context,
      allowedTypes: const {VaultItemType.image},
      multiSelect: true,
      maxSelection: remaining,
      title: 'Select Reference Photos (up to $_maxRefs)',
    );
    if (items == null || items.isEmpty || !mounted) return;
    setState(() {
      _error = null;
      for (final item in items.take(remaining)) {
        final remote = item.r2Url?.isNotEmpty == true ? item.r2Url! : null;
        if (remote == null) {
          _error = 'Wait for "${item.name}" to finish uploading to Cloud Library before attaching.';
          continue;
        }
        if (_references.any((r) => r.remoteUrl == remote)) continue;
        _references.add(
          _CustomTemplateRef(
            label: item.name,
            remoteUrl: remote,
            assetId: item.id,
          ),
        );
      }
    });
  }

  Future<void> _submit() async {
    final name = _nameCtl.text.trim();
    final prompt = _promptCtl.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Enter a template name (at least 2 characters).');
      return;
    }
    if (prompt.length < 3 && _references.isEmpty) {
      setState(() => _error = 'Describe the style or attach 1–$_maxRefs reference photos from Library.');
      return;
    }
    final projectId = ref.read(activeProjectProvider).valueOrNull?.id;
    if (projectId == null || projectId.isEmpty) {
      setState(() => _error = 'Select a project first.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final session = await CarouselV2Api.startCustomTemplateBuild(
        ref,
        projectId: projectId,
        name: name,
        prompt: prompt.isNotEmpty
            ? prompt
            : 'Match the layout, typography, colors, and cutout composition of attached reference screenshots.',
        referenceUrls: [for (final r in _references.take(_maxRefs)) r.remoteUrl],
        referenceAssetIds: [
          for (final r in _references.take(_maxRefs))
            if (r.assetId != null && r.assetId!.isNotEmpty) r.assetId!,
        ],
        aspectRatio: _customFormat,
        provider: _selectedProvider?.apiValue,
      );
      if (!mounted) return;
      ref.read(carouselJobsProvider.notifier).trackSession(
            projectId: projectId,
            title: name,
            session: session,
          );
      setState(() {
        _activeSessionId = session.id;
        _submitting = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = 'Could not start template builder: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tracked = _activeSessionId != null ? ref.watch(carouselJobsProvider)[_activeSessionId!] : null;
    final session = tracked?.session;
    final accountsSnap = ref.watch(videoAgentAccountsProvider).valueOrNull;
    final projectId = ref.watch(activeProjectProvider).valueOrNull?.id;
    final hasConn = accountsSnap?.hasConnectedAgent ?? false;
    final activeProv =
        _selectedProvider ?? accountsSnap?.bestAvailableProvider ?? VideoAgentProvider.antigravity;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        Center(
          child: Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(color: AppTheme.borderSubtle, borderRadius: BorderRadius.circular(2)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 16, 8),
          child: Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: AppTheme.primary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Create Custom Template',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
                    ),
                    Text(
                      'Reference photos are locked safely in Required Assets while used.',
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(session),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
            children: [
              TextField(
                key: const Key('carouselCustom.nameField'),
                controller: _nameCtl,
                enabled: session == null || session.isFailed,
                decoration: const InputDecoration(
                  labelText: 'Template Name',
                  hintText: 'e.g. Lime Agency Cutout',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('carouselCustom.promptField'),
                controller: _promptCtl,
                enabled: session == null || session.isFailed,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Style Prompt (colors, typography, visual grammar)',
                  hintText:
                      'Describe the look or attach 1–5 reference screenshots from Library. Our swarm expands creative details automatically.',
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('carouselCustom.libraryBtn'),
                onPressed: (_references.length >= _maxRefs || _submitting || (session != null && !session.isFailed))
                    ? null
                    : _pickLibraryReferences,
                icon: const Icon(Icons.folder_copy_outlined, size: 17),
                label: Text('From Library (${_references.length}/$_maxRefs)'),
              ),
              if (_references.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (int i = 0; i < _references.length; i++)
                      Chip(
                        avatar: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Image.network(
                            _references[i].remoteUrl,
                            width: 24,
                            height: 24,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const Icon(Icons.image_outlined, size: 16),
                          ),
                        ),
                        label: Text(
                          _references[i].label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        onDeleted: (session != null && !session.isFailed)
                            ? null
                            : () => setState(() => _references.removeAt(i)),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: '4:5', label: Text('4:5 Portrait')),
                  ButtonSegment(value: '1:1', label: Text('1:1 Square')),
                ],
                selected: {_customFormat},
                onSelectionChanged: (session != null && !session.isFailed)
                    ? null
                    : (s) => setState(() => _customFormat = s.first),
              ),
              const SizedBox(height: 12),
              InkWell(
                key: const Key('carouselCustom.cliSelectorBtn'),
                borderRadius: BorderRadius.circular(12),
                onTap: (session != null && !session.isFailed)
                    ? null
                    : () async {
                        final picked = await CliAgentsManagerSheet.showSelector(
                          context,
                          projectId: projectId,
                          selectedProvider: activeProv,
                        );
                        if (picked != null && mounted) {
                          setState(() => _selectedProvider = picked);
                        }
                      },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Icon(activeProv.icon, size: 17, color: activeProv.accentColor),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'CLI Agent: ${activeProv.shortLabel}${!hasConn ? ' (or Trimqa Engine)' : ''}',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const Icon(Icons.swap_horiz_rounded, size: 17),
                    ],
                  ),
                ),
              ),
              if (session != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: session.isCompleted
                          ? AppTheme.success
                          : session.isFailed
                              ? AppTheme.error
                              : AppTheme.primary.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LinearProgressIndicator(
                        value: session.progressPercent / 100.0,
                        minHeight: 6,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        session.isCompleted
                            ? '6-slide custom template is ready!'
                            : session.isFailed
                                ? (session.errorMessage ?? 'Template build failed.')
                                : '${session.progressMessage} (${session.progressPercent}%)',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: session.isFailed ? AppTheme.error : AppTheme.textPrimary,
                        ),
                      ),
                      if (!session.isFinished) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Runs in background — you can close this sheet and receive a notification when finished.',
                          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
              ],
              const SizedBox(height: 16),
              if (session != null && session.isCompleted)
                FilledButton.icon(
                  key: const Key('carouselCustom.doneBtn'),
                  onPressed: () => Navigator.of(context).pop(session),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Done — View Template'),
                )
              else if (session != null && !session.isFinished)
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(session),
                  child: const Text('Continue in Background'),
                )
              else
                FilledButton.icon(
                  key: const Key('carouselCustom.buildBtn'),
                  onPressed: _submitting ? null : _submit,
                  icon: _submitting
                      ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.auto_fix_high_rounded, size: 17),
                  label: Text(_submitting ? 'Starting Template Swarm...' : 'Build 6-Slide Template'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CustomTemplateRef {
  const _CustomTemplateRef({required this.label, required this.remoteUrl, this.assetId});
  final String label;
  final String remoteUrl;
  final String? assetId;
}
