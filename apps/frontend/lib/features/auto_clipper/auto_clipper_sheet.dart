import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/native_engine/media_engine_service.dart';
import '../../core/network/api_client.dart';
import '../../core/providers.dart';
import '../../core/routing/app_navigation.dart';
import '../../core/storage/key_value_store.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/vault_item.dart';
import '../library/vault_provider.dart';
import '../projects/project_provider.dart';

class AutoKeeperJobState {
  const AutoKeeperJobState({
    this.isRunning = false,
    this.jobId,
    this.progress = 0,
    this.stepIndex = 0,
    this.statusText = '',
    this.error,
    this.shorts = const [],
    this.aspectRatio = '9:16',
    this.targetDurationSec = 45,
  });

  final bool isRunning;
  final String? jobId;
  final int progress;
  final int stepIndex;
  final String statusText;
  final String? error;
  final List<Map<String, dynamic>> shorts;
  final String aspectRatio;
  final int targetDurationSec;

  AutoKeeperJobState copyWith({
    bool? isRunning,
    String? jobId,
    bool clearJobId = false,
    int? progress,
    int? stepIndex,
    String? statusText,
    String? error,
    bool clearError = false,
    List<Map<String, dynamic>>? shorts,
    String? aspectRatio,
    int? targetDurationSec,
  }) {
    return AutoKeeperJobState(
      isRunning: isRunning ?? this.isRunning,
      jobId: clearJobId ? null : (jobId ?? this.jobId),
      progress: progress ?? this.progress,
      stepIndex: stepIndex ?? this.stepIndex,
      statusText: statusText ?? this.statusText,
      error: clearError ? null : (error ?? this.error),
      shorts: shorts ?? this.shorts,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      targetDurationSec: targetDurationSec ?? this.targetDurationSec,
    );
  }
}

/// Persists & polls Auto Clipper background jobs across sheet close / app minimize / restart,
/// updating device notifications continuously until completion.
class AutoKeeperJobNotifier extends StateNotifier<AutoKeeperJobState> {
  AutoKeeperJobNotifier(this._ref) : super(const AutoKeeperJobState()) {
    unawaited(_restoreActiveJob());
  }

  static const _jobStorageKey = 'auto_keeper_active_job_v1';
  final Ref _ref;
  Timer? _pollTimer;

  KeyValueStore get _store => _ref.read(keyValueStoreProvider);
  ApiClient get _api => _ref.read(apiClientProvider);

  Future<void> _restoreActiveJob() async {
    try {
      final raw = await _store.read(_jobStorageKey);
      if (raw == null || raw.isEmpty) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final jobId = data['jobId']?.toString();
      if (jobId == null || jobId.isEmpty) return;
      state = state.copyWith(
        isRunning: true,
        jobId: jobId,
        aspectRatio: data['aspectRatio']?.toString() ?? '9:16',
        targetDurationSec: (data['targetDurationSec'] as num?)?.toInt() ?? 45,
        statusText: 'Resuming Auto Clipper job in background...',
      );
      _startPolling(jobId);
    } catch (_) {}
  }

  Future<void> _saveActiveJob(String jobId, {required String aspectRatio, required int targetDurationSec}) async {
    try {
      await _store.write(
        _jobStorageKey,
        jsonEncode({
          'jobId': jobId,
          'aspectRatio': aspectRatio,
          'targetDurationSec': targetDurationSec,
        }),
      );
    } catch (_) {}
  }

  Future<void> _clearSavedJob() async {
    try {
      await _store.delete(_jobStorageKey);
    } catch (_) {}
  }

  void resetResults() {
    _pollTimer?.cancel();
    unawaited(_clearSavedJob());
    state = const AutoKeeperJobState();
  }

