import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/content_languages.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/brand_voice.dart';
import '../../data/repositories/brand_catalog_repository.dart';
import 'brand_input_widgets.dart';

/// Enforces mandatory Style DNA fields and 100–1000 character bounds during project creation.
String? validateMandatoryBrandVoice(BrandVoice v) {
  if ((v.industry ?? '').trim().isEmpty) {
    return 'Select at least one industry.';
  }
  final pitchLen = (v.mission ?? '').trim().length;
  if (pitchLen < 100 || pitchLen > 1000) {
    return 'What You Do & Who You Help must be 100 to 1000 characters (currently $pitchLen).';
  }
  if ((v.primaryGoal ?? '').trim().isEmpty) {
    return 'Select or enter a Primary Social Goal.';
  }
  if (v.tone.trim().isEmpty) {
    return 'Select or enter at least one Tone of Voice.';
  }
  final audienceLen = v.targetAudience.trim().length;
  if (audienceLen < 100 || audienceLen > 1000) {
    return 'Target Audience must be 100 to 1000 characters (currently $audienceLen).';
  }
  if (v.contentPillars.isEmpty) {
    return 'Add at least one Content Pillar.';
  }
  final restrictedText = v.restrictedGuidelines.trim();
  if (restrictedText.length < 10 || restrictedText.length > 100) {
    return 'Words / Vibes to Avoid must be 10 to 100 characters (currently ${restrictedText.length}).';
  }
  return null;
}

/// Strategic brand identity form for Social Studio.
class BrandVoiceForm extends StatefulWidget {
  const BrandVoiceForm({
    super.key,
    required this.initial,
    required this.onChanged,
    this.onUploadLogo,
    this.onLogoPicked,
    this.showBrandTypeSelector = true,
    this.showOptionalIdentityFields = false,
  });

  final BrandVoice initial;
  final ValueChanged<BrandVoice> onChanged;
  final VoidCallback? onUploadLogo;
  final ValueChanged<String?>? onLogoPicked;
  final bool showBrandTypeSelector;
  final bool showOptionalIdentityFields;

  @override
  State<BrandVoiceForm> createState() => _BrandVoiceFormState();
}

class _BrandVoiceFormState extends State<BrandVoiceForm> {
  late List<String> _industries = splitList(widget.initial.industry ?? '');
  late final _websiteCtl = TextEditingController(
    text: (widget.initial.metadata['website'] ?? '').toString(),
  );
  late final _taglineCtl = TextEditingController(
    text: (widget.initial.metadata['tagline'] ?? '').toString(),
  );
  late final _mission = TextEditingController(text: widget.initial.mission ?? '');
  late List<String> _goalTags = splitList(widget.initial.primaryGoal ?? '');
  late List<String> _toneTags = splitList(widget.initial.tone);
  late final _audience = TextEditingController(text: widget.initial.targetAudience);
  late List<String> _pillarTags = List<String>.from(widget.initial.contentPillars);
  late final _restrictedCtl = TextEditingController(text: widget.initial.restrictedGuidelines);
  BrandCatalogData _catalog = BrandCatalogRepository.fallbackData;

  late ProjectContentLanguages _contentLanguages = widget.initial.contentLanguages;
  String? _localLogoPath;

  @override
  void initState() {
    super.initState();
    BrandCatalogRepository.load().then((loaded) {
      if (mounted) setState(() => _catalog = loaded);
    });
  }

  @override
  void dispose() {
    _websiteCtl.dispose();
    _taglineCtl.dispose();
    _mission.dispose();
    _audience.dispose();
    _restrictedCtl.dispose();
    super.dispose();
  }

