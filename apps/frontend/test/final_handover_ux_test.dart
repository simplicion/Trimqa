import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:social_studio_mobile/core/content_languages.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/providers.dart';
import 'package:social_studio_mobile/core/services/active_tasks_service.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/core/widgets/ai_command_edit_bar.dart';
import 'package:social_studio_mobile/data/models/project.dart';
import 'package:social_studio_mobile/features/auth/auth_provider.dart';
import 'package:social_studio_mobile/features/auth/auth_repository.dart';
import 'package:social_studio_mobile/features/dashboard/studio_dashboard_screen.dart';
import 'package:social_studio_mobile/features/projects/project_provider.dart';
import 'package:social_studio_mobile/features/shared_content/carousel_slide_renderer.dart';
import 'package:social_studio_mobile/features/shared_content/shared_content_models.dart';
import 'package:social_studio_mobile/features/shared_content/shared_content_screen.dart';

class _MemKv implements KeyValueStore {
  final Map<String, String> _m = {};
  @override
  Future<void> delete(String key) async => _m.remove(key);
  @override
  Future<String?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String value) async => _m[key] = value;
  Future<void> clear() async => _m.clear();
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient() : super(baseUrl: 'https://test.local', tokens: TokenStore(_MemKv()));
  Map<String, dynamic>? lastBody;

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    String? idempotencyKey,
    bool auth = true,
    bool device = true,
    Duration? timeout,
    CancelToken? cancelToken,
  }) async {
    lastBody = body is Map ? Map<String, dynamic>.from(body) : null;
    if (path.contains('/ai/transform')) {
      return {
        'success': true,
        'summary': 'Converted to Tenglish with sharper hook',
        'contentType': 'video_script',
        'updatedContent': {'script': 'Idi chala simple — first 3 seconds lo hook cheyandi.'},
      };
    }
    return {'success': true};
  }
}

class _FakeSessionController extends SessionController {
  _FakeSessionController(this._s);
  final Session? _s;
  @override
  Future<Session?> build() async => _s;
}

