import 'package:flutter/material.dart';
import 'package:pro_image_editor/designs/grounded/grounded_design.dart';
import 'package:pro_image_editor/pro_image_editor.dart';

import '../../../core/theme/app_theme.dart';

/// Unified Grounded Obsidian bottom bar replacing floating pills cleanly:
/// exposes all native Pro Video Editor tools + recovered Trimqa tools
/// (`Director`, `Templates`, `Clips`, `Captions`, `Text`, `Audio`, `Overlay`,
/// `Adjust`, `Filters`, `Effects`, `Crop`, `Stickers`, `Emoji`, `Paint`, `Blur`)
/// inside the exact `GroundedBottomWrapper` / `GroundedBottomBar` aesthetic.
class ProGroundedMainBar extends StatefulWidget {
  const ProGroundedMainBar({
    super.key,
    required this.editor,
    required this.onOpenDirector,
    required this.onOpenTemplates,
    required this.onOpenClipsStudio,
    required this.onOpenCaptions,
    required this.onOpenTextStudio,
    required this.onOpenAudioStudio,
    required this.onOpenOverlay,
    required this.onOpenAdjust,
    required this.onOpenEffects,
    this.onUndo,
    this.onRedo,
    this.canUndo,
    this.canRedo,
  });

  final ProImageEditorState editor;
  final VoidCallback onOpenDirector;
  final VoidCallback onOpenTemplates;
  final VoidCallback onOpenClipsStudio;
  final VoidCallback onOpenCaptions;
  final VoidCallback onOpenTextStudio;
  final VoidCallback onOpenAudioStudio;
  final VoidCallback onOpenOverlay;
  final VoidCallback onOpenAdjust;
  final VoidCallback onOpenEffects;
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final bool? canUndo;
  final bool? canRedo;

  @override
  State<ProGroundedMainBar> createState() => ProGroundedMainBarState();
}

class ProGroundedMainBarState extends State<ProGroundedMainBar> {
  final _scrollCtrl = ScrollController();

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  Widget _toolButton({
    required Key key,
    required String label,
    required IconData icon,
    required VoidCallback onPressed,
    Color? accent,
  }) {
    final fg = accent ?? widget.editor.configs.mainEditor.style.appBarColor;
    return FlatIconTextButton(
      key: key,
      spacing: 7,
      label: Text(
        label,
        style: TextStyle(fontSize: 10.0, color: fg.withValues(alpha: accent != null ? 1.0 : 0.72)),
      ),
      icon: Icon(icon, size: 22.0, color: fg),
      onPressed: onPressed,
    );
  }

  Future<void> _openEmojiEditor() async {
    final layer = await widget.editor.openPage(
      GroundedEmojiEditor(configs: widget.editor.configs, callbacks: widget.editor.callbacks),
    );
    if (layer == null || !mounted) return;
    layer.scale = widget.editor.configs.emojiEditor.initScale;
    widget.editor.addLayer(layer);
  }

  Future<void> _openStickerEditor() async {
    final layer = await widget.editor.openPage(
      GroundedStickerEditor(configs: widget.editor.configs, callbacks: widget.editor.callbacks),
    );
    if (layer == null || !mounted) return;
    widget.editor.addLayer(layer);
  }

  @override
  Widget build(BuildContext context) {
    final ed = widget.editor;
    return GroundedBottomWrapper(
      theme: ed.configs.theme,
      children: (constraints) => [
        Scrollbar(
          controller: _scrollCtrl,
          child: BottomAppBar(
            height: kGroundedSubBarHeight,
            color: ed.configs.mainEditor.style.bottomBarBackground,
            padding: EdgeInsets.zero,
            clipBehavior: Clip.none,
            child: ed.isSubEditorOpen && !ed.isSubEditorClosing
                ? const SizedBox.shrink()
                : SingleChildScrollView(
                    controller: _scrollCtrl,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _toolButton(
                          key: const Key('mainBar.director'),
                          label: 'AI Director',
                          icon: Icons.auto_awesome_rounded,
                          accent: AppTheme.primary,
                          onPressed: widget.onOpenDirector,
                        ),
                        _toolButton(
                          key: const Key('mainBar.templates'),
                          label: 'Templates',
                          icon: Icons.dashboard_customize_rounded,
                          onPressed: widget.onOpenTemplates,
                        ),
                        _toolButton(
                          key: const Key('mainBar.clips'),
                          label: 'Clips',
                          icon: Icons.movie_edit,
                          onPressed: widget.onOpenClipsStudio,
                        ),
                        _toolButton(
                          key: const Key('mainBar.captions'),
                          label: 'Captions',
                          icon: Icons.closed_caption_rounded,
                          onPressed: widget.onOpenCaptions,
                        ),
                        _toolButton(
                          key: const Key('mainBar.text'),
                          label: 'Text',
                          icon: Icons.title_rounded,
                          onPressed: widget.onOpenTextStudio,
                        ),
                        _toolButton(
                          key: const Key('mainBar.audio'),
                          label: 'Audio',
                          icon: Icons.graphic_eq_rounded,
                          onPressed: widget.onOpenAudioStudio,
                        ),
                        _toolButton(
                          key: const Key('mainBar.overlay'),
                          label: 'Overlay',
                          icon: Icons.layers_rounded,
                          onPressed: widget.onOpenOverlay,
                        ),
                        _toolButton(
                          key: const Key('mainBar.adjust'),
                          label: 'Adjust',
                          icon: Icons.tune_rounded,
                          onPressed: widget.onOpenAdjust,
                        ),
                        _toolButton(
                          key: const Key('mainBar.filter'),
                          label: 'Filters',
                          icon: ed.configs.filterEditor.icons.bottomNavBar,
                          onPressed: ed.openFilterEditor,
                        ),
                        _toolButton(
                          key: const Key('mainBar.effects'),
                          label: 'Effects',
                          icon: Icons.auto_fix_high_rounded,
                          onPressed: widget.onOpenEffects,
                        ),
                        _toolButton(
                          key: const Key('mainBar.crop'),
                          label: 'Crop',
                          icon: ed.configs.cropRotateEditor.icons.bottomNavBar,
                          onPressed: ed.openCropRotateEditor,
                        ),
                        _toolButton(
                          key: const Key('mainBar.sticker'),
                          label: 'Stickers',
                          icon: ed.configs.stickerEditor.icons.bottomNavBar,
                          onPressed: _openStickerEditor,
                        ),
                        _toolButton(
                          key: const Key('mainBar.emoji'),
                          label: 'Emoji',
                          icon: ed.configs.emojiEditor.icons.bottomNavBar,
                          onPressed: _openEmojiEditor,
                        ),
                        _toolButton(
                          key: const Key('mainBar.paint'),
                          label: 'Paint',
                          icon: ed.configs.paintEditor.icons.bottomNavBar,
                          onPressed: ed.openPaintEditor,
                        ),
                        _toolButton(
                          key: const Key('mainBar.blur'),
                          label: 'Blur',
                          icon: ed.configs.blurEditor.icons.bottomNavBar,
                          onPressed: ed.openBlurEditor,
                        ),
                      ],
                    ),
                  ),
          ),
        ),
        GroundedBottomBar(
          configs: ed.configs,
          undo: widget.onUndo ?? ed.undoAction,
          redo: widget.onRedo ?? ed.redoAction,
          done: ed.doneEditing,
          close: ed.closeEditor,
          enableRedo: widget.canRedo ?? ed.canRedo,
          enableUndo: widget.canUndo ?? ed.canUndo,
        ),
      ],
    );
  }
}
