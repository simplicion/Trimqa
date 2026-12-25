import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
    PlatformMediaGuard,
    SmartTimezoneScheduler,
    BrandSafetyAuditor,
    ExternalStorageValidator,
    SecurityIsolationGuard,
} from '../src';

test('PlatformMediaGuard enforces Instagram, Facebook, YouTube, and LinkedIn rules & safe zones', () => {
    const igValid = PlatformMediaGuard.validateForPlatform('instagram', {
        caption: 'Building creative workflows #Creator #AI #Growth',
        aspectRatio: '9:16',
        durationSeconds: 45,
        fileSizeMB: 25,
    });
    assert.equal(igValid.valid, true);
    assert.equal(igValid.errors.length, 0);

    const igOverLimit = PlatformMediaGuard.validateForPlatform('instagram', {
        caption: 'A'.repeat(2300),
        aspectRatio: '9:16',
    });
    assert.equal(igOverLimit.valid, false);
    assert.ok(igOverLimit.errors.some(e => e.toLowerCase().includes('exceeds instagram limit')));

    const ytShortsLongTitle = PlatformMediaGuard.validateForPlatform('youtube', {
        title: 'T'.repeat(120),
        caption: 'YouTube Shorts description #Shorts',
        aspectRatio: '9:16',
        durationSeconds: 50,
    });
    assert.equal(ytShortsLongTitle.valid, false);
    assert.ok(ytShortsLongTitle.errors.some(e => e.includes('exceeds limit of 100 chars')));

    const ytShortsOver60s = PlatformMediaGuard.validateForPlatform('youtube', {
        title: 'Valid YouTube Video Title',
        caption: 'Description of long video',
        aspectRatio: '9:16',
        durationSeconds: 90,
    });
    assert.ok(ytShortsOver60s.warnings.some(w => w.includes('processed as a standard video')));

    const igFirstComment = PlatformMediaGuard.validateForPlatform('instagram', {
        caption: 'Clean aesthetic brand caption without clutter #Marketing #Creator #Tech',
        separateFirstComment: true,
    });
    assert.equal(igFirstComment.sanitizedCaption.includes('#Marketing'), false);
    assert.equal(igFirstComment.firstComment, '#Marketing #Creator #Tech');

    const verticalSafeZone = PlatformMediaGuard.checkSafeZoneMargins('9:16');
    assert.equal(verticalSafeZone.topMarginPercent, 12);
    assert.equal(verticalSafeZone.bottomMarginPercent, 22);
    assert.equal(verticalSafeZone.rightMarginPercent, 18);
});

test('SmartTimezoneScheduler handles timezones, schedule collisions, and creator peak windows', () => {
    const testUtc = new Date('2026-10-15T14:30:00Z');
    const formattedNy = SmartTimezoneScheduler.formatInProjectTimezone(testUtc, 'America/New_York');
    const formattedTokyo = SmartTimezoneScheduler.formatInProjectTimezone(testUtc, 'Asia/Tokyo');
    assert.ok(formattedNy.includes('10:30') || formattedNy.includes('10'));
    assert.ok(formattedTokyo.includes('23:30') || formattedTokyo.includes('11:30'));

    const existingPosts = [
        { id: 'post_1', scheduledFor: new Date('2026-10-15T14:00:00Z'), socialAccountId: 'acc_ig_1' },
        { id: 'post_2', scheduledFor: new Date('2026-10-15T17:00:00Z'), socialAccountId: 'acc_ig_1' },
    ];

    const collidingTime = new Date('2026-10-15T14:08:00Z');
    const collisionCheck = SmartTimezoneScheduler.checkScheduleCollision(collidingTime, existingPosts, 'acc_ig_1', 15);
    assert.equal(collisionCheck.hasCollision, true);
    assert.ok(collisionCheck.conflictingPostIds.includes('post_1'));
    assert.ok(collisionCheck.suggestedAlternativeTime !== undefined);

    const nonCollisionCheck = SmartTimezoneScheduler.checkScheduleCollision(new Date('2026-10-15T15:30:00Z'), existingPosts, 'acc_ig_1', 15);
    assert.equal(nonCollisionCheck.hasCollision, false);

    const liPeak = SmartTimezoneScheduler.getPeakEngagementRecommendations('linkedin', 'saas');
    assert.ok(liPeak.recommendedDayOfWeek.includes('Tuesday'));
    assert.ok(liPeak.recommendedTimeSlot.includes('08:00 AM'));

    const igPeak = SmartTimezoneScheduler.getPeakEngagementRecommendations('instagram', 'creator');
    assert.ok(igPeak.recommendedTimeSlot.includes('07:00 PM'));
});

