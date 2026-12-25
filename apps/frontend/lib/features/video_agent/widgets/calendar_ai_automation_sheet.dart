import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/content_calendar.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_provider_sheet.dart';
import 'editing_style_sheet.dart';
import 'skills_picker_sheet.dart';

/// Multi-date bottom sheet for scheduling AI 2D Video Auto-Pilot across selected
/// Content Calendar pieces: chooses Engine, Editing Style, Skills, Posting Time,
/// Creation Lead Time (default 30 min prior), and Connected Social Platforms.
class CalendarAiAutomationSheet extends ConsumerStatefulWidget {
  const CalendarAiAutomationSheet({
    super.key,
    required this.calendarId,
    required this.pieces,
    this.initialOverview,
  });

  final String calendarId;
  final List<CalendarPiece> pieces;
  final CalendarAutomationOverview? initialOverview;

  static Future<bool?> show(
    BuildContext context, {
    required String calendarId,
    required List<CalendarPiece> pieces,
    CalendarAutomationOverview? overview,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CalendarAiAutomationSheet(
        calendarId: calendarId,
        pieces: pieces,
        initialOverview: overview,
      ),
    );
  }

  @override
  ConsumerState<CalendarAiAutomationSheet> createState() => _CalendarAiAutomationSheetState();
}

class _CalendarAiAutomationSheetState extends ConsumerState<CalendarAiAutomationSheet> {
  VideoAgentProvider? _provider;
  VideoAgentEditingStyle? _selectedStyle;
  bool _appliedDefaults = false;
  Set<String> _skillIds = {};
  String _aspectRatio = '9:16';
  int _durationSec = 60;
  String _voiceMode = 'ai_voice';
  String _voiceId = 'ryan';
  TimeOfDay _postingTime = const TimeOfDay(hour: 18, minute: 0);
  int _leadMinutes = 30;
  String _timezone = 'UTC';
  bool _tzInitialized = false;
  final Set<String> _selectedAccountIds = {};
  bool _accountsInitialized = false;
  bool _saving = false;
  String? _error;

  static const _leadOptions = [15, 30, 45, 60, 120];
  static const _commonTimezones = [
    'UTC',
    'Asia/Kolkata',
    'America/New_York',
    'America/Chicago',
    'America/Los_Angeles',
    'Europe/London',
    'Europe/Berlin',
    'Asia/Dubai',
    'Asia/Singapore',
    'Australia/Sydney',
  ];

  String get _postingTimeFormatted =>
      '${_postingTime.hour.toString().padLeft(2, '0')}:${_postingTime.minute.toString().padLeft(2, '0')}';

  String get _triggerTimePreview {
    final totalMin = _postingTime.hour * 60 + _postingTime.minute - _leadMinutes;
    final wrapped = ((totalMin % 1440) + 1440) % 1440;
    final h = (wrapped ~/ 60).toString().padLeft(2, '0');
    final m = (wrapped % 60).toString().padLeft(2, '0');
    final prevDayNote = totalMin < 0 ? ' (previous day)' : '';
    return '$h:$m$prevDayNote';
  }

