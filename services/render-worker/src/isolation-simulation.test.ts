import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import {
    encryptCredentialBundle as backendEncrypt,
    decryptCredentialBundle as backendDecrypt,
} from '../../../apps/backend/src/api/v1/video-agent/video-agent-vault';
import {
    decryptCredentialBundle as workerDecrypt,
    encryptCredentialBundle as workerEncrypt,
} from './vault';
import { claudeCodeAdapter } from './adapters/claude-code';
import { antigravityAdapter } from './adapters/antigravity';
import { devinAdapter } from './adapters/devin';
import {
    codexCliAdapter,
    kiroCliAdapter,
    clineCliAdapter,
    gooseCliAdapter,
    kiloCodeAdapter,
    githubCopilotAdapter,
    geminiCliAdapter,
    opencodeAdapter,
    qwenCodeAdapter,
    aiderCliAdapter,
    mistralVibeAdapter,
    rovoDevAdapter,
} from './adapters/extra-cli-adapters';
import { parseWorkerQuotaError } from './quota-parser';
import { detectSavedDeviceCredential } from './auth-sessions';
import { parseStageFromLogs, resolveSandboxResourceProfile, runIsolatedRenderJob, tryReuseCachedPreEnhancedAssets } from './sandbox-runner';
import {
    claimNextEligibleJob,
    recoverOrphanedJobsWithDeps,
    tryFailoverProjectJobOnQuota,
} from './index';

// Runtime-generated ephemeral test key (zero hardcoded secrets)
process.env.VIDEO_AGENT_VAULT_KEY = crypto.randomBytes(32).toString('hex');
process.env.VIDEO_AGENT_VAULT_KEY_ID = 'sim-v1';

test('cross-layer vault interoperability: backend encrypt -> worker decrypt -> worker refresh -> backend decrypt', () => {
    const aad = { userId: 'user_alice', provider: 'ANTIGRAVITY' };
    const initial = { sessionJson: '{"token":"tok_v1"}', linkedAt: '2026-12-25T00:00:00Z' };

    const { encrypted } = backendEncrypt(initial, aad);
    const decryptedByWorker = workerDecrypt(encrypted, aad);
    assert.deepEqual(decryptedByWorker, initial);

    const refreshed = { ...decryptedByWorker, sessionJson: '{"token":"tok_v2"}' };
    const { encrypted: reEncrypted } = workerEncrypt(refreshed, aad);
    const decryptedByBackend = backendDecrypt(reEncrypted, aad);
    assert.deepEqual(decryptedByBackend, refreshed);
});

test('cross-layer isolation: worker refuses ciphertext belonging to another user or provider', () => {
    const aliceAad = { userId: 'user_alice', provider: 'CLAUDE_CODE' };
    const { encrypted } = backendEncrypt({ credentialsJson: '{"secret":"alice"}' }, aliceAad);

    assert.throws(() => workerDecrypt(encrypted, { userId: 'user_bob', provider: 'CLAUDE_CODE' }));
    assert.throws(() => workerDecrypt(encrypted, { userId: 'user_alice', provider: 'ANTIGRAVITY' }));
});

test('adapters isolate credentials strictly inside per-job homeDir and detect refreshes', async () => {
    const tmpA = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'sim-claude-'));
    const tmpB = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'sim-agy-'));
    try {
        // Claude Code adapter (oauth session + setup-token)
        const claudePrev = { credentialsJson: '{"oauth":"old"}' };
        const claudeMat = await claudeCodeAdapter.prepareCredentials(tmpA, claudePrev, 'oauth_session');
        assert.equal(claudeMat.env.AGENT_PROVIDER, 'CLAUDE_CODE');
        const claudeOat = await claudeCodeAdapter.prepareCredentials(tmpA, { oauthToken: 'sk-ant-oat01-test' }, 'oauth_session');
        assert.equal(claudeOat.env.CLAUDE_CODE_OAUTH_TOKEN, 'sk-ant-oat01-test');
        const claudeFile = path.join(tmpA, '.claude', '.credentials.json');
        assert.equal(await fs.promises.readFile(claudeFile, 'utf8'), '{"oauth":"old"}');
        await fs.promises.writeFile(claudeFile, '{"oauth":"refreshed"}');
        const claudeUpdated = await claudeMat.captureUpdatedBundle(tmpA, claudePrev);
        assert.equal(claudeUpdated?.credentialsJson, '{"oauth":"refreshed"}');

        // Antigravity adapter (session + serviceAccountJson)
        const agyPrev = { sessionJson: '{"google":"old"}' };
        const agyMat = await antigravityAdapter.prepareCredentials(tmpB, agyPrev, 'oauth_session');
        assert.equal(agyMat.env.AGENT_PROVIDER, 'ANTIGRAVITY');
        const agySa = await antigravityAdapter.prepareCredentials(tmpB, { serviceAccountJson: '{"type":"service_account"}' }, 'oauth_session');
        assert.equal(agySa.env.GOOGLE_APPLICATION_CREDENTIALS, '/home/renderuser/.gemini/antigravity-cli/sa.json');
        const agyFile = path.join(tmpB, '.gemini', 'antigravity-cli', 'session.json');
        assert.equal(await fs.promises.readFile(agyFile, 'utf8'), '{"google":"old"}');
        await fs.promises.writeFile(agyFile, '{"google":"refreshed"}');
        const agyUpdated = await agyMat.captureUpdatedBundle(tmpB, agyPrev);
        assert.equal(agyUpdated?.sessionJson, '{"google":"refreshed"}');

        // Devin adapter (credentials.toml + API/OAuth token)
        const tmpC = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'sim-devin-'));
        try {
            const devinPrev = { credentialsToml: 'token = "cog_old"\n' };
            const devinMat = await devinAdapter.prepareCredentials(tmpC, devinPrev, 'oauth_session');
            assert.equal(devinMat.env.AGENT_PROVIDER, 'DEVIN');
            const devinApiMat = await devinAdapter.prepareCredentials(tmpC, { apiKey: 'cog_test_key' }, 'api_key');
            assert.equal(devinApiMat.env.DEVIN_API_KEY, 'cog_test_key');
            assert.equal(devinApiMat.env.DEVIN_API_TOKEN, 'cog_test_key');
            const devinFile = path.join(tmpC, '.local', 'share', 'devin', 'credentials.toml');
            assert.equal(await fs.promises.readFile(devinFile, 'utf8'), 'token = "cog_old"\n');
            await fs.promises.writeFile(devinFile, 'token = "cog_new"\n');
            const devinUpdated = await devinMat.captureUpdatedBundle(tmpC, devinPrev);
            assert.equal(devinUpdated?.credentialsToml, 'token = "cog_new"\n');
        } finally {
            await fs.promises.rm(tmpC, { recursive: true, force: true });
        }
    } finally {
        await fs.promises.rm(tmpA, { recursive: true, force: true });
        await fs.promises.rm(tmpB, { recursive: true, force: true });
    }
});

