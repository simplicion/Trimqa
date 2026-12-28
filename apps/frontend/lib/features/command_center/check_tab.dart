import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/common.dart';
import '../../data/models/vault_item.dart';
import '../library/save_to_folder_sheet.dart';
import '../planner/assign_to_calendar_sheet.dart';
import '../projects/project_provider.dart';
import '../trend_lab/draft_post_sheet.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/advanced_video_settings_sheet.dart';
import 'cc_widgets.dart';
import 'check_results.dart';
import 'create_tab.dart' show FeedPreview;

/// Closed-loop content checks & AI improvement tools for one platform.
/// Tool ids for [CheckTab.tools]: hook, reaction, caption, script, voice, profile, result.
const checkToolIds = ['hook', 'reaction', 'caption', 'script', 'voice', 'profile', 'result'];

class CheckTab extends ConsumerStatefulWidget {
  const CheckTab({
    super.key,
    required this.platform,
    this.tools,
    this.projectId,
    this.initialText,
  });

  final String platform;

  /// Only these tools (null = all). Trend Lab's Check My Content opens one tool at a time.
  final Set<String>? tools;

  /// Project for AI improvement, reaction simulator, Library saves, Draft Post, and 2D Studio.
  final String? projectId;

  /// Optional seed text when launched from Trend Lab / Studio / Library into a specific tool.
  final String? initialText;

  @override
  ConsumerState<CheckTab> createState() => _CheckTabState();
}

class _CheckTabState extends ConsumerState<CheckTab> with AutomaticKeepAliveClientMixin {
  final _hook = TextEditingController();
  final _caption = TextEditingController();
  final _title = TextEditingController();
  final _script = TextEditingController();
  final _voice = TextEditingController();
  final _handle = TextEditingController();
  final _name = TextEditingController();
  final _bio = TextEditingController();
  final _about = TextEditingController();
  final _link = TextEditingController();
  final _views = TextEditingController();
  final _median = TextEditingController();
  final _shares = TextEditingController();
  final _hold = TextEditingController();
  final _react = TextEditingController();

  bool _spoken = true;
  bool? _photo;
  bool? _banner;
  String _reactKind = 'hook';

  // Closed-loop check + improve states (keyed by tool id)
  final Map<String, Json?> _checkData = {};
  final Map<String, Json?> _improveData = {};
  final Map<String, Object?> _errors = {};
  final Set<String> _busyCheck = {};
  final Set<String> _busyImprove = {};
  Json? _connectedAuditData;

  late final _all = [_hook, _caption, _title, _script, _voice, _handle, _name, _bio, _about, _link, _views, _median, _shares, _hold, _react];

