#!/usr/bin/env node
/**
 * Live 9-Agent CLI Connection & 10-Second 2D Video E2E Runner
 *
 * Exercises every autonomous CLI provider against the live Trimqa backend + EC2 render-worker:
 *   ANTIGRAVITY, CLAUDE_CODE, DEVIN, CODEX_CLI, KILO_CODE,
 *   GITHUB_COPILOT, GEMINI_CLI, OPENCODE, MISTRAL_VIBE
 *
 * Usage:
 *   # Step 1: Generate live 15-minute login links & device codes (+ auto-connect OpenCode $0 free tier):
 *   TRIMQA_EMAIL="you@example.com" TRIMQA_PASSWORD="***" node scripts/test-live-9cli-models.mjs --links-only
 *
 *   # Step 2 (once connected): Render a 10-second 2D animation video with every connected CLI model:
 *   TRIMQA_EMAIL="you@example.com" TRIMQA_PASSWORD="***" node scripts/test-live-9cli-models.mjs --render
 *
 *   # Or combine interactive link approval + device-code polling + API keys + 10s render in one run:
 *   TRIMQA_EMAIL="you@example.com" TRIMQA_PASSWORD="***" node scripts/test-live-9cli-models.mjs --interactive --render
 */

import readline from 'node:readline/promises';
import { stdin as input, stdout as output } from 'node:process';

const API_BASE = (process.env.TRIMQA_API_URL || 'https://api.180workspace.com').replace(/\/+$/, '');
const ALL_MODELS = [
    'ANTIGRAVITY',
    'CLAUDE_CODE',
    'DEVIN',
    'CODEX_CLI',
    'KILO_CODE',
    'GITHUB_COPILOT',
    'GEMINI_CLI',
    'OPENCODE',
    'MISTRAL_VIBE',
];

const API_KEY_PORTALS = {
    ANTIGRAVITY: 'https://aistudio.google.com/apikey',
    CLAUDE_CODE: 'https://console.anthropic.com/settings/keys',
    DEVIN: 'https://app.devin.ai/settings/api-keys',
    CODEX_CLI: 'https://platform.openai.com/api-keys',
    KILO_CODE: 'https://app.kilo.ai/',
    GITHUB_COPILOT: 'https://github.com/settings/personal-access-tokens/new',
    GEMINI_CLI: 'https://aistudio.google.com/apikey',
    OPENCODE: 'https://opencode.ai/',
    MISTRAL_VIBE: 'https://console.mistral.ai/api-keys',
};

const API_KEY_ENV_MAP = {
    ANTIGRAVITY: process.env.ANTIGRAVITY_API_KEY,
    CLAUDE_CODE: process.env.ANTHROPIC_API_KEY,
    DEVIN: process.env.DEVIN_API_KEY,
    CODEX_CLI: process.env.OPENAI_API_KEY,
    KILO_CODE: process.env.KILOCODE_API_KEY,
    GITHUB_COPILOT: process.env.COPILOT_GITHUB_TOKEN,
    GEMINI_CLI: process.env.GEMINI_API_KEY,
    OPENCODE: process.env.OPENCODE_API_KEY,
    MISTRAL_VIBE: process.env.MISTRAL_API_KEY,
};

const DEFAULT_10S_SCRIPT =
    'Stop guessing your opening hook. The first two seconds decide whether ninety percent of viewers scroll past or watch till the end. Lead with the visual payoff, strip every wasted word, and animate the exact number that proves your point.';

function parseArgs(argv) {
    const opts = {
        linksOnly: argv.includes('--links-only'),
        interactive: argv.includes('--interactive'),
        render: argv.includes('--render'),
        models: [...ALL_MODELS],
        script: DEFAULT_10S_SCRIPT,
    };
    for (const a of argv) {
        if (a.startsWith('--models=')) {
            opts.models = a
                .slice('--models='.length)
                .split(',')
                .map((s) => s.trim().toUpperCase())
                .filter(Boolean);
        } else if (a.startsWith('--script=')) {
            opts.script = a.slice('--script='.length).trim() || DEFAULT_10S_SCRIPT;
        }
    }
    if (!opts.linksOnly && !opts.render) {
        opts.linksOnly = true;
    }
    return opts;
}

async function apiJson(path, { method = 'GET', token, body } = {}) {
    const res = await fetch(`${API_BASE}${path}`, {
        method,
        headers: {
            ...(token ? { Authorization: `Bearer ${token}` } : {}),
            ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}),
        },
        body: body !== undefined ? JSON.stringify(body) : undefined,
    });
    const text = await res.text();
    let json;
    try {
        json = JSON.parse(text);
    } catch {
        json = { raw: text };
    }
    if (!res.ok) {
        const msg = json?.error || json?.message || `HTTP ${res.status}`;
        const err = new Error(`${method} ${path} failed (${res.status}): ${msg}`);
        err.status = res.status;
        err.code = json?.code;
        throw err;
    }
    return json;
}

