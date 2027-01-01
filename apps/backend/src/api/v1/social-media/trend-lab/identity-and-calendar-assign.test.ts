/**
 * End-to-end simulation & verification tests for:
 *   1. Live Brand-Identity News Research (`buildIdentityNewsQueries`, `fetchLatestIdentityNews`)
 *   2. Guided `generateFromIdentity` (short_video, long_video, carousel, text, 7/30-day calendar_plan)
 *   3. `PlatformTeamService.draft` + `discoverIdeas` live niche news grounding
 *   4. Content Calendar slot availability & single / batch empty-date assignment (`GET /slots`, `POST /assign`)
 *
 * Run: npx tsx --test --test-force-exit apps/backend/src/api/v1/social-media/trend-lab/identity-and-calendar-assign.test.ts
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import http from 'node:http';
import {
    buildIdentityNewsQueries,
    fetchLatestIdentityNews,
    generateFromIdentity,
    PlatformTeamService,
    setPublishingDb,
} from '@workspace/social-media';
import contentCalendarRoutes from '../content-calendar/content-calendar.routes';

function makeInMemoryDb() {
    let seq = 1;
    const tables: Record<string, any[]> = {
        project: [
            {
                id: 'proj_doc',
                userId: 'u_doc',
                projectType: 'social_media',
                deletedAt: null,
                name: 'Dr. Abhishek Clinic',
                description: 'Preventive cardiology & diabetes education',
                socialServices: [],
            },
            {
                id: 'proj_empty',
                userId: 'u_doc',
                projectType: 'social_media',
                deletedAt: null,
                name: 'New Venture',
                description: 'SaaS workflow automation',
                socialServices: [],
            },
            {
                id: 'proj_other',
                userId: 'u_other',
                projectType: 'social_media',
                deletedAt: null,
                name: 'Other User Project',
                description: 'Finance',
                socialServices: [],
            },
        ],
        brandVoiceProfile: [
            {
                id: 'bv_1',
                userId: 'u_doc',
                projectId: 'proj_doc',
                tone: 'Clear, empathetic, evidence-based',
                targetAudience: 'Working professionals 30-55 in India',
                forbiddenWords: ['miracle cure', 'guaranteed'],
                defaultHashtags: ['#hearthealth', '#preventivecare'],
                standardCtas: ['Comment CHECKLIST'],
                metadata: {
                    brand: {
                        industry: 'Medical & Cardiology',
                        positioning: 'Evidence-based preventive cardiology without jargon',
                        contentPillars: ['Metabolic Health', 'ECG & Lipid Myths'],
                    },
                },
            },
        ],
        contentCalendar: [
            {
                id: 'cal_dec',
                userId: 'u_doc',
                projectId: 'proj_doc',
                name: 'December Master Calendar',
                status: 'active',
                startDate: new Date('2026-12-28T00:00:00Z'),
                endDate: new Date('2026-12-31T00:00:00Z'),
                totalDays: 4,
                totalPieces: 2,
                metadata: { kind: 'primary' },
                createdAt: new Date('2026-12-01T00:00:00Z'),
                updatedAt: new Date('2026-12-28T00:00:00Z'),
            },
        ],
        calendarContentPiece: [
            {
                id: 'piece_dec_29',
                calendarId: 'cal_dec',
                userId: 'u_doc',
                dateScheduled: new Date('2026-12-29T10:00:00Z'),
                platform: 'instagram',
                contentType: 'Reel',
                status: 'ready',
                headline: 'Existing Dec 29 Reel',
            },
            {
                id: 'piece_dec_31',
                calendarId: 'cal_dec',
                userId: 'u_doc',
                dateScheduled: new Date('2026-12-31T10:00:00Z'),
                platform: 'instagram',
                contentType: 'Carousel',
                status: 'ready',
                headline: 'Existing Dec 31 Carousel',
            },
        ],
        socialPost: [],
        socialConversation: [],
        socialEngagementRule: [],
        socialInteractionLog: [],
    };

    const matches = (row: any, where: any = {}) =>
        Object.entries(where).every(([k, v]: [string, any]) => {
            if (v && typeof v === 'object' && 'in' in v) return v.in.includes(row[k]);
            if (v && typeof v === 'object' && 'not' in v) return v.not === null ? row[k] != null : row[k] !== v.not;
            return row[k] === v;
        });

    const model = (name: string) => ({
        findFirst: async ({ where }: any = {}) => {
            const hit = tables[name].find((r) => matches(r, where));
            return hit ? { ...hit } : null;
        },
        findMany: async ({ where, take }: any = {}) => {
            const rows = tables[name].filter((r) => matches(r, where)).map((r) => ({ ...r }));
            return take ? rows.slice(0, take) : rows;
        },
        count: async ({ where }: any = {}) => tables[name].filter((r) => matches(r, where)).length,
        create: async ({ data }: any) => {
            const row = { id: data.id || `${name}_${seq++}`, createdAt: new Date(), updatedAt: new Date(), ...data };
            tables[name].push(row);
            return { ...row };
        },
        update: async ({ where, data }: any) => {
            const row = tables[name].find((r) => matches(r, where));
            if (row) Object.assign(row, data, { updatedAt: new Date() });
            return row ? { ...row } : null;
        },
        updateMany: async ({ where, data }: any) => {
            let count = 0;
            for (const row of tables[name]) {
                if (matches(row, where)) {
                    Object.assign(row, data);
                    count++;
                }
            }
            return { count };
        },
    });

    return {
        tables,
        project: model('project'),
        brandVoiceProfile: model('brandVoiceProfile'),
        contentCalendar: model('contentCalendar'),
        calendarContentPiece: model('calendarContentPiece'),
        socialPost: model('socialPost'),
        socialConversation: model('socialConversation'),
        socialEngagementRule: model('socialEngagementRule'),
        socialInteractionLog: model('socialInteractionLog'),
    };
}

function fakeWorker(searchedQueries: string[]) {
    return {
        async search(params: { queries: string[]; days?: number; maxResults?: number }) {
            searchedQueries.push(...params.queries);
            return {
                engines: ['searxng'],
                warnings: [],
                results: [
                    {
                        title: 'New 2026 Cardiology Lipid Screening Update for Adults Over 30',
                        url: 'https://health.example.com/2026-lipid-update',
                        snippet: 'Early apoB testing outperforms standard cholesterol panels for working adults.',
                        publishedAt: '2026-12-27',
                        source: 'med-news',
                        engine: 'searxng' as const,
                        kind: 'news' as const,
                    },
                    {
                        title: 'Daily 10-Minute Post-Meal Walks Cut Glucose Spikes by 30%',
                        url: 'https://health.example.com/walk-glucose',
                        snippet: 'Randomized trials show short walks after dinner stabilize HbA1c.',
                        publishedAt: '2026-12-26',
                        source: 'med-news',
                        engine: 'searxng' as const,
                        kind: 'news' as const,
                    },
                ],
            };
        },
    } as any;
}

function fakeLlm() {
    return {
        provider: 'fake-gemini',
        async complete(req: any) {
            const reply = (v: unknown) => ({
                text: JSON.stringify(v),
                model: 'fake',
                usage: { inputTokens: 30, outputTokens: 60, estimated: false },
            });
            if (req.role === 'platform_draft') {
                return reply({
                    hooks: [
                        'Why standard cholesterol misses 40% of early heart risk',
                        'Ask your doctor for this 1 blood marker before age 35',
                    ],
                    onScreenHook: 'CHECK APOB FIRST',
                    title: 'ApoB vs LDL Cholesterol Update',
                    scriptBeats: [
                        'Most annual checkups only look at standard LDL numbers.',
                        'The 2026 screening update recommends measuring ApoB once.',
                        'Ten-minute walks after dinner drop post-meal glucose fast.',
                        'Start with those two simple numbers this week.',
                    ],
                    loopLine: 'That is how early heart markers keep your energy steady.',
                    slides: [
                        { headline: 'Standard LDL Misses Early Risk', body: 'Check ApoB alongside your yearly panel.' },
                        { headline: '10-Min Post-Dinner Walks', body: 'Cuts post-meal glucose spikes sharply.' },
                        { headline: 'Save This Checklist', body: 'Comment CHECKLIST for the clinic prep guide.' },
                    ],
                    caption: 'Most checkups stop at basic cholesterol.\n\nComment CHECKLIST for our clinic lab guide. #hearthealth #preventivecare',
                    cta: 'Comment CHECKLIST',
                    hashtags: ['#hearthealth', '#preventivecare'],
                });
            }
            if (req.role === 'identity_calendar') {
                const countMatch = req.prompt.match(/Plan exactly (\d+) daily pieces/);
                const days = countMatch ? Math.min(31, Number(countMatch[1])) : 7;
                const pieces = Array.from({ length: days }, (_, i) => ({
                    dayOffset: i,
                    platform: i % 3 === 0 ? 'linkedin' : 'instagram',
                    format: i % 3 === 0 ? 'text' : i % 2 === 0 ? 'reel' : 'carousel',
                    pillar: i % 2 === 0 ? 'Metabolic Health' : 'ECG & Lipid Myths',
                    headline: `Day ${i + 1}: 2026 Cardiology Insight #${i + 1}`,
                    hook: `3 lab markers working adults miss in checkup #${i + 1}`,
                    onScreenHook: `MARKER #${i + 1}`,
                    scriptBeats: ['Open with the patient myth.', 'Cite the latest screening update.', 'Give one 2-minute habit.'],
                    loopLine: 'And these 3 markers keep checkups clear.',
                    slides: i % 2 === 1 ? [{ headline: `Myth #${i + 1}`, body: 'Check ApoB early.' }, { headline: 'Next step', body: 'Comment CHECKLIST.' }] : [],
                    caption: `Clear cardiology breakdown for busy pros (Day ${i + 1}).\n\nComment CHECKLIST. #hearthealth`,
                    cta: 'Comment CHECKLIST',
                    hashtags: ['#hearthealth', '#preventivecare'],
                    newsSourceTitle: 'New 2026 Cardiology Lipid Screening Update',
                    newsSourceUrl: 'https://health.example.com/2026-lipid-update',
                }));
                return reply({ pieces });
            }
            if (req.role === 'discover_ideas') {
                return reply({
                    ideas: [
                        {
                            title: 'ApoB vs LDL Explained in 45s',
                            angle: 'Translate 2026 lipid screening updates for patients',
                            hook: 'Stop relying only on total cholesterol on your lab sheet',
                            summary: 'Explain ApoB simply for adults over 30.',
                            recommendedFormats: ['short_video', 'carousel', 'text'],
                            sourceQuote: 'Early apoB testing outperforms standard cholesterol panels',
                            sourceUrl: 'https://health.example.com/2026-lipid-update',
                        },
                        {
                            title: '10-Minute Walk Protocol',
                            angle: 'Actionable evening glucose control habit',
                            hook: '30% lower glucose spikes without changing dinner',
                            summary: 'Summarize post-meal walking trials.',
                            recommendedFormats: ['short_video', 'long_video'],
                            sourceQuote: '',
                            sourceUrl: 'https://health.example.com/walk-glucose',
                        },
                    ],
                });
            }
            throw new Error(`Unexpected role ${req.role}`);
        },
    };
}

function httpJson(method: string, url: string, headers: Record<string, string>, body?: unknown): Promise<{ status: number; json: any }> {
    return new Promise((resolve, reject) => {
        const data = body === undefined ? undefined : JSON.stringify(body);
        const req = http.request(
            url,
            { method, agent: false, headers: { ...headers, ...(data ? { 'Content-Type': 'application/json', 'Content-Length': String(Buffer.byteLength(data)) } : {}) } },
            (res) => {
                let raw = '';
                res.setEncoding('utf8');
                res.on('data', (c) => { raw += c; });
                res.on('end', () => resolve({ status: res.statusCode || 0, json: JSON.parse(raw) }));
            },
        );
        req.on('error', reject);
        if (data) req.write(data);
        req.end();
    });
}

test('Phase 1: fetchLatestIdentityNews targets Brand Identity niche + date and degrades gracefully when offline', async () => {
    const db = makeInMemoryDb();
    const searched: string[] = [];
    const ctx = await fetchLatestIdentityNews(
        {
            project: db.tables.project[0],
            voice: db.tables.brandVoiceProfile[0],
            now: new Date('2026-12-28T10:00:00Z'),
        },
        fakeWorker(searched),
    );
    assert.ok(searched.some((q) => q.includes('Medical') && q.includes('2026')));
    assert.equal(ctx.newsItems.length, 2);
    assert.ok(ctx.promptBlock.includes('ApoB testing') || ctx.promptBlock.includes('apoB'));

    const offline = await fetchLatestIdentityNews({ project: db.tables.project[0] }, null);
    assert.equal(offline.newsItems.length, 0);
    assert.equal(offline.promptBlock, '');
    assert.ok(buildIdentityNewsQueries({ project: db.tables.project[0], topic: 'statins' })[0].includes('statins'));
});

test('Phase 2: generateFromIdentity handles short_video, long_video, carousel, text, and 30-day calendar_plan', async () => {
    const db = makeInMemoryDb();
    const searched: string[] = [];
    const worker = fakeWorker(searched);
    const createLLM = async () => fakeLlm() as any;

    const shortVid: any = await generateFromIdentity(
        { projectId: 'proj_doc', userId: 'u_doc', body: { outputType: 'short_video', autonomous: true, platforms: ['instagram'] } },
        { db: db as any, createLLM, worker },
    );
    assert.equal(shortVid.outputType, 'short_video');
    assert.equal(shortVid.draft.format, 'video');
    assert.ok(shortVid.newsSources.length >= 1);
    assert.ok(shortVid.draft.script.teleprompterText.length > 10);

    const longVid: any = await generateFromIdentity(
        { projectId: 'proj_doc', userId: 'u_doc', body: { outputType: 'long_video', durationSec: 300, platforms: ['youtube'], autonomous: false, topic: 'ApoB markers' } },
        { db: db as any, createLLM, worker },
    );
    assert.equal(longVid.outputType, 'long_video');
    assert.equal(longVid.platform, 'youtube');

    const carousel: any = await generateFromIdentity(
        { projectId: 'proj_doc', userId: 'u_doc', body: { outputType: 'carousel', slideCount: 5, platforms: ['instagram'], autonomous: true } },
        { db: db as any, createLLM, worker },
    );
    assert.equal(carousel.draft.format, 'carousel');
    assert.ok(carousel.draft.slides.length >= 3);

    await assert.rejects(
        () => generateFromIdentity(
            { projectId: 'proj_doc', userId: 'u_doc', body: { outputType: 'carousel', platforms: ['youtube'], autonomous: true } },
            { db: db as any, createLLM, worker },
        ),
        (err: any) => err.status === 400,
    );

    const plan30: any = await generateFromIdentity(
        { projectId: 'proj_doc', userId: 'u_doc', body: { outputType: 'calendar_plan', days: 30, autonomous: true, platforms: ['instagram', 'linkedin'] } },
        { db: db as any, createLLM, worker },
    );
    assert.equal(plan30.outputType, 'calendar_plan');
    assert.equal(plan30.days, 30);
    assert.equal(plan30.pieces.length, 30);
    assert.ok(plan30.pieces[0].newsSourceTitle.length > 0);
});

test('Phase 2 & 3: PlatformTeamService.draft & discoverIdeas pull live Brand Identity niche news', async () => {
    const db = makeInMemoryDb();
    process.env.TREND_WORKER_URL = 'http://worker.local';
    process.env.TREND_WORKER_SECRET = 'sec';
    const prevFetch = globalThis.fetch;
    globalThis.fetch = (async () => ({
        ok: true,
        status: 200,
        json: async () => ({
            results: [
                { title: 'Live Cardiology Breakthrough', url: 'https://news.example.com/1', snippet: 'Updated 2026 guidelines', publishedAt: '2026-12-28', source: 'reuters', engine: 'searxng', kind: 'news' },
            ],
            engines: ['searxng'],
            warnings: [],
        }),
    })) as any;

    try {
        const svc = new PlatformTeamService({
            db,
            createLLM: async () => fakeLlm() as any,
            loadBrand: async () => ({ profile: db.tables.brandVoiceProfile[0], promptContext: 'Clear cardiology voice' }),
            liveMetrics: async () => [],
            now: () => new Date('2026-12-28T10:00:00Z'),
        });

        const drafted = await svc.draft('instagram', {
            userId: 'u_doc',
            projectId: 'proj_doc',
            body: { idea: 'Explain ApoB testing simply', format: 'video', useLatestNews: true },
        });
        assert.ok(drafted.newsSources.length >= 1);
        assert.equal(drafted.draft.format, 'video');

        const autoIdeas = await svc.discoverIdeas('instagram', {
            userId: 'u_doc',
            projectId: 'proj_doc',
            body: { input: '__AUTONOMOUS_IDENTITY_NEWS__' },
        });
        assert.equal(autoIdeas.ideas.length, 2);
        assert.ok(autoIdeas.webSources.length >= 1);
    } finally {
        globalThis.fetch = prevFetch;
        delete process.env.TREND_WORKER_URL;
        delete process.env.TREND_WORKER_SECRET;
    }
});

test('Phase 2 HTTP routes: GET /project/:projectId/slots & POST /project/:projectId/assign skip occupied days & auto-create calendar', async () => {
    const db = makeInMemoryDb();
    setPublishingDb(db);
    const app = express();
    app.use(express.json());
    app.use((req: any, _res, next) => {
        if (req.headers['x-test-user']) req.user = { id: String(req.headers['x-test-user']) };
        next();
    });
    app.use('/api/v1/social-media/content-calendar', contentCalendarRoutes);

    const server = app.listen(0);
    const { port } = server.address() as any;
    const base = `http://127.0.0.1:${port}/api/v1/social-media/content-calendar`;
    const auth = { 'x-test-user': 'u_doc' };

    try {
        // 1. Auth & tenant guards
        assert.equal((await httpJson('GET', `${base}/project/proj_doc/slots`, {})).status, 401);
        assert.equal((await httpJson('GET', `${base}/project/proj_other/slots`, auth)).status, 404);

        // 2. Slot discovery sees occupied Dec 29 & Dec 31 and suggests next unoccupied day >= UTC tomorrow
        const now = new Date();
        const utcTomorrow = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() + 1));
        const expectedSuggestedStart =
            utcTomorrow.getTime() > Date.parse('2027-01-01T00:00:00Z')
                ? utcTomorrow.toISOString().slice(0, 10)
                : '2027-01-01';
        const slots = await httpJson('GET', `${base}/project/proj_doc/slots`, auth);
        assert.equal(slots.status, 200);
        assert.equal(slots.json.occupiedDates['2026-12-29'], 1);
        assert.equal(slots.json.occupiedDates['2026-12-31'], 1);
        assert.equal(slots.json.suggestedNextEmptyStart, expectedSuggestedStart);

        // 3. Single piece assignment onto explicit empty date (e.g. from Check My Content / Draft / Trend Lab)
        const singleRes = await httpJson('POST', `${base}/project/proj_doc/assign`, auth, {
            pieces: [
                {
                    dateScheduled: '2027-01-10',
                    platform: 'instagram',
                    contentType: 'Reel',
                    headline: 'Single Added Trend Reel',
                    adCopyFull: 'Caption text here',
                    videoScriptOrHooks: { spokenHook: 'Hook', script: { body: [{ beat: 'Beat 1' }] } },
                },
            ],
        });
        assert.equal(singleRes.status, 201);
        assert.equal(singleRes.json.assignedCount, 1);
        assert.deepEqual(singleRes.json.assignedDates, ['2027-01-10']);

        // 4. Batch 5-day assignment starting 2026-12-29 MUST skip Dec 29 & Dec 31 automatically!
        const batchPieces = Array.from({ length: 5 }, (_, i) => ({
            platform: 'linkedin',
            contentType: 'Text Post',
            headline: `Batch Piece ${i + 1}`,
            adCopyFull: `Copy ${i + 1}`,
        }));
        const batchRes = await httpJson('POST', `${base}/project/proj_doc/assign`, auth, {
            startDate: '2026-12-29',
            skipOccupiedDates: true,
            pieces: batchPieces,
        });
        assert.equal(batchRes.status, 201);
        assert.equal(batchRes.json.assignedCount, 5);
        assert.deepEqual(batchRes.json.assignedDates, [
            '2026-12-30',
            '2027-01-01',
            '2027-01-02',
            '2027-01-03',
            '2027-01-04',
        ]);

        // 5. Empty project with zero calendars auto-creates Master Calendar
        const autoCalRes = await httpJson('POST', `${base}/project/proj_empty/assign`, auth, {
            startDate: '2027-02-01',
            pieces: [{ platform: 'instagram', contentType: 'Carousel', headline: 'First Post', adCopyFull: 'Slides copy' }],
        });
        assert.equal(autoCalRes.status, 201);
        assert.ok(db.tables.contentCalendar.some((c) => c.projectId === 'proj_empty' && c.name.includes('Master Calendar')));
    } finally {
        setPublishingDb(null);
        await new Promise((r) => server.close(r));
    }
});
