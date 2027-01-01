import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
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
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          controller: c,
          minLines: 1,
          maxLines: maxLines,
          maxLength: maxLength,
          style: const TextStyle(fontSize: 13),
          decoration: fieldDecoration(label, hint: hint).copyWith(
            isDense: true,
            counterText: '',
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final isCreator = _type == 'creator';
    final isAgency = _type == 'agency';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Brand consciousness',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${b.percent}%',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.primary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(value: b.percent / 100, minHeight: 3),
          ),
          AuditMicroLine(
            padding: const EdgeInsets.only(top: 5),
            fontSize: 10,
            text: buildAuditSummary(
              createdAt: b.createdAt,
              updatedAt: b.updatedAt,
              createdVerb: 'Created',
              updatedVerb: 'Edited',
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final e in BrandConsciousness.brandTypes.entries)
                ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  label: Text(e.value, style: const TextStyle(fontSize: 11.5)),
                  selected: _type == e.key,
                  onSelected: (on) => setState(() {
                    _type = on ? e.key : null;
                    _dirty = true;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 10),
          _field(
            _name,
            isCreator
                ? 'Creator / Brand name'
                : isAgency
                    ? 'Agency / Brand name'
                    : 'Brand name',
            maxLength: 120,
          ),
          _field(
            _website,
            isCreator ? 'Portfolio / Website URL' : 'Website URL',
            hint: 'https://example.com',
          ),
          _field(_tagline, 'Tagline', maxLength: 160),
          _field(
            _description,
            isCreator
                ? 'What you create & share'
                : isAgency
                    ? 'What your agency delivers'
                    : 'What the brand does',
            maxLines: 3,
            maxLength: 2000,
          ),
          _field(
            _ideology,
            isCreator ? 'Beliefs & values' : 'Beliefs and values',
            maxLines: 3,
            maxLength: 2000,
          ),
          _field(
            _guidelines,
            'Additional guidelines for AI',
            maxLines: 3,
            maxLength: 4000,
          ),
          const SizedBox(height: 2),
          SizedBox(
            height: 40,
            child: ElevatedButton(
              onPressed: _saving || !_dirty ? null : _save,
              child: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Save brand consciousness', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }
}
