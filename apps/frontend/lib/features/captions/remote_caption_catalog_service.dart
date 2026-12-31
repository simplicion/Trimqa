import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/network/api_client.dart';
import 'caption_catalog.dart';
import 'caption_template_apply.dart';
import 'studio_telemetry.dart';

/// A community-shared caption preset fetched from the backend manifest (`@handle` credit, JSON-only overrides).
class CommunityCaptionPreset {
  const CommunityCaptionPreset({
    required this.id,
    required this.name,
    required this.handle,
    required this.templateId,
    required this.overrides,
    this.likes = 0,
    this.isNew = false,
  });

  final String id;
  final String name;
  final String handle;
  final String templateId;
  final CaptionOverrides overrides;
  final int likes;
  final bool isNew;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'handle': handle,
    'templateId': templateId,
    'overrides': overrides.toJson(),
    'likes': likes,
    'isNew': isNew,
  };

  static CommunityCaptionPreset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim() ?? '';
    final name = raw['name']?.toString().trim() ?? '';
    final handle = raw['handle']?.toString().trim() ?? '';
    final templateId = raw['templateId']?.toString().trim() ?? '';
    if (id.isEmpty || name.isEmpty || templateId.isEmpty) return null;
    if (CaptionCatalog.byId(templateId) == null) return null;
    return CommunityCaptionPreset(
      id: id,
      name: name,
      handle: handle.isEmpty ? '@trimqa' : (handle.startsWith('@') ? handle : '@$handle'),
      templateId: templateId,
      overrides: CaptionOverrides.fromJson(raw['overrides']),
      likes: raw['likes'] is num ? (raw['likes'] as num).toInt() : 0,
      isNew: raw['isNew'] == true,
    );
  }
}

/// Fetches & caches remote caption template manifests & community presets from the Trimqa backend.
///
/// Mirrors Kalakar's #1 shipping moat (instant template updates without Play Store releases)
/// on top of native Flutter/Media3 rendering with zero offline crashes.
class RemoteCaptionCatalogService {
  RemoteCaptionCatalogService._();

  static const _cacheKey = 'trimqa_remote_caption_catalog_v1';

  /// Curated offline starter community presets shown even before the first network sync.
  static const List<CommunityCaptionPreset> starterCommunity = [
    CommunityCaptionPreset(
      id: 'comm_founder_clean',
      name: 'Founder Daily',
      handle: '@trimqa',
      templateId: 'FOUNDER_PUNCH',
      overrides: CaptionOverrides(colors: {'active': '#10B981'}),
      likes: 128,
      isNew: true,
    ),
    CommunityCaptionPreset(
      id: 'comm_hyderabad_tenglish',
      name: 'Deccan Pop',
      handle: '@trimqa',
      templateId: 'SOUTHERN_BOLD',
      overrides: CaptionOverrides(colors: {'active': '#38BDF8'}),
      likes: 94,
      isNew: true,
    ),
    CommunityCaptionPreset(
      id: 'comm_mumbai_reels',
      name: 'Saffron Punch',
      handle: '@trimqa',
      templateId: 'MUMBAI_STUDIO',
      overrides: CaptionOverrides(colors: {'active': '#FB923C'}),
      likes: 112,
    ),
    CommunityCaptionPreset(
      id: 'comm_midnight_minimal',
      name: 'Midnight Clean',
      handle: '@trimqa',
      templateId: 'LIQUID_GLASS',
      overrides: CaptionOverrides(colors: {'active': '#E0F2FE'}),
      likes: 87,
    ),
    CommunityCaptionPreset(
      id: 'comm_cinema_story',
      name: 'Storyteller Bar',
      handle: '@trimqa',
      templateId: 'CINEMA_BAR',
      overrides: CaptionOverrides(textCase: 'none'),
      likes: 76,
    ),
    CommunityCaptionPreset(
      id: 'comm_dev_notes',
      name: 'Builder Log',
      handle: '@trimqa',
      templateId: 'SCRIBBLE_MONO',
      overrides: CaptionOverrides(colors: {'active': '#A78BFA'}),
      likes: 65,
      isNew: true,
    ),
  ];

  static Future<List<CommunityCaptionPreset>> loadCached() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null || raw.isEmpty) return starterCommunity;
      final parsed = jsonDecode(raw);
      final items = parsed is Map ? parsed['community'] : parsed;
      if (items is! List) return starterCommunity;
      final out = items.map(CommunityCaptionPreset.fromJson).whereType<CommunityCaptionPreset>().toList();
      return out.isEmpty ? starterCommunity : out;
    } catch (_) {
      return starterCommunity;
    }
  }

  static Future<List<CommunityCaptionPreset>> sync(ApiClient? api, {String sort = 'popular'}) async {
    final fallback = await loadCached();
    if (api == null) return fallback;
    final sw = Stopwatch()..start();
    try {
      final res = await api.get('/api/v1/social-media/caption-templates?sort=${Uri.encodeQueryComponent(sort)}');
      final raw = res['community'];
      if (raw is! List) return fallback;
      final parsed = raw.map(CommunityCaptionPreset.fromJson).whereType<CommunityCaptionPreset>().toList();
      if (parsed.isEmpty) return fallback;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, jsonEncode({'community': parsed.map((e) => e.toJson()).toList()}));
      sw.stop();
      StudioTelemetry.record('community_catalog.sync', {'count': parsed.length, 'sort': sort, 'ms': sw.elapsedMilliseconds});
      return parsed;
    } catch (e) {
      sw.stop();
      StudioTelemetry.recordError('community_catalog.sync', e, null, {'sort': sort, 'ms': sw.elapsedMilliseconds});
      return fallback;
    }
  }

  static Future<CommunityCaptionPreset?> publish(
    ApiClient api, {
    required String name,
    required String handle,
    required String templateId,
    required CaptionOverrides overrides,
  }) async {
    final res = await api.post(
      '/api/v1/social-media/caption-templates',
      body: {
        'name': name,
        'handle': handle,
        'templateId': templateId,
        'overrides': overrides.toJson(),
      },
    );
    final preset = CommunityCaptionPreset.fromJson(res['preset']);
    StudioTelemetry.record('community_catalog.publish', {'templateId': templateId, 'ok': preset != null});
    return preset;
  }
}