Future<void> _loadSystemFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var loaded = false;
  for (final p in paths) {
    final f = File(p);
    if (await f.exists()) {
      final bytes = await f.readAsBytes();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
      loaded = true;
    }
  }
  if (loaded) await loader.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('AiCommandEditBar calls /ai/transform, applies rewrite, and Undo restores original', (tester) async {
    final fake = _FakeApiClient();
    String script = 'Original English script.';
    String? prev;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(fake)],
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setState) => Column(
                children: [
                  Text(script, key: const Key('test.script')),
                  AiCommandEditBar(
                    projectId: 'p1',
                    contentType: 'video_script',
                    getCurrentContent: () => {'script': script},
                    canUndo: prev != null,
                    onUndo: () => setState(() {
                      script = prev!;
                      prev = null;
                    }),
                    onTransformed: (updated, _) => setState(() {
                      prev = script;
                      script = updated['script'].toString();
                    }),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byKey(const Key('aiEdit.input')), 'Turn into Tenglish');
    await tester.tap(find.byKey(const Key('aiEdit.send')));
    await tester.pump(const Duration(milliseconds: 200));

    expect(fake.lastBody?['contentType'], 'video_script');
    expect(find.text('Idi chala simple — first 3 seconds lo hook cheyandi.'), findsOneWidget);
    expect(find.byKey(const Key('aiEdit.undo')), findsOneWidget);

    await tester.tap(find.byKey(const Key('aiEdit.undo')));
    await tester.pump();
    expect(find.text('Original English script.'), findsOneWidget);
  });

  testWidgets('ContentLanguagePickerSheet searches Tenglish and returns roman_mix spec', (tester) async {
    ContentLanguageSpec? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                result = await showContentLanguagePickerSheet(
                  ctx,
                  title: 'Video Language',
                  initial: ContentLanguageSpec.english,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('lang.search')), 'tenglish');
    await tester.pump();
    await tester.tap(find.textContaining('Telugu'));
    await tester.pump();
    await tester.tap(find.text('Tenglish'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('lang.apply')));
    await tester.pumpAndSettle();

    expect(result?.code, 'te');
    expect(result?.scriptMode, 'roman_mix');
    expect(result?.displayLabel, 'Tenglish');
  });

  testWidgets('SharedContentDetailSheet defaults to Keep Original toggle and shows Language chip', (tester) async {
    final item = SharedContentItem.fromJson({
      'id': 's1',
      'projectId': 'p1',
      'sourcePlatform': 'instagram',
      'sourceFormat': 'reel',
      'status': 'ready',
      'stage': 'done',
      'progress': 100,
      'title': 'Cloud Career Reel',
      'outputs': [],
    });

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SharedContentDetailSheet(initialItem: item, onChanged: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('shared.topicMode')), 120, scrollable: find.byType(Scrollable).first);
    expect(find.text('Keep Original'), findsOneWidget);
    expect(find.byKey(const Key('shared.outputLang')), findsOneWidget);
  });

  testWidgets('ActiveTasksSheet displays Retry action for failed tasks', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(activeTasksProvider.notifier).upsert(
          ActiveTaskItem(
            id: 'shared:fail1',
            kind: 'shared_content',
            title: 'Instagram Carousel',
            stage: 'Failed',
            progress: 25,
            status: ActiveTaskStatus.failed,
            errorMessage: 'Download timed out',
            updatedAt: DateTime.now(),
          ),
          notify: false,
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ActiveTasksSheet())),
      ),
    );
    await tester.pump();
    expect(find.text('Download timed out'), findsOneWidget);
    expect(find.byKey(const Key('tasks.retry.shared:fail1')), findsOneWidget);
  });

  testWidgets('Profile bottom sheet does NOT contain All projects tile', (tester) async {
    final session = Session(
      user: SessionUser(id: 'u1', name: 'Prince', email: 'prince@trimqa.app'),
      company: SessionCompany(id: 'c1', name: 'Trimqa'),
      entitlement: Entitlement(),
    );
    final project = Project.fromJson({'id': 'p1', 'name': '180Trafficdirector'});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(() => _FakeSessionController(session)),
          activeProjectProvider.overrideWith((_) => AsyncValue.data(project)),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (ctx, ref, _) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showProfileAndAccountsSheet(ctx, ref),
                child: const Text('Profile'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Prince'), findsOneWidget);
    expect(find.text('All projects'), findsNothing);
  });

  test('Real-font 1080x1350 Carousel PNG renders (English, Hinglish, Hindi, Tenglish, Arabic RTL)', () async {
    await _loadSystemFont('RealSans', [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf']);
    await _loadSystemFont('Noto Sans Devanagari', [r'C:\Windows\Fonts\Nirmala.ttc']);
    await _loadSystemFont('Noto Sans Telugu', [r'C:\Windows\Fonts\Nirmala.ttc']);
    await _loadSystemFont('Noto Sans Arabic', [r'C:\Windows\Fonts\tahoma.ttf']);

    final outDir = Directory(
      r'C:\Users\saavi\.gemini\antigravity\brain\a9b44c24-f3da-4c5f-b1e5-901db6b0ace0\carousel_samples_real',
    );
    if (!await outDir.exists()) await outDir.create(recursive: true);

    final samples = <({String file, CarouselDesignSpec spec, String role, String head, String body})>[
      (
        file: '01_obsidian_en.png',
        spec: CarouselDesignSpec.presets[0].copyWith(creatorName: 'TRIMQA', creatorHandle: '@prince'),
        role: 'hook',
        head: 'Why Your Cloud Server Crashes at 10x Traffic',
        body: 'It is not your code. Add a queue between your API and database to stay smooth under load.',
      ),
      (
        file: '02_cream_hinglish.png',
        spec: CarouselDesignSpec.presets[1].copyWith(creatorName: 'Prince', creatorHandle: '@princebuilds'),
        role: 'value',
        head: 'Pehle 3 seconds mein viewer ko kaise rokein?',
        body: 'Generic intro skip karo. Seedha problem ya bold insight ke saath apna reel start karo.',
      ),
      (
        file: '03_light_tenglish.png',
        spec: CarouselDesignSpec.presets[2].copyWith(creatorName: 'Trimqa Studio', creatorHandle: '@trimqa'),
        role: 'proof',
        head: 'AI Tools Tho Content Fast Ga Create Cheyandi',
        body: 'Oka idea nundi reel script, carousel slides, mariyu caption nimishallo ready avthundi.',
      ),
      (
        file: '04_sunset_hindi.png',
        spec: CarouselDesignSpec.presets[3].copyWith(creatorName: 'Trimqa', creatorHandle: '@trimqa'),
        role: 'tip',
        head: 'हर रील को वायरल बनाने का आसान तरीका',
        body: 'पहले तीन सेकंड में सीधी बात कहें और एक स्पष्ट सवाल पर वीडियो खत्म करें।',
      ),
      (
        file: '05_slate_arabic_rtl.png',
        spec: CarouselDesignSpec.presets[4].copyWith(creatorName: 'Trimqa', creatorHandle: '@trimqa', rtl: true),
        role: 'cta',
        head: 'كيف تصنع محتوى جذاباً بسرعة أكبر',
        body: 'ابدأ بفكرة واضحة، وقدّم قيمة حقيقية في كل شريحة، واختم بدعوة واحدة بسيطة.',
      ),
    ];

    for (var i = 0; i < samples.length; i++) {
      final s = samples[i];
      final bytes = await renderCarouselSlidePngBytes(
        index: i + 1,
        total: samples.length,
        role: s.role,
        headline: s.head,
        body: s.body,
        designSpec: s.spec,
        fontFamily: 'RealSans',
      );
      expect(bytes.length, greaterThan(15_000));
      await File('${outDir.path}/${s.file}').writeAsBytes(bytes, flush: true);
    }
  });
}
