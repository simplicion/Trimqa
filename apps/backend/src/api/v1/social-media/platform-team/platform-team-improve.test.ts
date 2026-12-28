/**
 * End-to-end route & service simulations for all 7 Check My Content closed loops:
 *   Check -> Improve with AI -> Before/After verification -> Re-Check -> Next Moves.
 * Run: npx tsx --test --test-force-exit apps/backend/src/api/v1/social-media/platform-team/platform-team-improve.test.ts
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import http from 'node:http';
import { AutopilotError } from '@workspace/ai/content/autopilot';
import { PlatformTeamService } from '../../../../../../../packages/domains/social-media/src/platform-team/platform-team.service';
import { createPlatformTeamRouter } from './platform-team.routes';

function createFakeLlm() {
    return {
        provider: 'fake-openai',
        async complete(req: any) {
            const reply = (v: unknown) => ({
                text: JSON.stringify(v),
                model: 'fake',
                usage: { inputTokens: 20, outputTokens: 30, estimated: false },
            });
            switch (req.role) {
                case 'hook_improver':
                    return reply({
                        improvedHooks: [
                            '3 silent editing mistakes killing 68% of your Reels retention',
                            'Stop opening Reels with greetings—cut your first 2 seconds instead',
                        ],
                        whatChanged: ['Front-loaded concrete retention number inside 3 seconds', 'Removed weak greeting opener'],
                    });
                case 'caption_improver':
                    return reply({
                        improvedCaption: 'We cut 14 hours of editing waste down to 45 minutes a week using 2 timeline presets.\n\nMost creators edit from scratch because nobody saves repeatable templates.\n\nComment TEMPLATE and I will DM the exact checklist. #videoediting #creatortools',
                        cta: 'Comment TEMPLATE',
                        hashtags: ['#videoediting', '#creatortools'],
                        whatChanged: [
                            'Put concrete time-saving claim inside the first 125 characters',
                            'Replaced non-clickable URL and filler hashtags with keyword DM CTA and 2 niche tags',
                        ],
                    });
                case 'script_improver':
                    return reply({
                        improvedScript: [
                            'Your Reels lose 60% in 2s.',
                            'We tracked 50 creator edits last March.',
                            'Every drop happened during slow intros.',
                            'Cut the greeting and show the result first.',
                            'Change framing every 3 seconds with tight b-roll.',
                            'Fix those first 2 seconds for your Reels.',
                        ].join('\n'),
                        hookLine: 'Your Reels lose 60% in 2s.',
                        loopLine: 'Fix those first 2 seconds for your Reels.',
                        whatChanged: [
                            'Tightened spoken opener from 6.5s down to under 3s',
                            'Added concrete numbers (60%, 50 edits, 2 seconds)',
                            'Echoed "Reels" on the closing line for replay loop continuity',
                        ],
                    });
                case 'humanizer_rewrite':
                    return reply({
                        improvedText: "Creators don't quit because they run out of ideas. They quit because editing takes four hours every Tuesday night. Look at your last 5 uploads. If frame one drags past 1.8 seconds, viewers swipe before your real point starts.",
                        whatChanged: [
                            'Eliminated AI clichés (landscape, delve, elevate) and em-dashes',
                            'Varied sentence length (3 words next to 15 words) and added natural contractions',
                        ],
                    });
                case 'reaction_improver':
                    return reply({
                        improvedText: 'Delete this framing habit costing you 50% Reels retention.',
                        whatChanged: ['Front-loaded concrete 50% retention stakes into a crisp 9-word spoken hook'],
                    });
                case 'critic':
                    return reply({
                        personas: [
                            { persona: 'Busy solo founder', scrollStop: 5, readThrough: 4, action: 'save', comment: 'Sending this to my editor', confusion: '', reason: 'Clear number + instant fix' },
                            { persona: 'Part-time creator', scrollStop: 4, readThrough: 4, action: 'comment', comment: 'CHECKLIST', confusion: '', reason: 'Concrete keyword ask' },
                            { persona: 'Skeptical marketer', scrollStop: 4, readThrough: 3, action: 'share', comment: '', confusion: '', reason: 'Useful framing warning' },
                        ],
                    });
                case 'profile_improver':
                    return reply({
                        improvedDisplayName: 'Riya · Reels Growth Coach',
                        improvedBio: 'Helping 40+ founders turn 30-min shoots into 3x non-follower reach. Growth tips every Tue. DM AUDIT to start.',
                        improvedCta: 'DM AUDIT to start',
                        whatChanged: ['Added named audience, measurable proof, niche keyword, and direct DM CTA within 150 chars'],
                    });
                case 'post_next_moves':
                    return reply({
                        verdict: 'fix_hook',
                        diagnosis: 'Your 21% 3-second hold shows viewers bounced before the core tip landed.',
                        followUpHook: 'Stop greeting viewers on camera—use this 1-second visual opener instead',
                        followUpFormat: 'video',
                        followUpBrief: 'Shoot a 25-second follow-up side-by-side showing your original slow opener vs cutting straight to the screen proof in frame 1.',
                        captionAngle: 'Show the retention drop graph at 0:02 and ask followers which opener held them longer.',
                        actionItems: [
                            'Trim the first 2.5 seconds from raw clip in 2D Studio',
                            'Lead frame 1 with on-screen caption "Why 79% scrolled past"',
                            'Ask followers to DM AUDIT or save the opener checklist',
                        ],
                    });
                default:
                    throw new Error(`Unexpected role: ${req.role}`);
            }
        },
    };
}

function createTestApp(overLlm?: () => Promise<any>) {
    const svc = new PlatformTeamService({
        db: { project: { findFirst: async ({ where }: any) => (where?.id === 'p1' ? { id: 'p1', name: 'Trimqa Creators', description: 'Creator growth studio' } : null) } },
        createLLM: overLlm ?? (async () => createFakeLlm()),
        loadBrand: async () => ({ profile: { brandPositioning: 'Practical video growth for solo creators', targetAudience: 'creators and founders' }, promptContext: 'Direct, plain-spoken tone.' }),
        liveMetrics: async () => [],
        now: () => new Date(),
    });
    const app = express();
    app.use(express.json());
    app.use((req: any, _res, next) => {
        if (req.headers['x-test-user']) req.user = { id: String(req.headers['x-test-user']) };
        next();
    });
    app.use('/api/v1/social-media/platform-team/:platform', createPlatformTeamRouter(() => svc));
    return { app, svc };
}

function httpJson(method: string, url: string, headers: Record<string, string>, body?: unknown): Promise<{ status: number; json: any }> {
    return new Promise((resolve, reject) => {
        const payload = body === undefined ? undefined : JSON.stringify(body);
        const req = http.request(
            url,
            { method, agent: false, headers: { ...headers, ...(payload ? { 'Content-Type': 'application/json', 'Content-Length': String(Buffer.byteLength(payload)) } : {}) } },
            (res) => {
                let raw = '';
                res.setEncoding('utf8');
                res.on('data', (c) => { raw += c; });
                res.on('end', () => resolve({ status: res.statusCode || 0, json: JSON.parse(raw) }));
            },
        );
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

test('Closed loops across all 7 Check My Content tools work end-to-end over HTTP routes', async () => {
    const { app } = createTestApp();
    const server = app.listen(0);
    const { port } = server.address() as any;
    const base = `http://127.0.0.1:${port}/api/v1/social-media/platform-team/instagram`;
    const auth = { 'x-test-user': 'u1' };

    try {
        // 0. Unauthenticated guard
        const unauth = await httpJson('POST', `${base}/copy/improve`, {}, { caption: 'Hello world' });
        assert.equal(unauth.status, 401);

        // 1. Hook loop: Score -> Improve -> Re-Score
        const hookWeak = 'Hey guys welcome to my video about editing';
        const hCheck = await httpJson('POST', `${base}/hooks/score`, auth, { hook: hookWeak, spoken: true });
        assert.equal(hCheck.status, 200);
        const hImp = await httpJson('POST', `${base}/hooks/improve`, auth, { hook: hookWeak, spoken: true, projectId: 'p1' });
        assert.equal(hImp.status, 200);
        assert.ok(hImp.json.data.after.totalScore > hImp.json.data.before.totalScore);
        const hReCheck = await httpJson('POST', `${base}/hooks/score`, auth, { hook: hImp.json.data.after.hook, spoken: true });
        assert.equal(hReCheck.json.data.ranked[0].totalScore, hImp.json.data.after.totalScore);

        // 2. Caption loop: Lint -> Improve -> Re-Lint
        const capWeak = 'Hey guys check out https://example.com/offer right now! #viral #fyp #explore #instagood #trending #reels';
        const cCheck = await httpJson('POST', `${base}/copy/lint`, auth, { caption: capWeak });
        assert.ok(cCheck.json.data.score < 70);
        const cImp = await httpJson('POST', `${base}/copy/improve`, auth, { caption: capWeak, projectId: 'p1' });
        assert.equal(cImp.status, 200);
        assert.ok(cImp.json.data.after.score > cImp.json.data.before.score);
        assert.equal(cImp.json.data.after.fillerHashtags.length, 0);
        const cReCheck = await httpJson('POST', `${base}/copy/lint`, auth, { caption: cImp.json.data.improvedCaption });
        assert.equal(cReCheck.json.data.score, cImp.json.data.after.score);

        // 3. Script loop: Beat Sheet -> Tighten -> Re-Time
        const scriptWeak = 'Hey everyone today I wanted to sit down and tell you a very long story about why your content might sometimes not grow fast.\nKeep posting often.\nHope this helps.';
        const sCheck = await httpJson('POST', `${base}/beat-sheet`, auth, { script: scriptWeak });
        assert.ok(sCheck.json.data.hookDurationSec > 3);
        const sImp = await httpJson('POST', `${base}/beat-sheet/improve`, auth, { script: scriptWeak, projectId: 'p1' });
        assert.equal(sImp.status, 200);
        assert.ok(sImp.json.data.afterScore > sImp.json.data.beforeScore);
        assert.equal(sImp.json.data.after.loopDetected, true);
        assert.ok(sImp.json.data.after.hookDurationSec <= 3.0);
        const sReCheck = await httpJson('POST', `${base}/beat-sheet`, auth, { script: sImp.json.data.improvedScript });
        assert.equal(sReCheck.json.data.loopDetected, true);

        // 4. Humanizer loop: Clean/Detect -> Deep Humanize -> Re-Check
        const slopText = "In a world where creators delve into growth — it's not just effort, it's synergy. Let's unpack how you can elevate and supercharge your workflow effortlessly.";
        const vCheck = await httpJson('POST', `${base}/humanize`, auth, { text: slopText });
        assert.ok(vCheck.json.data.slopMatches.length >= 4);
        assert.ok(vCheck.json.data.before.burstiness);
        assert.equal(typeof vCheck.json.data.naturalnessBefore, 'number');
        assert.equal(typeof vCheck.json.data.naturalnessAfter, 'number');
        assert.ok(vCheck.json.data.burstiness);
        assert.equal(typeof vCheck.json.data.monotoneWarning, 'boolean');
        const vImp = await httpJson('POST', `${base}/humanize/rewrite`, auth, { text: slopText, projectId: 'p1' });
        assert.equal(vImp.status, 200);
        assert.ok(vImp.json.data.after.overallScore > vImp.json.data.before.overallScore);
        assert.ok(!vImp.json.data.improvedText.includes('—'));
        const vReCheck = await httpJson('POST', `${base}/humanize`, auth, { text: vImp.json.data.improvedText });
        assert.equal(vReCheck.json.data.before.overallScore, vImp.json.data.after.overallScore);

        // 5. Reaction loop: Simulate -> Improve & Re-Test -> Re-Simulate
        const reactDraft = 'Just wanted to share some general tips today.';
        const rCheck = await httpJson('POST', `${base}/check/reaction`, auth, { kind: 'hook', text: reactDraft, projectId: 'p1' });
        assert.equal(rCheck.status, 200);
        const rImp = await httpJson('POST', `${base}/check/reaction/improve`, auth, { kind: 'hook', text: reactDraft, projectId: 'p1' });
        assert.equal(rImp.status, 200);
        assert.ok(rImp.json.data.afterScore > rImp.json.data.beforeScore);
        assert.ok(rImp.json.data.after.panel.scrollStop >= 4);

        // 6. Profile Audit loop: Audit -> Optimize Bio -> Re-Audit
        const pInput = { handle: 'riya_grows', displayName: 'Riya', bio: 'Coach and founder.', linkUrl: '' };
        const pCheck = await httpJson('POST', `${base}/profile/audit`, auth, pInput);
        assert.equal(pCheck.status, 200);
        const pImp = await httpJson('POST', `${base}/profile/improve`, auth, { ...pInput, keyword: 'Reels', projectId: 'p1' });
        assert.equal(pImp.status, 200);
        assert.ok(pImp.json.data.improvedBio.length <= 150);
        assert.ok(pImp.json.data.after.totalScore > pImp.json.data.before.totalScore);
        const pReCheck = await httpJson('POST', `${base}/profile/audit`, auth, {
            ...pInput,
            displayName: pImp.json.data.improvedDisplayName,
            bio: pImp.json.data.improvedBio,
        });
        assert.equal(pReCheck.json.data.totalScore, pImp.json.data.after.totalScore);

        // 7. Post Result loop: Audit Metrics -> Next Move Plan
        const mBody = { views: 420, medianViews: 1400, shares: 3, holdAt3sPercent: 21, projectId: 'p1' };
        const mCheck = await httpJson('POST', `${base}/posts/audit`, auth, mBody);
        assert.equal(mCheck.status, 200);
        assert.equal(mCheck.json.data.outlierMultiple, 0.3);
        const mNext = await httpJson('POST', `${base}/posts/audit/next-moves`, auth, mBody);
        assert.equal(mNext.status, 200);
        assert.equal(mNext.json.data.nextMoves.verdict, 'fix_hook');
        assert.ok(mNext.json.data.nextMoves.followUpHook.totalScore > 0);
        assert.ok(mNext.json.data.nextMoves.actionItems.length >= 2);
    } finally {
        await new Promise((r) => server.close(r));
    }
});

test('Check My Content improve routes map 400 on short input and 503 when AI is unconfigured', async () => {
    const { app } = createTestApp(async () => {
        throw new AutopilotError('AI_NOT_CONFIGURED', 'Configure AI key first');
    });
    const server = app.listen(0);
    const { port } = server.address() as any;
    const base = `http://127.0.0.1:${port}/api/v1/social-media/platform-team/instagram`;
    const auth = { 'x-test-user': 'u1' };

    try {
        const shortCap = await httpJson('POST', `${base}/copy/improve`, auth, { caption: 'hi' });
        assert.equal(shortCap.status, 400);

        const noKey = await httpJson('POST', `${base}/copy/improve`, auth, { caption: 'Long enough caption to trigger AI check.' });
        assert.equal(noKey.status, 503);
        assert.equal(noKey.json.code, 'AI_NOT_CONFIGURED');
    } finally {
        await new Promise((r) => server.close(r));
    }
});