test('runIsolatedRenderJob hard-blocks cross-user and cross-provider account mismatches', async () => {
    const baseJob = {
        id: 'job_1',
        userId: 'user_alice',
        agentAccountId: 'acc_bob',
        provider: 'CLAUDE_CODE' as const,
        parentJobId: null,
        prompt: 'Make a 2D animation',
        instructions: {},
        sourceAssetUrls: [],
    };
    const noop = async () => {};

    await assert.rejects(
        () =>
            runIsolatedRenderJob({
                job: baseJob,
                account: {
                    id: 'acc_bob',
                    userId: 'user_bob',
                    provider: 'CLAUDE_CODE',
                    authMode: 'oauth_session',
                    credentialBundleEnc: 'x:y:z:w',
                },
                onProgress: noop,
                onUpdatedCredentialBundle: noop,
            }),
        /ACCOUNT_OWNERSHIP_MISMATCH/
    );
});

test('parseStageFromLogs streams granular 24->84% stages without locking at 42% or 82%', () => {
    const tts = parseStageFromLogs('Synthesizing via tts-generate', 18);
    assert.equal(tts?.percent, 24);

    const whisper = parseStageFromLogs('Running whisper-transcribe', 24);
    assert.equal(whisper?.percent, 28);

    const bundle = parseStageFromLogs('Bundling 50%', 44);
    assert.equal(bundle?.percent, 45);

    const half = parseStageFromLogs('Rendered 900/1800, time remaining: 40s', 45);
    assert.equal(half?.status, 'RENDERING');
    assert.equal(half?.percent, 66);

    const done = parseStageFromLogs('Rendered 1800/1800', 66);
    assert.equal(done?.percent, 83);

    const faststart = parseStageFromLogs('Finalizing faststart MP4 & thumbnail...', 83);
    assert.equal(faststart?.percent, 84);
});

test('per-project sequential queue runs max 1 active video per project, promotes FIFO, and allows other projects in parallel', async () => {
    const t0 = new Date('2026-12-27T00:00:00.000Z');
    const accounts = [
        { id: 'acc_A', userId: 'u1', projectId: 'proj_A', provider: 'DEVIN', status: 'CONNECTED', quotaExhaustedAt: null, quotaResetAt: null },
        { id: 'acc_B', userId: 'u1', projectId: 'proj_B', provider: 'CLAUDE_CODE', status: 'CONNECTED', quotaExhaustedAt: null, quotaResetAt: null },
    ];
    const jobs = [
        { id: 'job_a1', userId: 'u1', projectId: 'proj_A', agentAccountId: 'acc_A', provider: 'DEVIN', status: 'RENDERING', queuedAt: new Date(t0.getTime()), instructions: {} },
        { id: 'job_a2', userId: 'u1', projectId: 'proj_A', agentAccountId: 'acc_A', provider: 'DEVIN', status: 'QUEUED', queuedAt: new Date(t0.getTime() + 1000), instructions: {} },
        { id: 'job_a3', userId: 'u1', projectId: 'proj_A', agentAccountId: 'acc_A', provider: 'DEVIN', status: 'QUEUED', queuedAt: new Date(t0.getTime() + 2000), instructions: {} },
        { id: 'job_b1', userId: 'u1', projectId: 'proj_B', agentAccountId: 'acc_B', provider: 'CLAUDE_CODE', status: 'QUEUED', queuedAt: new Date(t0.getTime() + 3000), instructions: {} },
    ];

    const match = (r: any, w: any = {}) =>
        Object.entries(w).every(([k, v]: [string, any]) =>
            v && typeof v === 'object' && Array.isArray(v.in) ? v.in.includes(r[k]) : r[k] === v
        );

    const db: any = {
        userVideoAgentAccount: {
            findUnique: async ({ where }: any) => accounts.find((a) => a.id === where.id) || null,
            findMany: async ({ where }: any) => accounts.filter((a) => match(a, where)),
            update: async ({ where, data }: any) => {
                const row = accounts.find((a) => a.id === where.id);
                if (row) Object.assign(row, data);
                return row;
            },
        },
        videoRenderJob: {
            findMany: async ({ where }: any) =>
                jobs
                    .filter((j) => match(j, where))
                    .sort((a, b) => a.queuedAt.getTime() - b.queuedAt.getTime()),
            findUnique: async ({ where }: any) => jobs.find((j) => j.id === where.id) || null,
            updateMany: async ({ where, data }: any) => {
                let count = 0;
                for (const j of jobs) {
                    if (!match(j, where)) continue;
                    Object.assign(j, data);
                    count++;
                }
                return { count };
            },
            update: async ({ where, data }: any) => {
                const row = jobs.find((j) => j.id === where.id);
                if (row) Object.assign(row, data);
                return row;
            },
        },
    };

    // First claim: proj_A already has job_a1 RENDERING -> MUST skip job_a2/job_a3 and claim proj_B's job_b1!
    const claimed1 = await claimNextEligibleJob(db, { maxActivePerUser: 2, now: t0 });
    assert.equal(claimed1?.id, 'job_b1');

    // No free slot in proj_A (1 active) and proj_B already running -> returns null rather than running 2 in proj_A
    const claimedBlocked = await claimNextEligibleJob(db, { maxActivePerUser: 2, now: t0 });
    assert.equal(claimedBlocked, null);

    // Complete job_a1 -> proj_A MUST promote job_a2 first (FIFO order), never job_a3!
    jobs[0].status = 'COMPLETED';
    const claimed2 = await claimNextEligibleJob(db, { maxActivePerUser: 2, now: t0 });
    assert.equal(claimed2?.id, 'job_a2');
});