  Future<void> startJob({
    String? url,
    String? localVideoPath,
    String? localVideoName,
    required int clipCount,
    required int targetDurationSec,
    required String aspectRatio,
    required String subtitleStyle,
    required String musicMood,
    required bool includeMotionGraphics,
  }) async {
    _pollTimer?.cancel();
    state = AutoKeeperJobState(
      isRunning: true,
      progress: localVideoPath != null ? 5 : 10,
      stepIndex: 0,
      statusText: localVideoPath != null
          ? 'Uploading video from device...'
          : 'Queueing Auto Clipper extraction...',
      aspectRatio: aspectRatio,
      targetDurationSec: targetDurationSec,
    );

    unawaited(MediaEngineService.showTaskProgressNotification(
      title: 'Auto Clipper',
      text: state.statusText,
      progressPercent: state.progress,
    ));

    try {
      String? localServerPath;
      if (localVideoPath != null) {
        final form = FormData.fromMap({
          'video': await MultipartFile.fromFile(
            localVideoPath,
            filename: localVideoName ?? 'video.mp4',
          ),
        });
        final uploadRes = await _api.postForm(
          '/api/v1/media-editor/ingest/upload',
          form,
          onProgress: (sent, total) {
            if (total <= 0) return;
            final pct = ((sent / total) * 35).round().clamp(5, 35);
            state = state.copyWith(
              progress: pct,
              statusText: 'Uploading video ($pct%)...',
            );
            unawaited(MediaEngineService.showTaskProgressNotification(
              title: 'Auto Clipper',
              text: 'Uploading source video ($pct%)',
              progressPercent: pct,
            ));
          },
        );
        localServerPath = uploadRes['localPath']?.toString();
        if (localServerPath == null || localServerPath.isEmpty) {
          throw StateError('Uploaded file path was not returned by server.');
        }
      }

      // Always queue asynchronously (sync: false) so long renders never hit socket timeouts.
      final res = await _api.post(
        '/api/v1/media-editor/ingest/auto-clip',
        body: {
          if (localServerPath != null) 'localPath': localServerPath else 'url': url,
          'maxShorts': clipCount,
          'targetShortDurationSec': targetDurationSec,
          'aspectRatio': aspectRatio,
          'subtitleStyle': subtitleStyle,
          'backgroundMusic': musicMood,
          'includeMotionGraphics': includeMotionGraphics,
          'sync': false,
        },
      );

      if (res['success'] != true) {
        throw StateError('${res['message'] ?? 'Failed to start Auto Clipper job.'}');
      }

      final ticket = res['ticket'];
      final jobId = ticket is Map ? ticket['id']?.toString() : null;
      if (jobId != null && jobId.isNotEmpty) {
        await _saveActiveJob(jobId, aspectRatio: aspectRatio, targetDurationSec: targetDurationSec);
        state = state.copyWith(
          jobId: jobId,
          progress: 40,
          stepIndex: 1,
          statusText: 'Transcribing and finding high-retention clips...',
        );
        unawaited(MediaEngineService.showTaskProgressNotification(
          title: 'Auto Clipper',
          text: 'Processing clips in background...',
          progressPercent: 40,
        ));
        _startPolling(jobId);
        return;
      }

      // Synchronous fallback payload handling if server completed immediately
      final result = res['result'] as Map<String, dynamic>?;
      final shorts = (result?['shorts'] as List?)
              ?.whereType<Map>()
              .map((m) => m.cast<String, dynamic>())
              .toList() ??
          const <Map<String, dynamic>>[];
      await _finishWithShorts(shorts, targetDurationSec, aspectRatio);
    } catch (e) {
      final msg = formatAutoKeeperError(e);
      state = state.copyWith(
        isRunning: false,
        error: msg,
        statusText: msg,
      );
      unawaited(MediaEngineService.notifyTaskCompleteNotification(
        title: 'Auto Clipper failed',
        text: msg,
        isError: true,
      ));
    }
  }