  void _initFromExistingAndAccounts(
    CalendarAutomationOverview? overview,
    VideoAgentAccountsSnapshot? accountsSnap,
    List<VideoAgentEditingStyle> styles,
  ) {
    if (!_tzInitialized && overview != null) {
      _tzInitialized = true;
      _timezone = overview.defaultTimezone.isNotEmpty ? overview.defaultTimezone : 'UTC';
      final firstExisting = widget.pieces
          .map((p) => overview.byPieceId[p.id])
          .whereType<VideoCalendarAutomation>()
          .firstOrNull;
      if (firstExisting != null) {
        final parts = firstExisting.postingTime.split(':');
        if (parts.length == 2) {
          final hh = int.tryParse(parts[0]) ?? 18;
          final mm = int.tryParse(parts[1]) ?? 0;
          _postingTime = TimeOfDay(hour: hh.clamp(0, 23), minute: mm.clamp(0, 59));
        }
        _leadMinutes = _leadOptions.contains(firstExisting.leadMinutes) ? firstExisting.leadMinutes : 30;
        if (firstExisting.timezone.isNotEmpty) _timezone = firstExisting.timezone;
        _aspectRatio = firstExisting.aspectRatio;
        _durationSec = firstExisting.durationSec;
        _voiceMode = firstExisting.voiceMode;
        _voiceId = firstExisting.voiceId;
        _skillIds = {...firstExisting.skillIds};
        if (firstExisting.provider != null) _provider = firstExisting.provider;
        if (firstExisting.styleId != null) {
          _selectedStyle = styles.where((s) => s.id == firstExisting.styleId).firstOrNull;
        }
      }
    }

    if (!_appliedDefaults) {
      _appliedDefaults = true;
      _provider ??= accountsSnap?.defaultProvider;
      if (_selectedStyle == null && styles.isNotEmpty) {
        final def = styles.where((s) => s.isDefault).firstOrNull;
        if (def != null) _applyCustomStyle(def, notify: false);
      }
    }

    if (!_accountsInitialized && overview != null) {
      _accountsInitialized = true;
      final existingMap = widget.pieces
          .map((p) => overview.byPieceId[p.id])
          .whereType<VideoCalendarAutomation>()
          .firstOrNull;
      if (existingMap != null && existingMap.socialAccountIds.isNotEmpty) {
        _selectedAccountIds.addAll(existingMap.socialAccountIds.values);
      } else {
        final piecePlatforms = widget.pieces.map((p) => p.platform.toLowerCase()).toSet();
        for (final ch in overview.connectedAccounts) {
          if (piecePlatforms.isEmpty || piecePlatforms.contains(ch.platform.toLowerCase())) {
            _selectedAccountIds.add(ch.id);
          }
        }
        if (_selectedAccountIds.isEmpty) {
          for (final ch in overview.connectedAccounts) {
            _selectedAccountIds.add(ch.id);
          }
        }
      }
    }
  }

  void _applyCustomStyle(VideoAgentEditingStyle style, {bool notify = true}) {
    void assign() {
      _selectedStyle = style;
      if (style.defaultSkillIds.isNotEmpty) {
        _skillIds = {...style.defaultSkillIds};
      }
      if (style.preferredAspectRatio != null && style.preferredAspectRatio!.isNotEmpty) {
        _aspectRatio = style.preferredAspectRatio!;
      }
      if (style.preferredVoiceMode != null && style.preferredVoiceMode!.isNotEmpty) {
        _voiceMode = style.preferredVoiceMode!;
      }
      if (style.preferredVoiceId != null && style.preferredVoiceId!.isNotEmpty) {
        _voiceId = style.preferredVoiceId!;
      }
    }

    if (notify) {
      setState(assign);
    } else {
      assign();
    }
  }

