import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/media/gallery_saver.dart';
import '../models/video_agent_models.dart';

/// Downloads a rendered R2 MP4 and saves it into the device gallery via [GallerySaver].
Future<void> downloadVideoToGallery(BuildContext context, VideoRenderJob job) async {
  final url = job.outputVideoUrl;
  if (url == null || url.isEmpty) return;

  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.showSnackBar(const SnackBar(content: Text('Downloading video to device...')));

  try {
    final dir = await getTemporaryDirectory();
    final fileName = 'trimqa_2d_${job.id.substring(0, 8)}.mp4';
    final savePath = '${dir.path}/$fileName';
    await Dio().download(url, savePath);
    final ok = await GallerySaver.saveVideo(savePath, name: fileName);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok ? 'Saved to your phone gallery!' : 'Downloaded to device storage.'),
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Download failed: $e')),
      );
    }
  }
}

/// Navigates straight to the multi-platform post composer (Instagram, YouTube, Facebook, LinkedIn)
/// prefilled with the rendered R2 MP4.
void openSocialPostWithVideo(BuildContext context, VideoRenderJob job, {String? projectId}) {
  final url = job.outputVideoUrl;
  if (url == null || url.isEmpty) return;

  final query = projectId != null && projectId.isNotEmpty ? '?projectId=${Uri.encodeComponent(projectId)}' : '';
  context.push(
    '/posts/new$query',
    extra: <String, dynamic>{
      'mediaUrls': <String>[url],
      'mediaType': 'video',
      'content': job.prompt,
      if (job.outputThumbnailUrl != null) 'thumbnailUrl': job.outputThumbnailUrl,
    },
  );
}