test('BrandSafetyAuditor flags forbidden words, compliance risks, and competitors', () => {
    const brandConfig = {
        forbiddenWords: ['cheap', 'scam', 'guaranteed profits'],
        competitors: ['Hootsuite', 'Buffer'],
        tone: 'authoritative_professional',
        preferredVocabulary: ['creator', 'autonomous', 'workflow', 'precision'],
    };

    const cleanAudit = BrandSafetyAuditor.auditContent(
        'Our creator autonomous workflow delivers precision editing.',
        brandConfig
    );
    assert.equal(cleanAudit.isSafe, true);
    assert.equal(cleanAudit.violations.length, 0);
    assert.ok(cleanAudit.toneMatchScore >= 90);

    const dirtyAudit = BrandSafetyAuditor.auditContent(
        'Get this cheap software today, not a scam, guaranteed profits vs Hootsuite and Buffer!',
        brandConfig
    );
    assert.equal(dirtyAudit.isSafe, false);
    assert.ok(dirtyAudit.violations.some(v => v.keyword === 'cheap'));
    assert.ok(dirtyAudit.violations.some(v => v.type === 'compliance_risk'));
    assert.ok(dirtyAudit.violations.some(v => v.keyword === 'Hootsuite'));
    assert.ok(dirtyAudit.violations.some(v => v.keyword === 'Buffer'));
    assert.ok(dirtyAudit.toneMatchScore < 60);
});

test('ExternalStorageValidator identifies providers and retention expiry', () => {
    const gdrive = ExternalStorageValidator.validateCloudLink('https://drive.google.com/file/d/1A2B3C4D5E6F7G8H9I/view?usp=sharing');
    assert.equal(gdrive.isValid, true);
    assert.equal(gdrive.provider, 'google_drive');
    assert.equal(gdrive.fileId, '1A2B3C4D5E6F7G8H9I');

    const dropbox = ExternalStorageValidator.validateCloudLink('https://www.dropbox.com/s/abcdef123456/footage_final.mp4?dl=0');
    assert.equal(dropbox.isValid, true);
    assert.equal(dropbox.provider, 'dropbox');

    const direct = ExternalStorageValidator.validateCloudLink('https://storage.180workspace.com/assets/render_4k.mp4');
    assert.equal(direct.isValid, true);
    assert.equal(direct.provider, 'direct_url');

    const active = ExternalStorageValidator.calculateRetention(new Date(), 7);
    assert.equal(active.badgeStatus, 'active');
    assert.equal(active.isExpired, false);
    assert.ok(active.hoursRemaining > 150);

    const expired = ExternalStorageValidator.calculateRetention(new Date(Date.now() - 10 * 86_400_000), 7);
    assert.equal(expired.isExpired, true);
    assert.equal(expired.badgeStatus, 'expired');
});

test('SecurityIsolationGuard enforces user ownership, idempotency locks, and secret redaction', () => {
    const ownerEntity = { id: 'proj_123', userId: 'user_alpha' };
    assert.equal(SecurityIsolationGuard.verifyTenantOwnership('Project', ownerEntity, 'user_alpha'), true);
    assert.equal(SecurityIsolationGuard.verifyTenantOwnership('Project', ownerEntity, 'user_beta'), false);

    const key = `publish_${Date.now()}_post123_ig`;
    assert.equal(SecurityIsolationGuard.checkAndAcquireIdempotency(key, 60).allowed, true);
    const dup = SecurityIsolationGuard.checkAndAcquireIdempotency(key, 60);
    assert.equal(dup.allowed, false);
    assert.ok(dup.message?.includes('Duplicate publishing operation blocked'));

    const redacted = SecurityIsolationGuard.redactSensitiveData({
        username: 'creator_lead',
        accessToken: 'secret1',
        refreshToken: 'secret2',
        clientSecret: 'secret3',
        settings: { apiKey: 'sk_live_123', autoPublish: true },
    });
    assert.equal(redacted.accessToken, '***REDACTED***');
    assert.equal(redacted.refreshToken, '***REDACTED***');
    assert.equal(redacted.clientSecret, '***REDACTED***');
    assert.equal(redacted.settings.apiKey, '***REDACTED***');
    assert.equal(redacted.username, 'creator_lead');
});
