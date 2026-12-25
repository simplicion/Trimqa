import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/content_calendar.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_provider_sheet.dart';
import 'editing_style_sheet.dart';
import 'skills_picker_sheet.dart';

/// Multi-date bottom sheet for scheduling AI 2D Video Auto-Pilot across selected
/// Content Calendar dates: Engine, Editing Style dropdown, Editing Skills dropdown,
/// Trigger Time dropdown, and Connected Social Platforms.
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
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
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
  Set<String> _skillIds = {
    'builtin:reel-caption-sync-engine',
    'builtin:2d-animation',
  };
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
    final visibleStyles = styles.where((s) => !s.name.toLowerCase().contains('dark cyan')).toList();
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
        if (firstExisting.skillIds.isNotEmpty) {
          _skillIds = {...firstExisting.skillIds};
        }
        if (firstExisting.provider != null) _provider = firstExisting.provider;
        if (firstExisting.styleId != null) {
          _selectedStyle = visibleStyles.where((s) => s.id == firstExisting.styleId).firstOrNull;
        }
      }
    }

    if (!_appliedDefaults && accountsSnap != null) {
      _appliedDefaults = true;
      _provider ??= accountsSnap.defaultProvider;
      if (_selectedStyle == null && visibleStyles.isNotEmpty) {
        final def = visibleStyles.where((s) => s.isDefault).firstOrNull;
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
        _skillIds = {
          'builtin:reel-caption-sync-engine',
          'builtin:2d-animation',
          ...style.defaultSkillIds,
        };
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
    final accountsAsync = ref.watch(videoAgentAccountsProvider);
    final accountsSnap = accountsAsync.valueOrNull;
    final styles = ref.watch(videoAgentStylesProvider).valueOrNull ?? const <VideoAgentEditingStyle>[];
    final visibleStyles = styles.where((s) => !s.name.toLowerCase().contains('dark cyan')).toList();

    if (overview != null && (!_tzInitialized || !_accountsInitialized || (!_appliedDefaults && accountsSnap != null))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _initFromExistingAndAccounts(overview, accountsSnap, styles));
      });
    }

    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    InputDecoration fieldDeco(String label) => InputDecoration(
          labelText: label,
          labelStyle: TextStyle(color: textSecondary, fontSize: 11.5),
          filled: true,
          fillColor: surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
        );

    final connectedAccounts = overview?.connectedAccounts ?? const <ConnectedSocialChannel>[];
    final hasConnectedEngine = accountsSnap?.hasConnectedAgent ?? false;
    final selectedAccount = _provider != null ? accountsSnap?.accountFor(_provider!) : null;
    final tzOptions = {
      _timezone,
      if (overview?.defaultTimezone.isNotEmpty == true) overview!.defaultTimezone,
      ..._commonTimezones,
    }.toList();

    final currentStyleVal = _selectedStyle != null && visibleStyles.any((s) => s.id == _selectedStyle!.id)
        ? 'custom:${_selectedStyle!.id}'
        : 'default:white_orange';

    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 16,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: Column(
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: AppTheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Set 2D Video Automation (${widget.pieces.length} ${widget.pieces.length == 1 ? 'date' : 'dates'})',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: textPrimary),
                ),
              ),
              IconButton(
                icon: Icon(Icons.close_rounded, color: textSecondary),
                onPressed: () => Navigator.of(context).pop(false),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final p in widget.pieces.take(8))
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: surface,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: border),
                          ),
                          child: Text(
                            p.dateScheduled != null
                                ? '${p.dateScheduled!.day}/${p.dateScheduled!.month}'
                                : p.platform,
                            style: TextStyle(color: textPrimary, fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                      if (widget.pieces.length > 8)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: surface,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: border),
                          ),
                          child: Text('+${widget.pieces.length - 8} more', style: TextStyle(color: textSecondary, fontSize: 11.5)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 1. AI Engine selector / connection prompt
                  Text('1. AI Engine', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 8),
                  if (accountsAsync.isLoading && accountsSnap == null)
                    LinearProgressIndicator(minHeight: 3, backgroundColor: border, color: AppTheme.primary)
                  else if (!hasConnectedEngine)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.warning.withValues(alpha: 0.5)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.link_off_rounded, color: AppTheme.warning, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Connect Google Antigravity or Claude Code first.',
                              style: TextStyle(color: textSecondary, fontSize: 12),
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              final ok = await AgentProviderSheet.show(context);
                              if (ok == true && mounted) {
                                ref.invalidate(videoAgentAccountsProvider);
                              }
                            },
                            child: const Text('Connect'),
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
                            color: selected ? Colors.white : AppTheme.primary,
                          ),
                          label: Text(acc.provider.displayName),
                          selected: selected,
                          onSelected: (_) => setState(() => _provider = acc.provider),
                          selectedColor: AppTheme.primary,
                          backgroundColor: surface,
                          side: BorderSide(color: selected ? AppTheme.primary : border),
                          labelStyle: TextStyle(
                            color: selected ? Colors.white : textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                          ),
                        );
                      }).toList(),
                    ),
                    if (selectedAccount?.isQuotaActivelyExhausted == true) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Selected engine quota exhausted (${selectedAccount!.quotaResetLabel ?? 'cooldown active'}). Schedule now or switch ID in Settings.',
                        style: TextStyle(color: AppTheme.warning, fontSize: 11.5),
                      ),
                    ],
                  ],
                  const SizedBox(height: 16),

                  // 2. Editing Style Dropdown & Skills Dropdown side-by-side
                  Text('2. Style & Skills', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: currentStyleVal,
                          isExpanded: true,
                          dropdownColor: surface,
                          style: TextStyle(color: textPrimary, fontSize: 12.5),
                          decoration: fieldDeco('Editing Style'),
                          items: [
                            const DropdownMenuItem(
                              value: 'default:white_orange',
                              child: Text('White & Orange (Default)', overflow: TextOverflow.ellipsis),
                            ),
                            for (final s in visibleStyles)
                              DropdownMenuItem(
                                value: 'custom:${s.id}',
                                child: Text(s.name, overflow: TextOverflow.ellipsis),
                              ),
                            const DropdownMenuItem(
                              value: '__manage__',
                              child: Text('+ Manage Styles...', style: TextStyle(fontWeight: FontWeight.w600)),
                            ),
                          ],
                          onChanged: (val) async {
                            if (val == null) return;
                            if (val == '__manage__') {
                              final picked = await EditingStylesManagerSheet.show(
                                context,
                                selectedStyleId: _selectedStyle?.id,
                              );
                              ref.invalidate(videoAgentStylesProvider);
                              if (picked != null && mounted) _applyCustomStyle(picked);
                            } else if (val == 'default:white_orange') {
                              setState(() => _selectedStyle = null);
                            } else if (val.startsWith('custom:')) {
                              final id = val.substring(7);
                              final match = visibleStyles.where((s) => s.id == id).firstOrNull;
                              if (match != null) _applyCustomStyle(match);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: InkWell(
                          onTap: () async {
                            final picked = await SkillsPickerSheet.show(context, initialSelectedIds: _skillIds);
                            if (picked != null && mounted) setState(() => _skillIds = picked);
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: InputDecorator(
                            decoration: fieldDeco('Editing Skills').copyWith(
                              suffixIcon: Icon(Icons.arrow_drop_down_rounded, color: textSecondary),
                            ),
                            child: Text(
                              '6 Base + ${_skillIds.length}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: textPrimary, fontSize: 12.5),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 3. Video Format & Voiceover
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _aspectRatio,
                          isExpanded: true,
                          dropdownColor: surface,
                          style: TextStyle(color: textPrimary, fontSize: 12.5),
                          decoration: fieldDeco('Aspect Ratio'),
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
                          isExpanded: true,
                          dropdownColor: surface,
                          style: TextStyle(color: textPrimary, fontSize: 12.5),
                          decoration: fieldDeco('Target Length'),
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
                          isExpanded: true,
                          dropdownColor: surface,
                          style: TextStyle(color: textPrimary, fontSize: 12.5),
                          decoration: fieldDeco('Voice Mode'),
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
                            initialValue: kAllowedVideoVoiceIds.contains(_voiceId) ? _voiceId : 'ryan',
                            isExpanded: true,
                            dropdownColor: surface,
                            style: TextStyle(color: textPrimary, fontSize: 12.5),
                            decoration: fieldDeco('Voice Speaker'),
                            items: kVideoAgentVoices
                                .map((v) => DropdownMenuItem(
                                      value: v.id,
                                      child: Text(v.label, overflow: TextOverflow.ellipsis),
                                    ))
                                .toList(),
                            onChanged: (v) => setState(() => _voiceId = v ?? 'ryan'),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 4. Posting Time & Lead Trigger Window (Single Dropdown!)
                  Text('3. Posting Time & AI Trigger',
                      style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: _pickPostingTime,
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                            decoration: BoxDecoration(
                              color: surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: border),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.schedule_rounded, size: 18, color: AppTheme.primary),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('Posting Time', style: TextStyle(color: textSecondary, fontSize: 10.5)),
                                      Text(
                                        _postingTimeFormatted,
                                        style: TextStyle(color: textPrimary, fontWeight: FontWeight.w700, fontSize: 13.5),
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
                        child: DropdownButtonFormField<int>(
                          initialValue: _leadOptions.contains(_leadMinutes) ? _leadMinutes : 30,
                          isExpanded: true,
                          dropdownColor: surface,
                          style: TextStyle(color: textPrimary, fontSize: 12.5),
                          decoration: fieldDeco('Create Video Before'),
                          items: _leadOptions
                              .map((m) => DropdownMenuItem(
                                    value: m,
                                    child: Text(m == 30 ? '30m (Default)' : '${m}m before'),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => _leadMinutes = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _timezone,
                    isExpanded: true,
                    dropdownColor: surface,
                    style: TextStyle(color: textPrimary, fontSize: 12.5),
                    decoration: fieldDeco('Timezone'),
                    items: tzOptions
                        .map((tz) => DropdownMenuItem(value: tz, child: Text(tz, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _timezone = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.primary.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.bolt_rounded, color: AppTheme.primary, size: 17),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'AI triggers at $_triggerTimePreview ($_timezone) -> auto-posts $_postingTimeFormatted',
                            style: TextStyle(color: textPrimary, fontSize: 11.5, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 5. Connected Social Platforms
                  Text('4. Auto-Publish Target Platforms',
                      style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 6),
                  if (connectedAccounts.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: border),
                      ),
                      child: Text(
                        'No active social accounts connected on this project yet.',
                        style: TextStyle(color: textSecondary, fontSize: 12),
                      ),
                    )
                  else
                    Material(
                      color: surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: border),
                      ),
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
                            activeColor: AppTheme.primary,
                            checkColor: Colors.white,
                            title: Row(
                              children: [
                                Text(
                                  acc.platformTitle,
                                  style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 13),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    acc.username != null && acc.username!.isNotEmpty
                                        ? '@${acc.username}'
                                        : acc.accountName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: textSecondary, fontSize: 12),
                                  ),
                                ),
                                if (acc.reauthRequired)
                                  Text('Re-auth', style: TextStyle(color: AppTheme.warning, fontSize: 11)),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: (_saving || !hasConnectedEngine) ? null : _saveAutomation,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.rocket_launch_rounded, size: 18),
              label: Text(_saving
                  ? 'Scheduling AI Auto-Pilot...'
                  : 'Enable AI 2D Auto-Pilot (${widget.pieces.length} ${widget.pieces.length == 1 ? 'Date' : 'Dates'})'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                textStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