test('mid-render quota exhaustion auto-switches within SAME project preserving checkpoint & never crosses projects', async () => {
    const now = new Date('2026-12-27T01:00:00.000Z');
    const resetAt = new Date(now.getTime() + 4 * 3600_000);
    const accounts: any[] = [
        { id: 'acc_devin_pA', userId: 'u1', projectId: 'proj_A', provider: 'DEVIN', status: 'CONNECTED', isDefault: true, quotaExhaustedAt: null, quotaResetAt: null },
        { id: 'acc_claude_pA', userId: 'u1', projectId: 'proj_A', provider: 'CLAUDE_CODE', status: 'CONNECTED', isDefault: false, quotaExhaustedAt: null, quotaResetAt: null },
        { id: 'acc_agy_pB', userId: 'u1', projectId: 'proj_B', provider: 'ANTIGRAVITY', status: 'CONNECTED', isDefault: true, quotaExhaustedAt: null, quotaResetAt: null },
    ];
    const jobs: any[] = [
        {
            id: 'job_mid',
            userId: 'u1',
            projectId: 'proj_A',
            agentAccountId: 'acc_devin_pA',
            provider: 'DEVIN',
            status: 'GENERATING_SCENES',
            progressPercent: 48,
            sourceBundleKey: null,
            instructions: { aspectRatio: '9:16' },
            queuedAt: now,
        },
    ];

    const db: any = {
        userVideoAgentAccount: {
            findUnique: async ({ where }: any) => accounts.find((a) => a.id === where.id) || null,
            findMany: async ({ where }: any) =>
                accounts.filter((a) => a.userId === where.userId && a.projectId === where.projectId && a.status === where.status),
            update: async ({ where, data }: any) => {
                const row = accounts.find((a) => a.id === where.id);
                if (row) Object.assign(row, data);
                return row;
            },
        },
        videoRenderJob: {
            findMany: async ({ where }: any) => jobs.filter((j) => (where.status?.in ? where.status.in.includes(j.status) : j.status === where.status)),
            findUnique: async ({ where }: any) => jobs.find((j) => j.id === where.id) || null,
            updateMany: async ({ where, data }: any) => {
                let count = 0;
                for (const j of jobs) {
                    const statusMatch = where.status?.in
                        ? where.status.in.includes(j.status)
                        : j.status === where.status;
                    if (j.id === where.id && statusMatch) {
                        Object.assign(j, data);
                        count++;
                    }
                }
                return { count };
            },
            update: async ({ where, data }: any) => {
                const row = jobs.find((j) => j.id === where.id);
                if (row) Object.assign(row, data);
                return row;
            },
        },
    };

    // Mid-render DEVIN ACU exhaustion -> switches to CLAUDE_CODE in proj_A and preserves checkpoint
    const sw1 = await tryFailoverProjectJobOnQuota(db, jobs[0], {
        resetAt,
        exhaustedMessage: 'Insufficient ACU',
        partialBundleKey: 'video-agent/u1/job_mid/source.tar.gz',
        now,
    });
    assert.equal(sw1.switched, true);
    assert.equal(sw1.nextProvider, 'CLAUDE_CODE');
    assert.equal(jobs[0].status, 'QUEUED');
    assert.equal(jobs[0].provider, 'CLAUDE_CODE');
    assert.equal(jobs[0].sourceBundleKey, 'video-agent/u1/job_mid/source.tar.gz');
    assert.equal(jobs[0].instructions.resumeCheckpoint, true);
    assert.ok(accounts[0].quotaExhaustedAt);

    // Exhaust CLAUDE_CODE too -> MUST NOT cross into proj_B's ANTIGRAVITY!
    const sw2 = await tryFailoverProjectJobOnQuota(db, jobs[0], {
        resetAt,
        exhaustedMessage: 'Usage limit reached',
        now,
    });
    assert.equal(sw2.switched, false);

    // Periodic orphan recovery recovers containerless stuck jobs beyond grace window & wakes queue
    const nowLate = new Date(now.getTime() + 120_000);
    jobs.push({ id: 'job_stuck', status: 'RENDERING', startedAt: now });
    jobs.push({ id: 'job_fresh', status: 'PREPARING_SANDBOX', startedAt: new Date(nowLate.getTime() - 10_000) });
    let woke = false;
    const recovered = await recoverOrphanedJobsWithDeps(
        db,
        async () => new Set<string>(),
        { graceMs: 90_000, now: nowLate, onRecovered: () => { woke = true; } }
    );
    assert.equal(recovered, 1);
    assert.equal(woke, true);
    assert.equal(jobs.find((j) => j.id === 'job_stuck')?.status, 'FAILED');
    assert.equal(jobs.find((j) => j.id === 'job_fresh')?.status, 'PREPARING_SANDBOX');

    // Regression: timestamped container names (trimqa-render-<10chars>-<ts>), Docker label (job:<id>),
    // AND active in-flight IDs must NEVER be falsely marked WORKER_INTERRUPTED.
    jobs.push({ id: '5b939d92-0992-45dd-a22e-347eca44de02', status: 'RENDERING', startedAt: now });
    jobs.push({ id: 'cd250872-336a-443a-8804-65f8b2e60a71', status: 'PLANNING', startedAt: now });
    jobs.push({ id: 'in_flight_only_job_1234', status: 'RENDERING', startedAt: now });
    const activeSet = await recoverOrphanedJobsWithDeps(
        db,
        async () => new Set<string>([
            'trimqa-render-5b939d92-0-my6djzv2',
            'job:cd250872-336a-443a-8804-65f8b2e60a71',
        ]),
        {
            graceMs: 90_000,
            now: nowLate,
            inFlightIds: new Set<string>(['in_flight_only_job_1234']),
        }
    );
    assert.equal(activeSet, 0);
    assert.equal(jobs.find((j) => j.id === '5b939d92-0992-45dd-a22e-347eca44de02')?.status, 'RENDERING');
    assert.equal(jobs.find((j) => j.id === 'cd250872-336a-443a-8804-65f8b2e60a71')?.status, 'PLANNING');
    assert.equal(jobs.find((j) => j.id === 'in_flight_only_job_1234')?.status, 'RENDERING');
});

