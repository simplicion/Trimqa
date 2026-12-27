import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';

/// Deterministic vector avatar preview matching the server `visualSpecJson` rig
/// so characters always render crisply offline or while AI PNG portraits load.
class CharacterRigAvatar extends StatelessWidget {
  const CharacterRigAvatar({
    super.key,
    required this.visualSpec,
    this.previewImageUrl,
    this.size = 64,
    this.borderRadius = 14,
  });

  final Map<String, dynamic> visualSpec;
  final String? previewImageUrl;
  final double size;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final imgUrl = previewImageUrl?.trim() ?? '';
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: size,
        height: size,
        child: imgUrl.startsWith('http')
            ? Image.network(
                imgUrl,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => CustomPaint(
                  painter: _CharacterAvatarPainter(visualSpec),
                ),
              )
            : CustomPaint(painter: _CharacterAvatarPainter(visualSpec)),
      ),
    );
  }
}

class _CharacterAvatarPainter extends CustomPainter {
  _CharacterAvatarPainter(this.spec);
  final Map<String, dynamic> spec;

  static Color _hex(Object? raw, Color fallback) {
    final s = raw?.toString().trim() ?? '';
    final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(s);
    if (m == null) return fallback;
    return Color(int.parse('FF${m.group(1)!}', radix: 16));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bg = _hex(spec['bgColor'], const Color(0xFF2B1810));
    final skin = _hex(spec['skinTone'], const Color(0xFFF1C27D));
    final hair = _hex(spec['hairColor'], const Color(0xFF1E1B18));
    final outfit = _hex(spec['outfitColor'], const Color(0xFF1E3A5F));
    final accent = _hex(spec['accentColor'], const Color(0xFFF97316));
    final hasHeadphones = spec['headphones'] == true;
    final glasses = spec['glasses']?.toString() ?? 'none';
    final beard = spec['beard']?.toString() ?? 'none';

    canvas.drawRect(Offset.zero & size, Paint()..color = bg);

    final w = size.width;
    final h = size.height;
    final outline = Paint()
      ..color = const Color(0xFF111111)
      ..style = PaintingStyle.stroke
      ..strokeWidth = (w * 0.032).clamp(1.2, 3.5);

    // Outfit shoulders
    final outfitPath = Path()
      ..moveTo(w * 0.18, h)
      ..quadraticBezierTo(w * 0.24, h * 0.72, w * 0.5, h * 0.72)
      ..quadraticBezierTo(w * 0.76, h * 0.72, w * 0.82, h)
      ..close();
    canvas.drawPath(outfitPath, Paint()..color = outfit);
    canvas.drawPath(outfitPath, outline);

    // Headphones arc behind head
    if (hasHeadphones) {
      final hpPaint = Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = (w * 0.055).clamp(2.0, 5.0);
      canvas.drawArc(
        Rect.fromCenter(center: Offset(w * 0.5, h * 0.44), width: w * 0.58, height: h * 0.54),
        3.14,
        3.14,
        false,
        hpPaint,
      );
    }

    // Face
    final headRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(w * 0.5, h * 0.44), width: w * 0.44, height: h * 0.46),
      Radius.circular(w * 0.18),
    );
    canvas.drawRRect(headRect, Paint()..color = skin);
    canvas.drawRRect(headRect, outline);

    // Hair cap
    if (spec['hairStyle']?.toString() != 'bald') {
      final hairPath = Path()
        ..moveTo(w * 0.28, h * 0.37)
        ..quadraticBezierTo(w * 0.5, h * 0.14, w * 0.72, h * 0.37)
        ..quadraticBezierTo(w * 0.5, h * 0.29, w * 0.28, h * 0.37)
        ..close();
      canvas.drawPath(hairPath, Paint()..color = hair);
    }

    // Beard
    if (beard == 'short_beard' || beard == 'stubble') {
      final beardPaint = Paint()
        ..color = hair.withValues(alpha: beard == 'stubble' ? 0.35 : 0.92);
      final beardPath = Path()
        ..moveTo(w * 0.32, h * 0.52)
        ..quadraticBezierTo(w * 0.5, h * 0.72, w * 0.68, h * 0.52)
        ..quadraticBezierTo(w * 0.5, h * 0.58, w * 0.32, h * 0.52)
        ..close();
      canvas.drawPath(beardPath, beardPaint);
    }

    // Eyes
    final eyeY = h * 0.44;
    final eyeR = (w * 0.036).clamp(1.6, 5.0);
    canvas.drawCircle(Offset(w * 0.41, eyeY), eyeR, Paint()..color = const Color(0xFF0F172A));
    canvas.drawCircle(Offset(w * 0.59, eyeY), eyeR, Paint()..color = const Color(0xFF0F172A));

    // Glasses
    if (glasses == 'round' || glasses == 'square') {
      final gPaint = Paint()
        ..color = const Color(0xFF111111)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (w * 0.024).clamp(1.0, 2.4);
      final r = w * 0.068;
      canvas.drawCircle(Offset(w * 0.41, eyeY), r, gPaint);
      canvas.drawCircle(Offset(w * 0.59, eyeY), r, gPaint);
      canvas.drawLine(Offset(w * 0.41 + r, eyeY), Offset(w * 0.59 - r, eyeY), gPaint);
    }

    // Smile / Mouth
    canvas.drawArc(
      Rect.fromCenter(center: Offset(w * 0.5, h * 0.54), width: w * 0.16, height: h * 0.08),
      0.15,
      2.84,
      false,
      Paint()
        ..color = const Color(0xFF111111)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (w * 0.028).clamp(1.2, 2.8)
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _CharacterAvatarPainter oldDelegate) => oldDelegate.spec != spec;
}

