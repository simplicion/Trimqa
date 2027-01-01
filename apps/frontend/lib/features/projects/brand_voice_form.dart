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

/// Curated designer color palette for one-tap visual brand styling.
class BrandColorOption {
  const BrandColorOption({
    required this.name,
    required this.hex,
    required this.color,
  });

  final String name;
  final String hex;
  final Color color;
}

const brandPalette = [
  BrandColorOption(name: 'Deep Indigo', hex: '#4F46E5', color: Color(0xFF4F46E5)),
  BrandColorOption(name: 'Electric Blue', hex: '#2563EB', color: Color(0xFF2563EB)),
  BrandColorOption(name: 'Cyber Cyan', hex: '#06B6D4', color: Color(0xFF06B6D4)),
  BrandColorOption(name: 'Royal Violet', hex: '#7C3AED', color: Color(0xFF7C3AED)),
  BrandColorOption(name: 'Vivid Purple', hex: '#9333EA', color: Color(0xFF9333EA)),
  BrandColorOption(name: 'Neon Fuchsia', hex: '#D946EF', color: Color(0xFFD946EF)),
  BrandColorOption(name: 'Crimson Rose', hex: '#E11D48', color: Color(0xFFE11D48)),
  BrandColorOption(name: 'Bold Red', hex: '#DC2626', color: Color(0xFFDC2626)),
  BrandColorOption(name: 'Sunset Coral', hex: '#F97316', color: Color(0xFFF97316)),
  BrandColorOption(name: 'Warm Amber', hex: '#D97706', color: Color(0xFFD97706)),
  BrandColorOption(name: 'Golden Sun', hex: '#EAB308', color: Color(0xFFEAB308)),
  BrandColorOption(name: 'Emerald Growth', hex: '#059669', color: Color(0xFF059669)),
  BrandColorOption(name: 'Mint Jade', hex: '#10B981', color: Color(0xFF10B981)),
  BrandColorOption(name: 'Teal Modern', hex: '#0D9488', color: Color(0xFF0D9488)),
  BrandColorOption(name: 'Navy Midnight', hex: '#1E3A8A', color: Color(0xFF1E3A8A)),
  BrandColorOption(name: 'Obsidian Slate', hex: '#0F172A', color: Color(0xFF0F172A)),
  BrandColorOption(name: 'Charcoal Grey', hex: '#334155', color: Color(0xFF334155)),
  BrandColorOption(name: 'Silver Mist', hex: '#64748B', color: Color(0xFF64748B)),
  BrandColorOption(name: 'Terracotta', hex: '#C2410C', color: Color(0xFFC2410C)),
  BrandColorOption(name: 'Lime Energy', hex: '#65A30D', color: Color(0xFF65A30D)),
];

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

