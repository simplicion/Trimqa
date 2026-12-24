import '../../../core/network/api_client.dart';
import '../models/video_agent_models.dart';

class VideoAgentApi {
  VideoAgentApi(this._client);

  final ApiClient _client;
  static const _base = '/api/v1/video-agent';

  Future<VideoAgentAccountsSnapshot> fetchAccounts() async {
    final json = await _client.get('$_base/accounts');
    return VideoAgentAccountsSnapshot.fromJson(json);
  }

  Future<VideoAgentAuthSession> startAuth(VideoAgentProvider provider) async {
    final json = await _client.post('$_base/accounts/${provider.apiValue}/auth/start');
    return VideoAgentAuthSession.fromJson(json);
  }

  Future<VideoAgentAccount> completeAuth({
    required VideoAgentProvider provider,
    required String sessionId,
    required String authCode,
    String? accountLabel,
  }) async {
    final json = await _client.post(
      '$_base/accounts/${provider.apiValue}/auth/complete',
      body: {
        'sessionId': sessionId,
        'authCode': authCode,
        if (accountLabel != null && accountLabel.trim().isNotEmpty) 'accountLabel': accountLabel.trim(),
      },
    );
    return VideoAgentAccount.fromJson(Map<String, dynamic>.from(json['account'] as Map));
  }

  Future<VideoAgentAccount> connectApiKey({
    required VideoAgentProvider provider,
    required String apiKey,
    String? accountLabel,
  }) async {
    final json = await _client.post(
      '$_base/accounts/${provider.apiValue}/api-key',
      body: {
        'apiKey': apiKey.trim(),
        if (accountLabel != null && accountLabel.trim().isNotEmpty) 'accountLabel': accountLabel.trim(),
      },
    );
    return VideoAgentAccount.fromJson(Map<String, dynamic>.from(json['account'] as Map));
  }

  Future<VideoAgentAccount> setDefault(VideoAgentProvider provider) async {
    final json = await _client.patch('$_base/accounts/${provider.apiValue}/default');
    return VideoAgentAccount.fromJson(Map<String, dynamic>.from(json['account'] as Map));
  }

  Future<VideoAgentAccount> disconnect(VideoAgentProvider provider) async {
    final json = await _client.delete('$_base/accounts/${provider.apiValue}');
    return VideoAgentAccount.fromJson(Map<String, dynamic>.from(json['account'] as Map));
  }

  Future<VideoRenderJob> createJob({
    required String prompt,
    VideoAgentProvider? provider,
    Map<String, dynamic>? instructions,
    String? projectId,
    String? calendarPieceId,
    List<String>? skillIds,
  }) async {
    final json = await _client.post(
      '$_base/jobs',
      body: {
        'prompt': prompt.trim(),
        if (provider != null) 'provider': provider.apiValue,
        'instructions': ?instructions,
        'projectId': ?projectId,
        'calendarPieceId': ?calendarPieceId,
        if (skillIds != null && skillIds.isNotEmpty) 'skillIds': skillIds,
      },
    );
    return VideoRenderJob.fromJson(Map<String, dynamic>.from(json['job'] as Map));
  }

  Future<VideoSkillsCatalog> listSkills({String? search, String? category}) async {
    final json = await _client.get(
      '$_base/skills',
      query: {
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        if (category != null && category.trim().isNotEmpty) 'category': category.trim(),
      },
    );
    return VideoSkillsCatalog.fromJson(json);
  }

  Future<VideoAgentSkill> createCustomSkill({
    required String name,
    required String description,
    required String instructionsMd,
    List<String> tags = const [],
  }) async {
    final json = await _client.post(
      '$_base/skills',
      body: {
        'name': name.trim(),
        'description': description.trim(),
        'instructionsMd': instructionsMd.trim(),
        'tags': tags,
      },
    );
    return VideoAgentSkill.fromJson(Map<String, dynamic>.from(json['skill'] as Map));
  }

  Future<void> deleteCustomSkill(String skillId) async {
    await _client.delete('$_base/skills/$skillId');
  }

  Future<VideoRenderJob> reviseJob({
    required String parentJobId,
    required String prompt,
    Map<String, dynamic>? instructions,
  }) async {
    final json = await _client.post(
      '$_base/jobs/$parentJobId/revise',
      body: {
        'prompt': prompt.trim(),
        'instructions': ?instructions,
      },
    );
    return VideoRenderJob.fromJson(Map<String, dynamic>.from(json['job'] as Map));
  }

  Future<List<VideoRenderJob>> listJobs({int limit = 25}) async {
    final json = await _client.get('$_base/jobs', query: {'limit': limit});
    final list = (json['jobs'] as List?) ?? const [];
    return list
        .whereType<Map>()
        .map((e) => VideoRenderJob.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<VideoRenderJob> getJob(String jobId) async {
    final json = await _client.get('$_base/jobs/$jobId');
    return VideoRenderJob.fromJson(Map<String, dynamic>.from(json['job'] as Map));
  }

  Future<VideoRenderJob> cancelJob(String jobId) async {
    final json = await _client.post('$_base/jobs/$jobId/cancel');
    return VideoRenderJob.fromJson(Map<String, dynamic>.from(json['job'] as Map));
  }

  Future<void> deleteJob(String jobId) async {
    await _client.delete('$_base/jobs/$jobId');
  }
}