/// Modal bottom sheet to build, preview, name, save, AI-edit, and select speaking characters
/// for AI 2D Studio (available for Script & Voice video modes).
class CharacterStudioSheet extends ConsumerStatefulWidget {
  const CharacterStudioSheet({
    super.key,
    this.selectedCharacterId,
    this.selectionEnabled = true,
  });

  final String? selectedCharacterId;
  final bool selectionEnabled;

  static Future<VideoAgentCharacter?> show(
    BuildContext context, {
    String? selectedCharacterId,
    bool selectionEnabled = true,
  }) {
    return showModalBottomSheet<VideoAgentCharacter>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => CharacterStudioSheet(
        selectedCharacterId: selectedCharacterId,
        selectionEnabled: selectionEnabled,
      ),
    );
  }

  @override
  ConsumerState<CharacterStudioSheet> createState() => _CharacterStudioSheetState();
}

class _CharacterStudioSheetState extends ConsumerState<CharacterStudioSheet> {
  final _descCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  bool _generatingPreview = false;
  bool _saving = false;
  String? _error;

  Map<String, dynamic>? _previewSpec;
  String? _previewImageKey;
  String? _previewImageUrl;
  String? _previewCombinedPrompt;

  static const _archetypes = <(String, String)>[
    ('Tech Creator Chibi', 'Stylized 2D tech creator character with spiky black hair, short beard, navy hoodie, and orange headphones'),
    ('Studio Founder', 'Confident startup founder in sharp blazer, neat parted hair, round glasses, warm smile'),
    ('Friendly Educator', 'Approachable creator in warm orange sweater, subtle glasses, energetic expression'),
  ];

