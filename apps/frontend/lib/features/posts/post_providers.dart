import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../data/models/social_post.dart';

class PostQuery {
  PostQuery({required this.projectId, this.status, this.from, this.to});
  final String projectId;
  final String? status;
  final DateTime? from;
  final DateTime? to;

  @override
  bool operator ==(Object other) =>
      other is PostQuery &&
      other.projectId == projectId &&
      other.status == status &&
      other.from == from &&
      other.to == to;

  @override
  int get hashCode => Object.hash(projectId, status, from, to);
}

final projectPostsProvider = FutureProvider.autoDispose.family<List<SocialPost>, PostQuery>((ref, q) {
  return ref.watch(socialApiProvider).listPosts(
        projectId: q.projectId,
        status: q.status,
        from: q.from,
        to: q.to,
      );
});

final postDetailProvider = FutureProvider.autoDispose.family<SocialPost, String>((ref, id) {
  return ref.watch(socialApiProvider).getPost(id);
});

extension PostRefresh on WidgetRef {
  /// Reloads everything a post write can change.
  void refreshPost(String postId, {String? projectId}) {
    invalidate(postDetailProvider(postId));
    invalidate(projectPostsProvider);
  }
}
