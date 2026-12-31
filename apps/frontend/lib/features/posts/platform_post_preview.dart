import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/config/app_config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../data/models/platform.dart';
import '../../data/models/social_post.dart';
import '../../core/media/video_thumbnails.dart';

/// Interactive native-fidelity preview across Instagram, YouTube, LinkedIn, and Facebook.
/// Supports photos, swipeable carousels, reels/stories/videos, and text posts, with per-platform
/// title, description/caption, format, and handle mapping.
class PlatformPostPreview extends StatefulWidget {
  const PlatformPostPreview({
    super.key,
    required this.caption,
    this.title,
    this.hook,
    this.mediaUrls = const [],
    this.thumbnailUrl,
    this.mediaType,
    this.selectedPlatform = SocialPlatform.instagram,
    this.enabledPlatforms,
    this.showPlatformSwitcher = true,
    this.accountName,
    this.username,
    this.avatarUrl,
    this.firstComment,
    this.platformCaptions = const {},
    this.platformTitles = const {},
    this.platformFormats = const {},
    this.platformHandles = const {},
  });

  final String caption;
  final String? title;
  final String? hook;
  final List<String> mediaUrls;
  final String? thumbnailUrl;
  final String? mediaType;
  final SocialPlatform selectedPlatform;
  final List<SocialPlatform>? enabledPlatforms;
  final bool showPlatformSwitcher;
  final String? accountName;
  final String? username;
  final String? avatarUrl;
  final String? firstComment;
  final Map<SocialPlatform, String> platformCaptions;
  final Map<SocialPlatform, String> platformTitles;
  final Map<SocialPlatform, String> platformFormats;
  final Map<SocialPlatform, String> platformHandles;

  @override
  State<PlatformPostPreview> createState() => _PlatformPostPreviewState();
}

class _PlatformPostPreviewState extends State<PlatformPostPreview> {
  late SocialPlatform _platform = widget.selectedPlatform;
  bool _expandedCaption = false;
  int _carouselIndex = 0;

  static const _defaultPlatforms = [
    SocialPlatform.instagram,
    SocialPlatform.youtube,
    SocialPlatform.linkedin,
    SocialPlatform.facebook,
  ];