test('all 6 expanded free-tier CLI adapters isolate credentials and OpenCode $0 free mode needs no API key', async () => {
    const tmpRoot = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'sim-extra-clis-'));
    try {
        const codexMat = await codexCliAdapter.prepareCredentials(
            tmpRoot,
            { apiKey: 'sk-proj-codex-test' },
            'api_key'
        );
        assert.equal(codexMat.env.AGENT_PROVIDER, 'CODEX_CLI');
        assert.equal(codexMat.env.HOME, '/home/renderuser');
        assert.equal(codexMat.env.CODEX_HOME, '/home/renderuser/.codex');
        assert.equal(codexMat.env.OPENAI_API_KEY, 'sk-proj-codex-test');
        assert.equal(codexMat.env.CODEX_API_KEY, 'sk-proj-codex-test');

        const kiloMat = await kiloCodeAdapter.prepareCredentials(tmpRoot, { mode: 'free_tier' }, 'free_tier');
        assert.equal(kiloMat.env.AGENT_PROVIDER, 'KILO_CODE');
        assert.equal(kiloMat.env.HOME, '/home/renderuser');
        assert.equal(typeof kiloMat.captureUpdatedBundle, 'function');

        const copilotMat = await githubCopilotAdapter.prepareCredentials(
            tmpRoot,
            { apiKey: 'gho_copilot_token' },
            'api_key'
        );
        assert.equal(copilotMat.env.AGENT_PROVIDER, 'GITHUB_COPILOT');
        assert.equal(copilotMat.env.HOME, '/home/renderuser');
        assert.equal(copilotMat.env.COPILOT_HOME, '/home/renderuser/.copilot');
        assert.equal(copilotMat.env.COPILOT_GITHUB_TOKEN, 'gho_copilot_token');
        assert.equal(copilotMat.env.GH_TOKEN, 'gho_copilot_token');

        const geminiMat = await geminiCliAdapter.prepareCredentials(
            tmpRoot,
            { apiKey: 'AIzaTestGeminiCliKey' },
            'api_key'
        );
        assert.equal(geminiMat.env.AGENT_PROVIDER, 'GEMINI_CLI');
        assert.equal(geminiMat.env.HOME, '/home/renderuser');
        assert.equal(geminiMat.env.GEMINI_API_KEY, 'AIzaTestGeminiCliKey');
        const geminiTrust = JSON.parse(
            await fs.promises.readFile(path.join(tmpRoot, '.gemini', 'trustedFolders.json'), 'utf8')
        );
        assert.equal(geminiTrust['/workspace/project'], 'TRUST_FOLDER');

        const opencodeFree = await opencodeAdapter.prepareCredentials(tmpRoot, { mode: 'free_tier' }, 'free_tier');
        assert.equal(opencodeFree.env.AGENT_PROVIDER, 'OPENCODE');
        assert.equal(opencodeFree.env.HOME, '/home/renderuser');
        assert.equal(opencodeFree.env.OPENCODE_DISABLE_AUTOUPDATE, '1');

        const opencodeOr = await opencodeAdapter.prepareCredentials(
            tmpRoot,
            { apiKey: 'sk-or-openrouter-test' },
            'api_key'
        );
        assert.equal(opencodeOr.env.OPENROUTER_API_KEY, 'sk-or-openrouter-test');

        const vibeMat = await mistralVibeAdapter.prepareCredentials(
            tmpRoot,
            { apiKey: 'mistral_key_test' },
            'api_key'
        );
        assert.equal(vibeMat.env.AGENT_PROVIDER, 'MISTRAL_VIBE');
        assert.equal(vibeMat.env.HOME, '/home/renderuser');
        assert.equal(vibeMat.env.MISTRAL_API_KEY, 'mistral_key_test');

        // Verify Kilo anonymous free sets kilo/kilo-auto/free default model cleanly
        const kiloFree = await kiloCodeAdapter.prepareCredentials(tmpRoot, { mode: 'free_tier' }, 'free_tier');
        assert.equal(kiloFree.env.TRIMQA_AGENT_MODEL, 'kilo/kilo-auto/free');

        // Verify Kilo BYOK OpenRouter seeds ~/.config/kilo/kilo.json & custom/<model>
        const kiloCustomHome = path.join(tmpRoot, 'kilo_custom_home');
        const kiloCustomOr = await kiloCodeAdapter.prepareCredentials(
            kiloCustomHome,
            {
                apiKey: 'sk-or-v1-test123456',
                gatewayId: 'openrouter_free',
                baseUrl: 'https://openrouter.ai/api/v1',
                model: 'openrouter/free',
            },
            'api_key'
        );
        assert.equal(kiloCustomOr.env.TRIMQA_AGENT_MODEL, 'custom/openrouter/free');
        const kiloCfg = JSON.parse(
            fs.readFileSync(path.join(kiloCustomHome, '.config', 'kilo', 'kilo.json'), 'utf8')
        );
        assert.equal(kiloCfg.provider.custom.options.apiKey, '{env:OPENAI_API_KEY}');

        // Verify new BYOK CLI adapters & gateway presets inject isolated envs + seed configs cleanly
        const clineHome = path.join(tmpRoot, 'cline_home');
        const clineOr = await clineCliAdapter.prepareCredentials(
            clineHome,
            {
                apiKey: 'sk-or-v1-test123456',
                gatewayId: 'openrouter_free',
                baseUrl: 'https://openrouter.ai/api/v1',
                model: 'openrouter/free',
            },
            'api_key'
        );
        assert.equal(clineOr.env.OPENAI_BASE_URL, 'https://openrouter.ai/api/v1');
        assert.equal(clineOr.env.OPENROUTER_API_KEY, 'sk-or-v1-test123456');
        assert.equal(clineOr.env.TRIMQA_AGENT_MODEL, 'openrouter/free');
        assert.equal(clineOr.env.CLINE_DATA_DIR, '/home/renderuser/.cline/data');
        assert.ok(fs.existsSync(path.join(clineHome, '.cline', 'config.json')));
        const clineProvidersPath = path.join(clineHome, '.cline', 'data', 'settings', 'providers.json');
        assert.ok(fs.existsSync(clineProvidersPath));
        const clineProviders = JSON.parse(fs.readFileSync(clineProvidersPath, 'utf8'));
        assert.equal(clineProviders['openai-compatible'].settings.baseUrl, 'https://openrouter.ai/api/v1');
        assert.equal(clineProviders['openai-compatible'].settings.modelId, 'openrouter/free');

        const opencodeCustomHome = path.join(tmpRoot, 'opencode_custom_home');
        const opencodeCustomOr = await opencodeAdapter.prepareCredentials(
            opencodeCustomHome,
            {
                apiKey: 'sk-or-v1-test123456',
                gatewayId: 'openrouter_free',
                baseUrl: 'https://openrouter.ai/api/v1',
                model: 'openrouter/free',
            },
            'api_key'
        );
        assert.equal(opencodeCustomOr.env.TRIMQA_AGENT_MODEL, 'custom/openrouter/free');
        const opencodeCfg = JSON.parse(
            fs.readFileSync(path.join(opencodeCustomHome, '.config', 'opencode', 'opencode.json'), 'utf8')
        );
        assert.equal(opencodeCfg.provider.custom.options.apiKey, '{env:OPENAI_API_KEY}');

        const runAgentCliSrc = fs.readFileSync(
            path.join(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')), '../sandbox/run-agent-cli.sh'),
            'utf8'
        );
        assert.ok(runAgentCliSrc.includes('kiro-cli chat --no-interactive --trust-all-tools'));
        assert.ok(runAgentCliSrc.includes('kilo run --auto'));
        assert.ok(!runAgentCliSrc.includes('kilo run --standalone'));
        assert.ok(runAgentCliSrc.includes('opencode run --auto'));
        assert.ok(!runAgentCliSrc.includes('opencode run --standalone'));
        assert.ok(runAgentCliSrc.includes('vibe --auto-approve --prompt-file'));

        const gooseHome = path.join(tmpRoot, 'goose_home');
        const gooseNim = await gooseCliAdapter.prepareCredentials(
            gooseHome,
            {
                apiKey: 'nvapi-test123456789',
                gatewayId: 'nvidia_nim',
                baseUrl: 'https://integrate.api.nvidia.com/v1',
                model: 'qwen/qwen3-coder-480b-a35b-instruct',
            },
            'api_key'
        );
        assert.equal(gooseNim.env.NVIDIA_API_KEY, 'nvapi-test123456789');
        assert.ok(fs.existsSync(path.join(gooseHome, '.config', 'goose', 'config.yaml')));

        const aiderGroq = await aiderCliAdapter.prepareCredentials(
            tmpRoot,
            {
                apiKey: 'gsk_test123456789',
                gatewayId: 'groq_cloud',
                baseUrl: 'https://api.groq.com/openai/v1',
                model: 'qwen/qwen3-32b',
            },
            'api_key'
        );
        assert.equal(aiderGroq.env.GROQ_API_KEY, 'gsk_test123456789');
        assert.equal(aiderGroq.env.TRIMQA_AGENT_MODEL, 'groq/qwen/qwen3-32b');

        const kiroMat = await kiroCliAdapter.prepareCredentials(tmpRoot, { apiKey: 'ksk_test_12345' }, 'api_key');
        assert.equal(kiroMat.env.KIRO_API_KEY, 'ksk_test_12345');

        const qwenCf = await qwenCodeAdapter.prepareCredentials(
            tmpRoot,
            {
                apiKey: 'cf_token_123456789',
                gatewayId: 'cloudflare_workers_ai',
                baseUrl: 'https://api.cloudflare.com/client/v4/accounts/acct_99/ai/v1',
                accountId: 'acct_99',
                model: '@cf/qwen/qwen2.5-coder-32b-instruct',
            },
            'api_key'
        );
        assert.equal(qwenCf.env.CLOUDFLARE_API_KEY, 'cf_token_123456789');
        assert.equal(qwenCf.env.CLOUDFLARE_ACCOUNT_ID, 'acct_99');

        const rovoMat = await rovoDevAdapter.prepareCredentials(
            tmpRoot,
            { apiKey: 'ATATT3x_token_12345', email: 'dev@company.com' },
            'api_key'
        );
        assert.equal(rovoMat.env.ATLASSIAN_API_TOKEN, 'ATATT3x_token_12345');
        assert.equal(rovoMat.env.TRIMQA_ROVO_EMAIL, 'dev@company.com');
    } finally {
        await fs.promises.rm(tmpRoot, { recursive: true, force: true });
    }
});

