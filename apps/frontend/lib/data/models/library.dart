import '../../core/util/json.dart';

/// A brand-voice content idea (`POST /brand-voice/:projectId/ideas`).
class ContentIdea {
  ContentIdea({required this.title, this.hook, this.caption, this.platform, this.pillar});
  final String title;
  final String? hook;
  final String? caption;
  final String? platform;
  final String? pillar;

  factory ContentIdea.fromJson(Json j) => ContentIdea(
        title: jStr(j['title']) ?? jStr(j['headline']) ?? '',
        hook: jStr(j['hook']),
        caption: jStr(j['caption']) ?? jStr(j['content']),
        platform: jStr(j['platform']),
        pillar: jStr(j['pillar']),
      );
}