  @override
  void dispose() {
    _descCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _generatePreview() async {
    final desc = _descCtrl.text.trim();
    if (desc.length < 4) {
      setState(() => _error = 'Describe your character first (hair, outfit, accessories).');
      return;
    }
    setState(() {
      _generatingPreview = true;
      _error = null;
    });
    try {
      final projectId = ref.read(activeVideoAgentProjectIdProvider);
      final preview = await ref.read(videoAgentApiProvider).previewCharacter(
            descriptionPrompt: desc,
            projectId: projectId,
          );
      if (!mounted) return;
      setState(() {
        _previewSpec = preview.visualSpecJson;
        _previewImageKey = preview.previewImageKey;
        _previewImageUrl = preview.previewImageUrl;
        _previewCombinedPrompt = preview.descriptionPrompt;
        if (_nameCtrl.text.trim().isEmpty) {
          _nameCtrl.text = preview.suggestedName;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _generatingPreview = false);
    }
  }

  Future<void> _saveNewCharacter() async {
    final name = _nameCtrl.text.trim();
    final desc = (_previewCombinedPrompt ?? _descCtrl.text).trim();
    if (name.length < 2) {
      setState(() => _error = 'Enter a character name (at least 2 chars).');
      return;
    }
    if (desc.length < 4) {
      setState(() => _error = 'Describe your character and preview it first.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final projectId = ref.read(activeVideoAgentProjectIdProvider);
      final created = await ref.read(videoAgentApiProvider).createCharacter(
            name: name,
            descriptionPrompt: desc,
            visualSpecJson: _previewSpec,
            previewImageKey: _previewImageKey,
            previewImageUrl: _previewImageUrl,
            projectId: projectId,
          );
      ref.invalidate(videoAgentCharactersProvider);
      if (!mounted) return;
      if (widget.selectionEnabled) {
        Navigator.of(context).pop(created);
      } else {
        setState(() {
          _descCtrl.clear();
          _nameCtrl.clear();
          _previewSpec = null;
          _previewImageKey = null;
          _previewImageUrl = null;
          _previewCombinedPrompt = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editCharacterWithAi(VideoAgentCharacter character) async {
    final nameCtrl = TextEditingController(text: character.name);
    final editCtrl = TextEditingController();
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    final updated = await showModalBottomSheet<VideoAgentCharacter>(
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
      builder: (ctx) {
        var workingChar = character;
        var busy = false;
        String? localErr;
        return StatefulBuilder(
          builder: (ctx, setModalState) => Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 18,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CharacterRigAvatar(
                        visualSpec: workingChar.visualSpecJson,
                        previewImageUrl: workingChar.previewImageUrl,
                        size: 56,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Edit Character with AI',
                              style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 16),
                            ),
                            Text(
                              workingChar.descriptionPrompt,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: textSecondary, fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    style: TextStyle(color: textPrimary, fontSize: 13.5),
                    decoration: InputDecoration(
                      labelText: 'Character Name',
                      labelStyle: TextStyle(color: textSecondary),
                      filled: true,
                      fillColor: surface,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: editCtrl,
                    maxLines: 3,
                    style: TextStyle(color: textPrimary, fontSize: 13.5),
                    decoration: InputDecoration(
                      labelText: 'Describe Changes for AI (optional)',
                      hintText: 'e.g. Add round glasses, change hoodie to orange, remove beard',
                      hintStyle: TextStyle(color: textSecondary, fontSize: 12),
                      labelStyle: TextStyle(color: textSecondary),
                      filled: true,
                      fillColor: surface,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
                    ),
                  ),
                  if (localErr != null) ...[
                    const SizedBox(height: 8),
                    Text(localErr!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
                  ],
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: busy
                          ? null
                          : () async {
                              setModalState(() {
                                busy = true;
                                localErr = null;
                              });
                              try {
                                final res = await ref.read(videoAgentApiProvider).updateCharacter(
                                      characterId: workingChar.id,
                                      name: nameCtrl.text.trim().isNotEmpty ? nameCtrl.text.trim() : null,
                                      editPrompt: editCtrl.text.trim().isNotEmpty ? editCtrl.text.trim() : null,
                                      projectId: ref.read(activeVideoAgentProjectIdProvider),
                                    );
                                workingChar = res;
                                ref.invalidate(videoAgentCharactersProvider);
                                if (ctx.mounted) Navigator.of(ctx).pop(res);
                              } catch (e) {
                                setModalState(() {
                                  busy = false;
                                  localErr = errorText(e);
                                });
                              }
                            },
                      icon: busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.auto_fix_high_rounded, size: 18),
                      label: Text(busy ? 'AI Updating Character...' : 'Update & Preview'),
                      style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary, foregroundColor: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    nameCtrl.dispose();
    editCtrl.dispose();

    if (updated != null && mounted && widget.selectionEnabled) {
      // Refresh list cleanly; user can tap updated card to select or continue editing
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final asyncChars = ref.watch(videoAgentCharactersProvider);
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 18,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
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
              Icon(Icons.face_retouching_natural_rounded, color: AppTheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Speaking Characters',
                      style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.bold, color: textPrimary),
                    ),
                    Text(
                      'Describe, preview, save & edit presenters for Script and Voice videos.',
                      style: TextStyle(fontSize: 11.5, color: textSecondary),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.close_rounded, color: textSecondary),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: ListView(
              children: [
                // Create & Preview Builder Box
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Create New Character with AI',
                        style: TextStyle(color: textPrimary, fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final arch in _archetypes)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ActionChip(
                                  label: Text(arch.$1, style: const TextStyle(fontSize: 11.5)),
                                  backgroundColor: bg,
                                  side: BorderSide(color: border),
                                  onPressed: () => setState(() => _descCtrl.text = arch.$2),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        key: const Key('characterStudio.descField'),
                        controller: _descCtrl,
                        maxLines: 2,
                        style: TextStyle(color: textPrimary, fontSize: 13),
                        decoration: InputDecoration(
                          hintText: 'Describe appearance, outfit, glasses, headphones, beard...',
                          hintStyle: TextStyle(color: textSecondary, fontSize: 12),
                          filled: true,
                          fillColor: bg,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: border)),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: border)),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          key: const Key('characterStudio.previewBtn'),
                          onPressed: _generatingPreview ? null : _generatePreview,
                          icon: _generatingPreview
                              ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.auto_awesome_rounded, size: 17),
                          label: Text(_generatingPreview ? 'Generating Preview...' : 'Generate Character Preview'),
                        ),
                      ),
                      if (_previewSpec != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: bg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppTheme.primary.withValues(alpha: 0.4)),
                          ),
                          child: Row(
                            children: [
                              CharacterRigAvatar(
                                visualSpec: _previewSpec!,
                                previewImageUrl: _previewImageUrl,
                                size: 76,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    TextField(
                                      key: const Key('characterStudio.nameField'),
                                      controller: _nameCtrl,
                                      style: TextStyle(color: textPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
                                      decoration: InputDecoration(
                                        labelText: 'Character Name',
                                        labelStyle: TextStyle(color: textSecondary, fontSize: 11.5),
                                        isDense: true,
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    SizedBox(
                                      width: double.infinity,
                                      child: ElevatedButton.icon(
                                        key: const Key('characterStudio.saveBtn'),
                                        onPressed: _saving ? null : _saveNewCharacter,
                                        icon: const Icon(Icons.check_rounded, size: 17),
                                        label: Text(_saving
                                            ? 'Saving...'
                                            : (widget.selectionEnabled ? 'Save & Use Character' : 'Save Character')),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppTheme.primary,
                                          foregroundColor: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 8),
                        Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Saved Project Characters',
                  style: TextStyle(color: textPrimary, fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                const SizedBox(height: 8),
                asyncChars.when(
                  loading: () => const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator())),
                  error: (err, _) => Text('Could not load characters: $err', style: TextStyle(color: textSecondary, fontSize: 12)),
                  data: (chars) {
                    if (chars.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Text(
                          'No saved characters yet. Describe one above to generate & save it!',
                          style: TextStyle(color: textSecondary, fontSize: 12),
                        ),
                      );
                    }
                    return Column(
                      children: [
                        for (final c in chars)
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: surface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: c.id == widget.selectedCharacterId ? AppTheme.primary : border,
                                width: c.id == widget.selectedCharacterId ? 1.6 : 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                CharacterRigAvatar(
                                  visualSpec: c.visualSpecJson,
                                  previewImageUrl: c.previewImageUrl,
                                  size: 56,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: InkWell(
                                    onTap: widget.selectionEnabled ? () => Navigator.of(context).pop(c) : null,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                c.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 14),
                                              ),
                                            ),
                                            if (c.id == widget.selectedCharacterId)
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: AppTheme.primary.withValues(alpha: 0.16),
                                                  borderRadius: BorderRadius.circular(6),
                                                ),
                                                child: Text('Active', style: TextStyle(color: AppTheme.primary, fontSize: 10, fontWeight: FontWeight.bold)),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          c.descriptionPrompt,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: textSecondary, fontSize: 11.5),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Edit with AI',
                                  icon: Icon(Icons.edit_rounded, size: 19, color: AppTheme.primary),
                                  onPressed: () => _editCharacterWithAi(c),
                                ),
                                IconButton(
                                  tooltip: 'Delete Character',
                                  icon: Icon(Icons.delete_outline_rounded, size: 19, color: AppTheme.error),
                                  onPressed: () async {
                                    await ref.read(videoAgentApiProvider).deleteCharacter(
                                          c.id,
                                          projectId: ref.read(activeVideoAgentProjectIdProvider),
                                        );
                                    ref.invalidate(videoAgentCharactersProvider);
                                  },
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