test('worker cascades priority failover across expanded CLI engines on quota exhaustion inside same project', async () => {
    const now = new Date('2026-12-27T02:00:00.000Z');
    const resetAt = new Date(now.getTime() + 3600_000);
    const accounts: any[] = [
        { id: 'acc_agy', userId: 'u_9', projectId: 'proj_9', provider: 'ANTIGRAVITY', status: 'CONNECTED', isDefault: true, quotaExhaustedAt: null, quotaResetAt: null },
        { id: 'acc_codex', userId: 'u_9', projectId: 'proj_9', provider: 'CODEX_CLI', status: 'CONNECTED', isDefault: false, quotaExhaustedAt: null, quotaResetAt: null },
        { id: 'acc_opencode', userId: 'u_9', projectId: 'proj_9', provider: 'OPENCODE', status: 'CONNECTED', isDefault: false, quotaExhaustedAt: null, quotaResetAt: null },
    ];
    const jobs: any[] = [
        {
            id: 'job_cascade',
            userId: 'u_9',
            projectId: 'proj_9',
            agentAccountId: 'acc_agy',
            provider: 'ANTIGRAVITY',
            status: 'RENDERING',
            progressPercent: 70,
            sourceBundleKey: 'video-agent/u_9/job_cascade/source.tar.gz',
            instructions: {},
            queuedAt: now,
        },
    ];
    const db: any = {
        userVideoAgentAccount: {
            findUnique: async ({ where }: any) => accounts.find((a) => a.id === where.id) || null,
            findMany: async ({ where }: any) =>
                accounts.filter((a) => a.userId === where.userId && a.projectId === where.projectId && a.status === where.status),
            update: async ({ where, data }: any) => {
                const r = accounts.find((a) => a.id === where.id);
                if (r) Object.assign(r, data);
                return r;
            },
        },
        videoRenderJob: {
            findUnique: async ({ where }: any) => jobs.find((j) => j.id === where.id) || null,
            updateMany: async ({ where, data }: any) => {
                const j = jobs.find((x) => x.id === where.id && where.status.in.includes(x.status));
                if (!j) return { count: 0 };
                Object.assign(j, data);
                return { count: 1 };
            },
            update: async ({ where, data }: any) => {
                const j = jobs.find((x) => x.id === where.id);
                if (j) Object.assign(j, data);
                return j;
            },
        },
    };

    const qParsed = parseWorkerQuotaError('usage_limit_reached: free limit reached, resets in 2h 15m', now);
    assert.equal(qParsed.isQuotaError, true);
    assert.equal(qParsed.humanWaitLabel, '2h 15m');

    // Step 1: ANTIGRAVITY -> CODEX_CLI (higher priority than OPENCODE)
    const f1 = await tryFailoverProjectJobOnQuota(db, jobs[0], {
        resetAt,
        exhaustedMessage: 'Quota exceeded',
        partialBundleKey: 'video-agent/u_9/job_cascade/source.tar.gz',
        now,
    });
    assert.equal(f1.switched, true);
    assert.equal(f1.nextProvider, 'CODEX_CLI');
    assert.equal(jobs[0].sourceBundleKey, 'video-agent/u_9/job_cascade/source.tar.gz');

    // Simulate worker re-claiming job under CODEX_CLI then exhausting CODEX_CLI -> OPENCODE
    jobs[0].status = 'RENDERING';
    const f2 = await tryFailoverProjectJobOnQuota(db, jobs[0], {
        resetAt,
        exhaustedMessage: 'usage_limit_reached',
        now,
    });
    assert.equal(f2.switched, true);
    assert.equal(f2.nextProvider, 'OPENCODE');
});