  void _startPolling(String jobId) {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      await _pollOnce(jobId);
    });
  }

  Future<void> _pollOnce(String jobId) async {
    try {
      final res = await _api.get('/api/v1/media-editor/ingest/jobs/${Uri.encodeComponent(jobId)}');
      final job = (res['job'] as Map?)?.cast<String, dynamic>();
      if (job == null) return;
      final status = '${job['status'] ?? ''}';
      final rawPct = (job['progress'] as num?)?.toInt() ?? state.progress;
      final pct = rawPct.clamp(10, 99);
      final stepIdx = pct < 35 ? 0 : pct < 60 ? 1 : pct < 85 ? 2 : 3;

      if (status == 'completed') {
        _pollTimer?.cancel();
        await _clearSavedJob();
        final result = (job['result'] as Map?)?.cast<String, dynamic>();
        final shorts = (result?['shorts'] as List?)
                ?.whereType<Map>()
                .map((m) => m.cast<String, dynamic>())
                .toList() ??
            const <Map<String, dynamic>>[];
        await _finishWithShorts(shorts, state.targetDurationSec, state.aspectRatio);
      } else if (status == 'failed') {
        _pollTimer?.cancel();
        await _clearSavedJob();
        final err = formatAutoKeeperError(job['error'] ?? 'Auto Clipper job failed.');
        state = state.copyWith(isRunning: false, error: err, clearJobId: true);
        unawaited(MediaEngineService.notifyTaskCompleteNotification(
          title: 'Auto Clipper failed',
          text: err,
          isError: true,
        ));
      } else {
        final label = stepIdx == 0
            ? 'Harvesting video & audio...'
            : stepIdx == 1
                ? 'Transcribing speech...'
                : stepIdx == 2
                    ? 'Scoring speech peaks & retention moments...'
                    : 'Compiling cropped clips & subtitles...';
        state = state.copyWith(progress: pct, stepIndex: stepIdx, statusText: label);
        unawaited(MediaEngineService.showTaskProgressNotification(
          title: 'Auto Clipper ($pct%)',
          text: label,
          progressPercent: pct,
        ));
      }
    } catch (_) {
      // Transient network drops keep polling smoothly on next tick.
    }
  }

  Future<void> _finishWithShorts(
    List<Map<String, dynamic>> shorts,
    int targetDurationSec,
    String aspectRatio,
  ) async {
    for (final s in shorts) {
      final title = s['title']?.toString() ?? 'Auto Clipper Clip';
      final localPath = s['videoPath']?.toString() ?? s['videoUrl']?.toString();
      final durSec = (s['durationSec'] as num?)?.toInt() ?? targetDurationSec;
      await _ref.read(vaultItemsProvider.notifier).addItem(
            name: title,
            type: VaultItemType.video,
            localPath: localPath,
            durationMs: durSec * 1000,
            tags: ['auto-keeper', aspectRatio, 'short'],
          );
    }
    state = state.copyWith(
      isRunning: false,
      progress: 100,
      stepIndex: 3,
      shorts: shorts,
      clearJobId: true,
      clearError: true,
      statusText: '${shorts.length} clip(s) ready',
    );
    unawaited(MediaEngineService.notifyTaskCompleteNotification(
      title: 'Auto Clipper Complete',
      text: '${shorts.length} clip(s) ready in Library & Auto Clipper.',
    ));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }
}

final autoKeeperJobProvider =
    StateNotifierProvider<AutoKeeperJobNotifier, AutoKeeperJobState>(
  (ref) => AutoKeeperJobNotifier(ref),
);

String formatAutoKeeperError(dynamic err) {
  if (err == null) return 'An unexpected error occurred.';
  var str = err.toString();
  final match = RegExp(r'ApiException\([^)]+\):\s*(.*)', dotAll: true).firstMatch(str);
  if (match != null && match.group(1) != null) {
    str = match.group(1)!.trim();
  }
  if (str.startsWith('Exception:')) {
    str = str.substring(10).trim();
  }
  final lower = str.toLowerCase();
  if (lower.contains('not a bot') ||
      lower.contains('confirm you') ||
      lower.contains('verification') ||
      lower.contains('502')) {
    return "This platform restricted link access on cloud servers. Please tap 'Upload Video from Device' below for 100% reliability.";
  }
  if (lower.contains('socketexception') || lower.contains('connection aborted')) {
    return 'Network interrupted during upload. Please verify your connection and retry.';
  }
  if (str.contains('/node_modules/') || str.contains('exit code 1')) {
    return "Unable to process this video from the link. Please tap 'Upload Video from Device' below.";
  }
  return str;
}

/// Opens Auto-Clipper Studio modal sheet (Plan gated: Creator ₹1,000 / Pro ₹1,500).
void showAutoClipperStudioSheet(BuildContext context, {String? projectId, String? initialUrl}) {
  showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.85,
        child: AutoClipperStudioSheet(projectId: projectId, initialUrl: initialUrl),
      ),
    ),
  );
}

class AutoClipperComingSoonView extends StatelessWidget {
  const AutoClipperComingSoonView({super.key, this.asSheet = false});
  final bool asSheet;