  @override
  void didUpdateWidget(covariant PlatformPostPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedPlatform != widget.selectedPlatform) {
      _platform = widget.selectedPlatform;
      _carouselIndex = 0;
    }
  }

  List<SocialPlatform> get _tabs {
    final list = widget.enabledPlatforms;
    if (list != null && list.isNotEmpty) return list;
    return _defaultPlatforms;
  }

  String _authorFor(SocialPlatform p) {
    final custom = widget.platformHandles[p];
    if (custom != null && custom.trim().isNotEmpty) return custom.trim();
    return widget.accountName ?? widget.username ?? 'Your Account';
  }

  String _handleFor(SocialPlatform p) {
    final author = _authorFor(p);
    return author.startsWith('@') ? author : '@$author';
  }

  String _captionFor(SocialPlatform p) {
    final custom = widget.platformCaptions[p];
    if (custom != null && custom.trim().isNotEmpty) return SocialPost.sanitizeCaptionDisplay(custom.trim());
    return SocialPost.sanitizeCaptionDisplay(widget.caption.trim());
  }

  String _titleFor(SocialPlatform p) {
    final custom = widget.platformTitles[p];
    if (custom != null && custom.trim().isNotEmpty) return custom.trim();
    return widget.title?.trim() ?? '';
  }

  String _formatFor(SocialPlatform p) {
    final f = widget.platformFormats[p];
    if (f != null && f.isNotEmpty) return f;
    final mt = _resolvedMediaType;
    return switch (p) {
      SocialPlatform.instagram => mt == 'video' ? 'reel' : 'post',
      SocialPlatform.youtube => mt == 'video' ? 'short' : (mt == 'image' || mt == 'carousel' || mt == 'text' ? 'community' : 'video'),
      SocialPlatform.facebook => mt == 'video' ? 'reel' : 'post',
      _ => 'post',
    };
  }

  static bool _isVideoUrl(String u) {
    final lower = Uri.tryParse(u)?.path.toLowerCase() ?? u.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.m4v') ||
        lower.contains('/video/');
  }

  String get _resolvedMediaType {
    if (widget.mediaUrls.isEmpty) {
      return widget.mediaType ?? 'text';
    }
    if (widget.mediaUrls.length > 1) return 'carousel';
    return _isVideoUrl(widget.mediaUrls.first) ? 'video' : 'image';
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    if (!tabs.contains(_platform)) {
      _platform = tabs.first;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showPlatformSwitcher && tabs.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                for (final p in tabs)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: p == tabs.last ? 0 : 6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => setState(() {
                          _platform = p;
                          _carouselIndex = 0;
                        }),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                          decoration: BoxDecoration(
                            color: _platform == p ? p.color.withValues(alpha: 0.18) : AppTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _platform == p ? p.color : AppTheme.border,
                              width: _platform == p ? 1.4 : 1,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              PlatformBrandIcon(platform: p, size: 16, selected: _platform == p),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  p.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: _platform == p ? FontWeight.w700 : FontWeight.w500,
                                    color: _platform == p ? AppTheme.textPrimary : AppTheme.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Center(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 380),
              decoration: BoxDecoration(
                color: (_platform == SocialPlatform.youtube && _formatFor(_platform) == 'short') ||
                        (_platform == SocialPlatform.instagram &&
                            (_formatFor(_platform) == 'reel' || _formatFor(_platform) == 'story'))
                    ? Colors.black
                    : Theme.of(context).cardColor,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Theme.of(context).dividerColor),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: switch (_platform) {
                SocialPlatform.instagram => _buildInstagramPreview(),
                SocialPlatform.youtube => _buildYouTubePreview(),
                SocialPlatform.linkedin => _buildLinkedInPreview(),
                SocialPlatform.facebook => _buildFacebookPreview(),
                _ => _buildInstagramPreview(),
              },
            ),
          ),
        ),
      ],
    );
  }

  // ── Instagram (Reel, Story, Carousel / Feed Post) ────────────────────────
  Widget _buildInstagramPreview() {
    final format = _formatFor(SocialPlatform.instagram);
    final caption = _captionFor(SocialPlatform.instagram);
    final handle = _authorFor(SocialPlatform.instagram);

    if (format == 'story') {
      return AspectRatio(
        aspectRatio: 9 / 16,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildMediaViewport(fit: BoxFit.cover, emptyLabel: 'Instagram Story (9:16)'),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.55),
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.65),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 12,
              left: 12,
              right: 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: 0.55,
                      minHeight: 2.5,
                      backgroundColor: Colors.white24,
                      valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _instagramAvatar(handle, radius: 14),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          handle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5),
                        ),
                      ),
                      const Icon(Icons.more_vert_rounded, color: Colors.white, size: 18),
                    ],
                  ),
                ],
              ),
            ),
            if (caption.isNotEmpty)
              Positioned(
                left: 16,
                right: 16,
                bottom: 66,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.62),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    caption,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12.5),
                  ),
                ),
              ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 14,
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      alignment: Alignment.centerLeft,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white54),
                      ),
                      child: const Text('Send message', style: TextStyle(color: Colors.white70, fontSize: 12)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Icon(Icons.favorite_border_rounded, color: Colors.white, size: 22),
                  const SizedBox(width: 12),
                  const Icon(Icons.send_outlined, color: Colors.white, size: 20),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (format == 'reel' || _resolvedMediaType == 'video') {
      return AspectRatio(
        aspectRatio: 9 / 16,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildMediaViewport(fit: BoxFit.cover, emptyLabel: 'Instagram Reel (9:16)'),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.center,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black.withValues(alpha: 0.85)],
                  ),
                ),
              ),
            ),
            const Positioned(
              top: 14,
              left: 14,
              right: 14,
              child: Row(
                children: [
                  Text('Reels', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)),
                  Spacer(),
                  Icon(Icons.camera_alt_outlined, color: Colors.white, size: 22),
                ],
              ),
            ),
            const Positioned(
              right: 10,
              bottom: 22,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _OverlayAction(icon: Icons.favorite_border_rounded, label: 'Like'),
                  SizedBox(height: 14),
                  _OverlayAction(icon: Icons.mode_comment_outlined, label: 'Comment'),
                  SizedBox(height: 14),
                  _OverlayAction(icon: Icons.send_outlined, label: 'Share'),
                  SizedBox(height: 14),
                  Icon(Icons.more_horiz_rounded, color: Colors.white, size: 22),
                ],
              ),
            ),
            Positioned(
              left: 12,
              right: 64,
              bottom: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      _instagramAvatar(handle, radius: 14),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          handle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.white70),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text('Follow', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    caption.isEmpty ? 'Your Instagram Reel caption...' : caption,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12.5, height: 1.35),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // Instagram Feed / Carousel (caption only)
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          leading: _instagramAvatar(handle, radius: 16),
          title: Text(handle, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          trailing: const Icon(Icons.more_horiz_rounded, size: 20),
        ),
        AspectRatio(
          aspectRatio: 4 / 5,
          child: _buildMediaViewport(fit: BoxFit.cover, emptyLabel: 'Instagram Photo / Carousel'),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              const Icon(Icons.favorite_border_rounded, size: 22),
              const SizedBox(width: 14),
              const Icon(Icons.mode_comment_outlined, size: 20),
              const SizedBox(width: 14),
              const Icon(Icons.send_outlined, size: 20),
              const Spacer(),
              if (widget.mediaUrls.length > 1)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < widget.mediaUrls.length; i++)
                      Container(
                        width: 6,
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _carouselIndex == i ? const Color(0xFFDD2A7B) : AppTheme.textMuted.withValues(alpha: 0.4),
                        ),
                      ),
                  ],
                ),
              const Spacer(),
              const Icon(Icons.bookmark_border_rounded, size: 22),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RichText(
                maxLines: _expandedCaption ? 100 : 3,
                overflow: TextOverflow.ellipsis,
                text: TextSpan(
                  style: TextStyle(fontSize: 12.5, color: Theme.of(context).textTheme.bodyMedium?.color, height: 1.35),
                  children: [
                    TextSpan(text: '$handle ', style: const TextStyle(fontWeight: FontWeight.w700)),
                    TextSpan(text: caption.isEmpty ? 'Your Instagram caption...' : caption),
                  ],
                ),
              ),
              if (caption.length > 90 && !_expandedCaption)
                GestureDetector(
                  onTap: () => setState(() => _expandedCaption = true),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('more', style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                  ),
                ),
              if (widget.firstComment != null && widget.firstComment!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  '$handle ${widget.firstComment}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _instagramAvatar(String handle, {required double radius}) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [Color(0xFFF58529), Color(0xFFDD2A7B), Color(0xFF8134AF)],
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
        ),
      ),
      child: CircleAvatar(
        radius: radius,
        backgroundColor: AppTheme.surfaceElevated,
        backgroundImage: widget.avatarUrl != null ? NetworkImage(widget.avatarUrl!) : null,
        child: widget.avatarUrl == null
            ? Text(handle.isNotEmpty ? handle[0].toUpperCase() : 'I', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white))
            : null,
      ),
    );
  }

  // ── YouTube (Shorts, Standard Video, Community Post: Title + Description) ──
  Widget _buildYouTubePreview() {
    final format = _formatFor(SocialPlatform.youtube);
    final title = _titleFor(SocialPlatform.youtube);
    final desc = _captionFor(SocialPlatform.youtube);
    final handle = _handleFor(SocialPlatform.youtube);
    final author = _authorFor(SocialPlatform.youtube);

    if (format == 'short') {
      return AspectRatio(
        aspectRatio: 9 / 16,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildMediaViewport(fit: BoxFit.cover, emptyLabel: 'YouTube Shorts (9:16)'),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Colors.transparent, Colors.black.withValues(alpha: 0.88)],
                    begin: Alignment.center,
                    end: Alignment.bottomCenter,
                  ),
                ),
              ),
            ),
            const Positioned(
              top: 12,
              left: 14,
              right: 14,
              child: Row(
                children: [
                  Text('Shorts', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
                  Spacer(),
                  Icon(Icons.search_rounded, color: Colors.white),
                  SizedBox(width: 14),
                  Icon(Icons.more_vert_rounded, color: Colors.white),
                ],
              ),
            ),
            const Positioned(
              right: 10,
              bottom: 20,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _OverlayAction(icon: Icons.thumb_up_alt_outlined, label: 'Like'),
                  SizedBox(height: 14),
                  _OverlayAction(icon: Icons.thumb_down_alt_outlined, label: 'Dislike'),
                  SizedBox(height: 14),
                  _OverlayAction(icon: Icons.comment_outlined, label: 'Comments'),
                  SizedBox(height: 14),
                  _OverlayAction(icon: Icons.share_rounded, label: 'Share'),
                ],
              ),
            ),
            Positioned(
              left: 12,
              right: 72,
              bottom: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 13,
                        backgroundColor: const Color(0xFFFF0000),
                        backgroundImage: widget.avatarUrl != null ? NetworkImage(widget.avatarUrl!) : null,
                        child: widget.avatarUrl == null ? const Icon(Icons.person, size: 14, color: Colors.white) : null,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(handle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12.5)),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                        child: const Text('Subscribe', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 10.5)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    title.isNotEmpty ? title : (desc.isEmpty ? 'YouTube Shorts Title' : desc),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  if (title.isNotEmpty && desc.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      desc,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70, fontSize: 11),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (format == 'community') {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: const Color(0xFFFF0000),
                  backgroundImage: widget.avatarUrl != null ? NetworkImage(widget.avatarUrl!) : null,
                  child: widget.avatarUrl == null ? const Icon(Icons.person, size: 16, color: Colors.white) : null,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(author, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                      Text('Just now', style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF0000).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'Community',
                    style: TextStyle(color: Color(0xFFFF4E45), fontSize: 10, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.more_vert_rounded, size: 18),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              desc.isEmpty ? (title.isEmpty ? 'Your YouTube Community post...' : title) : desc,
              maxLines: _expandedCaption ? null : 6,
              overflow: _expandedCaption ? TextOverflow.visible : TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
            if (widget.mediaUrls.isNotEmpty) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: AspectRatio(
                  aspectRatio: widget.mediaUrls.length > 1 || _resolvedMediaType == 'image' ? 4 / 5 : 4 / 3,
                  child: _buildMediaViewport(
                    fit: widget.mediaUrls.length > 1 ? BoxFit.contain : BoxFit.cover,
                    emptyLabel: 'Community Image',
                  ),
                ),
              ),
              if (widget.mediaUrls.length > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (int i = 0; i < widget.mediaUrls.length; i++)
                        Container(
                          width: i == _carouselIndex ? 14 : 6,
                          height: 6,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: i == _carouselIndex ? const Color(0xFFFF4E45) : AppTheme.textMuted.withValues(alpha: 0.35),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
            const Divider(height: 20),
            Row(
              children: const [
                Icon(Icons.thumb_up_alt_outlined, size: 18),
                SizedBox(width: 18),
                Icon(Icons.thumb_down_alt_outlined, size: 18),
                Spacer(),
                Icon(Icons.mode_comment_outlined, size: 18),
              ],
            ),
          ],
        ),
      );
    }

    // Standard YouTube 16:9 Video Watch Card (Title + Description from Caption)
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: _buildMediaViewport(fit: BoxFit.cover, emptyLabel: 'YouTube Video (16:9)'),
        ),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title.isNotEmpty ? title : 'Video Title',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  CircleAvatar(
                    radius: 14,
                    backgroundColor: const Color(0xFFFF0000),
                    backgroundImage: widget.avatarUrl != null ? NetworkImage(widget.avatarUrl!) : null,
                    child: widget.avatarUrl == null ? const Icon(Icons.person, size: 14, color: Colors.white) : null,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(author, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: const Color(0xFFFF0000), borderRadius: BorderRadius.circular(16)),
                    child: const Text('Subscribe', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              if (desc.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    desc,
                    maxLines: _expandedCaption ? 30 : 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.4),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ── LinkedIn Preview ─────────────────────────────────────────────────────
  Widget _buildLinkedInPreview() {
    final author = _authorFor(SocialPlatform.linkedin);
    final title = _titleFor(SocialPlatform.linkedin);
    final caption = _captionFor(SocialPlatform.linkedin);

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: const Color(0xFF0A66C2).withValues(alpha: 0.16),
                backgroundImage: widget.avatarUrl != null ? NetworkImage(widget.avatarUrl!) : null,
                child: widget.avatarUrl == null ? const Icon(Icons.business_rounded, color: Color(0xFF0A66C2)) : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(author, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    Row(
                      children: [
                        Text('Just now · ', style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
                        Icon(Icons.public_rounded, size: 11, color: Theme.of(context).hintColor),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.more_horiz_rounded, size: 18),
            ],
          ),
          const SizedBox(height: 10),
          if (title.isNotEmpty) ...[
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
            const SizedBox(height: 4),
          ],
          Text(
            caption.isEmpty ? 'Write your LinkedIn post...' : caption,
            maxLines: _expandedCaption ? 40 : 5,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, height: 1.4),
          ),
          if (widget.mediaUrls.isNotEmpty) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: _buildMediaViewport(fit: BoxFit.cover, emptyLabel: 'LinkedIn Attachment'),
              ),
            ),
          ],
          const Divider(height: 20),
          const FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _FooterAction(icon: Icons.thumb_up_alt_outlined, label: 'Like'),
                SizedBox(width: 12),
                _FooterAction(icon: Icons.comment_outlined, label: 'Comment'),
                SizedBox(width: 12),
                _FooterAction(icon: Icons.repeat_rounded, label: 'Repost'),
                SizedBox(width: 12),
                _FooterAction(icon: Icons.send_outlined, label: 'Send'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Facebook Preview ─────────────────────────────────────────────────────
  Widget _buildFacebookPreview() {
    final author = _authorFor(SocialPlatform.facebook);
    final title = _titleFor(SocialPlatform.facebook);
    final caption = _captionFor(SocialPlatform.facebook);

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: const Color(0xFF1877F2).withValues(alpha: 0.16),
                backgroundImage: widget.avatarUrl != null ? NetworkImage(widget.avatarUrl!) : null,
                child: widget.avatarUrl == null ? const Icon(Icons.person, color: Color(0xFF1877F2)) : null,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(author, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    Row(
                      children: [
                        Text('Just now · ', style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
                        Icon(Icons.public, size: 11, color: Theme.of(context).hintColor),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.more_horiz_rounded),
            ],
          ),
          const SizedBox(height: 8),
          if (title.isNotEmpty) ...[
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
            const SizedBox(height: 4),
          ],
          Text(caption.isEmpty ? 'Write your Facebook post...' : caption, style: const TextStyle(fontSize: 13, height: 1.35)),
          if (widget.mediaUrls.isNotEmpty) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: AspectRatio(
                aspectRatio: _formatFor(SocialPlatform.facebook) == 'reel' ? 9 / 16 : 16 / 9,
                child: _buildMediaViewport(fit: BoxFit.cover, emptyLabel: 'Facebook Media'),
              ),
            ),
          ],
          const Divider(height: 18),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _FooterAction(icon: Icons.thumb_up_outlined, label: 'Like'),
              _FooterAction(icon: Icons.mode_comment_outlined, label: 'Comment'),
              _FooterAction(icon: Icons.share_outlined, label: 'Share'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMediaViewport({required BoxFit fit, required String emptyLabel}) {
    final urls = widget.mediaUrls;
    if (urls.isEmpty) {
      return Container(
        color: Colors.black87,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_resolvedMediaType == 'video' ? Icons.videocam_rounded : Icons.image_rounded, size: 38, color: Colors.white38),
              const SizedBox(height: 6),
              Text(emptyLabel, style: const TextStyle(color: Colors.white54, fontSize: 11.5, fontWeight: FontWeight.w500)),
            ],
          ),
        ),
      );
    }

    if (urls.length == 1) {
      return _SingleMediaItem(
        url: urls.first,
        thumbnailUrl: widget.thumbnailUrl,
        fit: fit,
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        Container(
          color: const Color(0xFF0E0E11),
          child: PageView.builder(
            itemCount: urls.length,
            onPageChanged: (i) => setState(() => _carouselIndex = i),
            itemBuilder: (_, i) => _SingleMediaItem(
              url: urls[i],
              thumbnailUrl: i == 0 ? widget.thumbnailUrl : null,
              fit: fit,
            ),
          ),
        ),
        Positioned(
          top: 10,
          right: 10,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.68), borderRadius: BorderRadius.circular(12)),
            child: Text(
              '${_carouselIndex + 1}/${urls.length}',
              style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }
}

