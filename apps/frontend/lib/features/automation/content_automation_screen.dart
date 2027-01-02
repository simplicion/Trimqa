import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/billing/plan_access_guard.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../data/models/platform.dart';
import '../shared_content/carousel_template_picker_sheet.dart';

/// Settings & activity screen for Automated Carousel & Text Post publishing.
/// Every platform checkbox is strictly driven by `/api/v1/social-media/projects/:id/automation/capabilities`
/// so unsupported API targets (Instagram text-only, YouTube Community posts) stay disabled with clear reasons.
class ContentAutomationScreen extends ConsumerStatefulWidget {
  const ContentAutomationScreen({super.key, required this.projectId});
  final String projectId;

  @override
  ConsumerState<ContentAutomationScreen> createState() => _ContentAutomationScreenState();
}

class _ContentAutomationScreenState extends ConsumerState<ContentAutomationScreen> {
  bool _loading = true;
  bool _saving = false;
  bool _testingKind = false;
  Object? _error;

  List<Json> _capabilities = const [];
  List<Json> _presets = const [];
  List<Json> _accounts = const [];
  List<Json> _history = const [];
  int _runsToday = 0;
  Json? _nextSlot;

  // Editable config state
  bool _enabled = false;
  String _mode = 'draft_for_review'; // draft_for_review | auto_publish
  String _sourceMode = 'calendar_only'; // calendar_only | calendar_or_generate
  String _timezone = 'UTC';
  Set<int> _daysOfWeek = {1, 2, 3, 4, 5};
  int _maxPerDay = 2;
  bool _notifyOnAutoPost = true;
  String? _pausedReason;

  // Carousel
  bool _carouselEnabled = false;
  Set<String> _carouselPlatforms = {};
  List<String> _carouselTimes = ['10:00'];
  Map<String, String> _carouselAccountIds = {};
  int _slideCount = 6;
  String? _carouselTemplateId;
  String _carouselTemplateLabel = '';
  String _designPresetId = 'obsidian_blue';
  final _designPromptCtl = TextEditingController();

  // Text post
  bool _textEnabled = false;
  Set<String> _textPlatforms = {};
  List<String> _textTimes = ['12:30'];
  Map<String, String> _textAccountIds = {};

  static const _dayLabels = [(0, 'S'), (1, 'M'), (2, 'T'), (3, 'W'), (4, 'T'), (5, 'F'), (6, 'S')];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _designPromptCtl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(apiClientProvider);
      final base = '/api/v1/social-media/projects/${widget.projectId}/automation';
      final results = await Future.wait([
        api.get('$base/capabilities'),
        api.get('$base/settings'),
        api.get('$base/history'),
      ]);
      if (!mounted) return;
      final capRes = results[0];
      final setRes = results[1];
      final histRes = results[2];

      final cfg = jMap(setRes['config']);
      final car = jMap(cfg['carousel']);
      final txt = jMap(cfg['textPost']);