  bool _on(String id) => widget.tools == null || widget.tools!.contains(id);
  String? get _projectId => widget.projectId ?? ref.read(activeProjectProvider).valueOrNull?.id;
  String get _bioLabel => switch (widget.platform) { 'linkedin' => 'Headline', 'youtube' => 'Channel description', 'facebook' => 'Intro', _ => 'Bio' };

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final seed = (widget.initialText ?? '').trim();
    if (seed.isNotEmpty) {
      if (_on('hook')) _hook.text = seed;
      if (_on('reaction')) _react.text = seed;
      if (_on('caption')) _caption.text = seed;
      if (_on('script')) _script.text = seed;
      if (_on('voice')) _voice.text = seed;
      if (_on('profile')) _bio.text = seed;
    }
  }

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _runCheck(String id, Future<Json> Function() fn, {TextEditingController? needs, String? hint}) async {
    if (_busyCheck.contains(id)) return;
    if (needs != null && needs.text.trim().isEmpty) {
      showInfo(context, hint ?? 'Enter input first.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busyCheck.add(id);
      _errors[id] = null;
    });
    try {
      final res = await fn();
      if (!mounted) return;
      setState(() => _checkData[id] = res);
    } catch (e) {
      if (mounted) setState(() => _errors[id] = e);
    } finally {
      if (mounted) setState(() => _busyCheck.remove(id));
    }
  }

  Future<void> _runImprove(String id, Future<Json> Function() fn, {TextEditingController? needs, String? hint}) async {
    if (_busyImprove.contains(id)) return;
    if (needs != null && needs.text.trim().isEmpty) {
      showInfo(context, hint ?? 'Enter input first.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busyImprove.add(id);
      _errors['$id-improve'] = null;
    });
    try {
      final res = await fn();
      if (!mounted) return;
      setState(() => _improveData[id] = res);
    } catch (e) {
      if (mounted) setState(() => _errors['$id-improve'] = e);
    } finally {
      if (mounted) setState(() => _busyImprove.remove(id));
    }
  }

  void _openDraftPost({required String text, String format = 'text', String videoForm = 'short'}) {
    final pid = _projectId;
    if (pid == null) {
      showInfo(context, 'Open a project first.');
      return;
    }
    showDraftPostSheet(context, projectId: pid, initialIdea: text, initialFormat: format, initialVideoForm: videoForm);
  }

  void _open2dVideo(String promptText) {
    final pid = _projectId;
    if (pid == null) {
      showInfo(context, 'Open a project first.');
      return;
    }
    open2dAnimationFlow(context, ref, projectId: pid, initialInputMode: Create2dInputMode.script, initialPrompt: promptText);
  }

  Future<void> _saveToLibrary({required String title, required String content, VaultNoteCategory category = VaultNoteCategory.general, required String tag}) async {
    await SaveToFolderSheet.show(
      context,
      defaultTitle: title,
      content: content,
      category: category,
      tags: ['check-content', tag, widget.platform],
    );
  }

  Future<void> _assignCheckResultToCalendar({
    required String title,
    required String format,
    required String text,
    String? hook,
  }) async {
    final pid = _projectId;
    if (pid == null) {
      showInfo(context, 'Open a project first.');
      return;
    }
    await AssignToCalendarSheet.showSingle(
      context,
      projectId: pid,
      piece: buildCalendarAssignPiecePayload(
        title: title,
        format: format,
        platform: widget.platform,
        pillar: 'Check My Content',
        hook: hook,
        scriptText: format == 'video' ? text : null,
        caption: text,
      ),
    );
  }

  // ------------------------------------------------------------------ per-tool check & improve handlers

  Future<void> _checkHook() => _runCheck(
        'hook',
        () => ref.read(socialApiProvider).platformTool(widget.platform, 'hooks/score', {
          'hooks': _hook.text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList(),
          'spoken': _spoken,
        }),
        needs: _hook,
        hint: 'Type a hook first.',
      );

  Future<void> _improveHook() {
    final firstLine = _hook.text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).firstOrNull ?? '';
    return _runImprove(
      'hook',
      () => ref.read(socialApiProvider).improveHook(widget.platform, hook: firstLine, spoken: _spoken, projectId: _projectId),
      needs: _hook,
      hint: 'Type a hook to improve first.',
    );
  }

  Future<void> _checkReaction() => _runCheck(
        'reaction',
        () => ref.read(socialApiProvider).platformTool(widget.platform, 'check/reaction', {
          'kind': _reactKind,
          'text': _react.text,
          'projectId': ?_projectId,
        }),
        needs: _react,
        hint: 'Paste what you want to test first.',
      );

  Future<void> _improveReaction() {
    final prevPanel = jMap(_checkData['reaction']?['panel']);
    final confusions = jStrList(prevPanel['confusions']);
    return _runImprove(
      'reaction',
      () => ref.read(socialApiProvider).improveReaction(
        widget.platform,
        kind: _reactKind,
        text: _react.text,
        confusions: confusions.isNotEmpty ? confusions : null,
        projectId: _projectId,
      ),
      needs: _react,
      hint: 'Paste what you want to improve first.',
    );
  }

  Future<void> _checkCaption() => _runCheck(
        'caption',
        () => ref.read(socialApiProvider).platformTool(widget.platform, 'copy/lint', {
          'caption': _caption.text,
          if (_title.text.trim().isNotEmpty) 'title': _title.text.trim(),
        }),
        needs: _caption,
        hint: 'Paste the caption first.',
      );

  Future<void> _improveCaption() => _runImprove(
        'caption',
        () => ref.read(socialApiProvider).improveCopy(widget.platform, caption: _caption.text, projectId: _projectId),
        needs: _caption,
        hint: 'Paste the caption to improve first.',
      );

  Future<void> _checkScript() => _runCheck(
        'script',
        () => ref.read(socialApiProvider).platformTool(widget.platform, 'beat-sheet', {'script': _script.text}),
        needs: _script,
        hint: 'Paste the script first.',
      );

  Future<void> _improveScript() => _runImprove(
        'script',
        () => ref.read(socialApiProvider).improveScript(widget.platform, script: _script.text, projectId: _projectId),
        needs: _script,
        hint: 'Paste the script to improve first.',
      );

  Future<void> _checkVoice() => _runCheck(
        'voice',
        () => ref.read(socialApiProvider).platformTool(widget.platform, 'humanize', {'text': _voice.text}),
        needs: _voice,
        hint: 'Paste some text first.',
      );

  Future<void> _improveVoice() => _runImprove(
        'voice',
        () => ref.read(socialApiProvider).rewriteHumanize(widget.platform, text: _voice.text, projectId: _projectId),
        needs: _voice,
        hint: 'Paste some text to humanize first.',
      );

  Future<void> _checkConnectedProfile() async {
    final pid = _projectId;
    if (pid == null) {
      showInfo(context, 'Open a project first.');
      return;
    }
    await _runCheck('profile-connected', () async {
      final res = await ref.read(socialApiProvider).platformTool(widget.platform, 'profile/audit-connected', {'projectId': pid});
      _connectedAuditData = res;
      final fields = jMap(res['fields']);
      if (_handle.text.trim().isEmpty && jStrOr(fields['handle'], '').isNotEmpty) {
        _handle.text = jStrOr(fields['handle'], '');
      }
      if (_name.text.trim().isEmpty && jStrOr(fields['displayName'], '').isNotEmpty) {
        _name.text = jStrOr(fields['displayName'], '');
      }
      if (_bio.text.trim().isEmpty && jStrOr(fields['bio'], '').isNotEmpty) {
        _bio.text = jStrOr(fields['bio'], '');
      }
      return res;
    });
  }

  Future<void> _checkProfile() => _runCheck(
        'profile',
        () => ref.read(socialApiProvider).platformTool(widget.platform, 'profile/audit', {
          'handle': _handle.text.trim(),
          if (_name.text.trim().isNotEmpty) 'displayName': _name.text.trim(),
          if (_bio.text.trim().isNotEmpty) 'bio': _bio.text.trim(),
          if (_about.text.trim().isNotEmpty) 'about': _about.text.trim(),
          if (_bio.text.trim().isNotEmpty || _name.text.trim().isNotEmpty) 'linkUrl': _link.text.trim(),
          'hasProfilePhoto': ?_photo,
          'hasBanner': ?_banner,
        }),
        needs: _handle,
        hint: 'Enter the handle first.',
      );

  Future<void> _improveProfile() => _runImprove(
        'profile',
        () => ref.read(socialApiProvider).improveProfile(widget.platform, {
          'handle': _handle.text.trim(),
          if (_name.text.trim().isNotEmpty) 'displayName': _name.text.trim(),
          if (_bio.text.trim().isNotEmpty) 'bio': _bio.text.trim(),
          if (_about.text.trim().isNotEmpty) 'about': _about.text.trim(),
          if (_link.text.trim().isNotEmpty) 'linkUrl': _link.text.trim(),
          'hasProfilePhoto': ?_photo,
          'hasBanner': ?_banner,
          'projectId': ?_projectId,
        }),
        needs: _handle,
        hint: 'Enter the handle first.',
      );

  Future<void> _checkResult() => _runCheck(
        'result',
        () => ref.read(socialApiProvider).platformTool(widget.platform, 'posts/audit', {
          'views': num.tryParse(_views.text.trim()),
          'medianViews': ?num.tryParse(_median.text.trim()),
          'shares': ?num.tryParse(_shares.text.trim()),
          'holdAt3sPercent': ?num.tryParse(_hold.text.trim()),
        }),
        needs: _views,
        hint: 'Enter the views first.',
      );

  Future<void> _improveResultNextMoves() => _runImprove(
        'result',
        () => ref.read(socialApiProvider).postAuditNextMoves(widget.platform, {
          'views': num.tryParse(_views.text.trim()),
          'medianViews': ?num.tryParse(_median.text.trim()),
          'shares': ?num.tryParse(_shares.text.trim()),
          'holdAt3sPercent': ?num.tryParse(_hold.text.trim()),
          'projectId': ?_projectId,
        }),
        needs: _views,
        hint: 'Enter the views first.',
      );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final label = platformLabel(widget.platform);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        if (_on('hook')) _buildHookCard(),
        if (_on('reaction')) _buildReactionCard(),
        if (_on('caption')) _buildCaptionCard(label),
        if (_on('script')) _buildScriptCard(label),
        if (_on('voice')) _buildVoiceCard(),
        if (_on('profile')) _buildProfileCard(label),
        if (_on('result')) _buildResultCard(label),
      ],
    );
  }

  // ------------------------------------------------------------------ 1. HOOK SCORE

  Widget _buildHookCard() {
    final check = _checkData['hook'];
    final imp = _improveData['hook'];
    final before = jMap(imp?['before']);
    final after = jMap(imp?['after']);
    final improvedHook = jStrOr(after['hook'], '');

    return ToolCard(
      title: 'Hook score',
      subtitle: 'Scores 3s stop power, stakes, specificity & front-loading — then rewrites & lets you re-score.',
      children: [
        TextField(controller: _hook, minLines: 2, maxLines: 5, decoration: fieldDecoration('Hook or opening line')),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Spoken on camera', style: TextStyle(fontSize: 14)),
          subtitle: Text(_spoken ? 'Must be sayable in under 3 seconds' : 'First line of a text post', style: const TextStyle(fontSize: 12)),
          value: _spoken,
          onChanged: (v) => setState(() => _spoken = v),
        ),
        _LoopActionRow(
          checkLabel: 'Score',
          improveLabel: 'Improve with AI',
          busyCheck: _busyCheck.contains('hook'),
          busyImprove: _busyImprove.contains('hook'),
          onCheck: _checkHook,
          onImprove: _improveHook,
        ),
        _ErrorSection(error: _errors['hook'], onRetry: _checkHook),
        _ErrorSection(error: _errors['hook-improve'], onRetry: _improveHook),
        if (check != null) ...[
          const SizedBox(height: 12),
          for (final h in jList(check['ranked'], (m) => m))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ScoreBadge(score: jInt(h['totalScore']) ?? 0, label: jStrOr(h['grade'], '').toLowerCase()),
                  const SizedBox(width: 10),
                  Expanded(child: Text(jStrOr(h['hook'], ''), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14))),
                ]),
                if (jStr(h['formulaName']) case final f?)
                  Padding(padding: const EdgeInsets.only(top: 4), child: Text('Shape: $f', style: TextStyle(fontSize: 12, color: AppTheme.textMuted))),
                for (final r in jStrList(h['recommendations']))
                  Padding(padding: const EdgeInsets.only(top: 4), child: Text('• $r', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary))),
              ]),
            ),
        ],
        if (imp != null && improvedHook.isNotEmpty)
          _BeforeAfterBox(
            beforeScore: jInt(before['totalScore']) ?? 0,
            afterScore: jInt(after['totalScore']) ?? 0,
            delta: jInt(imp['delta']) ?? 0,
            outputText: improvedHook,
            changes: jStrList(imp['whatChanged']),
            applyLabel: 'Apply & Re-Score',
            onApplyAndRecheck: () {
              _hook.text = improvedHook;
              _checkHook();
            },
            onCopy: () => copyText(context, improvedHook, 'Improved hook'),
            onSave: () => _saveToLibrary(title: 'Improved Hook', content: improvedHook, category: VaultNoteCategory.hook, tag: 'hook'),
            onAssignCalendar: () => _assignCheckResultToCalendar(title: improvedHook, format: _spoken ? 'video' : 'text', text: improvedHook, hook: improvedHook),
            onDraftPost: () => _openDraftPost(text: improvedHook, format: 'video', videoForm: 'short'),
            on2dVideo: () => _open2dVideo(improvedHook),
          ),
      ],
    );
  }

  // ------------------------------------------------------------------ 2. AUDIENCE REACTION

  Widget _buildReactionCard() {
    final check = _checkData['reaction'];
    final imp = _improveData['reaction'];
    final improvedText = jStrOr(imp?['improvedText'], '');
    final afterReport = jMap(imp?['after']);

    return ToolCard(
      title: 'Audience reaction simulator',
      subtitle: 'Simulates 5 personas from your audience, then rewrites weak hooks/captions to boost scroll-stop & saves.',
      children: [
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [ButtonSegment(value: 'hook', label: Text('Hook')), ButtonSegment(value: 'caption', label: Text('Caption')), ButtonSegment(value: 'script', label: Text('Script'))],
          selected: {_reactKind},
          onSelectionChanged: (s) => setState(() => _reactKind = s.first),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _react,
          minLines: _reactKind == 'hook' ? 2 : 5,
          maxLines: _reactKind == 'hook' ? 4 : 12,
          decoration: fieldDecoration(_reactKind == 'hook' ? 'Hook or opening line' : _reactKind == 'caption' ? 'Caption' : 'Script'),
        ),
        const SizedBox(height: 12),
        _LoopActionRow(
          checkLabel: 'Simulate',
          improveLabel: 'Improve & Re-Test',
          busyCheck: _busyCheck.contains('reaction'),
          busyImprove: _busyImprove.contains('reaction'),
          onCheck: _checkReaction,
          onImprove: _improveReaction,
        ),
        _ErrorSection(error: _errors['reaction'], onRetry: _checkReaction),
        _ErrorSection(error: _errors['reaction-improve'], onRetry: _improveReaction),
        if (check != null) ...[
          const SizedBox(height: 12),
          ReactionResult(data: check),
        ],
        if (imp != null && improvedText.isNotEmpty) ...[
          _BeforeAfterBox(
            beforeScore: jInt(imp['beforeScore']) ?? 0,
            afterScore: jInt(imp['afterScore']) ?? 0,
            delta: jInt(imp['delta']) ?? 0,
            outputText: improvedText,
            changes: jStrList(imp['whatChanged']),
            applyLabel: 'Apply & Re-Simulate',
            onApplyAndRecheck: () {
              _react.text = improvedText;
              _checkReaction();
            },
            onCopy: () => copyText(context, improvedText, 'Improved $_reactKind'),
            onSave: () => _saveToLibrary(
              title: 'Audience-Tested ${_reactKind.toUpperCase()}',
              content: improvedText,
              category: _reactKind == 'script' ? VaultNoteCategory.script : _reactKind == 'hook' ? VaultNoteCategory.hook : VaultNoteCategory.general,
              tag: 'reaction',
            ),
            onDraftPost: () => _openDraftPost(text: improvedText, format: _reactKind == 'caption' ? 'text' : 'video'),
            onAssignCalendar: () => _assignCheckResultToCalendar(title: 'Tested ${_reactKind.toUpperCase()}', format: _reactKind == 'caption' ? 'text' : 'video', text: improvedText),
            on2dVideo: _reactKind == 'caption' ? null : () => _open2dVideo(improvedText),
          ),
          if (afterReport.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('UPDATED AUDIENCE SIMULATION', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: AppTheme.success)),
            const SizedBox(height: 6),
            ReactionResult(data: afterReport),
          ],
        ],
      ],
    );
  }

  // ------------------------------------------------------------------ 3. CAPTION CHECK

  Widget _buildCaptionCard(String label) {
    final check = _checkData['caption'];
    final imp = _improveData['caption'];
    final before = jMap(imp?['before']);
    final after = jMap(imp?['after']);
    final improvedCaption = jStrOr(imp?['improvedCaption'], '');
    final thread = check != null ? jStrList(check['thread']) : const <String>[];
    final titleChecks = check != null ? jList(jMap(check['titleLint'])['checks'], (m) => m) : const <Json>[];

    return ToolCard(
      title: '$label caption check',
      subtitle: 'Checks feed fold, hashtags, links & ask — then rewrites to raise your $label craft score.',
      children: [
        if (widget.platform == 'youtube') ...[
          TextField(controller: _title, decoration: fieldDecoration('Video title')),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _caption,
          minLines: 4,
          maxLines: 10,
          decoration: fieldDecoration(widget.platform == 'youtube' ? 'Description' : 'Caption or post'),
        ),
        const SizedBox(height: 12),
        _LoopActionRow(
          checkLabel: 'Check',
          improveLabel: 'Improve with AI',
          busyCheck: _busyCheck.contains('caption'),
          busyImprove: _busyImprove.contains('caption'),
          onCheck: _checkCaption,
          onImprove: _improveCaption,
        ),
        _ErrorSection(error: _errors['caption'], onRetry: _checkCaption),
        _ErrorSection(error: _errors['caption-improve'], onRetry: _improveCaption),
        if (check != null) ...[
          const SizedBox(height: 12),
          Row(children: [
            ScoreBadge(score: jInt(check['score']) ?? 0),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${jInt(check['weightedLength']) ?? 0}/${jInt(check['maxChars']) ?? 0} chars · ${jStrList(check['hashtags']).length}/${jInt(check['hashtagMax']) ?? 0} hashtags',
                style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          FeedPreview(lint: check),
          const SizedBox(height: 10),
          if (titleChecks.isNotEmpty) CheckList(checks: titleChecks),
          CheckList(checks: jList(check['checks'], (m) => m)),
          if (thread.length > 1) ...[
            Text('Split into ${thread.length} posts', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
            const SizedBox(height: 6),
            for (final t in thread) Padding(padding: const EdgeInsets.only(bottom: 8), child: SelectableText(t, style: const TextStyle(fontSize: 13))),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              onPressed: () => copyText(context, thread.join('\n\n'), 'Thread'),
              child: const Text('Copy thread'),
            ),
          ],
        ],
        if (imp != null && improvedCaption.isNotEmpty)
          _BeforeAfterBox(
            beforeScore: jInt(before['score']) ?? 0,
            afterScore: jInt(after['score']) ?? 0,
            delta: jInt(imp['delta']) ?? 0,
            outputText: improvedCaption,
            changes: jStrList(imp['whatChanged']),
            applyLabel: 'Apply & Re-Check',
            onApplyAndRecheck: () {
              _caption.text = improvedCaption;
              _checkCaption();
            },
            onCopy: () => copyText(context, improvedCaption, 'Improved caption'),
            onSave: () => _saveToLibrary(title: '$label Caption', content: improvedCaption, category: VaultNoteCategory.general, tag: 'caption'),
            onAssignCalendar: () => _assignCheckResultToCalendar(title: '$label Caption', format: 'text', text: improvedCaption),
            onDraftPost: () => _openDraftPost(text: improvedCaption, format: 'text'),
          ),
      ],
    );
  }

  // ------------------------------------------------------------------ 4. SCRIPT EVALUATION

  Widget _buildScriptCard(String label) {
    final check = _checkData['script'];
    final imp = _improveData['script'];
    final improvedScript = jStrOr(imp?['improvedScript'], '');
    final beats = check != null ? jList(check['beats'], (m) => m) : const <Json>[];

    return ToolCard(
      title: 'Script evaluation',
      subtitle: 'Times every spoken beat, checks the 3s hook & replay loop, then tightens your script for 2D Video or Teleprompter.',
      children: [
        TextField(controller: _script, minLines: 4, maxLines: 12, decoration: fieldDecoration('Script, one beat per line')),
        const SizedBox(height: 12),
        _LoopActionRow(
          checkLabel: 'Time it',
          improveLabel: 'Tighten Script',
          busyCheck: _busyCheck.contains('script'),
          busyImprove: _busyImprove.contains('script'),
          onCheck: _checkScript,
          onImprove: _improveScript,
        ),
        _ErrorSection(error: _errors['script'], onRetry: _checkScript),
        _ErrorSection(error: _errors['script-improve'], onRetry: _improveScript),
        if (check != null) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(
              '${(jDouble(check['totalSeconds']) ?? 0).toStringAsFixed(1)}s · ${jInt(check['totalWords']) ?? 0} words · hook ${(jDouble(check['hookDurationSec']) ?? 0).toStringAsFixed(1)}s',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            StatusChip(
              label: jBool(check['loopDetected']) ? 'Loop connected' : 'No loop echo',
              color: jBool(check['loopDetected']) ? AppTheme.success : AppTheme.warning,
            ),
          ]),
          const SizedBox(height: 8),
          for (final b in beats)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 52, child: Text(jStrOr(b['timecode'], ''), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.accent))),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(jStrOr(b['text'], ''), style: const TextStyle(fontSize: 13)),
                    for (final f in jStrList(b['flags'])) Text(f, style: TextStyle(fontSize: 11, color: AppTheme.warning)),
                  ]),
                ),
                Text('${(jDouble(b['durationSec']) ?? 0).toStringAsFixed(1)}s', style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
              ]),
            ),
          if (!jBool(check['loopDetected']) && beats.length > 2)
            Text('Tip: End on a keyword from line 1 so the replay feels seamless.', style: TextStyle(fontSize: 12, color: AppTheme.warning)),
        ],
        if (imp != null && improvedScript.isNotEmpty)
          _BeforeAfterBox(
            beforeScore: jInt(imp['beforeScore']) ?? 0,
            afterScore: jInt(imp['afterScore']) ?? 0,
            delta: jInt(imp['delta']) ?? 0,
            outputText: improvedScript,
            changes: jStrList(imp['whatChanged']),
            applyLabel: 'Apply & Re-Time',
            onApplyAndRecheck: () {
              _script.text = improvedScript;
              _checkScript();
            },
            onCopy: () => copyText(context, improvedScript, 'Tightened script'),
            onSave: () => _saveToLibrary(title: 'Tightened Video Script', content: improvedScript, category: VaultNoteCategory.script, tag: 'script'),
            onAssignCalendar: () => _assignCheckResultToCalendar(title: 'Tightened Video Script', format: 'video', text: improvedScript),
            onDraftPost: () => _openDraftPost(text: improvedScript, format: 'video', videoForm: 'short'),
            on2dVideo: () => _open2dVideo(improvedScript),
          ),
      ],
    );
  }

  // ------------------------------------------------------------------ 5. HUMANIZE TEXT

  Widget _buildVoiceCard() {
    final check = _checkData['voice'];
    final imp = _improveData['voice'];
    final cleaned = check != null ? jStrOr(jMap(check['cleaned'])['cleanedText'], '') : '';
    final checkAfter = check != null ? jMap(check['after']) : const <String, dynamic>{};
    final burst = jMap(checkAfter['burstiness']);
    final improvedText = jStrOr(imp?['improvedText'], '');
    final impBefore = jMap(imp?['before']);
    final impAfter = jMap(imp?['after']);

    return ToolCard(
      title: 'Humanize text',
      subtitle: 'Strips AI tells & measures burstiness, then rewrites stiff sentences with natural human rhythm.',
      children: [
        TextField(controller: _voice, minLines: 4, maxLines: 10, decoration: fieldDecoration('Text to clean & humanize')),
        const SizedBox(height: 12),
        _LoopActionRow(
          checkLabel: 'Quick Clean',
          improveLabel: 'Deep Humanize',
          busyCheck: _busyCheck.contains('voice'),
          busyImprove: _busyImprove.contains('voice'),
          onCheck: _checkVoice,
          onImprove: _improveVoice,
        ),
        _ErrorSection(error: _errors['voice'], onRetry: _checkVoice),
        _ErrorSection(error: _errors['voice-improve'], onRetry: _improveVoice),
        if (check != null && cleaned.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ScoreBadge(score: jInt(jMap(check['before'])['overallScore']) ?? 0, label: 'before'),
            ScoreBadge(score: jInt(checkAfter['overallScore']) ?? 0, label: 'cleaned'),
            Text('${jInt(jMap(check['cleaned'])['totalCleaned']) ?? 0} tells fixed', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
            if (burst.isNotEmpty)
              StatusChip(
                label: 'Burstiness CV ${(jDouble(burst['coefficientOfVariation']) ?? 0).toStringAsFixed(2)}',
                color: jBool(burst['monotoneWarning']) ? AppTheme.warning : AppTheme.success,
              ),
          ]),
          const SizedBox(height: 10),
          SelectableText(cleaned, style: const TextStyle(fontSize: 13, height: 1.4)),
          for (final r in jStrList(checkAfter['recommendations']))
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('• $r', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary))),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.replay_rounded, size: 15),
              label: const Text('Apply Cleaned'),
              onPressed: () => setState(() => _voice.text = cleaned),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.copy_rounded, size: 15),
              label: const Text('Copy Cleaned'),
              onPressed: () => copyText(context, cleaned, 'Cleaned text'),
            ),
          ]),
        ],
        if (imp != null && improvedText.isNotEmpty)
          _BeforeAfterBox(
            beforeScore: jInt(impBefore['overallScore']) ?? 0,
            afterScore: jInt(impAfter['overallScore']) ?? 0,
            delta: jInt(imp['delta']) ?? 0,
            outputText: improvedText,
            changes: jStrList(imp['whatChanged']),
            applyLabel: 'Apply & Re-Check',
            onApplyAndRecheck: () {
              _voice.text = improvedText;
              _checkVoice();
            },
            onCopy: () => copyText(context, improvedText, 'Humanized text'),
            onSave: () => _saveToLibrary(title: 'Humanized Copy', content: improvedText, category: VaultNoteCategory.general, tag: 'humanized'),
            onAssignCalendar: () => _assignCheckResultToCalendar(title: 'Humanized Copy', format: 'text', text: improvedText),
            onDraftPost: () => _openDraftPost(text: improvedText, format: 'text'),
          ),
      ],
    );
  }

  // ------------------------------------------------------------------ 6. PROFILE AUDIT

  Widget _buildProfileCard(String label) {
    final check = _checkData['profile'];
    final imp = _improveData['profile'];
    final items = check != null ? jList(check['items'], (m) => m) : const <Json>[];
    final improvedBio = jStrOr(imp?['improvedBio'], '');
    final improvedName = jStrOr(imp?['improvedDisplayName'], '');
    final combinedProfileText = [
      if (improvedName.isNotEmpty) 'Name: $improvedName',
      if (improvedBio.isNotEmpty) '$_bioLabel: $improvedBio',
      if (jStrOr(imp?['improvedCta'], '').isNotEmpty) 'CTA: ${jStrOr(imp?['improvedCta'], '')}',
    ].join('\n');

    return ToolCard(
      title: '$label profile audit',
      subtitle: 'Scores your profile conversion & searchability, then rewrites bio & positioning so you pass every check.',
      children: [
        if (widget.platform != 'linkedin') ...[
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(42)),
            onPressed: _busyCheck.contains('profile-connected') ? null : _checkConnectedProfile,
            icon: _busyCheck.contains('profile-connected')
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync_rounded, size: 18),
            label: Text(_busyCheck.contains('profile-connected') ? 'Reading connected profile…' : 'Load & audit connected account'),
          ),
          _ErrorSection(error: _errors['profile-connected'], onRetry: _checkConnectedProfile),
          if (_connectedAuditData != null) ...[
            const SizedBox(height: 12),
            ConnectedAuditResult(data: _connectedAuditData!),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text('Edit fields & optimize:', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
          ),
        ],
        TextField(controller: _handle, decoration: fieldDecoration('Handle')),
        const SizedBox(height: 10),
        TextField(controller: _name, decoration: fieldDecoration(widget.platform == 'youtube' ? 'Channel name' : widget.platform == 'facebook' ? 'Page name' : 'Display name')),
        const SizedBox(height: 10),
        TextField(controller: _bio, minLines: 2, maxLines: 5, decoration: fieldDecoration(_bioLabel)),
        if (widget.platform == 'linkedin' || widget.platform == 'facebook') ...[
          const SizedBox(height: 10),
          TextField(controller: _about, minLines: 2, maxLines: 5, decoration: fieldDecoration('About')),
        ],
        const SizedBox(height: 10),
        TextField(controller: _link, decoration: fieldDecoration('Link (leave empty if none)')),
        _TriState(label: 'Profile photo set', value: _photo, onChanged: (v) => setState(() => _photo = v)),
        _TriState(label: 'Banner or cover set', value: _banner, onChanged: (v) => setState(() => _banner = v)),
        const SizedBox(height: 12),
        _LoopActionRow(
          checkLabel: 'Audit profile',
          improveLabel: 'Optimize Bio',
          busyCheck: _busyCheck.contains('profile'),
          busyImprove: _busyImprove.contains('profile'),
          onCheck: _checkProfile,
          onImprove: _improveProfile,
        ),
        _ErrorSection(error: _errors['profile'], onRetry: _checkProfile),
        _ErrorSection(error: _errors['profile-improve'], onRetry: _improveProfile),
        if (check != null) ...[
          const SizedBox(height: 12),
          if (items.isEmpty)
            Text('Fill in the name and bio to get a score.', style: TextStyle(fontSize: 13, color: AppTheme.textSecondary))
          else ...[
            Align(alignment: Alignment.centerLeft, child: ScoreBadge(score: jInt(check['totalScore']) ?? 0, label: '${items.length} fields scored')),
            const SizedBox(height: 10),
            for (final i in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(statusIcon(jStrOr(i['status'], 'FAIL')), size: 16, color: statusColor(jStrOr(i['status'], 'FAIL'))),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${jStrOr(i['name'], '')} · ${jInt(i['awardedPoints']) ?? 0}/${jInt(i['maxPoints']) ?? 0}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      Text(jStrOr(i['feedback'], ''), style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                    ]),
                  ),
                ]),
              ),
          ],
        ],
        if (imp != null && improvedBio.isNotEmpty)
          _BeforeAfterBox(
            beforeScore: jInt(jMap(imp['before'])['totalScore']) ?? 0,
            afterScore: jInt(jMap(imp['after'])['totalScore']) ?? 0,
            delta: jInt(imp['delta']) ?? 0,
            outputText: combinedProfileText,
            changes: jStrList(imp['whatChanged']),
            applyLabel: 'Apply & Re-Audit',
            onApplyAndRecheck: () {
              if (improvedName.isNotEmpty) _name.text = improvedName;
              _bio.text = improvedBio;
              _checkProfile();
            },
            onCopy: () => copyText(context, improvedBio, 'Optimized bio'),
            onSave: () => _saveToLibrary(title: '$label Profile Bio', content: combinedProfileText, category: VaultNoteCategory.general, tag: 'profile'),
          ),
      ],
    );
  }

  // ------------------------------------------------------------------ 7. POST RESULT CHECK

  Widget _buildResultCard(String label) {
    final check = _checkData['result'];
    final imp = _improveData['result'];
    final next = jMap(imp?['nextMoves']);
    final followHookMap = jMap(next['followUpHook']);
    final followHookText = jStrOr(followHookMap['hook'], '');
    final followBrief = jStrOr(next['followUpBrief'], '');
    final followFormat = jStrOr(next['followUpFormat'], 'video');
    final findings = check != null ? jStrList(check['findings']) : const <String>[];

    return ToolCard(
      title: 'Post result check',
      subtitle: 'Diagnoses post metrics against your usual median, then generates your next high-ROI follow-up post.',
      children: [
        Row(children: [
          Expanded(child: TextField(controller: _views, keyboardType: TextInputType.number, decoration: fieldDecoration('Views'))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _median, keyboardType: TextInputType.number, decoration: fieldDecoration('Your usual views'))),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: TextField(controller: _shares, keyboardType: TextInputType.number, decoration: fieldDecoration('Shares'))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _hold, keyboardType: TextInputType.number, decoration: fieldDecoration('% past 3s'))),
        ]),
        const SizedBox(height: 12),
        _LoopActionRow(
          checkLabel: 'Read result',
          improveLabel: 'Next Move Plan',
          busyCheck: _busyCheck.contains('result'),
          busyImprove: _busyImprove.contains('result'),
          onCheck: _checkResult,
          onImprove: _improveResultNextMoves,
        ),
        _ErrorSection(error: _errors['result'], onRetry: _checkResult),
        _ErrorSection(error: _errors['result-improve'], onRetry: _improveResultNextMoves),
        if (check != null) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (jDouble(check['outlierMultiple']) case final m?) StatTile(label: 'vs your usual', value: '${m}x', color: m >= 3 ? AppTheme.success : null),
            if (jDouble(check['sharesPer1k']) case final s?) StatTile(label: 'shares per 1,000', value: '$s'),
          ]),
          const SizedBox(height: 8),
          if (findings.isEmpty)
            Text('Add your usual views, shares or the 3-second hold to get a deeper diagnosis.', style: TextStyle(fontSize: 13, color: AppTheme.textSecondary))
          else
            for (final f in findings) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $f', style: const TextStyle(fontSize: 13))),
        ],
        if (next.isNotEmpty && followBrief.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.accentBlue.withValues(alpha: 0.45)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                StatusChip(label: jStrOr(next['verdict'], 'iterate').replaceAll('_', ' ').toUpperCase(), color: AppTheme.accentBlue),
                StatusChip(label: 'Recommended: $followFormat', color: AppTheme.accent),
              ]),
              const SizedBox(height: 8),
              Text(jStrOr(next['diagnosis'], ''), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const Divider(height: 18),
              if (followHookText.isNotEmpty) ...[
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ScoreBadge(score: jInt(followHookMap['totalScore']) ?? 0, label: 'hook'),
                  const SizedBox(width: 8),
                  Expanded(child: SelectableText(followHookText, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5))),
                ]),
                const SizedBox(height: 8),
              ],
              SelectableText(followBrief, style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary, height: 1.4)),
              for (final a in jStrList(next['actionItems']))
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.arrow_right_rounded, size: 16, color: AppTheme.accentBlue),
                    Expanded(child: Text(a, style: TextStyle(fontSize: 12, color: AppTheme.textSecondary))),
                  ]),
                ),
              const SizedBox(height: 12),
              _UseAnywhereBar(
                onCopy: () => copyText(context, '$followHookText\n\n$followBrief', 'Follow-up brief'),
                onSave: () => _saveToLibrary(title: 'Follow-up Plan', content: '$followHookText\n\n$followBrief', category: VaultNoteCategory.general, tag: 'post-audit'),
                onAssignCalendar: () => _assignCheckResultToCalendar(title: followHookText.isNotEmpty ? followHookText : 'Follow-up Post', format: followFormat, text: '$followHookText\n\n$followBrief', hook: followHookText),
                onDraftPost: () => _openDraftPost(text: '$followHookText\n\n$followBrief', format: followFormat == 'carousel' ? 'carousel' : followFormat == 'text' ? 'text' : 'video'),
                on2dVideo: followFormat == 'video' ? () => _open2dVideo('$followHookText\n\n$followBrief') : null,
              ),
            ]),
          ),
        ],
      ],
    );
  }
}

