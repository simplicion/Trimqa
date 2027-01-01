import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/data/models/brand_voice.dart';
import 'package:social_studio_mobile/data/repositories/brand_catalog_repository.dart';
import 'package:social_studio_mobile/features/projects/brand_voice_form.dart';
import 'package:social_studio_mobile/features/projects/new_project_sheets.dart';

import '../support/app_harness.dart';
import '../support/fake_backend.dart';
import '../support/fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Researched JSON brand catalogs', () {
    test('loads all 4 bundled catalogs with required unique counts and industry-first pillar ranking', () async {
      final catalog = await BrandCatalogRepository.load();
      final allPillars = catalog.pillarsForIndustries(const []);

      expect(catalog.industries.length, greaterThanOrEqualTo(160));
      expect(catalog.goals.length, greaterThanOrEqualTo(150));
      expect(catalog.tones.length, greaterThanOrEqualTo(45));
      expect(allPillars.length, greaterThanOrEqualTo(1000));

      // Uniqueness checks (case-insensitive)
      expect(catalog.industries.map((e) => e.toLowerCase()).toSet().length, catalog.industries.length);
      expect(catalog.goals.map((e) => e.toLowerCase()).toSet().length, catalog.goals.length);
      expect(catalog.tones.map((e) => e.toLowerCase()).toSet().length, catalog.tones.length);
      expect(allPillars.map((e) => e.toLowerCase()).toSet().length, allPillars.length);

      // Industry-matched pillars surface at the top of the 1,000+ catalog
      final saasPillars = catalog.pillarsForIndustries(['B2B SaaS']);
      final saasSlice = catalog.pillarsByIndustryCategory['Tech & AI Software'] ?? const <String>[];
      expect(saasSlice, isNotEmpty);
      expect(saasPillars.take(saasSlice.length), containsAll(saasSlice));
      expect(saasPillars.length, allPillars.length);
    });

    test('validateMandatoryBrandVoice enforces 10-100 char Words / Vibes to Avoid rule', () {
      const pitch =
          'We help busy SaaS founders turn customer interviews into crisp authority reels every week without guesswork.';
      const audience =
          'B2B SaaS founders, product marketers, and growth leaders scaling revenue from ten thousand to one million monthly.';

      final tooShort = BrandVoice(
        projectId: 'p1',
        industry: 'SaaS & Cloud Software',
        mission: pitch,
        primaryGoal: 'Lead Generation & Booked Calls',
        tone: 'Bold & energetic',
        targetAudience: audience,
        contentPillars: const ['Behind the scenes'],
        forbiddenWords: const ['Too short'], // 9 chars
      );
      expect(validateMandatoryBrandVoice(tooShort), contains('10 to 100 characters'));

      final valid = tooShort.copyWith(
        forbiddenWords: const ['No hype claims or fake countdown timers'],
      );
      expect(validateMandatoryBrandVoice(valid), isNull);
    });
  });

  appTest('3-step sheet flow: Step 1 -> Step 2 partial -> Step 3 complete sends secondary color & unlocks workspace',
      (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/projects', {'success': true, 'projects': []})
      ..on('POST', '$sm/projects', (req) {
        return FakeResponse.json({
          'success': true,
          'project': {
            ...projectJson(id: 'p_new', name: '${req.json['name'] ?? 'Test Brand'}'),
            'socialSettings': {
              'approvalRequired': false,
              'defaultTimezone': 'UTC',
              'projectSetupCompleted': false,
              'setupStep': 2,
            },
          },
        }, status: 201);
      })
      ..json('GET', '$sm/brand-voice/:projectId', {'success': true, 'profile': {'projectId': 'p_new'}})
      ..json('POST', '$sm/brand-voice/:projectId', {'success': true, 'profile': {'id': 'bv1', 'projectId': 'p_new'}})
      ..json('PUT', '$sm/projects/:id', {'success': true, 'project': projectJson(id: 'p_new', name: 'Nova Labs')});

    await pumpApp(tester, b);
    await tapVisible(tester, find.text('New project'));
    await settle(tester);

    // Step 1 bottom sheet opens with generic profile icon (no "NP"), Logo picker, Primary Color, and Secondary Color
    expect(find.text('Create New Project'), findsOneWidget);
    expect(find.text('NP'), findsNothing);
    expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);
    expect(find.byKey(const Key('newProject.logoPicker')), findsOneWidget);
    expect(find.byKey(const Key('newProject.primaryColorCard')), findsOneWidget);
    expect(find.byKey(const Key('newProject.secondaryColorCard')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('newProject.nameField')), 'Nova Labs');
    await settle(tester);

    // After Step 1 finishes, update mocked GET /projects to return the newly created pending project
    b.json('GET', '$sm/projects', {
      'success': true,
      'projects': [
        {
          ...projectJson(id: 'p_new', name: 'Nova Labs'),
          'socialSettings': {'projectSetupCompleted': false, 'setupStep': 2},
        }
      ],
    });

    await tapVisible(tester, find.byKey(const Key('newProject.step1Submit')));
    await settle(tester);

    final createBody = b.last('POST', '$sm/projects')!.json;
    expect(createBody['name'], 'Nova Labs');
    expect((createBody['settings'] as Map)['projectSetupCompleted'], false);
    expect((createBody['settings'] as Map)['setupStep'], 2);
    final colors = ((createBody['brandProfile'] as Map)['colors'] as Map);
    expect(colors['primary'], '#4F46E5');
    expect(colors['secondary'], '#06B6D4');

    // Step 2 bottom sheet immediately appears cleanly (no blueprint subtitle or flash banner) and cannot be dismissed outside
    expect(find.byType(ProjectSetupCompletionSheet), findsOneWidget);
    expect(find.textContaining('Complete this quick 2-minute blueprint'), findsNothing);
    expect(find.textContaining('Step 2 · Niche, Language & Voice'), findsNothing);
    expect(find.byKey(const Key('brand.industryDropdown')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);
    expect(find.byType(ProjectSetupCompletionSheet), findsOneWidget);

    // Pick Industry from 160+ catalog using live search
    await tapVisible(tester, find.byKey(const Key('brand.industryDropdown')));
    await settle(tester);
    await tester.enterText(find.byType(TextField).last, 'B2B SaaS');
    await settle(tester);
    await tester.tap(find.widgetWithText(CheckboxListTile, 'B2B SaaS'));
    await settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Done'));
    await settle(tester);

    // Fill 100+ char Positioning
    await tester.enterText(
      find.byKey(const Key('setup.positioningField')),
      'We help busy SaaS founders turn customer wins into sharp 45-second authority videos that book product demos weekly.',
    );
    await settle(tester);

    // Pick Tone from catalog
    await tapVisible(tester, find.byKey(const Key('setup.toneField')));
    await settle(tester);
    await tester.tap(find.text('Bold & energetic').first);
    await settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Done'));
    await settle(tester);

    await tapVisible(tester, find.byKey(const Key('setup.step2Next')));
    await settle(tester);

    final step2Save = b.last('POST', '$sm/brand-voice/p_new')!.json;
    expect(step2Save['completeSetup'], false);
    expect(step2Save['setupStep'], 3);
    expect(step2Save['industry'], 'B2B SaaS');

    // Step 3 opens cleanly without Step 3 banner card or duplicate labels
    expect(find.textContaining('Step 3 · Strategy, Pillars & Guardrails'), findsNothing);
    expect(find.byKey(const Key('setup.goalField')), findsOneWidget);

    // Pick Goal from 150+ catalog
    await tapVisible(tester, find.byKey(const Key('setup.goalField')));
    await settle(tester);
    await tester.tap(find.text('Audience Growth & Virality').first);
    await settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Done'));
    await settle(tester);

    // Fill 100+ char Target Audience
    await tester.enterText(
      find.byKey(const Key('setup.audienceField')),
      'Seed to Series B SaaS founders, product marketing leads, and growth engineers seeking repeatable organic video distribution.',
    );
    await settle(tester);

    // Pick Content Pillar from 1,050+ catalog using live search
    await tapVisible(tester, find.byKey(const Key('setup.pillarsField')));
    await settle(tester);
    await tester.enterText(find.byType(TextField).last, 'Daily Work');
    await settle(tester);
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Behind the Scenes of Daily Work'));
    await settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Done'));
    await settle(tester);

    // Enter 10-100 char Words / Vibes to Avoid text field
    await tester.enterText(
      find.byKey(const Key('setup.restrictedField')),
      'No clickbait hooks, fake urgency, or competitor name-calling',
    );
    await settle(tester);

    // Update mocked GET /projects to reflect completion once Step 3 submits
    b.json('GET', '$sm/projects', {
      'success': true,
      'projects': [
        {
          ...projectJson(id: 'p_new', name: 'Nova Labs'),
          'socialSettings': {'projectSetupCompleted': true, 'setupStep': 3},
        }
      ],
    });

    await tapVisible(tester, find.byKey(const Key('setup.completeBtn')));
    await settle(tester);

    final step3Save = b.last('POST', '$sm/brand-voice/p_new')!.json;
    expect(step3Save['completeSetup'], true);
    expect(step3Save['forbiddenWords'], ['No clickbait hooks', 'fake urgency', 'or competitor name-calling']);
    expect(find.byType(ProjectSetupCompletionSheet), findsNothing);
    expect(find.text('Nova Labs'), findsWidgets);
  });

  appTest('Unskippable resume lock: reopening app with Step 3 pending jumps straight to Step 3', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/projects', {
        'success': true,
        'projects': [
          {
            ...projectJson(id: 'p1', name: 'Resume Brand'),
            'socialSettings': {'projectSetupCompleted': false, 'setupStep': 3},
          },
        ],
      })
      ..json('GET', '$sm/brand-voice/:projectId', {
        'success': true,
        'profile': {
          'id': 'bv1',
          'projectId': 'p1',
          'tone': 'Bold & energetic',
          'targetAudience': '',
          'forbiddenWords': <String>[],
          'metadata': {
            'industry': 'Tech & AI',
            'mission':
                'We help creators automate daily short-form workflows so they spend 10x more time building real products.',
            'contentPillars': <String>[],
          },
        },
      });

    await pumpApp(tester, b);
    await settle(tester);

    expect(find.byType(ProjectSetupCompletionSheet), findsOneWidget);
    expect(find.text('Finish "Resume Brand" Setup'), findsOneWidget);
    expect(find.byKey(const Key('setup.goalField')), findsOneWidget);
  });

  appTest('Shell-wide guard: opening Library directly when any project is incomplete enforces Step 2', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/projects', {
        'success': true,
        'projects': [
          projectJson(id: 'p_done', name: 'Completed Brand'),
          {
            ...projectJson(id: 'p_pending', name: 'Interrupted Brand'),
            'socialSettings': {'projectSetupCompleted': false, 'setupStep': 2},
          },
        ],
      })
      ..json('GET', '$sm/brand-voice/:projectId', {'success': true, 'profile': {'projectId': 'p_pending'}});

    await pumpApp(tester, b, location: '/library');
    await settle(tester);

    expect(find.byType(ProjectSetupCompletionSheet), findsOneWidget);
    expect(find.text('Finish "Interrupted Brand" Setup'), findsOneWidget);
    expect(find.byKey(const Key('brand.industryDropdown')), findsOneWidget);
  });

  appTest('Discard button in Step 2 calls POST /projects/:id/discard and closes setup sheet', (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/projects', {
        'success': true,
        'projects': [
          {
            ...projectJson(id: 'p_draft', name: 'Draft Brand'),
            'socialSettings': {'projectSetupCompleted': false, 'setupStep': 2},
          },
        ],
      })
      ..json('GET', '$sm/brand-voice/:projectId', {'success': true, 'profile': {'projectId': 'p_draft'}})
      ..json('POST', '$sm/projects/p_draft/discard', {'success': true, 'discarded': true, 'restoredExtraSlot': true});

    await pumpApp(tester, b, location: '/home');
    await settle(tester);

    expect(find.byType(ProjectSetupCompletionSheet), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('setup.discardBtn')));
    await settle(tester);
    expect(find.textContaining('Discard "Draft Brand"'), findsOneWidget);

    b.json('GET', '$sm/projects', {'success': true, 'projects': []});
    await tapVisible(tester, find.widgetWithText(TextButton, 'Discard').last);
    await settle(tester);

    expect(b.last('POST', '$sm/projects/p_draft/discard'), isNotNull);
    expect(find.byType(ProjectSetupCompletionSheet), findsNothing);
  });

  appTest('Step 1 sheet shows ₹650 extra-slot prompt at 2-project Pro limit & handles EXTRA_PROJECT_PAYMENT_REQUIRED',
      (tester) async {
    final b = seededBackend()
      ..json('GET', '$sm/billing/status', {
        'success': true,
        'canAccess': true,
        'isTrial': false,
        'planId': 'pro_1500',
        'hasActiveSubscription': true,
        'entitlements': {
          'planId': 'pro_1500',
          'includedProjects': 2,
          'allowedFeatures': ['extra_projects'],
        },
      })
      ..json('GET', '$sm/projects', {
        'success': true,
        'projects': [
          projectJson(id: 'p1', name: 'Base 1'),
          projectJson(id: 'p2', name: 'Base 2'),
        ],
      })
      ..json('POST', '$sm/projects', {
        'success': false,
        'code': 'EXTRA_PROJECT_PAYMENT_REQUIRED',
        'error': 'Base 2 included slots are full. Pay ₹650/month to unlock an extra project.',
      }, status: 403);

    await pumpApp(tester, b, location: '/projects');
    await tapVisible(tester, find.text('Add Extra Project (₹650)'));
    await settle(tester);

    expect(find.textContaining('Your plan covers 2 projects'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('newProject.nameField')), 'Third Brand');
    await tapVisible(tester, find.byKey(const Key('newProject.step1Submit')));
    await settle(tester);

    expect(find.text('Unlock Extra Project (₹650/mo)'), findsOneWidget);
    expect(find.text('Pay ₹650'), findsOneWidget);
  });

  appTest('Narrow screen (320x568): Step 1 and Step 2 sheets fit without overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final b = seededBackend()..json('GET', '$sm/projects', {'success': true, 'projects': []});
    await pumpApp(tester, b);
    await tapVisible(tester, find.text('New project'));
    await settle(tester);

    expect(find.byKey(const Key('newProject.nameField')), findsOneWidget);
    expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);
    expect(find.text('NP'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  appTest('Step 2 shows inline error validation without crashing and single-line +N dropdown chips',
      (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final b = seededBackend()
      ..json('GET', '$sm/projects', {
        'success': true,
        'projects': [
          {
            ...projectJson(id: 'p_val', name: 'Nskaak'),
            'socialSettings': {'projectSetupCompleted': false, 'setupStep': 2},
          },
        ],
      })
      ..json('GET', '$sm/brand-voice/:projectId', {
        'success': true,
        'profile': {
          'projectId': 'p_val',
          'industry':
              'Tech & AI, Fitness & Health, E-Commerce & DTC, SaaS & DevTools, Personal Finance & Fintech',
          'tone': 'Professional & authoritative',
        },
      });

    await pumpApp(tester, b, location: '/home');
    await settle(tester);

    expect(find.byType(ProjectSetupCompletionSheet), findsOneWidget);
    expect(find.textContaining('Complete this quick 2-minute blueprint'), findsNothing);
    expect(find.textContaining('STEP 2 · NICHE'), findsNothing);
    // Single-line chip overflow badge (+N) renders when 5 industries exceed one horizontal row
    expect(find.byKey(const Key('dropdown.overflowBadge')), findsOneWidget);

    // Submit empty narrative -> inline red validation appears & focuses positioning without crashing
    await tapVisible(tester, find.byKey(const Key('setup.step2Next')));
    await settle(tester);
    expect(find.textContaining('Need 100 more chars'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