test('detectSavedDeviceCredential immediately finalizes GitHub Copilot & Codex headless device flows', async () => {
    const tmp = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'sim-device-cred-'));
    try {
        assert.equal(await detectSavedDeviceCredential('GITHUB_COPILOT', tmp, 'waiting...'), false);
        await fs.promises.mkdir(path.join(tmp, '.copilot'), { recursive: true });
        await fs.promises.writeFile(
            path.join(tmp, '.copilot', 'config.json'),
            JSON.stringify({ logged_in_users: [{ login: 'octocat', oauth_token: 'gho_test123' }] })
        );
        assert.equal(await detectSavedDeviceCredential('GITHUB_COPILOT', tmp, ''), true);
        assert.equal(
            await detectSavedDeviceCredential('GITHUB_COPILOT', tmp + '_empty', "Congratulations, you're all set!"),
            true
        );
    } finally {
        await fs.promises.rm(tmp, { recursive: true, force: true });
    }
});

test('pickCharacterFallbackAccount skips exhausted accounts and honors provider priority', async () => {
    const { pickCharacterFallbackAccount } = await import('./character-generator');
    const now = new Date('2026-12-28T00:00:00.000Z');
    const futureReset = new Date(now.getTime() + 60 * 60 * 1000);
    const accounts = [
        { id: 'acc_devin', provider: 'DEVIN', status: 'CONNECTED', isDefault: false, quotaExhaustedAt: null },
        { id: 'acc_agy', provider: 'ANTIGRAVITY', status: 'CONNECTED', isDefault: true, quotaExhaustedAt: now, quotaResetAt: futureReset },
        { id: 'acc_claude', provider: 'CLAUDE_CODE', status: 'CONNECTED', isDefault: false, quotaExhaustedAt: null },
        { id: 'acc_dis', provider: 'CODEX_CLI', status: 'DISCONNECTED', isDefault: false, quotaExhaustedAt: null },
    ];
    // Antigravity is actively exhausted, Codex is disconnected -> picks Claude Code (priority #2 ahead of Devin #3)
    const first = pickCharacterFallbackAccount(accounts, new Set(), now);
    assert.equal(first?.id, 'acc_claude');

    // Excluding Claude -> falls back to Devin
    const second = pickCharacterFallbackAccount(accounts, new Set(['acc_claude']), now);
    assert.equal(second?.id, 'acc_devin');
});