// ------------------------------------------------------------------ shared closed-loop UI components

class _LoopActionRow extends StatelessWidget {
  const _LoopActionRow({
    required this.checkLabel,
    required this.improveLabel,
    required this.busyCheck,
    required this.busyImprove,
    required this.onCheck,
    required this.onImprove,
  });

  final String checkLabel;
  final String improveLabel;
  final bool busyCheck;
  final bool busyImprove;
  final VoidCallback onCheck;
  final VoidCallback onImprove;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: busyCheck ? null : onCheck,
              icon: busyCheck
                  ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.fact_check_rounded, size: 17),
              label: Text(busyCheck ? 'Checking…' : checkLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton.tonalIcon(
              onPressed: busyImprove ? null : onImprove,
              icon: busyImprove
                  ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.auto_fix_high_rounded, size: 17),
              label: Text(busyImprove ? 'Improving…' : improveLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      );
}

class _ErrorSection extends StatelessWidget {
  const _ErrorSection({required this.error, required this.onRetry});
  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: ErrorView(error: error!, onRetry: onRetry, compact: true),
    );
  }
}

class _BeforeAfterBox extends StatelessWidget {
  const _BeforeAfterBox({
    required this.beforeScore,
    required this.afterScore,
    required this.delta,
    required this.outputText,
    required this.changes,
    required this.applyLabel,
    required this.onApplyAndRecheck,
    required this.onCopy,
    required this.onSave,
    this.onAssignCalendar,
    this.onDraftPost,
    this.on2dVideo,
  });

