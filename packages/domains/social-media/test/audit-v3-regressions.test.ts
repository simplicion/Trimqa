import test from 'node:test';
import assert from 'node:assert/strict';
import { getProjectBrandConsciousness } from '../src/brand-consciousness';
import { toCreativeBrand } from '../src/creative/brand';
import { assertSafeMediaUrl } from '../src/publishing/http';
import { LinkedInPublisher } from '../src/adapters/linkedin.adapter';
import { computeNextAutomationSlot, ContentAutomationConfigSchema } from '../src/automation/content-automation.schema';
import { resolveBaseAccessWindow } from '../src/project-billing-entitlement';

test('P0-05: getProjectBrandConsciousness preserves metadata non-enumerably for carousel contentLanguages', async () => {
    const fakeDb: any = {
        project: {
            findFirst: async () => ({ id: 'p1', name: 'Demo Brand', userId: 'c1' }),
        },
        brandVoiceProfile: {
            findFirst: async () => ({
                id: 'bv1',
                userId: 'c1',
                projectId: 'p1',
                metadata: {
                    contentLanguages: {
                        carousel: { code: 'te', scriptMode: 'roman_mix', englishMixLevel: 'balanced' },
                    },
                },
            }),
            create: async () => { throw new Error('unused'); },
            update: async () => { throw new Error('unused'); },
        },
    };
    const bc = await getProjectBrandConsciousness('p1', 'c1', fakeDb);
    assert.equal(Object.keys(bc).includes('metadata'), false, 'metadata stays non-enumerable');
    const creative = toCreativeBrand(bc);
    assert.match(creative.promptContext, /Telugu|Tenglish/i, 'carousel prompt includes Telugu roman_mix directive');
});

test('P0-09: assertSafeMediaUrl blocks loopback, RFC1918, metadata, and non-HTTP schemes', async () => {
    for (const bad of [
        'http://127.0.0.1/secret.jpg',
        'http://169.254.169.254/latest/meta-data/',
        'http://10.0.0.5/internal.png',
        'http://192.168.1.10/cam.jpg',
        'http://localhost:4005/uploads/x.jpg',
        'file:///etc/passwd',
    ]) {
        await assert.rejects(() => assertSafeMediaUrl('instagram', bad), /blocked|http/i, `should reject ${bad}`);
    }
});

test('P1-10: LinkedInPublisher.validate does not fall through default into carousel', () => {
    const li = new LinkedInPublisher();
    const issues = li.validate({
        platform: 'linkedin',
        format: 'story' as any,
        caption: 'test',
        media: [],
        platformMeta: {},
        account: { platformAccountId: 'urn:li:person:123' },
    } as any);
    assert.ok(issues.some((i) => i.includes('cannot publish story')), 'reports unsupported format');
    assert.equal(issues.some((i) => i.includes('2 to 20 images')), false, 'must not fall through into carousel');
});

test('P1-01: computeNextAutomationSlot advances by wall-clock calendar date across DST days', () => {
    const cfg = ContentAutomationConfigSchema.parse({
        enabled: true,
        timezone: 'America/New_York',
        daysOfWeek: [0, 1, 2, 3, 4, 5, 6],
        carousel: { enabled: true, platforms: ['instagram'], times: ['09:00'] },
    });
    // Spring-forward DST eve in US Eastern (2026-03-07 23:30 EST -> next slot must be 2026-03-08 09:00 EDT)
    const slot = computeNextAutomationSlot(cfg, new Date('2026-03-08T04:30:00Z'));
    assert.ok(slot);
    assert.equal(slot.dateStr, '2026-03-08');
    assert.equal(slot.time, '09:00');
    assert.equal(slot.scheduledFor, '2026-03-08T13:00:00.000Z');
});

test('resolveBaseAccessWindow blocks PAST_DUE and HALTED subscriptions even before expiresAt', () => {
    const futureIso = new Date(Date.now() + 7 * 86_400_000).toISOString();
    const pastDue = resolveBaseAccessWindow({
        billingMetadata: { creatorPass: { planId: 'creator_1000', status: 'PAST_DUE', expiresAt: futureIso } },
    });
    assert.equal(pastDue.canAccess, false);
    assert.equal(pastDue.planId, null);

    const halted = resolveBaseAccessWindow({
        billingMetadata: { creatorPass: { planId: 'pro_1500', status: 'HALTED', expiresAt: futureIso } },
    });
    assert.equal(halted.canAccess, false);

    const canceledActive = resolveBaseAccessWindow({
        billingMetadata: { creatorPass: { planId: 'pro_1500', status: 'CANCELLED', expiresAt: futureIso } },
    });
    assert.equal(canceledActive.canAccess, true);
    assert.equal(canceledActive.planId, 'pro_1500');
});
