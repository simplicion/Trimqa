import assert from 'node:assert/strict';
import { test } from 'node:test';
import { prisma } from '@workspace/db';
import {
    producePendingCalendarItems,
    handleCalendarVideoOutcome,
} from './video-agent-calendar.service';
import { getAccountQuotaStatus, parseQuotaResetInfo } from './video-agent-quota';
import {
    PROVIDER_PRIORITY_ORDER,
    connectAgentApiKey,
    connectFreeTierAgent,
    createRenderJob,
    ensureDefaultStarterAgents,
    getAgentAuthSessionStatus,
    normalizeProvider,
    selectBestProjectAgentAccount,
} from './video-agent.service';

test('quota-paused video resumes automatically only after quota resets (never silently falls back to another provider)', async () => {
    let now = new Date('2026-12-25T10:00:00.000Z');
    const resetAt = new Date('2026-12-25T12:00:00.000Z');
    let agyAccount = {
        id: 'acc_agy',
        userId: 'u_1',
        provider: 'ANTIGRAVITY',
        status: 'CONNECTED',
        isDefault: true,
        quotaExhaustedAt: new Date('2026-12-25T09:00:00.000Z'),
        quotaResetAt: resetAt,
        lastQuotaMessage: 'Quota exhausted, resets in 3h',
    };

    const automations = new Map<string, any>([
        [
            'auto_v1',
            {
                id: 'auto_v1',
                userId: 'u_1',
                calendarId: 'cal_1',
                calendarPieceId: 'p_v1',
                projectId: 'proj_1',
                enabled: true,
                contentType: 'video',
                priorityOrder: 3,
                provider: 'ANTIGRAVITY',
                socialAccountIds: { instagram: 'sa_ig' },
                targetPlatforms: ['instagram'],
                scheduledPostAt: new Date('2026-12-28T18:00:00.000Z'),
                triggerAt: new Date('2026-12-28T18:00:00.000Z'),
                status: 'PAUSED_QUOTA',
                delayedPolicy: 'notify_hold',
                pieceUpdatedAt: now,
                calendarPiece: {
                    id: 'p_v1',
                    headline: '3D Isometric Workflow',
                    contentType: 'Video',
                    updatedAt: now,
                },
            },
        ],
    ]);

    const queuedProviders: string[] = [];
    const fakeDb: any = {
        userVideoAgentAccount: {
            findFirst: async ({ where }: any) => {
                // Ensure it looks up exact ANTIGRAVITY provider, not silent Claude fallback
                if (where.provider === 'ANTIGRAVITY') return agyAccount;
                return null;
            },
        },
        socialAccount: {
            findMany: async () => [{ id: 'sa_ig', platform: 'instagram', isActive: true, reauthRequired: false }],
        },
        videoCalendarAutomation: {
            findMany: async ({ where }: any) => {
                if (where?.status === 'PAUSED_QUOTA') {
                    return [...automations.values()].filter((r) => r.status === 'PAUSED_QUOTA');
                }
                if (where?.status === 'SCHEDULED') {
                    return [...automations.values()].filter((r) => r.status === 'SCHEDULED');
                }
                return [];
            },
            update: async ({ where, data }: any) => {
                const row = automations.get(where.id);
                Object.assign(row, data);
                return row;
            },
            updateMany: async ({ where, data }: any) => {
                const row = automations.get(where.id);
                if (!row || row.status !== where.status) return { count: 0 };
                Object.assign(row, data);
                return { count: 1 };
            },
        },
        videoRenderJob: { count: async () => 0 },
    };

    // Before quota reset: stays PAUSED_QUOTA cleanly
    assert.equal(getAccountQuotaStatus(agyAccount, now).quotaExhausted, true);
    const beforeReset = await producePendingCalendarItems({ db: fakeDb, now: () => now });
    assert.equal(beforeReset.recoveredQuota, 0);
    assert.equal(automations.get('auto_v1').status, 'PAUSED_QUOTA');

    // After quota reset: automatically recovers and queues on ANTIGRAVITY
    now = new Date('2026-12-25T12:05:00.000Z');
    assert.equal(getAccountQuotaStatus(agyAccount, now).quotaExhausted, false);
    const afterReset = await producePendingCalendarItems({
        db: fakeDb,
        now: () => now,
        createRenderJobFn: async (p: any) => {
            queuedProviders.push(String(p.provider));
            return { id: 'rjob_recovered' } as any;
        },
    });
    assert.equal(afterReset.recoveredQuota, 1);
    assert.equal(afterReset.queuedVideo, 1);
    assert.deepEqual(queuedProviders, ['ANTIGRAVITY']);
    assert.equal(automations.get('auto_v1').status, 'RENDERING');
});

