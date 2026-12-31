import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/theme/app_theme.dart';
import 'package:social_studio_mobile/core/util/audit_timestamps.dart';
import 'package:social_studio_mobile/data/models/autopilot.dart';
import 'package:social_studio_mobile/data/models/content_calendar.dart';
import 'package:social_studio_mobile/data/models/engagement_rule.dart';
import 'package:social_studio_mobile/data/models/project.dart';
import 'package:social_studio_mobile/data/models/social_account.dart';
import 'package:social_studio_mobile/data/models/vault_item.dart';
import 'package:social_studio_mobile/features/library/library_screen.dart';
import 'package:social_studio_mobile/features/library/vault_provider.dart';
import 'package:social_studio_mobile/features/shared_content/shared_content_models.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';
import 'package:social_studio_mobile/features/video_agent/widgets/render_job_status_card.dart';
import 'package:social_studio_mobile/features/workspace/brand_identity_card.dart';

void main() {
  test('isMeaningfullyUpdated ignores <60s processing drift and flags real edits/revisions', () {
    final base = DateTime(2026, 12, 28, 19, 0, 0);
    expect(isMeaningfullyUpdated(base, base), isFalse);
    expect(isMeaningfullyUpdated(base, base.add(const Duration(seconds: 42))), isFalse);
    expect(isMeaningfullyUpdated(base, base.add(const Duration(minutes: 5))), isTrue);
    expect(isMeaningfullyUpdated(base, base, versionNumber: 2), isTrue);
    expect(isMeaningfullyUpdated(base, base, isRevised: true), isTrue);
  });

  test('buildAuditSummary formats Original vs Revised AI video timestamps cleanly', () {
    final created = DateTime(2026, 12, 28, 19, 5);
    final completed = DateTime(2026, 12, 28, 19, 7, 15);
    final editedLater = DateTime(2026, 12, 28, 20, 15);

    final originalSummary = buildAuditSummary(
      createdAt: created,
      completedAt: completed,
      updatedAt: completed.add(const Duration(seconds: 4)),
      createdVerb: 'Created',
      updatedVerb: 'Updated',
      isRevised: false,
      revisionCount: 0,
      showOriginBadgeForVideo: true,
    );
    expect(originalSummary, contains('Created '));
    expect(originalSummary, contains('Done '));
    expect(originalSummary, contains('2m 15s'));
    expect(originalSummary, contains('Original'));
    expect(originalSummary, isNot(contains('Revised')));

    final revisedSummary = buildAuditSummary(
      createdAt: created,
      completedAt: completed,
      updatedAt: editedLater,
      createdVerb: 'Created',
      updatedVerb: 'Updated',
      isRevised: true,
      revisionCount: 0,
      showOriginBadgeForVideo: true,
    );
    expect(revisedSummary, contains('Created '));
    expect(revisedSummary, contains('Updated '));
    expect(revisedSummary, contains('Revised'));
    expect(revisedSummary, isNot(contains('Original')));
  });

  test('fmtAuditDateTime formats prior calendar year explicitly and same year without year', () {
    final nowYear = DateTime.now().year;
    final currentYearDt = DateTime(nowYear, 3, 14, 9, 5);
    final pastYearDt = DateTime(nowYear - 1, 11, 4, 15, 20);
    expect(fmtAuditDateTime(currentYearDt), isNot(contains('$nowYear')));
    expect(fmtAuditDateTime(pastYearDt), contains('${nowYear - 1}'));
    expect(fmtAuditDateTime(pastYearDt), contains('Nov 4, ${nowYear - 1}'));
  });

  test('Models parse createdAt, updatedAt, lastTriggeredAt, isRevised, revisionCount reliably', () {
    final job = VideoRenderJob.fromJson({
      'id': 'job_1',
      'provider': 'DEVIN',
      'prompt': 'Launch teaser',
      'status': 'COMPLETED',
      'progressPercent': 100,
      'queuedAt': '2026-12-28T10:00:00.000Z',
      'completedAt': '2026-12-28T10:02:00.000Z',
      'updatedAt': '2026-12-28T10:02:01.000Z',
      'isRevised': false,
      'revisionCount': 2,
    });
    expect(job.queuedAt, isNotNull);
    expect(job.completedAt, isNotNull);
    expect(job.isRevision, isFalse);
    expect(job.revisionCount, 2);

    final cal = ContentCalendar.fromJson({
      'id': 'cal_1',
      'name': 'Dec Plan',
      'createdAt': '2026-12-01T08:00:00.000Z',
      'updatedAt': '2026-12-15T11:30:00.000Z',
    });
    expect(cal.createdAt, isNotNull);
    expect(cal.updatedAt, isNotNull);

    final rule = EngagementRule.fromJson({
      'id': 'rule_1',
      'name': 'Comment Funnel',
      'createdAt': '2026-12-01T08:00:00.000Z',
      'updatedAt': '2026-12-02T09:00:00.000Z',
      'lastTriggeredAt': '2026-12-28T12:30:00.000Z',
    });
    expect(rule.createdAt, isNotNull);
    expect(rule.updatedAt, isNotNull);
    expect(rule.lastTriggeredAt, isNotNull);

    final proj = Project.fromJson({
      'id': 'p1',
      'name': 'Trimqa',
      'createdAt': '2026-11-01T08:00:00.000Z',
      'updatedAt': '2026-12-28T10:00:00.000Z',
    });
    expect(proj.createdAt, isNotNull);
    expect(proj.updatedAt, isNotNull);

    final acc = SocialAccount.fromJson({
      'id': 'acc_1',
      'platform': 'instagram',
      'accountName': 'Trimqa Official',
      'createdAt': '2026-10-01T08:00:00.000Z',
      'updatedAt': '2026-12-28T10:00:00.000Z',
    });
    expect(acc.createdAt, isNotNull);
    expect(acc.updatedAt, isNotNull);

    final out = SharedContentOutput.fromJson({
      'id': 'out_1',
      'outputType': 'reel_script',
      'status': 'ready',
      'createdAt': '2026-12-28T08:00:00.000Z',
      'updatedAt': '2026-12-28T09:00:00.000Z',
    });
    expect(out.createdAt, isNotNull);
    expect(out.updatedAt, isNotNull);

    final brand = BrandConsciousness.fromJson({
      'brandName': 'Trimqa',
      'createdAt': '2026-12-01T08:00:00.000Z',
      'updatedAt': '2026-12-28T09:00:00.000Z',
    });
    expect(brand.createdAt, isNotNull);
    expect(brand.updatedAt, isNotNull);
  });

  testWidgets('BrandIdentityCard renders Created and Edited micro-timestamps cleanly', (tester) async {
    final created = DateTime(2026, 12, 20, 10, 0);
    final edited = DateTime(2026, 12, 28, 16, 45);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          brandConsciousnessProvider('proj_brand_1').overrideWith(
            (_) async => BrandConsciousness(
              brandName: 'Trimqa Studio',
              brandType: 'creator',
              percent: 60,
              createdAt: created,
              updatedAt: edited,
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(
            body: SingleChildScrollView(
              child: BrandIdentityCard(projectId: 'proj_brand_1'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Created Dec 20'), findsOneWidget);
    expect(find.textContaining('Edited Dec 28'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RenderJobStatusCard displays Original vs Revised audit timestamp line cleanly', (tester) async {
    final now = DateTime.now();
    final untouchedJob = VideoRenderJob(
      id: 'j_orig',
      provider: VideoAgentProvider.devin,
      prompt: 'Product explainer motion video',
      status: 'COMPLETED',
      progressPercent: 100,
      outputVideoUrl: 'https://cdn.example/out.mp4',
      queuedAt: now.subtract(const Duration(hours: 2, minutes: 2)),
      completedAt: now.subtract(const Duration(hours: 2)),
      updatedAt: now.subtract(const Duration(hours: 2)),
    );
    final revisedJob = VideoRenderJob(
      id: 'j_rev',
      provider: VideoAgentProvider.claudeCode,
      parentJobId: 'j_orig',
      prompt: 'Revised hook version',
      status: 'COMPLETED',
      progressPercent: 100,
      outputVideoUrl: 'https://cdn.example/out2.mp4',
      queuedAt: now.subtract(const Duration(hours: 1, minutes: 1)),
      completedAt: now.subtract(const Duration(hours: 1)),
      updatedAt: now.subtract(const Duration(minutes: 30)),
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Column(
              children: [
                RenderJobStatusCard(job: untouchedJob),
                RenderJobStatusCard(job: revisedJob),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Original'), findsOneWidget);
    expect(find.textContaining('2m'), findsOneWidget);
    expect(find.textContaining('· Revised'), findsOneWidget);
    expect(find.textContaining('Updated '), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('LibraryScreen displays folder Created/Edited and file Added timestamps cleanly', (tester) async {
    final yr = DateTime.now().year;
    final created = DateTime(yr, 12, 28, 14, 10);
    final editedLater = DateTime(yr, 12, 28, 18, 45);
    final folderUntouched = VaultFolder(
      id: 'f1',
      name: 'Raw Shoots',
      createdAt: created,
      updatedAt: created,
    );
    final fileEdited = VaultItem(
      id: 'i1',
      name: 'Hook_Cut.mp4',
      type: VaultItemType.video,
      compressionStatus: 'ready',
      r2Key: 'library-media/u1/i1/hls/master.m3u8',
      r2Url: 'https://r2.example/library-media/u1/i1/hls/master.m3u8',
      hlsMasterUrl: 'https://r2.example/library-media/u1/i1/hls/master.m3u8',
      rawSizeBytes: 10485760,
      compressedSizeBytes: 3145728,
      fileSizeBytes: 3145728,
      createdAt: created,
      updatedAt: editedLater,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultFoldersProvider.overrideWith(() => _FoldersFake([folderUntouched])),
          vaultItemsProvider.overrideWith(() => _ItemsFake([fileEdited])),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Created Dec 28, 2:10 PM'), findsOneWidget);
    expect(find.textContaining('Added Dec 28, 2:10 PM · Edited Dec 28, 6:45 PM'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _FoldersFake extends VaultFoldersNotifier {
  _FoldersFake(this._rows);
  final List<VaultFolder> _rows;
  @override
  Future<List<VaultFolder>> build() async => _rows;
}

class _ItemsFake extends VaultItemsNotifier {
  _ItemsFake(this._rows);
  final List<VaultItem> _rows;
  @override
  Future<List<VaultItem>> build() async => _rows;
}
