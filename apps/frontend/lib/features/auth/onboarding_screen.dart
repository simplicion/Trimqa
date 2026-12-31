import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/social_api_client.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/common.dart';
import '../../data/models/brand_voice.dart';
import '../../data/models/project.dart';
import '../projects/brand_voice_form.dart';
import '../projects/project_provider.dart';
import '../video_agent/widgets/cli_agents_sheet.dart';
import 'auth_provider.dart';

/// Post-signup onboarding flow shared by Email & Google signups:
/// Step 1: Name & basic creator details
/// Step 2: First Brand / Project setup -> Home
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _profileForm = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _username;
  late final TextEditingController _phone;
  late final TextEditingController _country;
  late final TextEditingController _bio;
  final _projectName = TextEditingController();

  BrandVoice _voice = BrandVoice(projectId: '');
  String? _pickedLogoPath;
  String _tz = 'UTC';
  int _step = 0; // 0 = basic details, 1 = first project
  bool _saving = false;
  bool _seeded = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController();
    _username = TextEditingController();
    _phone = TextEditingController();
    _country = TextEditingController();
    _bio = TextEditingController();
    final local = DateTime.now().timeZoneName;
    _tz = timezoneOptions.firstWhere((t) => t.endsWith(local), orElse: () => 'UTC');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_seeded) {
      final u = ref.read(sessionProvider).valueOrNull?.user;
      if (u != null) {
        _name.text = u.name;
        _username.text = u.username ?? '';
        _phone.text = u.phone ?? '';
        _country.text = u.country ?? '';
        _bio.text = u.bio ?? '';
      }
      _seeded = true;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _phone.dispose();
    _country.dispose();
    _bio.dispose();
    _projectName.dispose();
    super.dispose();
  }

  Future<void> _saveBasicDetailsAndContinue() async {
    if (!(_profileForm.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).completeProfileOnboarding(
            name: _name.text.trim(),
            username: _username.text.trim(),
            phone: _phone.text.trim(),
            country: _country.text.trim(),
            bio: _bio.text.trim(),
            onboardingCompleted: false,
          );
      if (mounted) setState(() => _step = 1);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _finishWithProject() async {
    if (_projectName.text.trim().length < 2) {
      setState(() => _error = 'Enter a project name (at least 2 characters).');
      return;
    }
    final voiceErr = validateMandatoryBrandVoice(_voice);
    if (voiceErr != null) {
      setState(() => _error = voiceErr);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final input = CreateProjectInput(
        name: _projectName.text.trim(),
        description: '',
        socialServices: const ['content_calendar', 'short_form_video', 'publishing'],
        brandVoice: _voice,
        connectedAccountIds: const [],
        settings: ProjectSettings(approvalRequired: false, defaultTimezone: _tz),
      );
      final hasPaidAccess = ref.read(sessionProvider).valueOrNull?.entitlement.hasSocial == true;
      Project? created;
      if (hasPaidAccess) {
        created = await ref.read(socialApiProvider).createProject(input);
      } else {
        final res = await ref.read(authRepositoryProvider).createOnboardingProject(input.toJson());
        final pJson = jMap(res['project'] ?? res);
        if (pJson['id'] != null) created = Project.fromJson(pJson);
      }
      if (created != null && _pickedLogoPath != null && hasPaidAccess) {
        try {
          await ref.read(socialApiProvider).uploadBrandLogo(created.id, _pickedLogoPath!);
        } catch (_) {}
      }
      ref.invalidate(allProjectsProvider);
      ref.invalidate(projectListProvider);
      if (created != null) {
        await ref.read(activeProjectIdProvider.notifier).select(created.id);
        CliAgentsManagerSheet.pendingAutoPromptProjectId = created.id;
      }
      await ref.read(sessionProvider.notifier).completeProfileOnboarding(
            name: _name.text.trim(),
            username: _username.text.trim(),
            phone: _phone.text.trim(),
            country: _country.text.trim(),
            bio: _bio.text.trim(),
            onboardingCompleted: true,
          );
      // AppRouter redirects automatically to /home (or /locked if unpaid)
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _skipProjectCreation() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).completeProfileOnboarding(
            name: _name.text.trim(),
            username: _username.text.trim(),
            phone: _phone.text.trim(),
            country: _country.text.trim(),
            bio: _bio.text.trim(),
            onboardingCompleted: true,
          );
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_step == 0 ? 'Your Profile' : 'First Project'),
        leading: _step == 1
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: _saving ? null : () => setState(() => _step = 0),
              )
            : null,
        actions: [
          if (_step == 1)
            TextButton(
              key: const Key('onboarding.skipProject'),
              onPressed: _saving ? null : _skipProjectCreation,
              child: const Text('Skip'),
            ),
        ],
      ),
      body: SafeArea(
        child: _step == 0
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Form(
                  key: _profileForm,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Tell us about yourself',
                            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Personalize your Trimqa workspace before creating your first brand.',
                            style: TextStyle(color: AppTheme.textSecondary, fontSize: 13.5),
                          ),
                          const SizedBox(height: 20),
                          TextFormField(
                            key: const Key('onboarding.name'),
                            controller: _name,
                            textCapitalization: TextCapitalization.words,
                            decoration: fieldDecoration('Full name *', hint: 'e.g. Riya Sharma'),
                            validator: (v) => (v == null || v.trim().length < 2) ? 'Enter your name (min 2 chars)' : null,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            key: const Key('onboarding.username'),
                            controller: _username,
                            decoration: fieldDecoration('Creator handle (optional)', hint: 'e.g. riya_creates'),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  key: const Key('onboarding.country'),
                                  controller: _country,
                                  textCapitalization: TextCapitalization.words,
                                  decoration: fieldDecoration('Country (optional)', hint: 'India / US'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextFormField(
                                  key: const Key('onboarding.phone'),
                                  controller: _phone,
                                  keyboardType: TextInputType.phone,
                                  decoration: fieldDecoration('Phone (optional)', hint: '+91...'),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            key: const Key('onboarding.bio'),
                            controller: _bio,
                            maxLines: 2,
                            decoration: fieldDecoration('What do you create? (optional)', hint: 'AI tutorials, SaaS growth, tech reviews...'),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 12),
                            Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 13)),
                          ],
                          const SizedBox(height: 20),
                          SizedBox(
                            height: 50,
                            child: FilledButton(
                              key: const Key('onboarding.continueProfile'),
                              onPressed: _saving ? null : _saveBasicDetailsAndContinue,
                              style: FilledButton.styleFrom(
                                backgroundColor: AppTheme.primary,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              child: _saving
                                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : const Text('Continue to Workspace Setup', style: TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Create your first project',
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Trimqa uses this Brand DNA for AI scripts, 2D motion styles, and auto-calendars.',
                      style: TextStyle(color: AppTheme.textSecondary, fontSize: 13.5),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      key: const Key('onboarding.projectName'),
                      controller: _projectName,
                      textCapitalization: TextCapitalization.words,
                      decoration: fieldDecoration('Project / Brand name *', hint: 'e.g. Acme Studio'),
                    ),
                    const SizedBox(height: 14),
                    BrandVoiceForm(
                      initial: _voice,
                      showBrandTypeSelector: false,
                      onChanged: (v) => setState(() => _voice = v),
                      onLogoPicked: (p) => setState(() => _pickedLogoPath = p),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 13)),
                    ],
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 50,
                      child: FilledButton(
                        key: const Key('onboarding.finishProject'),
                        onPressed: _saving ? null : _finishWithProject,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.primary,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        child: _saving
                            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Text('Finish Setup & Enter Studio', style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