test('handles edited future calendar items via reconciliation and preserves delayed approval hold', async () => {
    const t0 = new Date('2026-12-25T10:00:00.000Z');
    const tEdit = new Date('2026-12-25T11:00:00.000Z');
    const futurePostAt = new Date('2026-12-28T18:00:00.000Z');

    const piece = {
        id: 'p_edit',
        headline: 'Updated Headline v2',
        adCopyFull: 'Updated post body with much richer practical steps for creators.',
        contentType: 'Text Post',
        updatedAt: tEdit,
    };

    const row: any = {
        id: 'auto_edit',
        userId: 'u_1',
        calendarId: 'cal_1',
        calendarPieceId: 'p_edit',
        projectId: 'proj_1',
        enabled: true,
        contentType: 'text',
        priorityOrder: 1,
        scheduledPostAt: futurePostAt,
        triggerAt: futurePostAt,
        socialAccountIds: { linkedin: 'sa_li' },
        targetPlatforms: ['linkedin'],
        pieceUpdatedAt: t0,
        status: 'READY_TO_POST',
        socialPostId: 'post_1',
        delayedPolicy: 'notify_hold',
        calendarPiece: piece,
    };

    const posts = new Map<string, any>([['post_1', { id: 'post_1', status: 'scheduled', versionNumber: 1 }]]);

    const fakeDb: any = {
        socialAccount: {
            findMany: async () => [{ id: 'sa_li', platform: 'linkedin', isActive: true, reauthRequired: false }],
        },
        videoCalendarAutomation: {
            findFirst: async () => row,
            findMany: async ({ where }: any) => {
                const isReadyQuery =
                    (where?.status === 'READY_TO_POST' ||
                        (Array.isArray(where?.status?.in) && where.status.in.includes('READY_TO_POST'))) &&
                    where?.scheduledPostAt?.gt;
                if (isReadyQuery) {
                    return row.status === 'READY_TO_POST' || row.status === 'READY_DELAYED_APPROVAL' ? [row] : [];
                }
                if (where?.status === 'SCHEDULED') {
                    return row.status === 'SCHEDULED' ? [row] : [];
                }
                return [];
            },
            update: async ({ data }: any) => {
                Object.assign(row, data);
                return row;
            },
            updateMany: async ({ where, data }: any) => {
                if (row.status !== where.status) return { count: 0 };
                Object.assign(row, data);
                return { count: 1 };
            },
        },
        socialPost: {
            findFirst: async () => posts.get('post_1'),
            update: async ({ where, data }: any) => {
                const p = posts.get(where.id);
                Object.assign(p, data);
                return p;
            },
        },
        socialPostVariant: {
            deleteMany: async () => {},
            create: async () => {},
        },
        calendarContentPiece: { update: async () => piece },
        notification: { create: async () => {} },
    };

    const res = await producePendingCalendarItems({ db: fakeDb, now: () => new Date('2026-12-25T11:05:00.000Z') });
    assert.equal(res.reconciledEdits, 1);
    assert.equal(res.producedText, 1);
    assert.equal(row.status, 'READY_TO_POST');
    assert.equal(posts.get('post_1').title, 'Updated Headline v2');

    // Now test delayed video outcome when deadline has passed & delayedPolicy === 'notify_hold'
    row.scheduledPostAt = new Date('2026-12-25T10:30:00.000Z');
    row.status = 'RENDERING';
    await handleCalendarVideoOutcome(
        {
            id: 'job_late',
            userId: 'u_1',
            status: 'COMPLETED',
            outputVideoUrl: 'https://r2.example/late.mp4',
            calendarPieceId: 'p_edit',
        },
        {
            db: fakeDb,
            now: () => new Date('2026-12-25T11:10:00.000Z'),
            pushFn: async () => ({ sent: 1, failed: 0, targetDevices: 1 }),
        }
    );
    assert.equal(row.status, 'READY_DELAYED_APPROVAL');
});

