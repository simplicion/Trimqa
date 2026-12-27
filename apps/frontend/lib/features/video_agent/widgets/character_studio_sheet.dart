import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'cli_agents_sheet.dart';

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

/// Modal bottom sheet to describe, generate via connected CLI agents, preview, save TSX code,
/// AI-edit, and select speaking characters strictly for Script and Voice/Audio modes.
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
  bool _disposed = false;
  String? _statusMessage;
  String? _error;

  VideoAgentProvider? _selectedProviderOverride;
  CharacterGenerationSession? _generatedSession;

  @override
  void dispose() {
    _disposed = true;
    _descCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  VideoAgentProvider? _resolveActiveProvider(VideoAgentAccountsSnapshot? snap) {
    if (snap == null) return _selectedProviderOverride;
    final connected = snap.accounts.where((a) => a.connected).toList();
    if (_selectedProviderOverride != null &&
        connected.any((a) => a.provider == _selectedProviderOverride)) {
      return _selectedProviderOverride;
    }
    return snap.bestAvailableProvider ?? snap.defaultProvider;
  }

  Future<void> _generateCharacterWithCli(VideoAgentProvider? preferredProvider) async {
    final desc = _descCtrl.text.trim();
    if (desc.length < 4) {
      setState(() => _error = 'Describe your character first (appearance, gender, hair, outfit, accessories, vibe).');
      return;
    }
    setState(() {
      _generatingPreview = true;
      _error = null;
      _statusMessage = preferredProvider != null
          ? 'Sending character brief to ${preferredProvider.displayName}...'
          : 'Connecting to your available CLI agent...';
    });
    try {
      final projectId = ref.read(activeVideoAgentProjectIdProvider);
      final session = await ref.read(videoAgentApiProvider).generateCharacterWithCli(
            descriptionPrompt: desc,
            projectId: projectId,
            preferredProvider: preferredProvider,
            isDisposed: () => _disposed || !mounted,
            onProgress: (s) {
              if (!mounted || _disposed) return;
              setState(() {
                _statusMessage = s.progressMessage?.trim().isNotEmpty == true
                    ? s.progressMessage
                    : 'Building character with ${s.providerLabel ?? s.provider}...';
              });
            },
          );
      if (!mounted || _disposed) return;
      setState(() {
        _generatedSession = session;
        _statusMessage = null;
        if (_nameCtrl.text.trim().isEmpty && (session.suggestedName?.trim().isNotEmpty ?? false)) {
          _nameCtrl.text = session.suggestedName!.trim();
        }
      });
    } catch (e) {
      if (mounted && !_disposed) {
        setState(() {
          _statusMessage = null;
          _error = errorText(e);
        });
      }
    } finally {
      if (mounted && !_disposed) {
        setState(() => _generatingPreview = false);
      }
    }
  }

  Future<void> _saveNewCharacter() async {
    final session = _generatedSession;
    if (session == null || !session.isReady) {
      setState(() => _error = 'Generate a character preview with your CLI agent first.');
      return;
    }
    final name = _nameCtrl.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Enter a character name (at least 2 chars).');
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
            descriptionPrompt: session.descriptionPrompt.isNotEmpty
                ? session.descriptionPrompt
                : _descCtrl.text.trim(),
            visualSpecJson: session.visualSpecJson,
            characterCode: session.characterCode,
            generatedByProvider: session.provider,
            previewImageKey: session.previewImageKey,
            previewImageUrl: session.previewImageUrl,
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
          _generatedSession = null;
          _statusMessage = null;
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
        CharacterGenerationSession? editedSession;
        var modalDisposed = false;
        var generatingEdit = false;
        var savingEdit = false;
        String? editStatus;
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
                        visualSpec: editedSession?.visualSpecJson ?? workingChar.visualSpecJson,
                        previewImageUrl: editedSession?.previewImageUrl ?? workingChar.previewImageUrl,
                        size: 64,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Edit Character via CLI Agent',
                              style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 16),
                            ),
                            Text(
                              editedSession != null
                                  ? 'Updated preview & TSX code ready (${editedSession!.providerLabel ?? editedSession!.provider})'
                                  : workingChar.descriptionPrompt,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: editedSession != null ? AppTheme.success : textSecondary,
                                fontSize: 11.5,
                              ),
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
                    onChanged: (_) => setModalState(() {}),
                    style: TextStyle(color: textPrimary, fontSize: 13.5),
                    decoration: InputDecoration(
                      labelText: 'Describe Changes for CLI Agent (optional)',
                      hintText: 'e.g. Give sharp cyberpunk armor, change expression to fierce, add round glasses',
                      hintStyle: TextStyle(color: textSecondary, fontSize: 12),
                      labelStyle: TextStyle(color: textSecondary),
                      filled: true,
                      fillColor: surface,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
                    ),
                  ),
                  if (editStatus != null) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                        const SizedBox(width: 8),
                        Expanded(child: Text(editStatus!, style: TextStyle(color: AppTheme.primary, fontSize: 12))),
                      ],
                    ),
                  ],
                  if (localErr != null) ...[
                    const SizedBox(height: 8),
                    Text(localErr!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
                  ],
                  const SizedBox(height: 14),
                  if (editCtrl.text.trim().isNotEmpty && editedSession == null) ...[
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: OutlinedButton.icon(
                        onPressed: (generatingEdit || savingEdit)
                            ? null
                            : () async {
                                final changes = editCtrl.text.trim();
                                if (changes.length < 3) return;
                                setModalState(() {
                                  generatingEdit = true;
                                  localErr = null;
                                  editStatus = 'Sending edit to CLI agent...';
                                });
                                try {
                                  final sess = await ref.read(videoAgentApiProvider).generateCharacterWithCli(
                                        descriptionPrompt: changes,
                                        existingCharacterId: workingChar.id,
                                        projectId: ref.read(activeVideoAgentProjectIdProvider),
                                        isDisposed: () => modalDisposed || !ctx.mounted,
                                        onProgress: (s) {
                                          if (!ctx.mounted || modalDisposed) return;
                                          setModalState(() => editStatus = s.progressMessage ?? 'Updating character code...');
                                        },
                                      );
                                  if (!ctx.mounted || modalDisposed) return;
                                  setModalState(() {
                                    generatingEdit = false;
                                    editStatus = null;
                                    editedSession = sess;
                                  });
                                } catch (e) {
                                  if (!ctx.mounted || modalDisposed) return;
                                  setModalState(() {
                                    generatingEdit = false;
                                    editStatus = null;
                                    localErr = errorText(e);
                                  });
                                }
                              },
                        icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                        label: const Text('Regenerate Preview with CLI'),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: (generatingEdit || savingEdit)
                          ? null
                          : () async {
                              final pendingPrompt = editCtrl.text.trim();
                              setModalState(() {
                                savingEdit = true;
                                localErr = null;
                              });
                              try {
                                var sessToSave = editedSession;
                                if (pendingPrompt.isNotEmpty && sessToSave == null) {
                                  setModalState(() => editStatus = 'Updating character via CLI agent...');
                                  sessToSave = await ref.read(videoAgentApiProvider).generateCharacterWithCli(
                                        descriptionPrompt: pendingPrompt,
                                        existingCharacterId: workingChar.id,
                                        projectId: ref.read(activeVideoAgentProjectIdProvider),
                                        isDisposed: () => modalDisposed || !ctx.mounted,
                                        onProgress: (s) {
                                          if (!ctx.mounted || modalDisposed) return;
                                          setModalState(() => editStatus = s.progressMessage ?? 'Updating character...');
                                        },
                                      );
                                }
                                final res = await ref.read(videoAgentApiProvider).updateCharacter(
                                      characterId: workingChar.id,
                                      name: nameCtrl.text.trim().isNotEmpty ? nameCtrl.text.trim() : null,
                                      descriptionPrompt: sessToSave?.descriptionPrompt,
                                      visualSpecJson: sessToSave?.visualSpecJson,
                                      characterCode: sessToSave?.characterCode,
                                      generatedByProvider: sessToSave?.provider,
                                      previewImageKey: sessToSave?.previewImageKey,
                                      previewImageUrl: sessToSave?.previewImageUrl,
                                      projectId: ref.read(activeVideoAgentProjectIdProvider),
                                    );
                                workingChar = res;
                                ref.invalidate(videoAgentCharactersProvider);
                                if (ctx.mounted) Navigator.of(ctx).pop(res);
                              } catch (e) {
                                if (!ctx.mounted || modalDisposed) return;
                                setModalState(() {
                                  savingEdit = false;
                                  editStatus = null;
                                  localErr = errorText(e);
                                });
                              }
                            },
                      icon: savingEdit
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.save_rounded, size: 18),
                      label: Text(savingEdit ? 'Saving Character...' : 'Save Changes'),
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
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final asyncChars = ref.watch(videoAgentCharactersProvider);
    final accountsSnap = ref.watch(videoAgentAccountsProvider).valueOrNull;
    final activeProvider = _resolveActiveProvider(accountsSnap);
    final hasConnectedCli = accountsSnap?.hasConnectedAgent ?? false;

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
                      'Generated via your CLI agent for Script & Voice videos.',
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
                // Create & Preview Builder Box (no preset chips — pure custom description)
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
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Create Custom Character',
                              style: TextStyle(color: textPrimary, fontWeight: FontWeight.w700, fontSize: 13.5),
                            ),
                          ),
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () async {
                              final projectId = ref.read(activeVideoAgentProjectIdProvider);
                              if (!hasConnectedCli) {
                                await CliAgentsManagerSheet.showManager(context, projectId: projectId);
                              } else {
                                final picked = await CliAgentsManagerSheet.showSelector(
                                  context,
                                  projectId: projectId,
                                  selectedProvider: activeProvider,
                                );
                                if (picked != null && mounted) {
                                  setState(() => _selectedProviderOverride = picked);
                                }
                              }
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: hasConnectedCli
                                    ? AppTheme.primary.withValues(alpha: 0.14)
                                    : AppTheme.warning.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: hasConnectedCli
                                      ? AppTheme.primary.withValues(alpha: 0.35)
                                      : AppTheme.warning.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    hasConnectedCli ? Icons.terminal_rounded : Icons.link_rounded,
                                    size: 13,
                                    color: hasConnectedCli ? AppTheme.primary : AppTheme.warning,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    activeProvider?.displayName ?? 'Connect CLI Agent',
                                    style: TextStyle(
                                      color: hasConnectedCli ? AppTheme.primary : AppTheme.warning,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: const Key('characterStudio.descField'),
                        controller: _descCtrl,
                        maxLines: 3,
                        style: TextStyle(color: textPrimary, fontSize: 13),
                        decoration: InputDecoration(
                          labelText: 'Describe Appearance, Gender & Vibe',
                          labelStyle: TextStyle(color: textSecondary, fontSize: 12),
                          hintText: 'e.g. Young female founder with curly hair, navy blazer, round glasses, warm confident smile...',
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
                          onPressed: _generatingPreview ? null : () => _generateCharacterWithCli(activeProvider),
                          icon: _generatingPreview
                              ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.auto_awesome_rounded, size: 17),
                          label: Text(_generatingPreview ? 'CLI Agent Generating...' : 'Generate Character'),
                        ),
                      ),
                      if (_statusMessage != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _statusMessage!,
                          style: TextStyle(color: AppTheme.primary, fontSize: 12, fontWeight: FontWeight.w500),
                        ),
                      ],
                      if (_generatedSession != null && _generatedSession!.isReady) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: bg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppTheme.primary.withValues(alpha: 0.45)),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              CharacterRigAvatar(
                                visualSpec: _generatedSession!.visualSpecJson,
                                previewImageUrl: _generatedSession!.previewImageUrl,
                                size: 84,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Built by ${_generatedSession!.providerLabel ?? _generatedSession!.provider} · TSX code ready',
                                      style: TextStyle(
                                        color: AppTheme.success,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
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
                                            ? 'Saving Code...'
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
                          'No saved characters yet. Describe your character above and tap Generate Character.',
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
                                        if (c.hasSavedCode) ...[
                                          const SizedBox(height: 3),
                                          Text(
                                            'Saved TSX code ready${c.generatedByProvider != null ? ' · ${c.generatedByProvider}' : ''}',
                                            style: TextStyle(color: AppTheme.success, fontSize: 10.5, fontWeight: FontWeight.w600),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Edit Character via CLI',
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