/// Opens the reusable HSV + palette color picker bottom sheet for Primary / Secondary brand colors.
Future<void> showBrandColorPickerSheet(
  BuildContext context, {
  required String title,
  String? currentColorHex,
  required VoidCallback onClear,
  required ValueChanged<String> onSelectHex,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    backgroundColor: AppTheme.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _BrandColorPickerSheet(
      title: title,
      currentColorHex: currentColorHex,
      onClear: onClear,
      onSelectHex: onSelectHex,
    ),
  );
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

  late String? _primaryColorHex = widget.initial.primaryColor;
  late String? _secondaryColorHex = widget.initial.effectiveSecondaryColor;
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
      primaryColor: _primaryColorHex,
      secondaryColor: _secondaryColorHex,
      accentColor: _secondaryColorHex,
      contentLanguages: _contentLanguages,
      metadata: nextMeta,
    ));
  }

  Color? _parseColor(String? hex) {
    if (hex == null) return null;
    final clean = hex.replaceAll('#', '').trim();
    if (clean.length == 6) {
      final val = int.tryParse('FF$clean', radix: 16);
      if (val != null) return Color(val);
    }
    return null;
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

  void _openColorPicker({required bool isPrimary}) {
    final currentColorHex = isPrimary ? _primaryColorHex : _secondaryColorHex;
    showBrandColorPickerSheet(
      context,
      title: isPrimary ? 'Select Primary Color' : 'Select Secondary Color',
      currentColorHex: currentColorHex,
      onClear: () {
        setState(() {
          if (isPrimary) {
            _primaryColorHex = null;
          } else {
            _secondaryColorHex = null;
          }
        });
        _emit();
      },
      onSelectHex: (hex) {
        setState(() {
          if (isPrimary) {
            _primaryColorHex = hex;
          } else {
            _secondaryColorHex = hex;
          }
        });
        _emit();
      },
    );
  }

  Widget _buildColorSelectorCard({
    required String title,
    required String? hex,
    required bool isPrimary,
  }) {
    final parsed = _parseColor(hex);
    final hasColor = parsed != null;

    return Expanded(
      child: InkWell(
        onTap: () => _openColorPicker(isPrimary: isPrimary),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.surfaceElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: hasColor ? parsed.withValues(alpha: 0.45) : AppTheme.borderSubtle,
              width: hasColor ? 1.2 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: parsed ??
                      (isPrimary
                          ? AppTheme.primary.withValues(alpha: 0.18)
                          : AppTheme.accent.withValues(alpha: 0.18)),
                  shape: BoxShape.circle,
                ),
                child: !hasColor
                    ? Icon(Icons.palette_outlined, size: 12, color: AppTheme.textSecondary)
                    : null,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    Text(
                      hasColor ? hex! : 'Tap to pick',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: hasColor ? AppTheme.textPrimary : AppTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.keyboard_arrow_down_rounded, color: AppTheme.textMuted, size: 16),
            ],
          ),
        ),
      ),
    );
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
        // 1. Compact Profile + Brand Colors Card (matching Comment Funnel card density)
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
                          hasImage ? 'Tap to replace · Brand colors below' : 'Tap to upload · Pick brand colors below',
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
            const SizedBox(height: 10),
            Row(
              children: [
                _buildColorSelectorCard(
                  title: 'Primary Color',
                  hex: _primaryColorHex,
                  isPrimary: true,
                ),
                const SizedBox(width: 8),
                _buildColorSelectorCard(
                  title: 'Secondary Color',
                  hex: _secondaryColorHex,
                  isPrimary: false,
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

class _SvColorPanel extends StatelessWidget {
  const _SvColorPanel({required this.hsv, required this.onChanged});

  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  void _update(Offset localPos, Size size) {
    final s = (localPos.dx / size.width).clamp(0.0, 1.0);
    final v = 1.0 - (localPos.dy / size.height).clamp(0.0, 1.0);
    onChanged(hsv.withSaturation(s).withValue(v));
  }

  @override
  Widget build(BuildContext context) {
    final pureHue = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor();
    return LayoutBuilder(
      builder: (context, constraints) {
        const height = 110.0;
        final width = constraints.maxWidth;
        final size = Size(width, height);
        return GestureDetector(
          onPanDown: (d) => _update(d.localPosition, size),
          onPanUpdate: (d) => _update(d.localPosition, size),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              height: height,
              width: width,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(color: pureHue),
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.white, Colors.transparent],
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                      ),
                    ),
                  ),
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.transparent, Colors.black],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      ),
                    ),
                  ),
                  Positioned(
                    left: (hsv.saturation * width - 8).clamp(0.0, width - 16),
                    top: ((1.0 - hsv.value) * height - 8).clamp(0.0, height - 16),
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 3)],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BrandColorPickerSheet extends StatefulWidget {
  const _BrandColorPickerSheet({
    required this.title,
    required this.currentColorHex,
    required this.onClear,
    required this.onSelectHex,
  });

  final String title;
  final String? currentColorHex;
  final VoidCallback onClear;
  final ValueChanged<String> onSelectHex;

  @override
  State<_BrandColorPickerSheet> createState() => _BrandColorPickerSheetState();
}