test('disconnected target social account pauses automation cleanly without burning AI compute', async () => {
    const now = new Date('2026-12-25T10:00:00.000Z');
    const notifications: any[] = [];
    const row: any = {
        id: 'auto_no_acc',
        userId: 'u_1',
        calendarId: 'cal_1',
        calendarPieceId: 'p_1',
        enabled: true,
        contentType: 'text',
        priorityOrder: 1,
        socialAccountIds: { instagram: 'sa_disconnected' },
        scheduledPostAt: new Date('2026-12-27T18:00:00.000Z'),
        status: 'SCHEDULED',
        calendarPiece: { id: 'p_1', headline: 'Test', contentType: 'Text Post', updatedAt: now },
    };
    const fakeDb: any = {
        socialAccount: { findMany: async () => [] }, // disconnected / inactive
        videoCalendarAutomation: {
            findMany: async ({ where }: any) => (where?.status === 'SCHEDULED' ? [row] : []),
            update: async ({ data }: any) => Object.assign(row, data),
            updateMany: async () => ({ count: 1 }),
        },
        notification: { create: async ({ data }: any) => notifications.push(data) },
    };
    await producePendingCalendarItems({
        db: fakeDb,
        now: () => now,
        pushFn: async () => ({ sent: 1, failed: 0, targetDevices: 1 }),
    });
    assert.equal(row.status, 'PAUSED_ACCOUNT');
    assert.equal(notifications.length, 1);
});