      setState(() {
        _capabilities = (capRes['capabilities'] is List)
            ? (capRes['capabilities'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const [];
        _presets = (capRes['designPresets'] is List)
            ? (capRes['designPresets'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const [];
        _accounts = (capRes['accounts'] is List)
            ? (capRes['accounts'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const [];
        _history = (histRes['items'] is List)
            ? (histRes['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const [];
        _runsToday = (setRes['runsToday'] as num?)?.toInt() ?? 0;
        _nextSlot = setRes['nextSlot'] is Map ? Map<String, dynamic>.from(setRes['nextSlot'] as Map) : null;

        _enabled = cfg['enabled'] == true;
        _mode = (cfg['mode'] ?? 'draft_for_review').toString();
        _sourceMode = (cfg['sourceMode'] ?? 'calendar_only').toString();
        _timezone = (cfg['timezone'] ?? 'UTC').toString();
        _daysOfWeek = cfg['daysOfWeek'] is List
            ? (cfg['daysOfWeek'] as List).map((e) => (e as num).toInt()).toSet()
            : {1, 2, 3, 4, 5};
        _maxPerDay = (cfg['maxAutoPostsPerDay'] as num?)?.toInt().clamp(1, 6) ?? 2;
        _notifyOnAutoPost = cfg['notifyOnAutoPost'] != false;
        _pausedReason = jStr(cfg['pausedReason']);

        _carouselEnabled = car['enabled'] == true;
        _carouselPlatforms = jStrList(car['platforms']).toSet();
        _carouselTimes = jStrList(car['times']).isNotEmpty ? jStrList(car['times']) : ['10:00'];
        _carouselAccountIds = jMap(car['accountIds']).map((k, v) => MapEntry(k, v.toString()));
        _slideCount = (car['slideCount'] as num?)?.toInt().clamp(3, 12) ?? 6;
        _carouselTemplateId = jStr(car['carouselTemplateId']);
        _carouselTemplateLabel = jStr(car['carouselTemplateLabel']) ?? _carouselTemplateId ?? '';
        _designPresetId = (car['designPresetId'] ?? 'obsidian_blue').toString();
        _designPromptCtl.text = (car['designPrompt'] ?? '').toString();

        _textEnabled = txt['enabled'] == true;
        _textPlatforms = jStrList(txt['platforms']).toSet();
        _textTimes = jStrList(txt['times']).isNotEmpty ? jStrList(txt['times']) : ['12:30'];
        _textAccountIds = jMap(txt['accountIds']).map((k, v) => MapEntry(k, v.toString()));
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Map<String, dynamic> _buildPayload() => {
        'enabled': _enabled,
        'mode': _mode,
        'sourceMode': _sourceMode,
        'timezone': _timezone,
        'daysOfWeek': (_daysOfWeek.toList()..sort()),
        'maxAutoPostsPerDay': _maxPerDay,
        'notifyOnAutoPost': _notifyOnAutoPost,
        'carousel': {
          'enabled': _carouselEnabled,
          'platforms': _carouselPlatforms.toList(),
          'times': _carouselTimes,
          'accountIds': _carouselAccountIds,
          'slideCount': _slideCount,
          if (_carouselTemplateId != null && _carouselTemplateId!.isNotEmpty) 'carouselTemplateId': _carouselTemplateId,
          if (_carouselTemplateLabel.isNotEmpty) 'carouselTemplateLabel': _carouselTemplateLabel,
          'designPresetId': _designPresetId,
          'designPrompt': _designPromptCtl.text.trim(),
          'useImageModel': false,
          'prepareLeadMinutes': 30,
        },
        'textPost': {
          'enabled': _textEnabled,
          'platforms': _textPlatforms.toList(),
          'times': _textTimes,
          'accountIds': _textAccountIds,
        },
      };

  Future<void> _save() async {
    final okPlan = await guardPlanFeature(
      context,
      ref,
      featureKey: 'autopilot',
      title: 'Automations Locked',
      message:
          'Automated daily carousels & text auto-posting unlock on Creator (₹999/mo) and Pro (₹1,499/mo).',
    );
    if (!okPlan || !mounted) return;
    setState(() => _saving = true);
    try {
      final api = ref.read(apiClientProvider);
      final res = await api.put(
        '/api/v1/social-media/projects/${widget.projectId}/automation/settings',
        body: _buildPayload(),
      );
      if (!mounted) return;
      setState(() {
        _runsToday = (res['runsToday'] as num?)?.toInt() ?? _runsToday;
        _nextSlot = res['nextSlot'] is Map ? Map<String, dynamic>.from(res['nextSlot'] as Map) : null;
        _pausedReason = null;
      });
      showSuccess(context, _enabled ? 'Auto-Post automation saved & active' : 'Automation settings saved');
    } catch (e) {
      if (mounted) {
        final handled = await handlePlanLockError(context, ref, e);
        if (!handled && mounted) showError(context, errorText(e));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _runTestDraft(String kind) async {
    final okPlan = await guardPlanFeature(
      context,
      ref,
      featureKey: 'autopilot',
      title: 'Automations Locked',
      message:
          'Automated daily carousels & text auto-posting unlock on Creator (₹999/mo) and Pro (₹1,499/mo).',
    );
    if (!okPlan || !mounted) return;
    setState(() => _testingKind = true);
    try {
      // Persist latest settings first so test run uses the exact selected platforms/presets.
      final api = ref.read(apiClientProvider);
      await api.put(
        '/api/v1/social-media/projects/${widget.projectId}/automation/settings',
        body: _buildPayload(),
      );
      final res = await api.post(
        '/api/v1/social-media/projects/${widget.projectId}/automation/run-now',
        body: {'kind': kind, 'forceDraft': true},
      );
      if (!mounted) return;
      final postId = res['post'] is Map ? jStr((res['post'] as Map)['id']) : null;
      showSuccess(context, 'Generated $kind draft safely (not posted live)');
      await _load();
      if (postId != null && mounted) context.push('/posts/$postId');
    } catch (e) {
      if (mounted) showError(context, errorText(e));
    } finally {
      if (mounted) setState(() => _testingKind = false);
    }
  }

  Future<void> _pickAndAddTime(List<String> list, ValueChanged<List<String>> onChanged) async {
    if (list.length >= 3) {
      showError(context, 'Up to 3 daily time slots per format.');
      return;
    }
    final picked = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 10, minute: 0));
    if (picked == null) return;
    final hhmm = '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    if (list.contains(hhmm)) return;
    onChanged([...list, hhmm]..sort());
  }

  List<Json> _accountsFor(String platform) =>
      _accounts.where((a) => (a['platform'] ?? '').toString().toLowerCase() == platform).toList();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Auto Post'),
      ),
      body: _loading
          ? const LoadingView()
          : _error != null
              ? ErrorView(error: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
                    children: [
                    if (_pausedReason != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: SectionCard(
                          borderColor: AppTheme.warning.withValues(alpha: 0.6),
                          child: Row(
                            children: [
                              Icon(Icons.pause_circle_rounded, color: AppTheme.warning),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Paused: $_pausedReason. Fix and save to resume.',
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                    // Master switch + status summary
                    SectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SwitchListTile.adaptive(
                            key: const Key('automation.masterToggle'),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Enable Auto-Post Automation', style: TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text(
                              _enabled && _nextSlot != null
                                  ? 'Next: ${_nextSlot!['kind']} on ${_nextSlot!['dateStr']} at ${_nextSlot!['time']} ($_timezone)'
                                  : 'Automatically prepares & publishes carousels and text posts from your calendar.',
                              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                            ),
                            value: _enabled,
                            onChanged: (v) => setState(() => _enabled = v),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              StatusChip(
                                label: 'Today: $_runsToday / $_maxPerDay',
                                color: AppTheme.primary,
                                icon: Icons.today_rounded,
                              ),
                              StatusChip(
                                label: _timezone,
                                color: AppTheme.textSecondary,
                                icon: Icons.public_rounded,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SegmentedButton<String>(
                            segments: const [
                              ButtonSegment(value: 'draft_for_review', label: Text('Review First'), icon: Icon(Icons.fact_check_rounded, size: 16)),
                              ButtonSegment(value: 'auto_publish', label: Text('Auto-Post Live'), icon: Icon(Icons.rocket_launch_rounded, size: 16)),
                            ],
                            selected: {_mode},
                            onSelectionChanged: (s) => setState(() => _mode = s.first),
                          ),
                          const SizedBox(height: 10),
                          SegmentedButton<String>(
                            segments: const [
                              ButtonSegment(value: 'calendar_only', label: Text('Calendar Only')),
                              ButtonSegment(value: 'calendar_or_generate', label: Text('Auto-Generate')),
                            ],
                            selected: {_sourceMode},
                            onSelectionChanged: (s) => setState(() => _sourceMode = s.first),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Schedule & safety caps
                    SectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Schedule & Guardrails', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final (day, lbl) in _dayLabels)
                                FilterChip(
                                  label: Text(lbl),
                                  selected: _daysOfWeek.contains(day),
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (sel) => setState(() {
                                    if (sel) {
                                      _daysOfWeek.add(day);
                                    } else if (_daysOfWeek.length > 1) {
                                      _daysOfWeek.remove(day);
                                    }
                                  }),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              const Text('Max auto posts / day:', style: TextStyle(fontSize: 12.5)),
                              const Spacer(),
                              Text('$_maxPerDay', style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.primary)),
                            ],
                          ),
                          Slider(
                            min: 1,
                            max: 6,
                            divisions: 5,
                            value: _maxPerDay.toDouble(),
                            onChanged: (v) => setState(() => _maxPerDay = v.round()),
                          ),
                          SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: const Text('Notify on generate & auto-post', style: TextStyle(fontSize: 13)),
                            value: _notifyOnAutoPost,
                            onChanged: (v) => setState(() => _notifyOnAutoPost = v),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Carousel Automation Card
                    _FormatAutomationCard(
                      title: 'Carousel Automation',
                      subtitle: '1080×1350 (4:5) JPEG slides generated deterministically & normalized per platform.',
                      icon: Icons.view_carousel_rounded,
                      enabled: _carouselEnabled,
                      onEnabledChanged: (v) => setState(() => _carouselEnabled = v),
                      times: _carouselTimes,
                      onAddTime: () => _pickAndAddTime(_carouselTimes, (t) => setState(() => _carouselTimes = t)),
                      onRemoveTime: (t) => setState(() => _carouselTimes.remove(t)),
                      capabilities: _capabilities,
                      isCarousel: true,
                      selectedPlatforms: _carouselPlatforms,
                      onTogglePlatform: (plat, sel) => setState(() {
                        if (sel) {
                          _carouselPlatforms.add(plat);
                        } else {
                          _carouselPlatforms.remove(plat);
                        }
                      }),
                      accountsFor: _accountsFor,
                      accountIds: _carouselAccountIds,
                      onAccountChanged: (plat, id) => setState(() => _carouselAccountIds[plat] = id),
                      extra: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Divider(height: 20),
                          Row(
                            children: [
                              const Text('Slides per carousel:', style: TextStyle(fontSize: 12.5)),
                              const Spacer(),
                              Text('$_slideCount slides', style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.primary)),
                            ],
                          ),
                          Slider(
                            min: 5,
                            max: 10,
                            divisions: 5,
                            value: _slideCount.toDouble(),
                            onChanged: (v) => setState(() => _slideCount = v.round()),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              const Expanded(
                                child: Text('Design Theme', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                              ),
                              TextButton.icon(
                                key: const Key('automation.browseCarouselGalleryBtn'),
                                onPressed: () async {
                                  final picked = await showCarouselTemplatePickerV2(
                                    context,
                                    currentTemplateId: _carouselTemplateId ?? _designPresetId,
                                  );
                                  if (picked != null && mounted) {
                                    setState(() {
                                      _carouselTemplateId = picked.id;
                                      _carouselTemplateLabel = picked.name;
                                      _designPresetId = picked.archetypeKey == 'custom_html' ? picked.id : picked.archetypeKey;
                                      _slideCount = picked.slideCountDefault.clamp(3, 12);
                                    });
                                  }
                                },
                                icon: const Icon(Icons.view_carousel_outlined, size: 16),
                                label: Text(
                                  _carouselTemplateLabel.isNotEmpty ? _carouselTemplateLabel : 'Browse Gallery',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final preset in _presets)
                                ChoiceChip(
                                  label: Text((preset['label'] ?? preset['id']).toString(), style: const TextStyle(fontSize: 11.5)),
                                  selected: _designPresetId == preset['id'],
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) => setState(() => _designPresetId = preset['id'].toString()),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _designPromptCtl,
                            maxLines: 2,
                            decoration: const InputDecoration(
                              hintText: 'Optional style direction (e.g. "Bold numbers, concise founder voice")',
                              isDense: true,
                            ),
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Text Post Automation Card
                    _FormatAutomationCard(
                      title: 'Text Post Automation',
                      subtitle: 'Short scannable organic posts published on platforms that support text-only APIs.',
                      icon: Icons.article_rounded,
                      enabled: _textEnabled,
                      onEnabledChanged: (v) => setState(() => _textEnabled = v),
                      times: _textTimes,
                      onAddTime: () => _pickAndAddTime(_textTimes, (t) => setState(() => _textTimes = t)),
                      onRemoveTime: (t) => setState(() => _textTimes.remove(t)),
                      capabilities: _capabilities,
                      isCarousel: false,
                      selectedPlatforms: _textPlatforms,
                      onTogglePlatform: (plat, sel) => setState(() {
                        if (sel) {
                          _textPlatforms.add(plat);
                        } else {
                          _textPlatforms.remove(plat);
                        }
                      }),
                      accountsFor: _accountsFor,
                      accountIds: _textAccountIds,
                      onAccountChanged: (plat, id) => setState(() => _textAccountIds[plat] = id),
                    ),

                    const SizedBox(height: 16),

                    FilledButton.icon(
                      key: const Key('automation.saveButton'),
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.save_rounded, size: 18),
                      label: const Text('Save Automation'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _testingKind || _carouselPlatforms.isEmpty ? null : () => _runTestDraft('carousel'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            ),
                            icon: const Icon(Icons.view_carousel_rounded, size: 16),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Test Carousel', maxLines: 1, softWrap: false),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _testingKind || _textPlatforms.isEmpty ? null : () => _runTestDraft('text'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            ),
                            icon: const Icon(Icons.article_rounded, size: 16),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Test Text Post', maxLines: 1, softWrap: false),
                            ),
                          ),
                        ),
                      ],
                    ),

                    if (_history.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      const SectionHeader('Recent Auto-Posts'),
                      for (final item in _history)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: SectionCard(
                            padding: const EdgeInsets.all(12),
                            onTap: () => context.push('/posts/${item['id']}'),
                            child: Row(
                              children: [
                                Icon(
                                  item['automationKind'] == 'carousel' ? Icons.view_carousel_rounded : Icons.article_rounded,
                                  color: item['autoPosted'] == true ? AppTheme.success : AppTheme.primary,
                                  size: 20,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        (item['title'] ?? 'Automated Post').toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${item['autoPosted'] == true ? 'Auto-Posted' : (item['status'] ?? 'draft').toString().toUpperCase()} · ${fmtDateTime(jDate(item['publishedAt'] ?? item['scheduledFor']))}',
                                        style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                                StatusChip(
                                  label: item['autoPosted'] == true ? 'Auto-Posted' : (item['status'] ?? 'draft').toString(),
                                  color: item['autoPosted'] == true
                                      ? AppTheme.success
                                      : item['status'] == 'failed'
                                          ? AppTheme.error
                                          : AppTheme.accentBlue,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
    );
  }
}

class _FormatAutomationCard extends StatelessWidget {
  const _FormatAutomationCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.enabled,
    required this.onEnabledChanged,
    required this.times,
    required this.onAddTime,
    required this.onRemoveTime,
    required this.capabilities,
    required this.isCarousel,
    required this.selectedPlatforms,
    required this.onTogglePlatform,
    required this.accountsFor,
    required this.accountIds,
    required this.onAccountChanged,
    this.extra,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool enabled;
  final ValueChanged<bool> onEnabledChanged;
  final List<String> times;
  final VoidCallback onAddTime;
  final ValueChanged<String> onRemoveTime;
  final List<Json> capabilities;
  final bool isCarousel;
  final Set<String> selectedPlatforms;
  final void Function(String platform, bool selected) onTogglePlatform;
  final List<Json> Function(String platform) accountsFor;
  final Map<String, String> accountIds;
  final void Function(String platform, String accountId) onAccountChanged;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            secondary: Icon(icon, color: AppTheme.primary),
            title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
            subtitle: Text(subtitle, style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
            value: enabled,
            onChanged: onEnabledChanged,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Text('Posting times:', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              const Spacer(),
              TextButton.icon(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: onAddTime,
                icon: const Icon(Icons.add_alarm_rounded, size: 15),
                label: const Text('Add time', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final t in times)
                InputChip(
                  label: Text(t, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  onDeleted: times.length > 1 ? () => onRemoveTime(t) : null,
                ),
            ],
          ),
          const SizedBox(height: 10),
          const Text('Target platforms', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          for (final cap in capabilities) ...[
            () {
              final plat = (cap['platform'] ?? '').toString();
              final supported = isCarousel ? cap['supportsCarousel'] == true : cap['supportsTextPost'] == true;
              final note = (isCarousel ? cap['carouselNote'] : cap['textPostNote'])?.toString() ?? '';
              final fmtLabel = (isCarousel ? cap['carouselLabel'] : cap['textPostLabel'])?.toString() ?? plat;
              final parsed = SocialPlatform.parse(plat);
              final accs = accountsFor(plat);
              return Opacity(
                opacity: supported ? 1.0 : 0.5,
                child: Column(
                  children: [
                    CheckboxListTile(
                      key: Key('automation.${isCarousel ? 'carousel' : 'text'}.$plat'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      secondary: PlatformBrandIcon(platform: parsed, size: 22),
                      title: Text(
                        '${cap['label'] ?? plat} · $fmtLabel',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(note, style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                      value: supported && selectedPlatforms.contains(plat),
                      onChanged: supported ? (v) => onTogglePlatform(plat, v == true) : null,
                    ),
                    if (supported && selectedPlatforms.contains(plat) && accs.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(left: 44, bottom: 6),
                        child: DropdownButtonFormField<String>(
                          initialValue: accountIds[plat] ?? accs.first['id']?.toString(),
                          decoration: const InputDecoration(isDense: true, labelText: 'Account'),
                          items: [
                            for (final a in accs)
                              DropdownMenuItem(
                                value: a['id']?.toString(),
                                child: Text((a['accountName'] ?? a['username'] ?? a['id']).toString(), overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          onChanged: (val) {
                            if (val != null) onAccountChanged(plat, val);
                          },
                        ),
                      ),
                  ],
                ),
              );
            }(),
          ],
          ?extra,
        ],
      ),
    );
  }
}