  final int beforeScore;
  final int afterScore;
  final int delta;
  final String outputText;
  final List<String> changes;
  final String applyLabel;
  final VoidCallback onApplyAndRecheck;
  final VoidCallback onCopy;
  final VoidCallback onSave;
  final VoidCallback? onAssignCalendar;
  final VoidCallback? onDraftPost;
  final VoidCallback? on2dVideo;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppTheme.success.withValues(alpha: 0.45)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text('Before & After', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppTheme.success)),
                const Spacer(),
                ScoreBadge(score: beforeScore, label: 'before'),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: Icon(Icons.arrow_forward_rounded, size: 14)),
                ScoreBadge(score: afterScore, label: 'after'),
                if (delta != 0) ...[
                  const SizedBox(width: 6),
                  StatusChip(label: '${delta > 0 ? '+' : ''}$delta', color: delta > 0 ? AppTheme.success : AppTheme.warning),
                ],
              ],
            ),
            const SizedBox(height: 10),
            SelectableText(outputText, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.4)),
            for (final c in changes)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.check_rounded, size: 14, color: AppTheme.success),
                    const SizedBox(width: 6),
                    Expanded(child: Text(c, style: TextStyle(fontSize: 12, color: AppTheme.textSecondary))),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: onApplyAndRecheck,
              icon: const Icon(Icons.replay_rounded, size: 17),
              label: Text(applyLabel),
            ),
            const SizedBox(height: 8),
            _UseAnywhereBar(onCopy: onCopy, onSave: onSave, onAssignCalendar: onAssignCalendar, onDraftPost: onDraftPost, on2dVideo: on2dVideo),
          ],
        ),
      );
}