class CompactMediaViewport extends StatelessWidget {
  const CompactMediaViewport({
    super.key,
    this.mediaUrl,
    this.thumbnailUrl,
    this.fit = BoxFit.cover,
  });

  final String? mediaUrl;
  final String? thumbnailUrl;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final target = (mediaUrl != null && mediaUrl!.trim().isNotEmpty)
        ? mediaUrl!.trim()
        : (thumbnailUrl != null && thumbnailUrl!.trim().isNotEmpty ? thumbnailUrl!.trim() : '');
    if (target.isEmpty) {
      return Container(
        color: Colors.black87,
        child: const Center(
          child: Icon(Icons.play_circle_outline_rounded, color: Colors.white54, size: 34),
        ),
      );
    }
    return _SingleMediaItem(url: target, thumbnailUrl: thumbnailUrl, fit: fit);
  }
}

class _SingleMediaItem extends StatefulWidget {
  const _SingleMediaItem({required this.url, this.thumbnailUrl, required this.fit});
  final String url;
  final String? thumbnailUrl;
  final BoxFit fit;

  static bool _isVideo(String u) {
    final l = Uri.tryParse(u)?.path.toLowerCase() ?? u.toLowerCase();
    return l.endsWith('.mp4') ||
        l.endsWith('.mov') ||
        l.endsWith('.webm') ||
        l.endsWith('.m4v') ||
        l.contains('/video/');
  }