  @override
  Widget build(BuildContext context) {
    final content = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppTheme.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: AppTheme.warning.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AppTheme.warning.withValues(alpha: 0.35)),
                  ),
                  child: Icon(Icons.movie_filter_rounded, size: 32, color: AppTheme.warning),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.warning.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppTheme.warning.withValues(alpha: 0.45)),
                  ),
                  child: Text(
                    'COMING SOON',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: AppTheme.warning,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Auto Clipper',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Text(
                  'Turn long videos into viral vertical clips with AI hook detection, smart reframing, and auto-captions — launching soon.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, height: 1.45, color: AppTheme.textSecondary),
                ),
                if (asSheet || Navigator.of(context).canPop()) ...[
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Got it'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (asSheet) {
      return SafeArea(child: SingleChildScrollView(child: content));
    }
    return content;
  }
}

class AutoClipperStudioSheet extends ConsumerStatefulWidget {
  const AutoClipperStudioSheet({super.key, this.projectId, this.initialUrl});
  final String? projectId;
  final String? initialUrl;

  @override
  ConsumerState<AutoClipperStudioSheet> createState() => _AutoClipperStudioSheetState();
}

class _AutoClipperStudioSheetState extends ConsumerState<AutoClipperStudioSheet> {
  late final TextEditingController _urlController;
  Timer? _debounce;

  // Customization Options
  int _clipCount = 3;
  int _targetDurationSec = 45;
  String _aspectRatio = '9:16';
  String _subtitleStyle = 'bold-yellow';
  String _musicMood = 'upbeat';
  bool _includeMotionGraphics = true;

  // Local Form State
  bool _fetchingMeta = false;
  String? _error;
  Map<String, dynamic>? _metadata;
  String? _localVideoPath;
  String? _localVideoName;