  void _emit() {
    final restrictedText = _restrictedCtl.text.trim();
    final website = _websiteCtl.text.trim();
    final tagline = _taglineCtl.text.trim();
    final nextMeta = Map<String, dynamic>.from(widget.initial.metadata);
    if (website.isEmpty) {
      nextMeta.remove('website');
    } else {
      nextMeta['website'] = website;
    }
    if (tagline.isEmpty) {
      nextMeta.remove('tagline');
    } else {
      nextMeta['tagline'] = tagline;
    }
    if (restrictedText.isNotEmpty) {
      nextMeta['restrictedGuidelines'] = restrictedText;
    }
    widget.onChanged(widget.initial.copyWith(
      industry: _industries.isEmpty ? null : _industries.join(', '),
      mission: _mission.text.trim().isEmpty ? null : _mission.text.trim(),
      primaryGoal: _goalTags.isEmpty ? null : _goalTags.join(', '),
      tone: _toneTags.join(', '),
      targetAudience: _audience.text.trim(),
      contentPillars: _pillarTags,
      forbiddenWords: restrictedText.isEmpty
          ? const []
          : (restrictedText.contains(',') || restrictedText.contains('\n')
              ? restrictedText.split(RegExp(r'[,\n]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
              : [restrictedText]),
      contentLanguages: _contentLanguages,
      metadata: nextMeta,
    ));
  }

  Future<void> _pickImage() async {
    if (widget.onUploadLogo != null) {
      widget.onUploadLogo!();
      return;
    }
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (file == null || !mounted) return;
      setState(() => _localLogoPath = file.path);
      widget.onLogoPicked?.call(file.path);
      _emit();
    } catch (e) {
      if (mounted) showError(context, 'Could not select image: $e');
    }
  }

  void _clearImage() {
    setState(() => _localLogoPath = null);
    widget.onLogoPicked?.call(null);
    widget.onChanged(widget.initial.copyWith(logoUrl: null));
  }

  Widget _longFormField({
    required Key key,
    required TextEditingController controller,
    required String label,
    required String hint,
  }) {
    final len = controller.text.trim().length;
    final metMin = len >= 100;
    final counterColor = len == 0
        ? AppTheme.textMuted
        : (metMin ? AppTheme.success : AppTheme.warning);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: key,
          controller: controller,
          minLines: 2,
          maxLines: 4,
          maxLength: 1000,
          style: const TextStyle(fontSize: 13),
          onChanged: (_) {
            setState(() {});
            _emit();
          },
          decoration: fieldDecoration(label, hint: hint).copyWith(
            isDense: true,
            counterText: '',
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),
        const SizedBox(height: 3),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                metMin ? 'Min 100 chars met' : 'Min 100 chars',
                style: TextStyle(fontSize: 10.5, color: counterColor),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$len / 1000',
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: counterColor),
            ),
          ],
        ),
      ],
    );
  }

  Widget _compactCard({required List<Widget> children}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final hasRemoteLogo = widget.initial.logoUrl != null && widget.initial.logoUrl!.isNotEmpty;
    final hasLocalLogo = _localLogoPath != null && _localLogoPath!.isNotEmpty;
    final hasImage = hasRemoteLogo || hasLocalLogo;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Compact Profile Card (matching Comment Funnel card density)
        _compactCard(
          children: [
            Row(
              children: [
                InkWell(
                  key: const Key('brand.avatarUpload'),
                  onTap: _pickImage,
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.primary.withValues(alpha: 0.4)),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: hasLocalLogo
                            ? (kIsWeb
                                ? Image.network(_localLogoPath!, fit: BoxFit.cover)
                                : Image.file(File(_localLogoPath!), fit: BoxFit.cover))
                            : hasRemoteLogo
                                ? Image.network(widget.initial.logoUrl!, fit: BoxFit.cover)
                                : Icon(
                                    Icons.account_circle_outlined,
                                    color: AppTheme.textSecondary,
                                    size: 24,
                                  ),
                      ),
                      Positioned(
                        right: -3,
                        bottom: -3,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: AppTheme.primary,
                            shape: BoxShape.circle,
                            border: Border.all(color: AppTheme.surface, width: 1.5),
                          ),
                          child: const Icon(
                            Icons.camera_alt_rounded,
                            size: 10,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: _pickImage,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Profile Picture',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                        ),
                        Text(
                          hasImage ? 'Tap to replace' : 'Tap to upload',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ),
                if (hasImage)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: _clearImage,
                    icon: Icon(Icons.close_rounded, size: 16, color: AppTheme.textMuted),
                    tooltip: 'Remove',
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),

        // 2. Compact Content Languages Card
        _compactCard(
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Content Languages',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Scripts · Carousels · Posts',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            for (final entry in [
              ('video', 'Videos & Reels', Icons.videocam_rounded, _contentLanguages.video),
              ('carousel', 'Carousels', Icons.view_carousel_rounded, _contentLanguages.carousel),
              ('textPost', 'Text Posts', Icons.notes_rounded, _contentLanguages.textPost),
            ]) ...[
              if (entry.$1 != 'video') Divider(height: 1, thickness: 1, color: AppTheme.borderSubtle),
              InkWell(
                key: Key('brand.lang.${entry.$1}'),
                borderRadius: BorderRadius.circular(8),
                onTap: () async {
                  final picked = await showContentLanguagePickerSheet(
                    context,
                    title: '${entry.$2} Language',
                    initial: entry.$4,
                  );
                  if (picked == null || !mounted) return;
                  setState(() {
                    _contentLanguages = switch (entry.$1) {
                      'video' => _contentLanguages.copyWith(video: picked),
                      'carousel' => _contentLanguages.copyWith(carousel: picked),
                      _ => _contentLanguages.copyWith(textPost: picked),
                    };
                  });
                  _emit();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
                  child: Row(
                    children: [
                      Icon(entry.$3, size: 16, color: AppTheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          entry.$2,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      Flexible(
                        child: Text(
                          entry.$4.displayLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.primary),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(Icons.chevron_right_rounded, size: 16, color: AppTheme.textMuted),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),

        // 3. Compact Strategy & Voice Card
        _compactCard(
          children: [
            const Text('Strategy & Voice', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            MultiSelectIndustryDropdown(
              options: _catalog.industries,
              selected: _industries,
              onChanged: (next) {
                setState(() => _industries = next);
                _emit();
              },
            ),
            const SizedBox(height: 8),
            if (widget.showOptionalIdentityFields) ...[
              TextField(
                key: const Key('brand.websiteField'),
                controller: _websiteCtl,
                keyboardType: TextInputType.url,
                style: const TextStyle(fontSize: 13),
                onChanged: (_) => _emit(),
                decoration: fieldDecoration('Website URL', hint: 'https://yourbrand.com').copyWith(
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('brand.taglineField'),
                controller: _taglineCtl,
                style: const TextStyle(fontSize: 13),
                onChanged: (_) => _emit(),
                decoration: fieldDecoration('Tagline', hint: 'One-line hook or promise').copyWith(
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
              ),
              const SizedBox(height: 8),
            ],
            _longFormField(
              key: const Key('brand.positioningField'),
              controller: _mission,
              label: 'What you do & who you help (100–1000 chars) *',
              hint: 'e.g. We help founders turn expertise into short-form authority videos.',
            ),
            const SizedBox(height: 8),
            SearchableMultiSelectField(
              fieldKey: const Key('brand.goalField'),
              label: 'Primary social goal *',
              sheetTitle: 'Select Primary Goal',
              hint: 'Tap to search & select goal',
              customHint: 'Search or add primary goal...',
              sheetIcon: Icons.flag_outlined,
              options: _catalog.goals,
              selected: _goalTags,
              onChanged: (next) {
                setState(() => _goalTags = next);
                _emit();
              },
            ),
            const SizedBox(height: 8),
            SearchableMultiSelectField(
              fieldKey: const Key('brand.toneField'),
              label: 'Tone of voice *',
              sheetTitle: 'Select Tone of Voice',
              hint: 'Tap to search & select tones',
              customHint: 'Search or add tone...',
              sheetIcon: Icons.record_voice_over_outlined,
              options: _catalog.tones,
              selected: _toneTags,
              onChanged: (next) {
                setState(() => _toneTags = next);
                _emit();
              },
            ),
            const SizedBox(height: 8),
            _longFormField(
              key: const Key('brand.audienceField'),
              controller: _audience,
              label: 'Target audience (100–1000 chars) *',
              hint: 'Ideal viewer or buyer persona: role, pain points, goals, objections.',
            ),
            const SizedBox(height: 8),
            SearchableMultiSelectField(
              fieldKey: const Key('brand.pillarsField'),
              label: 'Content pillars & core topics *',
              sheetTitle: 'Select Content Pillars',
              hint: 'Tap to search & select pillars',
              customHint: 'Search or add content pillar...',
              sheetIcon: Icons.view_column_outlined,
              options: _catalog.pillarsForIndustries(_industries),
              selected: _pillarTags,
              onChanged: (next) {
                setState(() => _pillarTags = next);
                _emit();
              },
            ),
            const SizedBox(height: 8),
            Builder(
              builder: (context) {
                final len = _restrictedCtl.text.trim().length;
                final met = len >= 10 && len <= 100;
                final color = len == 0
                    ? AppTheme.textMuted
                    : (met ? AppTheme.success : AppTheme.warning);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: const Key('brand.restrictedField'),
                      controller: _restrictedCtl,
                      minLines: 1,
                      maxLines: 2,
                      maxLength: 100,
                      style: const TextStyle(fontSize: 13),
                      onChanged: (_) {
                        setState(() {});
                        _emit();
                      },
                      decoration: fieldDecoration(
                        'Words / vibes to avoid (10–100 chars) *',
                        hint: 'e.g. No clickbait, fake urgency, or politics.',
                      ).copyWith(
                        isDense: true,
                        counterText: '',
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            met ? '10–100 chars met' : 'Min 10 chars',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10.5, color: color),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '$len / 100',
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}