  static String resolveMediaUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return trimmed;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) return trimmed;
    if (trimmed.startsWith('/uploads/') || trimmed.startsWith('uploads/')) {
      final path = trimmed.startsWith('/') ? trimmed : '/$trimmed';
      return '${AppConfig.apiBaseUrl}$path';
    }
    return trimmed;
  }

  @override
  State<_SingleMediaItem> createState() => _SingleMediaItemState();
}

class _SingleMediaItemState extends State<_SingleMediaItem> {
  VideoPlayerController? _controller;
  bool _initializing = false;
  bool _muted = false;
  bool _failed = false;

  String get _resolvedUrl => _SingleMediaItem.resolveMediaUrl(widget.url);
  bool get _isRemote => _resolvedUrl.startsWith('http://') || _resolvedUrl.startsWith('https://');
  bool get _isVideo => _SingleMediaItem._isVideo(_resolvedUrl);

  @override
  void initState() {
    super.initState();
    if (_isVideo) {
      _initVideo();
    }
  }

  @override
  void didUpdateWidget(covariant _SingleMediaItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _disposeController();
      if (_isVideo) _initVideo();
    }
  }

  Future<void> _initVideo() async {
    if (_initializing) return;
    _initializing = true;
    _failed = false;
    try {
      final url = _resolvedUrl;
      final ctrl = (!kIsWeb && !_isRemote)
          ? VideoPlayerController.file(File(url))
          : VideoPlayerController.networkUrl(Uri.parse(url));
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.setVolume(_muted ? 0 : 1);
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _controller = ctrl;
        _initializing = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _initializing = false;
          _failed = true;
        });
      }
    }
  }

  void _disposeController() {
    final c = _controller;
    _controller = null;
    if (c != null) c.dispose();
  }

  @override
  void dispose() {
    _disposeController();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final url = _resolvedUrl;
    final isLocal = !kIsWeb && !_isRemote;

    if (_isVideo) {
      final c = _controller;
      if (c != null && c.value.isInitialized) {
        final playing = c.value.isPlaying;
        return GestureDetector(
          onTap: () async {
            if (playing) {
              await c.pause();
            } else {
              await c.play();
            }
            if (mounted) setState(() {});
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              FittedBox(
                fit: widget.fit,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: c.value.size.width > 0 ? c.value.size.width : 1080,
                  height: c.value.size.height > 0 ? c.value.size.height : 1920,
                  child: VideoPlayer(c),
                ),
              ),
              if (!playing)
                const Center(
                  child: CircleAvatar(
                    radius: 24,
                    backgroundColor: Colors.black54,
                    child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 30),
                  ),
                ),
              Positioned(
                right: 10,
                bottom: 10,
                child: InkWell(
                  onTap: () async {
                    _muted = !_muted;
                    await c.setVolume(_muted ? 0 : 1);
                    if (mounted) setState(() {});
                  },
                  child: CircleAvatar(
                    radius: 14,
                    backgroundColor: Colors.black54,
                    child: Icon(
                      _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                      color: Colors.white,
                      size: 16,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      }

      final thumb = widget.thumbnailUrl != null ? _SingleMediaItem.resolveMediaUrl(widget.thumbnailUrl!) : null;
      return Stack(
        fit: StackFit.expand,
        children: [
          if (thumb != null && thumb.isNotEmpty)
            Image.network(thumb, fit: widget.fit, errorBuilder: (_, _, _) => Container(color: Colors.black87))
          else if (isLocal && VideoThumbnails.isLocalVideo(url))
            FutureBuilder<String?>(
              future: VideoThumbnails.frameFor(url),
              builder: (_, snap) {
                final frame = snap.data;
                if (frame != null && File(frame).existsSync()) {
                  return Image.file(File(frame), fit: widget.fit);
                }
                return Container(color: Colors.black87);
              },
            )
          else
            Container(color: Colors.black87),
          Center(
            child: CircleAvatar(
              radius: 24,
              backgroundColor: Colors.black54,
              child: _initializing && !_failed
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 30),
            ),
          ),
        ],
      );
    }

    if (isLocal && File(url).existsSync()) {
      return Image.file(
        File(url),
        fit: widget.fit,
        errorBuilder: (_, _, _) => Container(color: Colors.black87),
      );
    }
    return Image.network(
      url,
      fit: widget.fit,
      errorBuilder: (_, _, _) => Container(
        color: Colors.black87,
        child: const Center(child: Icon(Icons.broken_image_rounded, color: Colors.white38, size: 32)),
      ),
    );
  }
}

class _OverlayAction extends StatelessWidget {
  const _OverlayAction({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: Colors.white, size: 23),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w500)),
      ],
    );
  }
}

class _FooterAction extends StatelessWidget {
  const _FooterAction({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17, color: AppTheme.textSecondary),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
      ],
    );
  }
}