  final List<String> _processingSteps = [
    'Preparing your audio & video...',
    'Transcribing speech...',
    'Finding top highlights & hooks...',
    'Creating cropped clips & captions...',
  ];

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl ?? '');
    if (widget.initialUrl != null && widget.initialUrl!.isNotEmpty) {
      _fetchMetadata();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pickLocalVideo() async {
    try {
      final picker = ImagePicker();
      final file = await picker.pickVideo(source: ImageSource.gallery);
      if (file != null) {
        setState(() {
          _localVideoPath = file.path;
          _localVideoName = file.name;
          _urlController.clear();
          _metadata = null;
          _error = null;
        });
      }
    } catch (e) {
      setState(() => _error = 'Could not select video: $e');
    }
  }

  void _onUrlChanged(String raw) {
    if (_error != null) {
      setState(() => _error = null);
    }
    _debounce?.cancel();
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      setState(() => _metadata = null);
      return;
    }
    if (trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.contains('.')) {
      _debounce = Timer(const Duration(milliseconds: 550), _fetchMetadata);
    }
  }

  Future<void> _fetchMetadata() async {
    final rawUrl = _urlController.text.trim();
    if (rawUrl.isEmpty) return;

    if (!rawUrl.startsWith('http://') && !rawUrl.startsWith('https://')) {
      if (!rawUrl.contains('.')) {
        setState(() => _error = 'Please enter a valid video URL.');
        return;
      }
    }
    if (rawUrl.endsWith('...') || rawUrl == 'http://' || rawUrl == 'https://') {
      return;
    }

    setState(() {
      _fetchingMeta = true;
      _error = null;
      _metadata = null;
    });

    try {
      final client = ref.read(apiClientProvider);
      final res = await client.get('/api/v1/media-editor/ingest/metadata?url=${Uri.encodeComponent(rawUrl)}');
      if (!mounted) return;
      if (res['success'] == true && res['metadata'] != null) {
        setState(() {
          _metadata = Map<String, dynamic>.from(res['metadata'] as Map);
          _fetchingMeta = false;
        });
      } else {
        setState(() {
          _error = formatAutoKeeperError(res['message'] ?? 'Unable to resolve video details.');
          _fetchingMeta = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = formatAutoKeeperError(e);
        _fetchingMeta = false;
      });
    }
  }

  Future<void> _runAutoKeeper() async {
    final url = _urlController.text.trim();
    if (url.isEmpty && _localVideoPath == null) {
      setState(() => _error = 'Please enter a video URL or select a video from your device.');
      return;
    }
    setState(() => _error = null);
    await ref.read(autoKeeperJobProvider.notifier).startJob(
          url: url.isNotEmpty ? url : null,
          localVideoPath: _localVideoPath,
          localVideoName: _localVideoName,
          clipCount: _clipCount,
          targetDurationSec: _targetDurationSec,
          aspectRatio: _aspectRatio,
          subtitleStyle: _subtitleStyle,
          musicMood: _musicMood,
          includeMotionGraphics: _includeMotionGraphics,
        );
  }

  void _postDirectlyToPlatforms(Map<String, dynamic> short) {
    final activeProject = ref.read(activeProjectProvider).valueOrNull;
    final projId = widget.projectId ?? activeProject?.id ?? '';
    final title = short['title']?.toString() ?? 'Auto Clipper Clip';
    final hook = short['hookText']?.toString() ?? '';
    final videoMedia = short['videoUrl']?.toString() ?? short['videoPath']?.toString() ?? '';

    final prefill = {
      'title': title,
      'content': '$hook\n\n#Shorts #Reels #Growth',
      'hook': hook,
      'mediaUrls': [videoMedia],
      'platforms': ['instagram', 'youtube', 'facebook', 'linkedin'],
    };

    Navigator.of(context).pop();

    context.push(
      '/posts/new${projId.isNotEmpty ? '?projectId=$projId' : ''}',
      extra: prefill,
    );
  }

  void _openInVideoStudio(Map<String, dynamic> short) {
    final router = GoRouter.maybeOf(context);
    Navigator.of(context).pop();
    navigateToAppRoute(context, '/studio', router: router);
  }

  @override
  Widget build(BuildContext context) {
    final jobState = ref.watch(autoKeeperJobProvider);
    final activeError = _error ?? jobState.error;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: AppTheme.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [AppTheme.primary, AppTheme.accent],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.movie_filter_rounded, color: Colors.white, size: 20),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Auto Clipper',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 16),

          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: jobState.isRunning
                  ? _buildProcessingView(jobState)
                  : jobState.shorts.isNotEmpty
                      ? _buildResultsView(jobState.shorts)
                      : _buildInputAndCustomizationView(activeError),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputAndCustomizationView(String? activeError) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: AppTheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.primary.withValues(alpha: 0.3)),
            ),
            child: Text(
              'All platforms supported',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.primary),
            ),
          ),
        ),
        const SizedBox(height: 14),

        // Clean URL Input with automatic debounced search (no link/paste/search icons)
        TextField(
          controller: _urlController,
          onChanged: _onUrlChanged,
          decoration: InputDecoration(
            labelText: 'Video URL',
            hintText: 'Enter video URL (all platforms supported)',
            suffixIcon: _fetchingMeta
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : null,
          ),
          onSubmitted: (_) => _fetchMetadata(),
        ),
        const SizedBox(height: 8),

        if (_localVideoPath == null)
          OutlinedButton.icon(
            onPressed: _pickLocalVideo,
            icon: Icon(Icons.file_upload_outlined, size: 16, color: AppTheme.primary),
            label: Text('Upload Video from Device', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.primary)),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
              side: BorderSide(color: AppTheme.primary.withValues(alpha: 0.4)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                Icon(Icons.video_file_rounded, color: AppTheme.primary, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_localVideoName ?? 'Selected Video', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text('Ready for background Auto Clipper processing', style: TextStyle(color: AppTheme.textSecondary, fontSize: 10)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 16),
                  onPressed: () => setState(() { _localVideoPath = null; _localVideoName = null; }),
                ),
              ],
            ),
          ),

        if (_metadata != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Row(
              children: [
                if (_metadata!['thumbnail'] != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(
                      _metadata!['thumbnail'].toString(),
                      width: 72,
                      height: 52,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) => Container(
                        width: 72,
                        height: 52,
                        color: AppTheme.surfaceElevated,
                        child: const Icon(Icons.movie_rounded, color: Colors.white54),
                      ),
                    ),
                  )
                else
                  Container(
                    width: 72,
                    height: 52,
                    decoration: BoxDecoration(color: AppTheme.surfaceElevated, borderRadius: BorderRadius.circular(8)),
                    child: const Icon(Icons.video_collection_rounded, color: Colors.white54),
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _metadata!['title']?.toString() ?? 'Video Ready',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(Icons.timer_outlined, size: 13, color: AppTheme.textSecondary),
                          const SizedBox(width: 4),
                          Text(
                            '${(_metadata!['durationSeconds'] as num?)?.toInt() ?? 0}s duration',
                            style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],

        if (activeError != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.error.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.error.withValues(alpha: 0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.error_outline_rounded, color: AppTheme.error, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(activeError, style: TextStyle(color: AppTheme.error, fontSize: 12, height: 1.35)),
                    ),
                  ],
                ),
                if (activeError.contains('Upload Video') || activeError.contains('Device')) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _pickLocalVideo,
                      icon: const Icon(Icons.upload_file_rounded, size: 16),
                      label: const Text('Upload Video File Instead', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],

        const SizedBox(height: 18),
        const Text('CUSTOMIZATION CONTROLS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white54, letterSpacing: 0.8)),
        const SizedBox(height: 12),

        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Number of Shorts:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [1, 2, 3, 5].map((cnt) {
                  final isSel = _clipCount == cnt;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('$cnt ${cnt == 1 ? "Clip" : "Clips"}'),
                      selected: isSel,
                      onSelected: (_) => setState(() => _clipCount = cnt),
                      selectedColor: AppTheme.primary,
                      labelStyle: TextStyle(
                        fontSize: 11,
                        fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
                        color: isSel ? Colors.white : AppTheme.textSecondary,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Clip Duration:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _durationChip(30, '< 30s Hook'),
                  const SizedBox(width: 6),
                  _durationChip(45, '45s Standard'),
                  const SizedBox(width: 6),
                  _durationChip(60, '60s Deep Dive'),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Format / Aspect:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _aspectChip('9:16', '9:16 Vertical', Icons.phone_android_rounded),
                  const SizedBox(width: 6),
                  _aspectChip('1:1', '1:1 Square', Icons.crop_square_rounded),
                  const SizedBox(width: 6),
                  _aspectChip('16:9', '16:9 Wide', Icons.tv_rounded),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Subtitles Style:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 4),
            DropdownButton<String>(
              isExpanded: true,
              value: _subtitleStyle,
              dropdownColor: AppTheme.surfaceElevated,
              underline: const SizedBox.shrink(),
              style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600),
              items: const [
                DropdownMenuItem(value: 'bold-yellow', child: Text('Punchy Bold Yellow')),
                DropdownMenuItem(value: 'clean-modern', child: Text('Clean Modern')),
                DropdownMenuItem(value: 'minimal', child: Text('Minimalist Glass')),
                DropdownMenuItem(value: 'none', child: Text('No Subtitles')),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _subtitleStyle = v);
              },
            ),
          ],
        ),
        const SizedBox(height: 12),

        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Background Music:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 4),
            DropdownButton<String>(
              isExpanded: true,
              value: _musicMood,
              dropdownColor: AppTheme.surfaceElevated,
              underline: const SizedBox.shrink(),
              style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600),
              items: const [
                DropdownMenuItem(value: 'upbeat', child: Text('Upbeat Energy')),
                DropdownMenuItem(value: 'lo-fi', child: Text('Lofi Chill')),
                DropdownMenuItem(value: 'cinematic', child: Text('Cinematic Drama')),
                DropdownMenuItem(value: 'ambient', child: Text('Ambient Soft')),
                DropdownMenuItem(value: 'none', child: Text('No Music')),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _musicMood = v);
              },
            ),
          ],
        ),
        const SizedBox(height: 8),

        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('AI Director Motion Cards', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          subtitle: Text('Auto-inject animated metric cards & concept highlights', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
          value: _includeMotionGraphics,
          activeTrackColor: AppTheme.accent,
          onChanged: (v) => setState(() => _includeMotionGraphics = v),
        ),
        const SizedBox(height: 20),

        ElevatedButton.icon(
          onPressed: (_urlController.text.trim().isEmpty && _localVideoPath == null) ? null : _runAutoKeeper,
          icon: const Icon(Icons.bolt_rounded),
          label: Text('Generate $_clipCount Clips'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ],
    );
  }

  Widget _buildProcessingView(AutoKeeperJobState jobState) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 8),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [AppTheme.primary, AppTheme.accent],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: const Center(
              child: SizedBox(
                width: 32,
                height: 32,
                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Auto Clipper in Progress (${jobState.progress}%)',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            jobState.statusText.isNotEmpty
                ? jobState.statusText
                : 'Runs in background. You will receive a notification when finished.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5),
          ),
          const SizedBox(height: 24),
          Column(
            children: List.generate(_processingSteps.length, (idx) {
              final isDone = idx < jobState.stepIndex;
              final isCurrent = idx == jobState.stepIndex;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Icon(
                      isDone
                          ? Icons.check_circle_rounded
                          : isCurrent
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_unchecked_rounded,
                      color: isDone
                          ? AppTheme.success
                          : isCurrent
                              ? AppTheme.accent
                              : Colors.white30,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _processingSteps[idx],
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                          color: isCurrent
                              ? Colors.white
                              : isDone
                                  ? Colors.white70
                                  : Colors.white38,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildResultsView(List<Map<String, dynamic>> generatedShorts) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '${generatedShorts.length} Clips Ready',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            TextButton.icon(
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('New Video'),
              onPressed: () {
                ref.read(autoKeeperJobProvider.notifier).resetResults();
                setState(() {
                  _urlController.clear();
                  _metadata = null;
                  _localVideoPath = null;
                  _localVideoName = null;
                });
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (int i = 0; i < generatedShorts.length; i++) ...[
          _buildShortCard(generatedShorts[i], i + 1),
          const SizedBox(height: 14),
        ],
      ],
    );
  }

  Widget _buildShortCard(Map<String, dynamic> short, int index) {
    final title = short['title']?.toString() ?? 'Clip #$index';
    final hook = short['hookText']?.toString() ?? '';
    final dur = (short['durationSec'] as num?)?.toInt() ?? _targetDurationSec;
    final start = (short['startSec'] as num?)?.toDouble() ?? 0.0;
    final end = (short['endSec'] as num?)?.toDouble() ?? 0.0;
    final score = (short['viralityScore'] as num?)?.toInt() ?? 92;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.warning.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.local_fire_department_rounded, color: AppTheme.warning, size: 14),
                    const SizedBox(width: 4),
                    Text(
                      '$score% Viral Score',
                      style: TextStyle(color: AppTheme.warning, fontSize: 11, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
              Text(
                '${start.toStringAsFixed(1)}s - ${end.toStringAsFixed(1)}s • ${dur}s',
                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const SizedBox(height: 4),
          Text(
            '"$hook"',
            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, fontStyle: FontStyle.italic),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if ((short['reason']?.toString().trim().isNotEmpty ?? false)) ...[
            const SizedBox(height: 6),
            Text(
              '${short['rankSource'] == 'llm' ? 'AI Pick' : 'Ranked'}: ${short['reason']}',
              style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (short['musicTrackTitle'] != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.music_note_rounded, size: 12, color: AppTheme.accent),
                const SizedBox(width: 4),
                Text(
                  '${short['musicTrackTitle']} (Sidechain Ducked)',
                  style: TextStyle(fontSize: 10.5, color: AppTheme.accent, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.send_rounded, size: 16),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Post to Platforms', maxLines: 1, softWrap: false),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 42),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => _postDirectlyToPlatforms(short),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.movie_edit, size: 16),
                label: const Text('Studio', maxLines: 1, softWrap: false),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 42),
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () => _openInVideoStudio(short),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _durationChip(int sec, String label) {
    final isSel = _targetDurationSec == sec;
    return ChoiceChip(
      label: Text(label),
      selected: isSel,
      onSelected: (_) => setState(() => _targetDurationSec = sec),
      selectedColor: AppTheme.primary,
      labelStyle: TextStyle(
        fontSize: 11,
        fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
        color: isSel ? Colors.white : AppTheme.textSecondary,
      ),
    );
  }

  Widget _aspectChip(String val, String label, IconData icon) {
    final isSel = _aspectRatio == val;
    return ChoiceChip(
      avatar: Icon(icon, size: 13, color: isSel ? Colors.white : AppTheme.textSecondary),
      label: Text(label),
      selected: isSel,
      onSelected: (_) => setState(() => _aspectRatio = val),
      selectedColor: AppTheme.primary,
      labelStyle: TextStyle(
        fontSize: 11,
        fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
        color: isSel ? Colors.white : AppTheme.textSecondary,
      ),
    );
  }
}
