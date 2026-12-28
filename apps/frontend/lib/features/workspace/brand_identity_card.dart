import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/util/audit_timestamps.dart';
import '../../core/widgets/common.dart';
import '../../data/models/autopilot.dart';

final brandConsciousnessProvider = FutureProvider.autoDispose.family<BrandConsciousness, String>(
  (ref, projectId) => ref.watch(socialApiProvider).getBrandConsciousness(projectId),
);

/// Optional Brand Consciousness context (`/brand-consciousness`): type, name, website, tagline, purpose, beliefs & AI guidelines.
class BrandIdentityCard extends ConsumerWidget {
  const BrandIdentityCard({super.key, required this.projectId});
  final String projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncBody<BrandConsciousness>(
        value: ref.watch(brandConsciousnessProvider(projectId)),
        onRetry: () => ref.invalidate(brandConsciousnessProvider(projectId)),
        builder: (b) => _IdentityEditor(key: ValueKey(b), projectId: projectId, initial: b),
      );
}

class _IdentityEditor extends ConsumerStatefulWidget {
  const _IdentityEditor({super.key, required this.projectId, required this.initial});
  final String projectId;
  final BrandConsciousness initial;

  @override
  ConsumerState<_IdentityEditor> createState() => _IdentityEditorState();
}

class _IdentityEditorState extends ConsumerState<_IdentityEditor> {
  late final BrandConsciousness b = widget.initial;
  late String? _type = b.brandType;
  late final _name = TextEditingController(text: b.brandName);
  late final _website = TextEditingController(text: b.website);
  late final _tagline = TextEditingController(text: b.tagline);
  late final _description = TextEditingController(text: b.description);
  late final _ideology = TextEditingController(text: b.ideology);
  late final _guidelines = TextEditingController(text: b.customGuidelines);
  bool _dirty = false;
  bool _saving = false;

  List<TextEditingController> get _all => [
        _name,
        _website,
        _tagline,
        _description,
        _ideology,
        _guidelines,
      ];

  @override
  void initState() {
    super.initState();
    for (final c in _all) {
      c.addListener(_markDirty);
    }
  }

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  String? _nn(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save() async {
    final next = BrandConsciousness(
      brandName: _nn(_name),
      brandType: _type,
      website: _nn(_website),
      tagline: _nn(_tagline),
      description: _nn(_description),
      ideology: _nn(_ideology),
      customGuidelines: _nn(_guidelines),
    );
    setState(() => _saving = true);
    final saved = await guarded(
      context,
      () => ref.read(socialApiProvider).putBrandConsciousness(widget.projectId, next.toIdentityJson()),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved == null) return;
    showSuccess(context, 'Brand consciousness saved');
    ref.invalidate(brandConsciousnessProvider(widget.projectId));
  }

  Widget _field(TextEditingController c, String label, {String? hint, int maxLines = 1, int? maxLength}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          minLines: 1,
          maxLines: maxLines,
          maxLength: maxLength,
          decoration: fieldDecoration(label, hint: hint),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final isCreator = _type == 'creator';
    final isAgency = _type == 'agency';

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Brand consciousness (Optional)',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text('${b.percent}%', style: Theme.of(context).textTheme.labelLarge),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: b.percent / 100, minHeight: 4),
          AuditMicroLine(
            padding: const EdgeInsets.only(top: 6),
            fontSize: 10,
            text: buildAuditSummary(
              createdAt: b.createdAt,
              updatedAt: b.updatedAt,
              createdVerb: 'Created',
              updatedVerb: 'Edited',
            ),
          ),
          const SizedBox(height: 16),
          const Text('Brand type'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final e in BrandConsciousness.brandTypes.entries)
                ChoiceChip(
                  label: Text(e.value),
                  selected: _type == e.key,
                  onSelected: (on) => setState(() {
                    _type = on ? e.key : null;
                    _dirty = true;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 14),
          _field(
            _name,
            isCreator
                ? 'Creator / Brand name (optional)'
                : isAgency
                    ? 'Agency / Brand name (optional)'
                    : 'Brand name (optional)',
            maxLength: 120,
          ),
          _field(
            _website,
            isCreator ? 'Portfolio / Website URL (optional)' : 'Website (optional)',
            hint: 'https://example.com',
          ),
          _field(_tagline, 'Tagline (optional)', maxLength: 160),
          _field(
            _description,
            isCreator
                ? 'What you create & share (optional)'
                : isAgency
                    ? 'What your agency delivers (optional)'
                    : 'What the brand does (optional)',
            maxLines: 5,
            maxLength: 2000,
          ),
          _field(
            _ideology,
            isCreator ? 'Creator beliefs & values (optional)' : 'Beliefs and values (optional)',
            maxLines: 5,
            maxLength: 2000,
          ),
          _field(
            _guidelines,
            'Other guidelines for AI (optional)',
            maxLines: 5,
            maxLength: 4000,
          ),
          ElevatedButton(
            onPressed: _saving || !_dirty ? null : _save,
            child: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Save brand consciousness'),
          ),
        ],
      ),
    );
  }
}