class _UseAnywhereBar extends StatelessWidget {
  const _UseAnywhereBar({required this.onCopy, required this.onSave, this.onAssignCalendar, this.onDraftPost, this.on2dVideo});
  final VoidCallback onCopy;
  final VoidCallback onSave;
  final VoidCallback? onAssignCalendar;
  final VoidCallback? onDraftPost;
  final VoidCallback? on2dVideo;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: onCopy,
            icon: const Icon(Icons.copy_rounded, size: 15),
            label: const Text('Copy'),
          ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: onSave,
            icon: const Icon(Icons.bookmark_add_rounded, size: 15),
            label: const Text('Save'),
          ),
          if (onAssignCalendar != null)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: onAssignCalendar,
              icon: const Icon(Icons.event_available_rounded, size: 15),
              label: const Text('Add to Calendar'),
            ),
          if (onDraftPost != null)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: onDraftPost,
              icon: const Icon(Icons.edit_note_rounded, size: 15),
              label: const Text('Draft Post'),
            ),
          if (on2dVideo != null)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: on2dVideo,
              icon: const Icon(Icons.movie_creation_rounded, size: 15),
              label: const Text('2D Video'),
            ),
        ],
      );
}

/// Yes / No / Not sure. "Not sure" leaves the field out of the score.
class _TriState extends StatelessWidget {
  const _TriState({required this.label, required this.value, required this.onChanged});
  final String label;
  final bool? value;
  final ValueChanged<bool?> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
            const SizedBox(height: 6),
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 1, label: Text('Yes', maxLines: 1, softWrap: false)),
                ButtonSegment(value: 0, label: Text('No', maxLines: 1, softWrap: false)),
                ButtonSegment(value: -1, label: Text('Skip', maxLines: 1, softWrap: false)),
              ],
              selected: {value == null ? -1 : value! ? 1 : 0},
              onSelectionChanged: (s) => onChanged(s.first == -1 ? null : s.first == 1),
            ),
          ],
        ),
      );
}