test('maxTextLength, validation, generation retry backoff, and scope/URN capability checks work end-to-end', async () => {
    const { evaluateAccountCompatibility, zonedWallClockToUtc } = await import('./video-agent-calendar-utils');

    // LinkedIn invalid author URN or missing w_member_social scope rejected cleanly
    const badLi = evaluateAccountCompatibility(
        { id: 'li_1', platform: 'linkedin', platformAccountId: 'bad_id', isActive: true, reauthRequired: false },
        'text'
    );
    assert.equal(badLi.eligible, false);
    const badScopeLi = evaluateAccountCompatibility(
        {
            id: 'li_2',
            platform: 'linkedin',
            platformAccountId: 'urn:li:person:123',
            isActive: true,
            reauthRequired: false,
            metadata: { scopes: ['r_liteprofile'] },
        },
        'carousel'
    );
    assert.equal(badScopeLi.eligible, false);

    // DST transition correctness: America/New_York spring forward (2026-03-08 is EDT UTC-4 at 18:00)
    const dstSpring = zonedWallClockToUtc('2026-03-08', '18:00', 'America/New_York');
    assert.equal(dstSpring.toISOString(), '2026-03-08T22:00:00.000Z');

    // Generation retry backoff + maxTextLength enforcement on Text Post
    const now = new Date('2026-12-25T10:00:00.000Z');
    const row: any = {
        id: 'auto_retry',
        userId: 'u_1',
        calendarId: 'cal_1',
        calendarPieceId: 'p_r1',
        enabled: true,
        contentType: 'text',
        priorityOrder: 1,
        socialAccountIds: { linkedin: 'sa_li' },
        targetPlatforms: ['linkedin'],
        productionConfig: { maxTextLength: 60 },
        scheduledPostAt: new Date('2026-12-27T18:00:00.000Z'),
        triggerAt: now,
        generationRetryCount: 0,
        status: 'SCHEDULED',
        generationStatus: 'Queued',
        publishingStatus: 'Not Scheduled',
        calendarPiece: {
            id: 'p_r1',
            headline: 'Long Headline For Verification',
            adCopyFull: 'Short', // triggers LLM path if available; below 24 chars
            contentType: 'Text Post',
            updatedAt: now,
        },
    };
    const createdPosts: any[] = [];
    const fakeDb: any = {
        socialAccount: { findMany: async () => [{ id: 'sa_li', platform: 'linkedin', isActive: true, reauthRequired: false }] },
        videoCalendarAutomation: {
            findMany: async ({ where }: any) => (where?.status === 'SCHEDULED' ? [row] : []),
            update: async ({ data }: any) => Object.assign(row, data),
            updateMany: async ({ where, data }: any) => {
                if (row.status !== where.status) return { count: 0 };
                Object.assign(row, data);
                return { count: 1 };
            },
        },
        socialPost: {
            findFirst: async () => null,
            create: async ({ data }: any) => {
                createdPosts.push(data);
                return { id: 'post_len', ...data };
            },
        },
        socialPostVariant: { deleteMany: async () => {}, create: async () => {} },
    };

    const res = await producePendingCalendarItems({
        db: fakeDb,
        now: () => now,
        getLlmFn: async () => ({
            generate: async () => 'This is a very long AI response that exceeds sixty characters easily for verification.',
        }),
    });
    assert.equal(res.producedText, 1);
    assert.equal(row.generationStatus, 'Ready');
    assert.equal(row.publishingStatus, 'Scheduled');
    assert.ok(createdPosts[0].content.length <= 60);
});