async function resolveAuthToken() {
    if (process.env.TRIMQA_TOKEN) {
        return process.env.TRIMQA_TOKEN.trim();
    }
    const email = (process.env.TRIMQA_EMAIL || '').trim();
    const password = process.env.TRIMQA_PASSWORD || '';
    if (!email || !password) {
        throw new Error(
            'Missing credentials. Pass TRIMQA_TOKEN or TRIMQA_EMAIL + TRIMQA_PASSWORD environment variables.'
        );
    }
    const login = await apiJson('/api/auth/login', {
        method: 'POST',
        body: { email, password },
    });
    const token = login.accessToken || login.token;
    if (!token) throw new Error('Login did not return accessToken');
    return token;
}

async function resolveProjectId(token) {
    if (process.env.TRIMQA_PROJECT_ID) {
        return process.env.TRIMQA_PROJECT_ID.trim();
    }
    const data = await apiJson('/api/v1/social-media/projects', { token });
    const projects = data.projects || data.items || [];
    if (Array.isArray(projects) && projects.length > 0) {
        return String(projects[0].id);
    }
    const created = await apiJson('/api/v1/social-media/projects', {
        method: 'POST',
        token,
        body: { name: 'Trimqa 9-CLI E2E', description: 'Multi-model 10s render verification project' },
    });
    const proj = created.project || created;
    if (!proj?.id) {
        throw new Error('Could not create verification project on this account.');
    }
    return String(proj.id);
}

async function ensureConnectedAndPrintLinks(token, projectId, opts) {
    const snap = await apiJson(`/api/v1/video-agent/accounts?projectId=${encodeURIComponent(projectId)}`, {
        token,
    });
    const byProvider = new Map((snap.accounts || []).map((a) => [a.provider, a]));
    const pendingDevicePolls = [];
    const pendingOAuthPrompts = [];

    console.log(`\n=== CLI Engine Status for Project ${projectId} ===`);
    for (const provider of opts.models) {
        const acc = byProvider.get(provider);
        if (acc?.connected && !acc.quotaExhausted) {
            console.log(`  [READY] ${provider} (${acc.accountLabel || acc.authMode || 'connected'})`);
            continue;
        }

        const envKey = (API_KEY_ENV_MAP[provider] || '').trim();
        if (envKey) {
            const linked = await apiJson(`/api/v1/video-agent/accounts/${provider}/api-key`, {
                method: 'POST',
                token,
                body: { apiKey: envKey, projectId },
            });
            console.log(`  [LINKED API KEY] ${provider} -> ${linked.account?.accountLabel || 'OK'}`);
            continue;
        }

        if (provider === 'OPENCODE') {
            const linked = await apiJson(`/api/v1/video-agent/accounts/OPENCODE/free-tier`, {
                method: 'POST',
                token,
                body: { projectId },
            });
            console.log(`  [LINKED $0 FREE TIER] OPENCODE -> ${linked.account?.accountLabel || 'OK'}`);
            continue;
        }

        if (provider === 'GEMINI_CLI' || provider === 'MISTRAL_VIBE') {
            console.log(
                `  [API KEY NEEDED] ${provider}: Get your free-tier key at ${API_KEY_PORTALS[provider]} and paste in Trimqa or pass ${provider === 'GEMINI_CLI' ? 'GEMINI_API_KEY' : 'MISTRAL_API_KEY'}.`
            );
            continue;
        }

        try {
            const session = await apiJson(`/api/v1/video-agent/accounts/${provider}/auth/start`, {
                method: 'POST',
                token,
                body: { projectId },
            });
            if (session.authFlowType === 'device_code' || session.deviceCode) {
                console.log(
                    `  [LOGIN DEVICE CODE] ${provider}:\n    URL : ${session.authUrl}\n    CODE: ${session.deviceCode || '(check URL)'}`
                );
                pendingDevicePolls.push({ provider, sessionId: session.sessionId });
            } else {
                console.log(`  [LOGIN OAUTH LINK] ${provider}:\n    URL : ${session.authUrl}`);
                pendingOAuthPrompts.push({ provider, sessionId: session.sessionId });
            }
        } catch (err) {
            console.log(`  [START ERROR] ${provider}: ${err.message} (API portal: ${API_KEY_PORTALS[provider]})`);
        }
    }

    if (opts.interactive && (pendingDevicePolls.length > 0 || pendingOAuthPrompts.length > 0)) {
        const rl = readline.createInterface({ input, output });
        try {
            for (const item of pendingOAuthPrompts) {
                const code = (
                    await rl.question(`\nPaste authorization code/callback for ${item.provider} (or Enter to skip): `)
                ).trim();
                if (!code) continue;
                const res = await apiJson(`/api/v1/video-agent/accounts/${item.provider}/auth/complete`, {
                    method: 'POST',
                    token,
                    body: { sessionId: item.sessionId, authCode: code, projectId },
                });
                console.log(`  [LINKED] ${item.provider} -> ${res.account?.accountLabel || 'OK'}`);
            }

            if (pendingDevicePolls.length > 0) {
                console.log('\nPolling device-code approvals for up to 3 minutes...');
                const deadline = Date.now() + 180_000;
                const remaining = new Set(pendingDevicePolls.map((x) => x.provider));
                while (remaining.size > 0 && Date.now() < deadline) {
                    for (const item of pendingDevicePolls) {
                        if (!remaining.has(item.provider)) continue;
                        const st = await apiJson(
                            `/api/v1/video-agent/accounts/${item.provider}/auth/${item.sessionId}/status?projectId=${encodeURIComponent(projectId)}`,
                            { token }
                        ).catch(() => null);
                        if (st?.completed) {
                            console.log(`  [DEVICE APPROVED] ${item.provider} -> ${st.account?.accountLabel || 'OK'}`);
                            remaining.delete(item.provider);
                        } else if (st?.status === 'failed') {
                            console.log(`  [DEVICE FAILED] ${item.provider}: ${st.error}`);
                            remaining.delete(item.provider);
                        }
                    }
                    if (remaining.size > 0) await new Promise((r) => setTimeout(r, 3000));
                }
            }
        } finally {
            rl.close();
        }
    }
}

