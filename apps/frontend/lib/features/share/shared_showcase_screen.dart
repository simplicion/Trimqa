import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../core/providers.dart';
import '../../core/routing/app_router.dart';
import '../../core/services/install_referrer_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../features/auth/auth_provider.dart';

/// Public / In-App Showcase screen opened from Viral App Links (`workspace180://s/<code>`,
/// `https://180workspace.com/s/<code>`, or deferred Play Store installs).
class SharedShowcaseViewerScreen extends ConsumerStatefulWidget {
  const SharedShowcaseViewerScreen({super.key, required this.code});

  final String code;

  @override
  ConsumerState<SharedShowcaseViewerScreen> createState() => _SharedShowcaseViewerScreenState();
}

class _SharedShowcaseViewerScreenState extends ConsumerState<SharedShowcaseViewerScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _payload;
  VideoPlayerController? _controller;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_controller?.dispose());
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await ref.read(socialApiProvider).getPublicShare(widget.code);
      if (!mounted) return;
      if (data.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'This shared link has expired or is no longer available.';
        });
        return;
      }
      _payload = data;
      final mediaUrl = data['mediaUrl']?.toString().trim() ?? '';
      final targetType = data['targetType']?.toString() ?? '';
      final isVideo = targetType == 'video_render' ||
          mediaUrl.toLowerCase().contains('.mp4') ||
          mediaUrl.toLowerCase().contains('.mov') ||
          mediaUrl.toLowerCase().contains('.webm');
      if (isVideo && mediaUrl.isNotEmpty) {
        final ctrl = VideoPlayerController.networkUrl(Uri.parse(mediaUrl));
        try {
          await ctrl.initialize().timeout(const Duration(seconds: 6));
          await ctrl.setLooping(true);
          await ctrl.play();
          if (mounted) {
            _controller = ctrl;
            _playing = true;
          } else {
            await ctrl.dispose();
          }
        } catch (_) {
          await ctrl.dispose().catchError((_) {});
        }
      }
      if (mounted) {
        setState(() => _loading = false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = errorText(e);
      });
    }
  }

  Future<void> _togglePlay() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) {
      await c.pause();
      if (mounted) setState(() => _playing = false);
    } else {
      await c.play();
      if (mounted) setState(() => _playing = true);
    }
  }

  void _openRemixOrAuth() {
    final session = ref.read(sessionProvider).valueOrNull;
    final data = _payload ?? const {};
    final targetType = data['targetType']?.toString() ?? '';
    final targetId = data['targetId']?.toString() ?? '';
    final projectId = data['projectId']?.toString();
    final desiredRoute = switch (targetType) {
      'video_render' when targetId.isNotEmpty => '/video-agent/$targetId',
      'post_preview' || 'post' when targetId.isNotEmpty => '/posts/$targetId',
      'shared_content' when projectId != null && projectId.isNotEmpty => '/projects/$projectId/shared_content',
      'trend_report' when targetId.isNotEmpty => '/trend-lab/reports/$targetId',
      'trend_report' => '/trend-lab',
      _ => '/home',
    };

    if (session == null || !session.entitlement.hasSocial || session.needsOnboarding) {
      ref.read(pendingDeepLinkProvider.notifier).state = desiredRoute;
      context.go(session == null ? '/signup' : '/home');
      return;
    }
    context.push(desiredRoute);
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider).valueOrNull;
    final data = _payload;
    final title = (data?['title']?.toString() ?? 'Shared with Trimqa').trim();
    final subtitle = (data?['subtitle']?.toString() ?? '').trim();
    final previewUrl = (data?['previewImageUrl']?.toString() ?? '').trim();
    final targetType = (data?['targetType']?.toString() ?? 'video_render').trim();
    final ctrl = _controller;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('Trimqa Showcase', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        actions: [
          if (data != null)
            IconButton(
              tooltip: 'Share',
              icon: const Icon(Icons.share_rounded),
              onPressed: () {
                final url = '$kTrimqaPublicShareHost/s/${widget.code}';
                unawaited(SharePlus.instance.share(
                  ShareParams(text: '$title — Made with Trimqa\n$url', subject: title),
                ));
              },
            ),
        ],
      ),
      body: _loading
          ? const LoadingView(label: 'Opening shared creation...')
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.link_off_rounded, size: 42, color: AppTheme.textMuted),
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppTheme.textSecondary, fontSize: 14),
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () => context.go(session == null ? '/login' : '/home'),
                          child: Text(session == null ? 'Open Trimqa' : 'Go Home'),
                        ),
                      ],
                    ),
                  ),
                )
              : SafeArea(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (ctrl != null && ctrl.value.isInitialized)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: AspectRatio(
                            aspectRatio: ctrl.value.aspectRatio > 0 ? ctrl.value.aspectRatio : 9 / 16,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                VideoPlayer(ctrl),
                                Positioned.fill(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: _togglePlay,
                                    child: Center(
                                      child: AnimatedOpacity(
                                        opacity: _playing ? 0 : 1,
                                        duration: const Duration(milliseconds: 180),
                                        child: Container(
                                          padding: const EdgeInsets.all(14),
                                          decoration: const BoxDecoration(
                                            color: Colors.black54,
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 36),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else if (previewUrl.isNotEmpty)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: AspectRatio(
                            aspectRatio: 16 / 9,
                            child: Image.network(
                              previewUrl,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                color: AppTheme.surfaceElevated,
                                child: Icon(Icons.auto_awesome_rounded, size: 48, color: AppTheme.primary),
                              ),
                            ),
                          ),
                        )
                      else if (targetType == 'creator_invite')
                        Container(
                          key: const Key('share.creatorInviteHero'),
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                AppTheme.primary.withValues(alpha: 0.22),
                                AppTheme.accent.withValues(alpha: 0.10),
                              ],
                            ),
                            border: Border.all(color: AppTheme.primary.withValues(alpha: 0.45)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: AppTheme.primary.withValues(alpha: 0.20),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'CREATOR INVITE · 3-DAY FREE TRIAL',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                    color: AppTheme.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Icon(Icons.auto_awesome_rounded, size: 28, color: AppTheme.primary),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      data?['creatorName']?.toString().trim().isNotEmpty == true
                                          ? 'Invited by ${data!['creatorName']}'
                                          : 'Welcome to Trimqa',
                                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'AI 2D Video Studio · 30-Day Auto Content Calendar · Automated DMs & Publishing',
                                style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary, height: 1.4),
                              ),
                            ],
                          ),
                        )
                      else
                        Container(
                          height: 180,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            color: AppTheme.surfaceElevated,
                            border: Border.all(color: AppTheme.border),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.auto_awesome_rounded, size: 40, color: AppTheme.primary),
                              const SizedBox(height: 8),
                              Text(
                                targetType.replaceAll('_', ' ').toUpperCase(),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.1,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 16),
                      Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(subtitle, style: TextStyle(fontSize: 13.5, color: AppTheme.textSecondary, height: 1.45)),
                      ],
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        key: const Key('share.showcasePrimaryAction'),
                        onPressed: _openRemixOrAuth,
                        icon: Icon(session == null ? Icons.rocket_launch_rounded : Icons.auto_fix_high_rounded),
                        label: Text(
                          targetType == 'creator_invite'
                              ? (session == null ? 'Accept Invite & Start Free Trial' : 'Open Trimqa Workspace')
                              : (session == null
                                  ? 'Try Trimqa Free — Make Similar'
                                  : (targetType == 'video_render' ? 'Remix / Open in Studio' : 'Open in Trimqa')),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          if (data?['mediaUrl'] != null && data!['mediaUrl'].toString().trim().isNotEmpty) ...[
                            Expanded(
                              child: OutlinedButton.icon(
                                key: const Key('share.showcaseDownloadBtn'),
                                onPressed: () {
                                  final uri = Uri.tryParse(data['mediaUrl'].toString().trim());
                                  if (uri != null) {
                                    unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
                                  }
                                },
                                icon: const Icon(Icons.download_rounded),
                                label: const Text('Download'),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () {
                                final url = '$kTrimqaPublicShareHost/s/${widget.code}';
                                unawaited(SharePlus.instance.share(
                                  ShareParams(text: '$title — Made with Trimqa\n$url', subject: title),
                                ));
                              },
                              icon: const Icon(Icons.ios_share_rounded),
                              label: const Text('Forward Smart Link'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
    );
  }
}
