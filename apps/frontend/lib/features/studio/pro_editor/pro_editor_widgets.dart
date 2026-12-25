import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:pro_video_editor/pro_video_editor.dart';

bool canCancelRenderOnCurrentPlatform() =>
    !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

/// Default audio tracks showcased in Grounded AudioEditor (supplemented cleanly
/// by AI Director / stock tracks / local voiceovers).
final List<AudioTrack> kDefaultProAudioTracks = const <AudioTrack>[];

/// Initializing view displayed while video metadata, thumbnails, and player warm up.
class VideoInitializingWidget extends StatelessWidget {
  const VideoInitializingWidget({super.key, this.statusLabel = 'Initializing Video Editor...'});
  final String statusLabel;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF09090B),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 24,
          children: [
            const Icon(Icons.video_camera_back_rounded, size: 72, color: Colors.white70),
            Text(
              statusLabel,
              style: const TextStyle(fontSize: 16, color: Colors.white70, fontWeight: FontWeight.w500),
            ),
            const SizedBox(
              width: 48,
              height: 48,
              child: CircularProgressIndicator(color: Colors.white70, strokeWidth: 3),
            ),
          ],
        ),
      ),
    );
  }
}

/// Export progress dialog listening to `ProVideoEditor.instance.progressStreamById(taskId)`.
class VideoProgressAlert extends StatelessWidget {
  const VideoProgressAlert({super.key, this.taskId = ''});

  final String taskId;

  bool get _canCancel => taskId.isNotEmpty && canCancelRenderOnCurrentPlatform();

  Future<void> _handleCancelTap() async {
    try {
      await ProVideoEditor.instance.cancel(taskId);
    } catch (error, stackTrace) {
      debugPrint('Failed to cancel render: $error\n$stackTrace');
    }
    LoadingDialog.instance.hide();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        ModalBarrier(
          onDismiss: kDebugMode ? LoadingDialog.instance.hide : null,
          color: Colors.black54,
          dismissible: kDebugMode,
        ),
        Center(
          child: Theme(
            data: Theme.of(context),
            child: AlertDialog(
              backgroundColor: const Color(0xFF121214),
              contentPadding: const EdgeInsets.symmetric(vertical: 20, horizontal: 24),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: StreamBuilder<ProgressModel>(
                  stream: ProVideoEditor.instance.progressStreamById(taskId),
                  builder: (context, snapshot) {
                    final progress = snapshot.data?.progress ?? 0;
                    return TweenAnimationBuilder<double>(
                      tween: Tween<double>(begin: 0, end: progress),
                      duration: const Duration(milliseconds: 250),
                      builder: (context, animatedValue, _) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 14,
                          children: [
                            CircularProgressIndicator(value: animatedValue),
                            Text(
                              'Rendering Video ${(animatedValue * 100).toStringAsFixed(0)}%',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                            ),
                            if (_canCancel)
                              FilledButton.icon(
                                onPressed: _handleCancelTap,
                                icon: const Icon(Icons.stop_circle_outlined),
                                label: const Text('Cancel render'),
                              ),
                          ],
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Grounded sticker grid matching `hm21/pro_video_editor`'s Grounded sticker sub-editor.
class DemoBuildStickers extends StatelessWidget {
  const DemoBuildStickers({
    super.key,
    required this.setLayer,
    required this.scrollController,
    this.categoryColor = const Color(0xFF161616),
  });

  final void Function(WidgetLayer layer) setLayer;
  final ScrollController scrollController;
  final Color categoryColor;

  static const _badgeItems = <(String, IconData, Color)>[
    ('HOOK', Icons.bolt_rounded, Color(0xFFEA580C)),
    ('KEY', Icons.auto_awesome_rounded, Color(0xFF38BDF8)),
    ('TIP', Icons.lightbulb_rounded, Color(0xFFFACC15)),
    ('LIVE', Icons.fiber_manual_record_rounded, Color(0xFFEF4444)),
    ('PRO', Icons.verified_rounded, Color(0xFF10B981)),
    ('WOW', Icons.whatshot_rounded, Color(0xFFF97316)),
    ('100%', Icons.trending_up_rounded, Color(0xFF22C55E)),
    ('SAVE', Icons.bookmark_rounded, Color(0xFFA855F7)),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
            controller: scrollController,
            slivers: [
              const SliverPadding(
                padding: EdgeInsets.fromLTRB(12, 10, 12, 8),
                sliver: SliverToBoxAdapter(
                  child: Text('Creator Badges', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 92,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                  ),
                  itemCount: _badgeItems.length,
                  itemBuilder: (_, idx) {
                    final (label, icon, col) = _badgeItems[idx];
                    final badgeWidget = Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: col,
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 8, offset: Offset(0, 3))],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, color: Colors.white, size: 18),
                          const SizedBox(width: 5),
                          Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
                        ],
                      ),
                    );
                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => setLayer(WidgetLayer(widget: badgeWidget)),
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF18181B),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFF27272A)),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(icon, color: col, size: 24),
                            const SizedBox(height: 4),
                            Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SliverPadding(
                padding: EdgeInsets.fromLTRB(12, 16, 12, 8),
                sliver: SliverToBoxAdapter(
                  child: Text('Media Stickers', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 84,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                  ),
                  itemCount: 12,
                  itemBuilder: (_, index) {
                    final seed = max(1, (index + 3) * 3);
                    final url = 'https://picsum.photos/id/$seed/300';
                    final img = ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.network(url, width: 120, height: 120, fit: BoxFit.cover),
                    );
                    return InkWell(
                      onTap: () => setLayer(WidgetLayer(widget: img)),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.network(url, fit: BoxFit.cover),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