async function render10sWithEachConnectedModel(token, projectId, opts) {
    const snap = await apiJson(`/api/v1/video-agent/accounts?projectId=${encodeURIComponent(projectId)}`, {
        token,
    });
    const connected = (snap.accounts || [])
        .filter((a) => opts.models.includes(a.provider) && a.connected && !a.quotaExhausted)
        .map((a) => a.provider);

    if (connected.length === 0) {
        console.log('\nNo connected healthy CLI models found to render. Run with --links-only first.');
        return;
    }

    console.log(`\n=== Rendering 10s Test Video Across ${connected.length} Models ===`);
    console.log(`Script: "${opts.script}"\n`);

    const results = [];
    for (const provider of connected) {
        const startedAt = Date.now();
        console.log(`[${provider}] Submitting 10s render job...`);
        const created = await apiJson('/api/v1/video-agent/jobs', {
            method: 'POST',
            token,
            body: {
                projectId,
                provider,
                prompt: `Create a clean 10-second 9:16 2D motion graphics reel in White & Orange (#FFFFFF / #EA580C) using this exact script:\n\n${opts.script}`,
                instructions: {
                    inputMode: 'script',
                    aspectRatio: '9:16',
                    durationMode: 'flexible',
                    durationSec: 10,
                    style: 'clean_white_orange',
                    voiceMode: 'ai_voice',
                    voiceId: 'ryan',
                    enhanceMedia: true,
                    stabilizeVolume: true,
                    upscaleQuality: 'hd_1080',
                },
            },
        });
        const jobId = created.job?.id;
        if (!jobId) {
            results.push({ provider, status: 'SUBMIT_ERROR', error: JSON.stringify(created) });
            continue;
        }
        console.log(`[${provider}] Queued job ${jobId}. Waiting for completion...`);

        let finalJob = created.job;
        const deadline = Date.now() + 20 * 60_000;
        while (Date.now() < deadline) {
            await new Promise((r) => setTimeout(r, 5000));
            const res = await apiJson(
                `/api/v1/video-agent/jobs/${encodeURIComponent(jobId)}?projectId=${encodeURIComponent(projectId)}`,
                { token }
            );
            finalJob = res.job;
            console.log(
                `  [${provider}] ${finalJob.status} (${finalJob.progressPercent}%) - ${finalJob.progressMessage || ''}`
            );
            if (['COMPLETED', 'FAILED', 'CANCELLED'].includes(finalJob.status)) break;
        }

        const elapsedSec = Math.round((Date.now() - startedAt) / 1000);
        results.push({
            provider,
            jobId,
            status: finalJob.status,
            elapsedSec,
            videoUrl: finalJob.outputVideoUrl || null,
            thumbnailUrl: finalJob.outputThumbnailUrl || null,
            error: finalJob.errorMessage || null,
        });
    }

    console.log('\n=== 10-Second Multi-Model Render Summary ===');
    for (const r of results) {
        if (r.status === 'COMPLETED') {
            console.log(`  PASS ${r.provider} (${r.elapsedSec}s) -> ${r.videoUrl}`);
        } else {
            console.log(`  FAIL ${r.provider} (${r.status}, ${r.elapsedSec}s) -> ${r.error}`);
        }
    }
}

async function main() {
    const opts = parseArgs(process.argv.slice(2));
    const health = await apiJson('/api/v1/video-agent/system-health', { token: process.env.TRIMQA_TOKEN }).catch(
        async () => apiJson('/health')
    );
    console.log('Server health:', JSON.stringify(health));

    const token = await resolveAuthToken();
    const projectId = await resolveProjectId(token);
    await ensureConnectedAndPrintLinks(token, projectId, opts);

    if (opts.render) {
        await render10sWithEachConnectedModel(token, projectId, opts);
    }
}

main().catch((err) => {
    console.error('E2E Runner Error:', err.message);
    process.exit(1);
});