  Future<void> _pickPostingTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _postingTime,
    );
    if (picked != null && mounted) {
      setState(() => _postingTime = picked);
    }
  }

  Future<void> _saveAutomation() async {
    if (_selectedAccountIds.isEmpty) {
      setState(() => _error = 'Select at least one connected social account to auto-publish to.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(videoAgentApiProvider).scheduleCalendarAi2dBatch(
            calendarId: widget.calendarId,
            calendarPieceIds: widget.pieces.map((p) => p.id).toList(),
            provider: _provider,
            styleId: _selectedStyle?.id,
            skillIds: _skillIds.toList(),
            voiceMode: _voiceMode,
            voiceId: _voiceId,
            aspectRatio: _aspectRatio,
            durationSec: _durationSec,
            postingTime: _postingTimeFormatted,
            timezone: _timezone,
            leadMinutes: _leadMinutes,
            socialAccountIds: _selectedAccountIds.toList(),
          );
      ref.invalidate(videoAgentCalendarAutomationsProvider(widget.calendarId));
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final overview =
        ref.watch(videoAgentCalendarAutomationsProvider(widget.calendarId)).valueOrNull ?? widget.initialOverview;
    final accountsSnap = ref.watch(videoAgentAccountsProvider).valueOrNull;
    final styles = ref.watch(videoAgentStylesProvider).valueOrNull ?? const <VideoAgentEditingStyle>[];

    if (overview != null && (!_tzInitialized || !_accountsInitialized || !_appliedDefaults)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _initFromExistingAndAccounts(overview, accountsSnap, styles));
      });
    }

    final connectedAccounts = overview?.connectedAccounts ?? const <ConnectedSocialChannel>[];
    final hasConnectedEngine = accountsSnap?.hasConnectedAgent ?? false;
    final selectedAccount = _provider != null ? accountsSnap?.accountFor(_provider!) : null;
    final tzOptions = {
      _timezone,
      if (overview?.defaultTimezone.isNotEmpty == true) overview!.defaultTimezone,
      ..._commonTimezones,
    }.toList();

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.9),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 18,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      decoration: const BoxDecoration(
        color: Color(0xFF0F172A),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.auto_awesome_rounded, color: Color(0xFF38BDF8)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Set 2D Video Automation (${widget.pieces.length} ${widget.pieces.length == 1 ? 'date' : 'dates'})',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white54),
                  onPressed: () => Navigator.of(context).pop(false),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'AI fetches each date\'s script automatically before posting, renders the 2D video via your CLI account, writes optimized captions/titles, and auto-publishes.',
              style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: widget.pieces.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, idx) {
                  final p = widget.pieces[idx];
                  final ds = p.dateScheduled;
                  final dateTag = ds != null ? '${ds.day}/${ds.month}' : p.platform;
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Text(
                      '$dateTag · ${p.headline.isEmpty ? p.platform : p.headline}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 16),

            // 1. AI Engine selector / connection prompt
            const Text('1. AI Engine (Isolated CLI Account)',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 8),
            if (!hasConnectedEngine)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.5)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.link_off_rounded, color: Color(0xFFF59E0B), size: 20),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Connect Google Antigravity or Claude Code first to run AI renders.',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ),
                    TextButton(
                      onPressed: () async {
                        final ok = await AgentProviderSheet.show(context);
                        if (ok == true && mounted) {
                          ref.invalidate(videoAgentAccountsProvider);
                        }
                      },
                      child: const Text('Connect', style: TextStyle(color: Color(0xFF38BDF8))),
                    ),
                  ],
                ),
              )
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: (accountsSnap?.accounts ?? const <VideoAgentAccount>[])
                    .where((a) => a.connected)
                    .map((acc) {
                  final selected = (_provider ?? accountsSnap?.defaultProvider) == acc.provider;
                  return ChoiceChip(
                    avatar: Icon(
                      acc.provider == VideoAgentProvider.claudeCode
                          ? Icons.terminal_rounded
                          : Icons.auto_awesome_rounded,
                      size: 16,
                      color: selected ? Colors.black : const Color(0xFF38BDF8),
                    ),
                    label: Text(acc.provider.displayName),
                    selected: selected,
                    onSelected: (_) => setState(() => _provider = acc.provider),
                    selectedColor: const Color(0xFF38BDF8),
                    backgroundColor: const Color(0xFF1E293B),
                    labelStyle: TextStyle(
                      color: selected ? Colors.black : Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  );
                }).toList(),
              ),
              if (selectedAccount?.isQuotaActivelyExhausted == true) ...[
                const SizedBox(height: 6),
                Text(
                  'Warning: Selected account quota is exhausted (${selectedAccount!.quotaResetLabel ?? 'cooldown active'}). You can still schedule now and switch ID before/during render.',
                  style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 11.5),
                ),
              ],
            ],
            const SizedBox(height: 16),

            // 2. Editing Style & Skills
            Row(
              children: [
                const Expanded(
                  child: Text('2. Editing Style & Skills',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
                ),
                TextButton.icon(
                  onPressed: () async {
                    final picked = await EditingStylesManagerSheet.show(
                      context,
                      selectedStyleId: _selectedStyle?.id,
                    );
                    ref.invalidate(videoAgentStylesProvider);
                    if (picked != null && mounted) _applyCustomStyle(picked);
                  },
                  icon: const Icon(Icons.palette_outlined, size: 15, color: Color(0xFF38BDF8)),
                  label: const Text('My Styles', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12)),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Smart Default Style'),
                  selected: _selectedStyle == null,
                  onSelected: (_) => setState(() => _selectedStyle = null),
                  selectedColor: const Color(0xFF0EA5E9),
                  backgroundColor: const Color(0xFF1E293B),
                  labelStyle: TextStyle(
                    color: _selectedStyle == null ? Colors.black : Colors.white70,
                    fontSize: 12,
                  ),
                ),
                ...styles.map((s) {
                  final selected = _selectedStyle?.id == s.id;
                  return ChoiceChip(
                    avatar: Icon(
                      s.referenceAssets.isNotEmpty ? Icons.video_library_rounded : Icons.style_rounded,
                      size: 14,
                      color: selected ? Colors.black : const Color(0xFF34D399),
                    ),
                    label: Text(s.name),
                    selected: selected,
                    onSelected: (_) => _applyCustomStyle(s),
                    selectedColor: const Color(0xFF10B981),
                    backgroundColor: const Color(0xFF1E293B),
                    labelStyle: TextStyle(
                      color: selected ? Colors.black : Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  );
                }),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final picked = await SkillsPickerSheet.show(context, initialSelectedIds: _skillIds);
                  if (picked != null && mounted) setState(() => _skillIds = picked);
                },
                icon: const Icon(Icons.auto_stories_rounded, size: 17, color: Color(0xFF38BDF8)),
                label: Text(
                  _skillIds.isEmpty
                      ? 'Skills: 5 base building blocks active'
                      : 'Skills: ${_skillIds.length} extra + 5 base',
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF38BDF8)),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(height: 14),

            // 3. Video Format & Voiceover
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _aspectRatio,
                    dropdownColor: const Color(0xFF1E293B),
                    style: const TextStyle(color: Colors.white, fontSize: 12.5),
                    decoration: InputDecoration(
                      labelText: 'Aspect Ratio',
                      labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 11.5),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                    items: const [
                      DropdownMenuItem(value: '9:16', child: Text('9:16 (Reels/Shorts)')),
                      DropdownMenuItem(value: '16:9', child: Text('16:9 (YouTube)')),
                      DropdownMenuItem(value: '1:1', child: Text('1:1 (Square)')),
                    ],
                    onChanged: (v) => setState(() => _aspectRatio = v ?? '9:16'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: [15, 30, 45, 60, 90, 120, 180, 300].contains(_durationSec) ? _durationSec : 60,
                    dropdownColor: const Color(0xFF1E293B),
                    style: const TextStyle(color: Colors.white, fontSize: 12.5),
                    decoration: InputDecoration(
                      labelText: 'Target Length',
                      labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 11.5),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                    items: const [
                      DropdownMenuItem(value: 15, child: Text('15s')),
                      DropdownMenuItem(value: 30, child: Text('30s')),
                      DropdownMenuItem(value: 45, child: Text('45s')),
                      DropdownMenuItem(value: 60, child: Text('60s (1 min)')),
                      DropdownMenuItem(value: 90, child: Text('90s')),
                      DropdownMenuItem(value: 120, child: Text('2 min')),
                      DropdownMenuItem(value: 180, child: Text('3 min')),
                      DropdownMenuItem(value: 300, child: Text('5 min (max)')),
                    ],
                    onChanged: (v) => setState(() => _durationSec = v ?? 60),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: ['ai_voice', 'original_audio', 'silent'].contains(_voiceMode) ? _voiceMode : 'ai_voice',
                    dropdownColor: const Color(0xFF1E293B),
                    style: const TextStyle(color: Colors.white, fontSize: 12.5),
                    decoration: InputDecoration(
                      labelText: 'Voice Mode',
                      labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 11.5),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'ai_voice', child: Text('AI Voiceover')),
                      DropdownMenuItem(value: 'original_audio', child: Text('Original Audio')),
                      DropdownMenuItem(value: 'silent', child: Text('No Voiceover')),
                    ],
                    onChanged: (v) => setState(() => _voiceMode = v ?? 'ai_voice'),
                  ),
                ),
                if (_voiceMode == 'ai_voice') ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: ['ryan', 'amy', 'lessac', 'rohan'].contains(_voiceId) ? _voiceId : 'ryan',
                      dropdownColor: const Color(0xFF1E293B),
                      style: const TextStyle(color: Colors.white, fontSize: 12.5),
                      decoration: InputDecoration(
                        labelText: 'Voice Speaker',
                        labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 11.5),
                        filled: true,
                        fillColor: const Color(0xFF1E293B),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'ryan', child: Text('Ryan (Clear US)')),
                        DropdownMenuItem(value: 'amy', child: Text('Amy (Warm US)')),
                        DropdownMenuItem(value: 'lessac', child: Text('Lessac (Studio)')),
                        DropdownMenuItem(value: 'rohan', child: Text('Rohan (Indian EN)')),
                      ],
                      onChanged: (v) => setState(() => _voiceId = v ?? 'ryan'),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),

            // 4. Posting Time & Lead Trigger Window
            const Text('3. Posting Time & AI Creation Trigger',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: _pickPostingTime,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.schedule_rounded, size: 18, color: Color(0xFF38BDF8)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Posting Time', style: TextStyle(color: Colors.grey.shade400, fontSize: 11)),
                                Text(
                                  _postingTimeFormatted,
                                  style: const TextStyle(
                                      color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _timezone,
                    isExpanded: true,
                    dropdownColor: const Color(0xFF1E293B),
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                    decoration: InputDecoration(
                      labelText: 'Timezone',
                      labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 11.5),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                    items: tzOptions
                        .map((tz) => DropdownMenuItem(value: tz, child: Text(tz, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _timezone = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text('Start Creating Video Before Posting:',
                style: TextStyle(color: Colors.grey.shade300, fontSize: 12)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: _leadOptions.map((m) {
                final selected = _leadMinutes == m;
                return ChoiceChip(
                  label: Text(m == 30 ? '30m (Default)' : '${m}m before'),
                  selected: selected,
                  onSelected: (_) => setState(() => _leadMinutes = m),
                  selectedColor: const Color(0xFF38BDF8),
                  backgroundColor: const Color(0xFF1E293B),
                  labelStyle: TextStyle(color: selected ? Colors.black : Colors.white70, fontSize: 12),
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF0C4A6E).withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF38BDF8).withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.bolt_rounded, color: Color(0xFF38BDF8), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'AI triggers at $_triggerTimePreview ($_timezone), saves each finished MP4, writes optimized titles/captions, and schedules auto-post for $_postingTimeFormatted.',
                      style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 5. Connected Social Platforms
            const Text('4. Auto-Publish Target Platforms',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 6),
            if (connectedAccounts.isEmpty)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'No active social accounts connected on this project yet. Connect Instagram, YouTube, Facebook, or LinkedIn under Project -> Accounts.',
                  style: TextStyle(color: Colors.white60, fontSize: 12),
                ),
              )
            else
              Material(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: connectedAccounts.map((acc) {
                    final checked = _selectedAccountIds.contains(acc.id);
                    return CheckboxListTile(
                      value: checked,
                      onChanged: (v) {
                        setState(() {
                          if (v == true) {
                            _selectedAccountIds.add(acc.id);
                          } else {
                            _selectedAccountIds.remove(acc.id);
                          }
                        });
                      },
                      dense: true,
                      activeColor: const Color(0xFF38BDF8),
                      checkColor: Colors.black,
                      title: Row(
                        children: [
                          Text(
                            acc.platformTitle,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              acc.username != null && acc.username!.isNotEmpty
                                  ? '@${acc.username}'
                                  : acc.accountName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                            ),
                          ),
                          if (acc.reauthRequired)
                            const Text('Re-auth', style: TextStyle(color: Color(0xFFF59E0B), fontSize: 11)),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),

            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: Color(0xFFF87171), fontSize: 12)),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: (_saving || !hasConnectedEngine) ? null : _saveAutomation,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                      )
                    : const Icon(Icons.rocket_launch_rounded, size: 18),
                label: Text(_saving
                    ? 'Scheduling AI Auto-Pilot...'
                    : 'Enable AI 2D Auto-Pilot (${widget.pieces.length} ${widget.pieces.length == 1 ? 'Date' : 'Dates'})'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF38BDF8),
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  textStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