class _BrandColorPickerSheetState extends State<_BrandColorPickerSheet> {
  late HSVColor _hsv;
  late final TextEditingController _hexCtl;

  static Color? _parseHex(String? hex) {
    if (hex == null) return null;
    final clean = hex.replaceAll('#', '').trim();
    if (clean.length == 6) {
      final val = int.tryParse('FF$clean', radix: 16);
      if (val != null) return Color(val);
    }
    return null;
  }

  static String _toHex(Color c) {
    final r = (c.r * 255).round().toRadixString(16).padLeft(2, '0').toUpperCase();
    final g = (c.g * 255).round().toRadixString(16).padLeft(2, '0').toUpperCase();
    final b = (c.b * 255).round().toRadixString(16).padLeft(2, '0').toUpperCase();
    return '#$r$g$b';
  }

  @override
  void initState() {
    super.initState();
    final initial = _parseHex(widget.currentColorHex) ?? const Color(0xFF4F46E5);
    _hsv = HSVColor.fromColor(initial);
    _hexCtl = TextEditingController(text: widget.currentColorHex ?? _toHex(initial));
  }

  @override
  void dispose() {
    _hexCtl.dispose();
    super.dispose();
  }

  void _apply(String hex) {
    Navigator.pop(context);
    widget.onSelectHex(hex);
  }

  @override
  Widget build(BuildContext context) {
    final previewColor = _hsv.toColor();
    final previewHex = _toHex(previewColor);

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          24 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppTheme.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                if (widget.currentColorHex != null)
                  TextButton(
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onClear();
                    },
                    child: Text('Clear', style: TextStyle(color: AppTheme.error)),
                  ),
              ],
            ),
            const SizedBox(height: 12),

            // Interactive Custom Color Picker (2D Saturation/Value + Hue + Hex input)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: previewColor,
                          shape: BoxShape.circle,
                          border: Border.all(color: AppTheme.border),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _hexCtl,
                          decoration: fieldDecoration('Custom Hex', hint: '#4F46E5')
                              .copyWith(isDense: true),
                          onChanged: (val) {
                            final parsed = _parseHex(val);
                            if (parsed != null) {
                              setState(() => _hsv = HSVColor.fromColor(parsed));
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () {
                          final typed = _parseHex(_hexCtl.text);
                          final clean = _hexCtl.text.replaceAll('#', '').trim().toUpperCase();
                          _apply(typed != null && clean.length == 6 ? '#$clean' : previewHex);
                        },
                        child: const Text('Apply'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _SvColorPanel(
                    hsv: _hsv,
                    onChanged: (next) {
                      setState(() {
                        _hsv = next;
                        _hexCtl.text = _toHex(next.toColor());
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text('Hue', style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                      Expanded(
                        child: Slider(
                          value: _hsv.hue,
                          min: 0,
                          max: 360,
                          activeColor: HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor(),
                          onChanged: (h) {
                            setState(() {
                              _hsv = _hsv.withHue(h);
                              _hexCtl.text = _toHex(_hsv.toColor());
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Quick Palette',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: GridView.builder(
                shrinkWrap: true,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 4,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 1.05,
                ),
                itemCount: brandPalette.length,
                itemBuilder: (_, i) {
                  final item = brandPalette[i];
                  final isSelected =
                      widget.currentColorHex?.toUpperCase() == item.hex.toUpperCase();
                  return InkWell(
                    onTap: () => _apply(item.hex),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSelected ? AppTheme.primary : AppTheme.border,
                          width: isSelected ? 2 : 1,
                        ),
                      ),
                      padding: const EdgeInsets.all(6),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: item.color,
                              shape: BoxShape.circle,
                            ),
                            child: isSelected
                                ? const Icon(Icons.check_rounded, color: Colors.white, size: 16)
                                : null,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            item.name,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                              color: isSelected ? AppTheme.textPrimary : AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