test('tryReuseCachedPreEnhancedAssets reuses restored checkpoint cache and invalidates on missing/mismatched files', async () => {
    const tmp = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'sim-rev-cache-'));
    try {
        const assetsDir = path.join(tmp, 'assets');
        const projectDir = path.join(tmp, 'project');
        const cacheDir = path.join(projectDir, '.trimqa_cache');
        const pubDir = path.join(projectDir, 'public');
        await fs.promises.mkdir(assetsDir, { recursive: true });
        await fs.promises.mkdir(cacheDir, { recursive: true });
        await fs.promises.mkdir(pubDir, { recursive: true });

        await fs.promises.writeFile(path.join(pubDir, 'enhanced_01_intro.mp4'), Buffer.alloc(4096, 1));
        await fs.promises.writeFile(
            path.join(cacheDir, 'MANIFEST.json'),
            JSON.stringify([
                {
                    path: '/workspace/assets/01_intro.mp4',
                    category: 'video',
                    filename: 'intro.mp4',
                    mimeType: 'video/mp4',
                    sizeBytes: 2048,
                    publicFile: 'enhanced_01_intro.mp4',
                },
            ])
        );
        await fs.promises.writeFile(path.join(cacheDir, 'ENHANCEMENT_REPORT.json'), JSON.stringify({ enabled: true }));
        await fs.promises.writeFile(path.join(cacheDir, 'CLIPS_ANALYSIS.json'), JSON.stringify({ clipCount: 1 }));

        const ok = await tryReuseCachedPreEnhancedAssets({
            assetsDir,
            projectDir,
            rawSourceAssets: [{ filename: 'intro.mp4', category: 'video', sizeBytes: 2048 }],
        });
        assert.equal(ok?.reused, true);
        assert.equal(ok?.entries.length, 1);
        assert.equal(fs.existsSync(path.join(assetsDir, 'ENHANCEMENT_REPORT.json')), true);
        assert.equal(fs.existsSync(path.join(assetsDir, 'CLIPS_ANALYSIS.json')), true);

        // Size mismatch invalidates cache cleanly
        const sizeMiss = await tryReuseCachedPreEnhancedAssets({
            assetsDir,
            projectDir,
            rawSourceAssets: [{ filename: 'intro.mp4', category: 'video', sizeBytes: 9999 }],
        });
        assert.equal(sizeMiss, null);

        // Missing enhanced file invalidates cache cleanly
        await fs.promises.rm(path.join(pubDir, 'enhanced_01_intro.mp4'));
        const fileMiss = await tryReuseCachedPreEnhancedAssets({
            assetsDir,
            projectDir,
            rawSourceAssets: [{ filename: 'intro.mp4', category: 'video', sizeBytes: 2048 }],
        });
        assert.equal(fileMiss, null);
    } finally {
        await fs.promises.rm(tmp, { recursive: true, force: true });
    }
});

test('parseWorkerQuotaError catches OpenCode/Kilo/BYOK 429 & Free usage limit errors and ISO reset timestamps', () => {
    const q429 = parseWorkerQuotaError('OpenRouter Error: HTTP 429 Too Many Requests');
    assert.equal(q429.isQuotaError, true);

    const qZen = parseWorkerQuotaError('OpenCode Zen: Free usage limit reached (per-IP rate limit)');
    assert.equal(qZen.isQuotaError, true);

    const now = new Date('2026-12-28T10:00:00.000Z');
    const qIso = parseWorkerQuotaError('QUOTA_EXHAUSTED resets at 2026-12-28T12:30:00.000Z', now);
    assert.equal(qIso.isQuotaError, true);
    assert.equal(qIso.humanWaitLabel, '2h 30m');

    const qOpenRouter = parseWorkerQuotaError(
        'Error: Unprocessable Entity: Provider message: Key limit exceeded (daily limit). resets 2026-12-28T14:00:00.000Z. Limit: Per-API key limit.',
        now
    );
    assert.equal(qOpenRouter.isQuotaError, true);
    assert.equal(qOpenRouter.humanWaitLabel, '4h');

    const qCredits = parseWorkerQuotaError('Error: Add credits to continue, or switch to a free model');
    assert.equal(qCredits.isQuotaError, true);

    const runJobSrc = fs.readFileSync(
        path.join(
            path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')),
            '..',
            'sandbox',
            'run-job.sh'
        ),
        'utf8'
    );
    assert.ok(runJobSrc.includes('export XDG_CACHE_HOME="/workspace/.cache"'));
    assert.equal(runJobSrc.includes('export XDG_CACHE_HOME="/tmp/.cache"'), false);
});

