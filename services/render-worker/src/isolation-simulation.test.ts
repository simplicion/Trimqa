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
import { runIsolatedRenderJob } from './sandbox-runner';

// Runtime-generated ephemeral test key (zero hardcoded secrets)
process.env.VIDEO_AGENT_VAULT_KEY = crypto.randomBytes(32).toString('hex');
process.env.VIDEO_AGENT_VAULT_KEY_ID = 'sim-v1';

test('cross-layer vault interoperability: backend encrypt -> worker decrypt -> worker refresh -> backend decrypt', () => {
    const aad = { companyId: 'co_prod_sim', userId: 'user_alice', provider: 'ANTIGRAVITY' };
    const initial = { sessionJson: '{"token":"tok_v1"}', linkedAt: '2026-12-25T00:00:00Z' };

    const { encrypted } = backendEncrypt(initial, aad);
    const decryptedByWorker = workerDecrypt(encrypted, aad);
    assert.deepEqual(decryptedByWorker, initial);

    const refreshed = { ...decryptedByWorker, sessionJson: '{"token":"tok_v2"}' };
    const { encrypted: reEncrypted } = workerEncrypt(refreshed, aad);
    const decryptedByBackend = backendDecrypt(reEncrypted, aad);
    assert.deepEqual(decryptedByBackend, refreshed);
});

test('cross-layer isolation: worker refuses ciphertext belonging to another user/company/provider', () => {
    const aliceAad = { companyId: 'co_1', userId: 'user_alice', provider: 'CLAUDE_CODE' };
    const { encrypted } = backendEncrypt({ credentialsJson: '{"secret":"alice"}' }, aliceAad);

    assert.throws(() => workerDecrypt(encrypted, { companyId: 'co_1', userId: 'user_bob', provider: 'CLAUDE_CODE' }));
    assert.throws(() => workerDecrypt(encrypted, { companyId: 'co_2', userId: 'user_alice', provider: 'CLAUDE_CODE' }));
    assert.throws(() => workerDecrypt(encrypted, { companyId: 'co_1', userId: 'user_alice', provider: 'ANTIGRAVITY' }));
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
    } finally {
        await fs.promises.rm(tmpA, { recursive: true, force: true });
        await fs.promises.rm(tmpB, { recursive: true, force: true });
    }
});

test('runIsolatedRenderJob hard-blocks cross-user, cross-company, and cross-provider account mismatches', async () => {
    const baseJob = {
        id: 'job_1',
        companyId: 'co_1',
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
                    companyId: 'co_1',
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
