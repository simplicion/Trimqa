import assert from 'node:assert/strict';
import test from 'node:test';
import { normalizeAnalystOutput } from '../../../../../../../packages/domains/ai/src/research/agents/trend-analyst.agent';
import { AnalystOutputSchema } from '../../../../../../../packages/domains/ai/src/research/types';
import { planEngagementActions } from '../../../../../../../packages/domains/social-media/src/engagement/capabilities';
import { createCompanyAutopilotLLM } from '../../../../../../../packages/domains/ai/src/content/autopilot/llm';
import { AICompanyConfigService } from '../../../../../../../packages/domains/ai/src/kernel/ai-company-config.service';

test('normalizeAnalystOutput handles wrapped JSON, bracketed IDs, overlong strings, missing arrays', () => {
    const items = [
        {
            id: 'social_pulse:1',
            agent: 'social_pulse' as const,
            source: 'reddit' as const,
            url: 'https://example.com/1',
            title: 'AI editing takes over',
            text: 'Creators are moving to automated editing workflows.',
            publishedAt: '2026-12-20T00:00:00Z',
            engagement: { primary: 500, views: null, upvotes: 500, likes: null, comments: 40 },
            comments: ['Huge time saver for reels'],
        },
    ];
    const messy = {
        result: {
            clusters: [
                {
                    id: 'cluster_with_a_very_long_identifier_12345',
                    title: 'A'.repeat(200),
                    summary: 'B'.repeat(700),
                    whyNow: 'C'.repeat(400),
                    itemIds: ['[social_pulse:1]'],
                    reactionQuotes: [{ itemId: '[social_pulse:1]', quote: 'Huge time saver for reels' }],
                    angles: [],
                    brandFit: 'STRONG',
                    brandFitReason: 'Great fit',
                },
            ],
            sentiment: [{ id: '[social_pulse:1#1]', label: 'POSITIVE' }],
        },
    };
    const norm = normalizeAnalystOutput(messy, items);
    const parsed = AnalystOutputSchema.safeParse(norm);
    assert.equal(parsed.success, true, JSON.stringify(parsed.success ? null : parsed.error.issues));
    if (parsed.success) {
        assert.equal(parsed.data.clusters[0].itemIds[0], 'social_pulse:1');
        assert.equal(parsed.data.clusters[0].brandFit, 'strong');
        assert.equal(parsed.data.clusters[0].angles.length, 1);
        assert.equal(parsed.data.sentiment[0].id, 'social_pulse:1#1');
        assert.equal(parsed.data.sentiment[0].label, 'positive');
    }
});

test('planEngagementActions runs DM when actionSendDm=true even with empty template (follow-gate/AI DM)', () => {
    const plan = planEngagementActions(
        'instagram',
        {
            actionAutoLike: true,
            actionPublicReplies: ['hlo ji'],
            actionSendDm: true,
            actionDmTemplate: '',
            requireFollow: true,
        },
        { eventType: 'comment', commentId: '18139095736739675' },
        { nowMs: Date.now(), commentAtMs: Date.now() - 60_000 },
    );
    const byAction = Object.fromEntries(plan.map((p) => [p.action, p]));
    assert.equal(byAction.like.run, true);
    assert.equal(byAction.reply.run, true);
    assert.equal(byAction.dm.run, true, `Expected DM to run, got ${JSON.stringify(byAction.dm)}`);
});

test('createCompanyAutopilotLLM never short-circuits to builtin when fallbackToBuiltin=true and real key exists', async () => {
    const origGet = AICompanyConfigService.getCompanyAISettings;
    AICompanyConfigService.getCompanyAISettings = (async () => ({
        settings: { aiProvider: 'gemini', geminiKey: 'test-key-present', openaiKey: '', claudeKey: '', groqKey: '', cartesiaKey: '', customAiKey: '', customAiUrl: '', customAiModel: '', models: {} },
        companyName: 'Test Co',
        metadata: {},
    })) as any;
    try {
        const llm = await createCompanyAutopilotLLM('co_test', {
            fallbackToBuiltin: true,
            env: { NODE_ENV: 'production' },
        });
        assert.equal(llm.provider, 'gemini');
    } finally {
        AICompanyConfigService.getCompanyAISettings = origGet;
    }
});