test('formatAuthStartFailureMessage masks raw docker pull/login errors cleanly', async () => {
    const { formatAuthStartFailureMessage } = await import('./auth-sessions');
    const msg = formatAuthStartFailureMessage(
        'Google Antigravity',
        "Unable to find image 'trimqa/render-sandbox:latest' locally\ndocker: pull access denied, may require 'docker login'"
    );
    assert.equal(msg.toLowerCase().includes('docker login'), false);
    assert.ok(msg.toLowerCase().includes('updating') || msg.toLowerCase().includes('try again'));

    const authSrc = fs.readFileSync(
        path.join(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')), 'auth-sessions.ts'),
        'utf8'
    );
    assert.ok(authSrc.includes("'kilo', 'account', 'login', '--device'"));
    assert.ok(authSrc.includes("'.codex'"));
    assert.ok(authSrc.includes('kiloapps\\.io'));
});

test('deterministic caption_editor jobs bypass CLI quota/connection checks and use 2500m sandbox profile', async () => {
    const profile = resolveSandboxResourceProfile({
        prompt: 'Shorts Caption Editor',
        instructions: { jobType: 'caption_editor', stylePreset: '3d_studio' },
        cpuCount: 4,
        totalMemBytes: 8 * 1024 * 1024 * 1024,
        env: {},
    });
    assert.equal(profile.workloadClass, '2d');
    assert.equal(profile.memory, '2500m');

    const now = new Date('2026-12-31T00:00:00.000Z');
    const accounts: any[] = [
        {
            id: 'acc_dis',
            userId: 'u_cap',
            projectId: 'proj_cap',
            provider: 'KILO_CODE',
            status: 'DISCONNECTED',
            quotaExhaustedAt: now,
            quotaResetAt: new Date(now.getTime() + 3600_000),
        },
    ];
    const jobs: any[] = [
        {
            id: 'job_cap_1',
            userId: 'u_cap',
            projectId: 'proj_cap',
            agentAccountId: 'acc_dis',
            provider: 'KILO_CODE',
            status: 'QUEUED',
            queuedAt: now,
            instructions: { jobType: 'caption_editor', captionTemplateId: 'FOUNDER_PUNCH' },
        },
    ];

    const match = (r: any, w: any = {}) =>
        Object.entries(w).every(([k, v]: [string, any]) =>
            v && typeof v === 'object' && Array.isArray(v.in) ? v.in.includes(r[k]) : r[k] === v
        );

    const db: any = {
        userVideoAgentAccount: {
            findUnique: async ({ where }: any) => accounts.find((a) => a.id === where.id) || null,
            findMany: async ({ where }: any) => accounts.filter((a) => match(a, where)),
        },
        videoRenderJob: {
            findMany: async ({ where }: any) => jobs.filter((j) => match(j, where)),
            findUnique: async ({ where }: any) => jobs.find((j) => j.id === where.id) || null,
            updateMany: async ({ where, data }: any) => {
                let count = 0;
                for (const j of jobs) {
                    if (!match(j, where)) continue;
                    Object.assign(j, data);
                    count++;
                }
                return { count };
            },
        },
    };

    const claimed = await claimNextEligibleJob(db, { maxActivePerUser: 2, now });
    assert.equal(claimed?.id, 'job_cap_1');
    assert.equal(claimed?.status, 'PREPARING_SANDBOX');
    assert.ok(String(claimed?.progressMessage || '').includes('Shorts Caption'));
});

test('claimNextEligibleJob keeps heavy 3D job cleanly in QUEUED when host RAM budget cannot fit another 3800MB container', async () => {
    const now = new Date();
    const accounts = [{ id: 'acc_ok', userId: 'u_1', projectId: 'p_1', provider: 'OPENCODE', status: 'CONNECTED' }];
    const jobs = [
        {
            id: 'job_3d_overflow',
            userId: 'u_1',
            projectId: 'p_1',
            agentAccountId: 'acc_ok',
            provider: 'OPENCODE',
            status: 'QUEUED',
            queuedAt: new Date(now.getTime() - 10_000),
            prompt: 'Render a complex 3D Blender turbine cutaway animation',
            instructions: { stylePreset: '3d_studio' },
        },
        {
            id: 'job_fast_fit',
            userId: 'u_2',
            projectId: 'p_2',
            agentAccountId: 'acc_ok',
            provider: 'OPENCODE',
            status: 'QUEUED',
            queuedAt: now,
            prompt: 'Short captions',
            instructions: { jobType: 'caption_editor', durationSec: 45 },
        },
    ];
    const match = (r: any, w: any = {}) =>
        Object.entries(w).every(([k, v]: [string, any]) =>
            v && typeof v === 'object' && Array.isArray(v.in) ? v.in.includes(r[k]) : r[k] === v
        );
    const db: any = {
        userVideoAgentAccount: {
            findUnique: async ({ where }: any) => accounts.find((a) => a.id === where.id) || null,
        },
        videoRenderJob: {
            findMany: async ({ where }: any) => jobs.filter((j) => match(j, where)),
            findUnique: async ({ where }: any) => jobs.find((j) => j.id === where.id) || null,
            updateMany: async ({ where, data }: any) => {
                let count = 0;
                for (const j of jobs) {
                    if (!match(j, where)) continue;
                    Object.assign(j, data);
                    count++;
                }
                return { count };
            },
        },
    };

    // Simulate 8GB host currently running one 3800MB 3D job (remaining safe headroom = 2741MB):
    // 3800MB 3D job stays safely in QUEUED; 2500MB fast job fits!
    const claimed = await claimNextEligibleJob(db, {
        now,
        hasSlotForJob: (_lane, memoryMb) => memoryMb <= 2741,
    });
    assert.equal(jobs[0].status, 'QUEUED');
    assert.equal(claimed?.id, 'job_fast_fit');
    assert.equal(claimed?.status, 'PREPARING_SANDBOX');
});