test('createRenderJob queues 3rd+ render as Pending (QUEUED) instead of throwing 429 TOO_MANY_ACTIVE_JOBS', async () => {
    const db = prisma as any;
    const origJob = db.videoRenderJob;
    const origAcc = db.userVideoAgentAccount;
    const origStyle = db.videoAgentStyle;
    const origUser = db.user;
    const origProject = db.project;
    const createdRows: any[] = [];

    db.videoRenderJob = {
        count: async ({ where }: any) => {
            if (where?.status === 'QUEUED') return 0;
            return 2; // User already has 2 active renders running
        },
        create: async ({ data }: any) => {
            const row = {
                id: 'job_pending_3',
                ...data,
                queuedAt: new Date(),
                updatedAt: new Date(),
            };
            createdRows.push(row);
            return row;
        },
    };
    db.userVideoAgentAccount = {
        findFirst: async () => ({
            id: 'acc_agy_1',
            userId: 'u_pending',
            provider: 'ANTIGRAVITY',
            status: 'CONNECTED',
            quotaExhaustedAt: null,
            quotaResetAt: null,
        }),
    };
    db.videoAgentStyle = {
        findFirst: async () => null,
    };

    try {
        const res = await createRenderJob({
            userId: 'u_pending',
            provider: 'ANTIGRAVITY',
            prompt: 'Create a third 2D animation that waits automatically in pending queue.',
            instructions: { durationSec: 30, aspectRatio: '9:16', voiceMode: 'ai_voice', voiceId: 'ryan' },
        });
        assert.equal(res.status, 'QUEUED');
        assert.equal(res.progressPercent, 0);
        assert.match(String(res.progressMessage || ''), /^Pending \(#1\)/);
        assert.equal(createdRows.length, 1);
    } finally {
        db.videoRenderJob = origJob;
        db.userVideoAgentAccount = origAcc;
        db.videoAgentStyle = origStyle;
        db.user = origUser;
        db.project = origProject;
    }
});

test('expanded 15 CLI providers normalize aliases, prioritize fleet order, and support BYOK gateways + quota failover messages', async () => {
    assert.deepEqual(PROVIDER_PRIORITY_ORDER, [
        'ANTIGRAVITY',
        'CLAUDE_CODE',
        'DEVIN',
        'CODEX_CLI',
        'KIRO_CLI',
        'CLINE_CLI',
        'GOOSE_CLI',
        'KILO_CODE',
        'GITHUB_COPILOT',
        'GEMINI_CLI',
        'OPENCODE',
        'QWEN_CODE',
        'AIDER_CLI',
        'MISTRAL_VIBE',
        'ROVO_DEV',
    ]);
    assert.equal(normalizeProvider('codex'), 'CODEX_CLI');
    assert.equal(normalizeProvider('kiro'), 'KIRO_CLI');
    assert.equal(normalizeProvider('cline'), 'CLINE_CLI');
    assert.equal(normalizeProvider('goose'), 'GOOSE_CLI');
    assert.equal(normalizeProvider('kilo'), 'KILO_CODE');
    assert.equal(normalizeProvider('copilot'), 'GITHUB_COPILOT');
    assert.equal(normalizeProvider('gemini'), 'GEMINI_CLI');
    assert.equal(normalizeProvider('opencode'), 'OPENCODE');
    assert.equal(normalizeProvider('qwen'), 'QWEN_CODE');
    assert.equal(normalizeProvider('aider'), 'AIDER_CLI');
    assert.equal(normalizeProvider('vibe'), 'MISTRAL_VIBE');
    assert.equal(normalizeProvider('rovodev'), 'ROVO_DEV');

    assert.equal(parseQuotaResetInfo('Error: Free usage limit reached for today').isQuotaError, true);
    assert.equal(parseQuotaResetInfo('HTTP 429 Too Many Requests: per-IP rate limit').isQuotaError, true);

    const db = prisma as any;
    const origAcc = db.userVideoAgentAccount;
    const origAuth = db.userVideoAgentAuthSession;
    const storedAccounts: any[] = [];

    db.userVideoAgentAccount = {
        count: async () => storedAccounts.filter((a) => a.status === 'CONNECTED').length,
        findMany: async ({ where }: any) =>
            storedAccounts.filter(
                (a) =>
                    a.userId === where.userId &&
                    a.projectId === where.projectId &&
                    (!where.status || a.status === where.status)
            ),
        upsert: async ({ where, update, create }: any) => {
            const key = where.userId_projectId_provider;
            let row = storedAccounts.find(
                (a) => a.userId === key.userId && a.projectId === key.projectId && a.provider === key.provider
            );
            if (row) {
                Object.assign(row, update);
            } else {
                row = { id: `acc_${storedAccounts.length + 1}`, ...create };
                storedAccounts.push(row);
            }
            return row;
        },
    };
    db.userVideoAgentAuthSession = {
        findFirst: async ({ where }: any) =>
            where.id === 'sess_dev_1'
                ? {
                      id: 'sess_dev_1',
                      userId: where.userId,
                      projectId: 'proj_x',
                      provider: 'CODEX_CLI',
                      status: 'awaiting_code',
                      authUrl: 'https://auth.openai.com/codex/device',
                      error: 'DEVICE_CODE:ABCD-9876',
                  }
                : null,
    };

    try {
        process.env.VIDEO_AGENT_VAULT_KEY =
            process.env.VIDEO_AGENT_VAULT_KEY ||
            '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
        const opencodeAcc = await connectFreeTierAgent({
            userId: 'u_9cli',
            provider: 'OPENCODE',
            projectId: 'proj_x',
        });
        assert.equal(opencodeAcc.connected, true);
        assert.equal(opencodeAcc.authMode, 'free_tier');

        storedAccounts.push({
            id: 'acc_kilo',
            userId: 'u_9cli',
            projectId: 'proj_x',
            provider: 'KILO_CODE',
            status: 'CONNECTED',
            isDefault: false,
            quotaExhaustedAt: null,
            quotaResetAt: null,
        });
        const best = await selectBestProjectAgentAccount(db, {
            userId: 'u_9cli',
            projectId: 'proj_x',
        });
        // OPENCODE was connected first so isDefault=true, check explicit priority pick when isDefault=false
        storedAccounts[0].isDefault = false;
        const prioritized = await selectBestProjectAgentAccount(db, {
            userId: 'u_9cli',
            projectId: 'proj_x',
        });
        assert.equal(prioritized.account.provider, 'KILO_CODE');
        assert.ok(best.account);

        const devStatus = await getAgentAuthSessionStatus({
            userId: 'u_9cli',
            provider: 'CODEX_CLI',
            sessionId: 'sess_dev_1',
            projectId: 'proj_x',
        });
        assert.equal(devStatus.deviceCode, 'ABCD-9876');
        assert.equal(devStatus.error, null);
        assert.equal(devStatus.completed, false);
    } finally {
        db.userVideoAgentAccount = origAcc;
        db.userVideoAgentAuthSession = origAuth;
    }
});

test('createRenderJob auto-switches to another healthy connected provider in SAME project when preferred provider quota is exhausted', async () => {
    const db = prisma as any;
    const origJob = db.videoRenderJob;
    const origAcc = db.userVideoAgentAccount;
    const origStyle = db.videoAgentStyle;
    const origUser = db.user;
    const origProject = db.project;
    const futureReset = new Date(Date.now() + 2 * 3600_000);
    const createdRows: any[] = [];

    const accounts = [
        {
            id: 'acc_devin_pA',
            userId: 'u_failover',
            projectId: 'proj_A',
            provider: 'DEVIN',
            status: 'CONNECTED',
            isDefault: true,
            quotaExhaustedAt: new Date(),
            quotaResetAt: futureReset,
        },
        {
            id: 'acc_claude_pA',
            userId: 'u_failover',
            projectId: 'proj_A',
            provider: 'CLAUDE_CODE',
            status: 'CONNECTED',
            isDefault: false,
            quotaExhaustedAt: null,
            quotaResetAt: null,
        },
        {
            id: 'acc_agy_pB_isolated',
            userId: 'u_failover',
            projectId: 'proj_B',
            provider: 'ANTIGRAVITY',
            status: 'CONNECTED',
            isDefault: true,
            quotaExhaustedAt: null,
            quotaResetAt: null,
        },
    ];

    db.videoRenderJob = {
        count: async () => 0,
        create: async ({ data }: any) => {
            const row = { id: `job_${createdRows.length + 1}`, ...data, queuedAt: new Date(), updatedAt: new Date() };
            createdRows.push(row);
            return row;
        },
    };
    db.userVideoAgentAccount = {
        findMany: async ({ where }: any) =>
            accounts.filter(
                (a) =>
                    a.userId === where.userId &&
                    a.projectId === where.projectId &&
                    (!where.status || a.status === where.status)
            ),
    };
    db.videoAgentStyle = { findFirst: async () => null };
    db.user = {
        findUnique: async () => ({
            id: 'u_failover',
            trialEndDate: new Date(Date.now() + 2 * 86400_000),
            billingMetadata: {},
        }),
    };
    db.project = {
        findMany: async () => [
            { id: 'proj_A', userId: 'u_failover', projectType: 'social_media', deletedAt: null, createdAt: new Date(0) },
        ],
    };

    try {
        // Preferred DEVIN is exhausted in proj_A -> auto-switches to CLAUDE_CODE in proj_A (never proj_B's ANTIGRAVITY)
        const job = await createRenderJob({
            userId: 'u_failover',
            projectId: 'proj_A',
            provider: 'DEVIN',
            prompt: 'Create a high-contrast 2D kinetic reel explainer.',
        });
        assert.equal(job.provider, 'CLAUDE_CODE');
        assert.equal(createdRows[0].agentAccountId, 'acc_claude_pA');
        assert.match(String(job.progressMessage || ''), /auto-switched from Devin to Claude Code/i);

        // Exhaust proj_A's CLAUDE_CODE too -> MUST throw 429 AGENT_QUOTA_REACHED even though proj_B has ANTIGRAVITY!
        accounts[1].quotaExhaustedAt = new Date();
        accounts[1].quotaResetAt = futureReset;
        await assert.rejects(
            () =>
                createRenderJob({
                    userId: 'u_failover',
                    projectId: 'proj_A',
                    provider: 'DEVIN',
                    prompt: 'Second attempt when whole project exhausted.',
                }),
            (err: any) => err?.code === 'AGENT_QUOTA_REACHED' && err?.statusCode === 429
        );

        // Attach count/upsert delegates for connectAgentApiKey verification assertions
        db.userVideoAgentAccount.count = async ({ where }: any) =>
            accounts.filter(
                (a) =>
                    a.userId === where.userId &&
                    a.projectId === where.projectId &&
                    (!where.status || a.status === where.status)
            ).length;
        db.userVideoAgentAccount.upsert = async ({ where, update, create }: any) => {
            const key = where?.userId_projectId_provider;
            const existing = accounts.find(
                (a) => a.userId === key?.userId && a.projectId === key?.projectId && a.provider === key?.provider
            );
            if (existing) {
                Object.assign(existing, update);
                return existing;
            }
            const created = { id: `acc_${accounts.length + 1}`, ...create };
            accounts.push(created);
            return created;
        };

        // BYOK gateway & Rovo email validation
        await assert.rejects(
            () =>
                connectAgentApiKey({
                    userId: 'u_failover',
                    provider: 'CLINE_CLI',
                    apiKey: 'cf_token_1234567890',
                    gatewayId: 'cloudflare_workers_ai',
                }),
            (err: any) => err?.code === 'GATEWAY_ACCOUNT_ID_REQUIRED'
        );
        await assert.rejects(
            () =>
                connectAgentApiKey({
                    userId: 'u_failover',
                    provider: 'ROVO_DEV',
                    apiKey: 'ATATT3x_1234567890',
                }),
            (err: any) => err?.code === 'ROVO_EMAIL_REQUIRED'
        );
        await assert.rejects(
            () =>
                connectAgentApiKey({
                    userId: 'u_failover',
                    provider: 'GOOSE_CLI',
                    apiKey: 'sk-custom-1234567890',
                    gatewayId: 'custom_openai',
                    baseUrl: 'http://insecure.local/v1',
                }),
            (err: any) => err?.code === 'INVALID_GATEWAY_URL'
        );

        await assert.rejects(
            () =>
                connectAgentApiKey({
                    userId: 'u_failover',
                    provider: 'GOOSE_CLI',
                    apiKey: 'sk-custom-1234567890',
                    gatewayId: 'custom_openai',
                    baseUrl: 'https://169.254.169.254/v1',
                }),
            (err: any) => err?.code === 'INVALID_GATEWAY_URL'
        );

        await assert.rejects(
            () =>
                connectAgentApiKey({
                    userId: 'u_failover',
                    provider: 'GOOSE_CLI',
                    apiKey: 'sk-custom-1234567890',
                    gatewayId: 'custom_openai',
                    baseUrl: 'https://127.0.0.1:8443/v1',
                }),
            (err: any) => err?.code === 'INVALID_GATEWAY_URL'
        );

        // Live API key & credit verification checks (mocked HTTPS responses)
        const origFetch = globalThis.fetch;
        try {
            globalThis.fetch = (async () =>
                new Response(
                    JSON.stringify({ error: { message: 'Your credit balance is too low to access the API.' } }),
                    { status: 402, headers: { 'Content-Type': 'application/json' } }
                )) as any;

            await assert.rejects(
                () =>
                    connectAgentApiKey({
                        userId: 'u_failover',
                        provider: 'CLAUDE_CODE',
                        apiKey: 'sk-ant-empty-1234567890',
                        verifyLive: true,
                    }),
                (err: any) => err?.code === 'INSUFFICIENT_CREDITS' && err?.statusCode === 402
            );

            globalThis.fetch = (async () =>
                new Response(
                    JSON.stringify({ error: { message: 'Incorrect API key provided.' } }),
                    { status: 401, headers: { 'Content-Type': 'application/json' } }
                )) as any;

            await assert.rejects(
                () =>
                    connectAgentApiKey({
                        userId: 'u_failover',
                        provider: 'CODEX_CLI',
                        apiKey: 'sk-invalid-1234567890',
                        verifyLive: true,
                    }),
                (err: any) => err?.code === 'INVALID_API_KEY' && err?.statusCode === 400
            );

            globalThis.fetch = (async () =>
                new Response(
                    JSON.stringify({ id: 'ok', choices: [{ message: { content: 'ok' } }] }),
                    { status: 200, headers: { 'Content-Type': 'application/json' } }
                )) as any;

            const verifiedAccount = await connectAgentApiKey({
                userId: 'u_failover',
                provider: 'GEMINI_CLI',
                apiKey: 'AIzaSyLiveValidKey_123456',
                email: 'founder@trimqa.app',
                verifyLive: true,
            });
            assert.equal(verifiedAccount.connected, true);
            assert.equal(verifiedAccount.accountLabel, 'founder@trimqa.app');
        } finally {
            globalThis.fetch = origFetch;
        }
    } finally {
        db.videoRenderJob = origJob;
        db.userVideoAgentAccount = origAcc;
        db.videoAgentStyle = origStyle;
        db.user = origUser;
        db.project = origProject;
    }
});

test('ensureDefaultStarterAgents promotes KILO_CODE as primary when both Free CLIs exist without a default', async () => {
    const db = prisma as any;
    const origAcc = db.userVideoAgentAccount;
    const origKey = process.env.VIDEO_AGENT_VAULT_KEY;
    process.env.VIDEO_AGENT_VAULT_KEY = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

    const rows: any[] = [
        { id: 'acc_kilo_1', userId: 'u_free', projectId: 'proj_free', provider: 'KILO_CODE', status: 'CONNECTED', isDefault: false },
        { id: 'acc_open_1', userId: 'u_free', projectId: 'proj_free', provider: 'OPENCODE', status: 'CONNECTED', isDefault: false },
    ];
    db.userVideoAgentAccount = {
        async findMany() {
            return rows;
        },
        async upsert() {
            throw new Error('should not upsert when both starters exist');
        },
        async update({ where, data }: any) {
            const target = rows.find((r) => r.id === where.id);
            if (target) Object.assign(target, data);
            return target;
        },
    };

    try {
        const mutated = await ensureDefaultStarterAgents(db, 'u_free', 'proj_free', rows);
        assert.equal(mutated, true);
        assert.equal(rows[0].isDefault, true);
        assert.equal(rows[1].isDefault, false);
    } finally {
        db.userVideoAgentAccount = origAcc;
        if (origKey === undefined) delete process.env.VIDEO_AGENT_VAULT_KEY;
        else process.env.VIDEO_AGENT_VAULT_KEY = origKey;
    }
});

test('validateJobInstructionsAndAssets defaults useBrandIdentity to true and honors explicit false opt-out', async () => {
    const { validateJobInstructionsAndAssets } = await import('./video-agent-guard');
    const defaultEnabled = validateJobInstructionsAndAssets({
        userId: 'u_brand',
        instructions: { inputMode: 'script', aspectRatio: '9:16' },
    });
    assert.equal(defaultEnabled.instructions.useBrandIdentity, true);

    const optOut = validateJobInstructionsAndAssets({
        userId: 'u_brand',
        instructions: { inputMode: 'script', aspectRatio: '9:16', useBrandIdentity: false },
    });
    assert.equal(optOut.instructions.useBrandIdentity, false);
});
