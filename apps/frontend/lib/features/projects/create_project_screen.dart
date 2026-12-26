import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/social_api_client.dart';
import '../../core/providers.dart';
import '../../core/widgets/common.dart';
import '../../data/models/brand_voice.dart';
import '../../data/models/project.dart';
import 'brand_voice_form.dart';
import 'project_provider.dart';

/// New project wizard:
/// Full-page wizard: Project Name -> Mandatory Style DNA & Voice -> Create.
class CreateProjectScreen extends ConsumerStatefulWidget {
  const CreateProjectScreen({super.key});

  @override
  ConsumerState<CreateProjectScreen> createState() => _CreateProjectScreenState();
}

class _CreateProjectScreenState extends ConsumerState<CreateProjectScreen> {
  int _step = 0;
  bool _saving = false;
  final _name = TextEditingController();
  BrandVoice _voice = BrandVoice(projectId: '');
  String? _pickedLogoPath;
  String _tz = 'UTC';

  @override
  void initState() {
    super.initState();
    final local = DateTime.now().timeZoneName;
    _tz = timezoneOptions.firstWhere((t) => t.endsWith(local), orElse: () => 'UTC');
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? _validateStep() {
    if (_step == 0) {
      if (_name.text.trim().length < 2) {
        return 'Enter a project name (at least 2 characters).';
      }
      return null;
    }
    return validateMandatoryBrandVoice(_voice);
  }

  Future<void> _create() async {
    setState(() => _saving = true);
    final input = CreateProjectInput(
      name: _name.text.trim(),
      description: '',
      socialServices: const ['content_calendar', 'short_form_video', 'publishing'],
      brandVoice: _voice,
      connectedAccountIds: const [],
      settings: ProjectSettings(approvalRequired: false, defaultTimezone: _tz),
    );
    final project = await guarded(
      context,
      () => ref.read(socialApiProvider).createProject(input),
    );
    if (!mounted) return;
    if (project == null) {
      setState(() => _saving = false);
      return;
    }

    if (_pickedLogoPath != null) {
      try {
        await ref.read(socialApiProvider).uploadBrandLogo(project.id, _pickedLogoPath!);
      } catch (_) {}
    }

    setState(() => _saving = false);
    ref.invalidate(allProjectsProvider);
    ref.invalidate(projectListProvider);
    await ref.read(activeProjectIdProvider.notifier).select(project.id);
    if (!mounted) return;
    showInfo(context, '${project.name} created');
    context.go('/home');
  }

  @override
  Widget build(BuildContext context) {
    final existingCount = ref.watch(allProjectsProvider).valueOrNull?.length ?? 0;
    if (existingCount >= kMaxProjectsPerUser) {
      return Scaffold(
        appBar: AppBar(title: const Text('New Project')),
        body: EmptyView(
          icon: Icons.folder_off_rounded,
          title: 'Project Limit Reached ($existingCount/$kMaxProjectsPerUser)',
          message: 'Each account can have up to $kMaxProjectsPerUser active projects. Delete or manage an existing project first.',
          actionLabel: 'Manage Projects',
          onAction: () => context.pop(),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('New Project'),
      ),
      body: Stepper(
        currentStep: _step,
        onStepTapped: (i) => i < _step ? setState(() => _step = i) : null,
        onStepCancel: _step == 0 ? null : () => setState(() => _step--),
        onStepContinue: () {
          final err = _validateStep();
          if (err != null) return showError(context, err);
          if (_step < 1) {
            setState(() => _step++);
          } else {
            _create();
          }
        },
        controlsBuilder: (context, d) => Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton(
                key: Key(d.stepIndex == 1 ? 'project.createBtn' : 'project.nextBtn'),
                onPressed: _saving ? null : d.onStepContinue,
                child: _saving && d.stepIndex == 1
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(d.stepIndex == 1 ? 'Create Project' : 'Next'),
              ),
              if (d.onStepCancel != null)
                TextButton(
                  onPressed: _saving ? null : d.onStepCancel,
                  child: const Text('Back'),
                ),
            ],
          ),
        ),
        steps: [
          Step(
            title: const Text('Project Details'),
            isActive: _step >= 0,
            content: TextField(
              key: const Key('project.nameField'),
              controller: _name,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: fieldDecoration(
                'Project name *',
                hint: 'e.g. Studio Daily, Brand Growth',
              ),
            ),
          ),
          Step(
            title: const Text('Style DNA & Voice'),
            subtitle: const Text('All fields required'),
            isActive: _step >= 1,
            content: BrandVoiceForm(
              initial: _voice,
              showBrandTypeSelector: false,
              onChanged: (v) => _voice = v,
              onLogoPicked: (path) => setState(() => _pickedLogoPath = path),
            ),
          ),
        ],
      ),
    );
  }
}
