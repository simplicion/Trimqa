import crypto from 'crypto';
import { bumpNamespaceVersion, getNamespaceVersion, getOrSetCacheJson, prisma, withAtomicUserTransaction } from '@workspace/db';
import { Queue } from 'bullmq';
import { deleteObjectFromR2, getR2ObjectStream, isR2Configured } from '../../../services/storage/r2-storage';
import { NotificationService } from '../../../services/notifications/notification.service';
import { WorkerAutoscalerService } from '../../../services/infra/worker-autoscaler.service';
import { computeLiveQueueEtasForDb, type LiveQueueEtaEntry } from './video-agent-queue-eta';
import { redis } from '../../../config/redis';
import {
    encryptCredentialBundle,
    decryptCredentialBundle,
    isVaultConfigured,
} from './video-agent-vault';
import {
    extractAccountIdentityFromBundle,
    isGenericOrMaskedAccountLabel,
    sanitizeAccountLabel,
} from './video-agent-identity';
import { applyRecreateReferenceIntent, assertVideoOnlyPrompt, validateJobInstructionsAndAssets } from './video-agent-guard';
import { formatDurationWait, getAccountQuotaStatus } from './video-agent-quota';
import { StudioLibraryService, assertProjectActiveForBilling, getCachedProjectEntitlements, resolveProjectEntitlements } from '@workspace/social-media';
import { assertSafePublicUrl } from '@workspace/video-engine-runtime';
import { decideToolsForVideoJob } from './video-agent-tool-decider';
import { resolveSkillsForJob } from './video-agent-skills.service';
import {
    loadProjectVideoContextAndMemory,
    recordVideoPreferenceSignal,
} from './video-agent-learning.service';
import { FREE_BYOK_GATEWAY_PRESETS, resolveGatewayConfig } from './video-agent-gateways';

export type VideoAgentProvider =
    | 'ANTIGRAVITY'
    | 'CLAUDE_CODE'
    | 'DEVIN'
    | 'CODEX_CLI'
    | 'KIRO_CLI'
    | 'CLINE_CLI'
    | 'GOOSE_CLI'
    | 'KILO_CODE'
    | 'GITHUB_COPILOT'
    | 'GEMINI_CLI'
    | 'OPENCODE'
    | 'QWEN_CODE'
    | 'AIDER_CLI'
    | 'MISTRAL_VIBE'
    | 'ROVO_DEV';

export const PROVIDER_PRIORITY_ORDER: VideoAgentProvider[] = [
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
];

export const SUPPORTED_PROVIDERS: VideoAgentProvider[] = [...PROVIDER_PRIORITY_ORDER];

const LIVE_INTERACTIVE_PROVIDERS = new Set<VideoAgentProvider>([
    'ANTIGRAVITY',
    'CLAUDE_CODE',
    'DEVIN',
    'CODEX_CLI',
    'KILO_CODE',
    'GITHUB_COPILOT',
]);

const DEVICE_CODE_PROVIDERS = new Set<VideoAgentProvider>([
    'CODEX_CLI',
    'KILO_CODE',
    'GITHUB_COPILOT',
]);

const FREE_TIER_INSTANT_PROVIDERS = new Set<VideoAgentProvider>([
    'OPENCODE',
    'KILO_CODE',
]);

export function providerPriorityRank(provider: string): number {
    const idx = PROVIDER_PRIORITY_ORDER.indexOf(String(provider || '').toUpperCase() as VideoAgentProvider);
    return idx === -1 ? 999 : idx;
}
export const RENDER_QUEUE_KEY = 'trimqa:video_agent:render_queue';
export const RENDER_BULLMQ_NAME = 'trimqa-video-agent-render';
const AUTH_SESSION_TTL_MS = 15 * 60 * 1000; // 15 minutes
const MAX_CONCURRENT_ACTIVE_JOBS_PER_USER = 2;
const MAX_PENDING_QUEUE_PER_USER = Math.max(1, Number(process.env.MAX_PENDING_QUEUE_PER_USER || 30));
const MAX_GLOBAL_QUEUED_RENDERS = Math.max(100, Number(process.env.MAX_GLOBAL_QUEUED_RENDERS || 2500));

let renderBullQueue: Queue | null = null;
function getRenderBullQueue(): Queue | null {
    if (renderBullQueue) return renderBullQueue;
    if (!redis || redis.status !== 'ready') return null;
    try {
        renderBullQueue = new Queue(RENDER_BULLMQ_NAME, {
            connection: redis.duplicate({ maxRetriesPerRequest: null, enableReadyCheck: false }),
            defaultJobOptions: {
                attempts: 3,
                backoff: { type: 'exponential', delay: 5000 },
                removeOnComplete: { age: 3600, count: 1000 },
                removeOnFail: { age: 24 * 3600, count: 1000 },
            },
        });
        renderBullQueue.on('error', () => {});
        return renderBullQueue;
    } catch {
        return null;
    }
}
const attemptedLabelBackfills = new Set<string>();
const MAX_INLINE_BUNDLE_INSPECT_BYTES = 2 * 1024 * 1024;
const PUBLIC_ACCOUNT_SELECT = {
    id: true,
    userId: true,
    projectId: true,
    provider: true,
    status: true,
    authMode: true,
    accountLabel: true,
    isDefault: true,
    tokenExpiresAt: true,
    lastUsedAt: true,
    lastError: true,
    quotaExhaustedAt: true,
    quotaResetAt: true,
    lastQuotaMessage: true,
    updatedAt: true,
} as const;

const PROVIDER_DISPLAY_NAMES: Record<VideoAgentProvider, string> = {
    ANTIGRAVITY: 'Google Antigravity',
    CLAUDE_CODE: 'Claude Code',
    DEVIN: 'Devin',
    CODEX_CLI: 'OpenAI Codex CLI',
    KIRO_CLI: 'AWS Kiro CLI',
    CLINE_CLI: 'Cline CLI',
    GOOSE_CLI: 'Goose CLI (Block)',
    KILO_CODE: 'Kilo Code',
    GITHUB_COPILOT: 'GitHub Copilot CLI',
    GEMINI_CLI: 'Gemini CLI',
    OPENCODE: 'OpenCode',
    QWEN_CODE: 'Qwen Code (BYOK)',
    AIDER_CLI: 'Aider CLI',
    MISTRAL_VIBE: 'Mistral Vibe',
    ROVO_DEV: 'Atlassian Rovo Dev',
};

const PROVIDER_ALIASES: Record<string, VideoAgentProvider> = {
    ANTIGRAVITY: 'ANTIGRAVITY',
    AGY: 'ANTIGRAVITY',
    GOOGLE_ANTIGRAVITY: 'ANTIGRAVITY',
    CLAUDE_CODE: 'CLAUDE_CODE',
    CLAUDE: 'CLAUDE_CODE',
    DEVIN: 'DEVIN',
    COGNITION: 'DEVIN',
    DEVIN_CLI: 'DEVIN',
    CODEX_CLI: 'CODEX_CLI',
    CODEX: 'CODEX_CLI',
    OPENAI_CODEX: 'CODEX_CLI',
    KIRO_CLI: 'KIRO_CLI',
    KIRO: 'KIRO_CLI',
    AWS_KIRO: 'KIRO_CLI',
    CLINE_CLI: 'CLINE_CLI',
    CLINE: 'CLINE_CLI',
    GOOSE_CLI: 'GOOSE_CLI',
    GOOSE: 'GOOSE_CLI',
    BLOCK_GOOSE: 'GOOSE_CLI',
    KILO_CODE: 'KILO_CODE',
    KILO: 'KILO_CODE',
    KILOCODE: 'KILO_CODE',
    GITHUB_COPILOT: 'GITHUB_COPILOT',
    COPILOT: 'GITHUB_COPILOT',
    GH_COPILOT: 'GITHUB_COPILOT',
    GEMINI_CLI: 'GEMINI_CLI',
    GEMINI: 'GEMINI_CLI',
    OPENCODE: 'OPENCODE',
    OPEN_CODE: 'OPENCODE',
    QWEN_CODE: 'QWEN_CODE',
    QWEN: 'QWEN_CODE',
    AIDER_CLI: 'AIDER_CLI',
    AIDER: 'AIDER_CLI',
    MISTRAL_VIBE: 'MISTRAL_VIBE',
    VIBE: 'MISTRAL_VIBE',
    MISTRAL: 'MISTRAL_VIBE',
    ROVO_DEV: 'ROVO_DEV',
    ROVODEV: 'ROVO_DEV',
    ACLI_ROVODEV: 'ROVO_DEV',
    ATLASSIAN_ROVO: 'ROVO_DEV',
};

export function getProviderDisplayName(provider: VideoAgentProvider): string {
    return PROVIDER_DISPLAY_NAMES[provider] || provider;
}

export class VideoAgentError extends Error {
    statusCode: number;
    code: string;
    details?: Record<string, unknown>;
    constructor(statusCode: number, code: string, message: string, details?: Record<string, unknown>) {
        super(message);
        this.name = 'VideoAgentError';
        this.statusCode = statusCode;
        this.code = code;
        if (details) this.details = details;
    }
}

export function computeRenderRequestFingerprint(params: {
    userId: string;
    projectId?: string | null;
    prompt: string;
    sourceAssetUrls?: string[];
    inputMode?: string;
    aspectRatio?: string;
}): string {
    const normalizedPrompt = String(params.prompt || '').trim().toLowerCase().replace(/\s+/g, ' ');
    const normalizedAssets = Array.isArray(params.sourceAssetUrls)
        ? params.sourceAssetUrls.map((u) => String(u || '').trim()).filter(Boolean).sort()
        : [];
    const payload = JSON.stringify({
        userId: String(params.userId || '').trim(),
        projectId: String(params.projectId || '').trim(),
        prompt: normalizedPrompt,
        sourceAssetUrls: normalizedAssets,
        inputMode: String(params.inputMode || '').toLowerCase().trim(),
        aspectRatio: String(params.aspectRatio || '').trim(),
    });
    return crypto.createHash('sha256').update(payload).digest('hex');
}

export function normalizeProjectId(projectId?: string | null): string {
    return String(projectId || '').trim();
}

export function normalizeProvider(input: string): VideoAgentProvider {
    const upper = String(input || '').trim().toUpperCase().replace(/-/g, '_');
    const resolved = PROVIDER_ALIASES[upper];
    if (resolved) return resolved;
    throw new VideoAgentError(
        400,
        'INVALID_PROVIDER',
        `Unsupported provider "${input}". Supported engines: ${SUPPORTED_PROVIDERS.join(', ')}.`
    );
}

export interface AccountUsageStats {
    jobsTotal: number;
    jobsCompleted: number;
    jobsFailed: number;
    jobsQuotaPaused: number;
    renderDurationSec: number;
    computeDurationSec: number;
}

export interface PublicAgentAccount {
    provider: VideoAgentProvider;
    connected: boolean;
    status: string;
    authMode: string | null;
    accountLabel: string | null;
    isDefault: boolean;
    tokenExpiresAt: string | null;
    lastUsedAt: string | null;
    lastError: string | null;
    quotaExhausted: boolean;
    quotaResetAt: string | null;
    quotaRemainingSeconds: number | null;
    lastQuotaMessage: string | null;
    usage: AccountUsageStats;
}

const EMPTY_USAGE: AccountUsageStats = {
    jobsTotal: 0,
    jobsCompleted: 0,
    jobsFailed: 0,
    jobsQuotaPaused: 0,
    renderDurationSec: 0,
    computeDurationSec: 0,
};

export function toPublicAccount(
    provider: VideoAgentProvider,
    row?: any,
    usage: AccountUsageStats = EMPTY_USAGE
): PublicAgentAccount {
    if (!row) {
        return {
            provider,
            connected: false,
            status: 'DISCONNECTED',
            authMode: null,
            accountLabel: null,
            isDefault: false,
            tokenExpiresAt: null,
            lastUsedAt: null,
            lastError: null,
            quotaExhausted: false,
            quotaResetAt: null,
            quotaRemainingSeconds: null,
            lastQuotaMessage: null,
            usage,
        };
    }
    const quota = getAccountQuotaStatus(row);
    return {
        provider,
        connected: row.status === 'CONNECTED',
        status: String(row.status),
        authMode: row.authMode || null,
        accountLabel: row.accountLabel || null,
        isDefault: Boolean(row.isDefault),
        tokenExpiresAt: row.tokenExpiresAt ? new Date(row.tokenExpiresAt).toISOString() : null,
        lastUsedAt: row.lastUsedAt ? new Date(row.lastUsedAt).toISOString() : null,
        lastError: row.lastError || null,
        quotaExhausted: quota.quotaExhausted,
        quotaResetAt: quota.quotaResetAt,
        quotaRemainingSeconds: quota.quotaRemainingSeconds,
        lastQuotaMessage: quota.lastQuotaMessage,
        usage,
    };
}

/**
 * Auto-provisions $0 built-in starter CLI engines (`KILO_CODE` Primary + `OPENCODE` Backup)
 * per project so users can build 2D videos immediately with zero API key or OAuth setup.
 * Respects existing `DISCONNECTED` rows (never re-enables an engine a user intentionally disconnected)
 * and never overrides an existing user-selected `isDefault: true` engine.
 */
export async function ensureDefaultStarterAgents(
    db: any,
    userId: string,
    scopedProjectId: string,
    preloadedRows?: any[],
): Promise<boolean> {
    if (
        !isVaultConfigured() ||
        !userId ||
        typeof db?.userVideoAgentAccount?.findMany !== 'function' ||
        typeof db?.userVideoAgentAccount?.upsert !== 'function'
    ) {
        return false;
    }

    const existingRows: any[] = Array.isArray(preloadedRows)
        ? preloadedRows
        : (await db.userVideoAgentAccount
              .findMany({
                  where: { userId, projectId: scopedProjectId },
                  select: { id: true, provider: true, status: true, isDefault: true },
              })
              .catch(() => [])) || [];

    const existingByProvider = new Set(existingRows.map((r) => String(r.provider)));
    const hasDefaultConnected = existingRows.some((r) => r.status === 'CONNECTED' && Boolean(r.isDefault));
    const starters: Array<{ provider: 'KILO_CODE' | 'OPENCODE'; label: string }> = [
        { provider: 'KILO_CODE', label: 'Kilo Shared Starter ($0)' },
        { provider: 'OPENCODE', label: 'OpenCode Shared Starter ($0)' },
    ];
    const missing = starters.filter((s) => !existingByProvider.has(s.provider));
    let mutated = false;

    if (missing.length > 0) {
        const results = await Promise.all(
            missing.map(async (starter) => {
                const shouldBeDefault = starter.provider === 'KILO_CODE' && !hasDefaultConnected;
                const { encrypted, keyId } = encryptCredentialBundle(
                    { mode: 'free_tier', autoProvisioned: true, linkedAt: new Date().toISOString() },
                    { userId, provider: starter.provider },
                );
                try {
                    await db.userVideoAgentAccount.upsert({
                        where: {
                            userId_projectId_provider: {
                                userId,
                                projectId: scopedProjectId,
                                provider: starter.provider,
                            },
                        },
                        update: {},
                        create: {
                            userId,
                            projectId: scopedProjectId,
                            provider: starter.provider,
                            authMode: 'free_tier',
                            accountLabel: starter.label,
                            status: 'CONNECTED',
                            credentialBundleEnc: encrypted,
                            credentialKeyId: keyId,
                            isDefault: shouldBeDefault,
                        },
                    });
                    return true;
                } catch {
                    return false;
                }
            }),
        );
        mutated = results.some(Boolean);
    }

    // If neither Free AI starter was marked default (e.g. legacy rows or partial setup) and no other
    // connected engine is marked primary, auto-promote Kilo Code (or OpenCode fallback) as primary.
    if (!hasDefaultConnected && typeof db?.userVideoAgentAccount?.update === 'function') {
        const connectedKilo = existingRows.find((r) => String(r.provider) === 'KILO_CODE' && r.status === 'CONNECTED');
        const connectedOpen = existingRows.find((r) => String(r.provider) === 'OPENCODE' && r.status === 'CONNECTED');
        const promoteTarget = connectedKilo || connectedOpen;
        if (promoteTarget?.id && !promoteTarget.isDefault) {
            try {
                await db.userVideoAgentAccount.update({
                    where: { id: promoteTarget.id },
                    data: { isDefault: true },
                });
                mutated = true;
            } catch {}
        }
    }

    return mutated;
}

export async function listUserAgentAccounts(userId: string, projectId?: string | null): Promise<{
    accounts: PublicAgentAccount[];
    gateways: typeof FREE_BYOK_GATEWAY_PRESETS;
    hasConnectedAgent: boolean;
    defaultProvider: VideoAgentProvider | null;
    vaultConfigured: boolean;
    usageSummary: AccountUsageStats;
}> {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(projectId);
    await ensureDefaultStarterAgents(db, userId, scopedProjectId);
    const [rows, jobRows]: [any[], any[]] = await Promise.all([
        db.userVideoAgentAccount.findMany({
            where: { userId, projectId: scopedProjectId },
            select: {
                id: true,
                provider: true,
                status: true,
                authMode: true,
                accountLabel: true,
                isDefault: true,
                tokenExpiresAt: true,
                lastUsedAt: true,
                lastError: true,
                quotaExhaustedAt: true,
                quotaResetAt: true,
                lastQuotaMessage: true,
            },
        }),
        db.videoRenderJob.findMany({
            where: scopedProjectId ? { userId, projectId: scopedProjectId } : { userId },
            select: {
                provider: true,
                status: true,
                errorCode: true,
                durationMs: true,
                computeDurationMs: true,
            },
        }),
    ]);

    // Backfill exact logged-in email/ID from encrypted bundles once per updated row for small bundles
    // (skip already-attempted or oversized blobs so GET /accounts never downloads MB-scale tarballs).
    const needsLabelIds = rows
        .filter((r) => {
            if (r.status !== 'CONNECTED' || !r.id || !isGenericOrMaskedAccountLabel(r.accountLabel)) {
                return false;
            }
            const cacheKey = `${r.id}:${r.updatedAt ? new Date(r.updatedAt).toISOString() : ''}`;
            return !attemptedLabelBackfills.has(cacheKey);
        })
        .map((r) => r.id);
    if (needsLabelIds.length > 0 && isVaultConfigured() && db.userVideoAgentAccount?.findMany) {
        for (const r of rows) {
            if (needsLabelIds.includes(r.id)) {
                attemptedLabelBackfills.add(
                    `${r.id}:${r.updatedAt ? new Date(r.updatedAt).toISOString() : ''}`
                );
                if (attemptedLabelBackfills.size > 5000) {
                    const first = attemptedLabelBackfills.values().next().value;
                    if (first) attemptedLabelBackfills.delete(first);
                }
            }
        }
        try {
            let inspectIds = needsLabelIds;
            if (typeof db.$queryRawUnsafe === 'function') {
                const lenRows = (await prisma
                    .$queryRawUnsafe(
                        `SELECT id, octet_length("credentialBundleEnc")::int AS len FROM user_video_agent_accounts WHERE id = ANY($1::text[])`,
                        needsLabelIds
                    )
                    .catch(() => [])) as any[];
                if (lenRows.length > 0) {
                    inspectIds = lenRows
                        .filter((lr) => Number(lr.len || 0) > 0 && Number(lr.len || 0) <= MAX_INLINE_BUNDLE_INSPECT_BYTES)
                        .map((lr) => String(lr.id));
                }
            }
            const bundleRows: any[] = inspectIds.length > 0
                ? await db.userVideoAgentAccount.findMany({
                      where: { id: { in: inspectIds }, userId },
                      select: { id: true, provider: true, credentialBundleEnc: true },
                  })
                : [];
            for (const bRow of bundleRows) {
                if (!bRow?.credentialBundleEnc || String(bRow.credentialBundleEnc).length > MAX_INLINE_BUNDLE_INSPECT_BYTES) {
                    continue;
                }
                try {
                    const bundle = decryptCredentialBundle(bRow.credentialBundleEnc, {
                        userId,
                        provider: String(bRow.provider),
                    });
                    const resolved = extractAccountIdentityFromBundle(bundle);
                    if (resolved) {
                        const target = rows.find((r) => r.id === bRow.id);
                        if (target) target.accountLabel = resolved;
                        if (db.userVideoAgentAccount?.update) {
                            void db.userVideoAgentAccount
                                .update({ where: { id: bRow.id }, data: { accountLabel: resolved } })
                                .catch(() => {});
                        }
                    }
                } catch {
                    // Keep existing accountLabel if bundle cannot be inspected
                }
            }
        } catch {
            // Skip backfill cleanly if selective re-fetch is unavailable
        }
    }

    const usageByProvider = new Map<VideoAgentProvider, AccountUsageStats>();
    for (const p of SUPPORTED_PROVIDERS) {
        usageByProvider.set(p, { ...EMPTY_USAGE });
    }
    const usageSummary: AccountUsageStats = { ...EMPTY_USAGE };

    for (const j of jobRows) {
        const prov = String(j.provider) as VideoAgentProvider;
        const target = usageByProvider.get(prov);
        const durSec = Math.round(Number(j.durationMs || 0) / 1000);
        const compSec = Math.round(Number(j.computeDurationMs || 0) / 1000);
        const isDone = j.status === 'COMPLETED';
        const isFail = j.status === 'FAILED';
        const isQuota = isFail && j.errorCode === 'AGENT_QUOTA_REACHED';

        for (const bucket of [target, usageSummary]) {
            if (!bucket) continue;
            bucket.jobsTotal += 1;
            if (isDone) bucket.jobsCompleted += 1;
            if (isFail) bucket.jobsFailed += 1;
            if (isQuota) bucket.jobsQuotaPaused += 1;
            bucket.renderDurationSec += durSec;
            bucket.computeDurationSec += compSec;
        }
    }

    const byProvider = new Map(rows.map((r) => [String(r.provider), r]));
    const accounts = SUPPORTED_PROVIDERS.map((p) =>
        toPublicAccount(p, byProvider.get(p), usageByProvider.get(p) || EMPTY_USAGE)
    );
    const connected = accounts.filter((a) => a.connected);
    const defaultAcc =
        connected.find((a) => a.isDefault) ||
        connected.find((a) => a.provider === 'KILO_CODE') ||
        connected.find((a) => a.provider === 'OPENCODE') ||
        connected[0] ||
        null;
    return {
        accounts,
        gateways: FREE_BYOK_GATEWAY_PRESETS,
        hasConnectedAgent: connected.length > 0,
        defaultProvider: defaultAcc ? defaultAcc.provider : null,
        vaultConfigured: isVaultConfigured(),
        usageSummary,
    };
}

function buildAuthInstructions(provider: VideoAgentProvider, stateNonce: string): {
    authUrl: string;
    instructions: string;
} {
    const baseRelay = (process.env.VIDEO_AGENT_AUTH_RELAY_URL || '').trim().replace(/\/+$/, '');
    if (provider === 'CLAUDE_CODE') {
        const authUrl = baseRelay
            ? `${baseRelay}/auth/claude-code?state=${encodeURIComponent(stateNonce)}`
            : `https://claude.ai/login?state=${encodeURIComponent(stateNonce)}`;
        return {
            authUrl,
            instructions: 'Sign in with your Claude account, then paste the authorization code shown after login to securely link it to your private render workspace.',
        };
    }
    if (provider === 'DEVIN') {
        const authUrl = baseRelay
            ? `${baseRelay}/auth/devin?state=${encodeURIComponent(stateNonce)}`
            : `https://app.devin.ai/cli-auth?state=${encodeURIComponent(stateNonce)}`;
        return {
            authUrl,
            instructions: 'Sign in to your Devin account, then paste the token or authorization code shown after login.',
        };
    }
    const authUrl = baseRelay
        ? `${baseRelay}/auth/antigravity?state=${encodeURIComponent(stateNonce)}`
        : `https://antigravity.google/cli/auth?state=${encodeURIComponent(stateNonce)}`;
    return {
        authUrl,
        instructions: 'Sign in with your Google account for Antigravity CLI, then paste the authorization code shown after login to securely link it to your private render workspace.',
    };
}

function extractDeviceCodeFromError(errText?: string | null): string | null {
    const raw = String(errText || '');
    if (raw.startsWith('DEVICE_CODE:')) {
        return raw.slice('DEVICE_CODE:'.length).trim() || null;
    }
    return null;
}

function buildLiveAuthInstructions(provider: VideoAgentProvider): string {
    switch (provider) {
        case 'CLAUDE_CODE':
            return 'Open the Claude sign-in link, authorize your Claude subscription, then copy the authorization code shown (code#state) and paste it below.';
        case 'DEVIN':
            return 'Open the Devin sign-in link, authorize your Devin account, then copy the token shown and paste it below.';
        case 'CODEX_CLI':
            return 'Open the OpenAI verification link, enter the one-time code shown below, and approve access. Trimqa will finish linking automatically.';
        case 'KILO_CODE':
            return 'Open the Kilo verification link, enter the device code shown below, and authorize Kilo Code. Trimqa will finish linking automatically.';
        case 'GITHUB_COPILOT':
            return 'Open GitHub Device Activation, enter the device code shown below, and approve GitHub Copilot. Trimqa will finish linking automatically.';
        default:
            return 'Open the Google sign-in link, authorize Antigravity CLI, then copy the authorization code (or full callback URL) and paste it below.';
    }
}

export async function startAgentAuthSession(params: {
    userId: string;
    provider: VideoAgentProvider;
    projectId?: string | null;
}) {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const stateNonce = crypto.randomBytes(24).toString('base64url');
    const expiresAt = new Date(Date.now() + AUTH_SESSION_TTL_MS);

    if (LIVE_INTERACTIVE_PROVIDERS.has(params.provider)) {
        const wakeRes = await WorkerAutoscalerService.wakeForRenderDemand('auth_session').catch(() => null);
        const session = await db.userVideoAgentAuthSession.create({
            data: {
                userId: params.userId,
                projectId: scopedProjectId,
                provider: params.provider,
                status: 'pending',
                stateNonce,
                expiresAt,
            },
        });

        const providerName = getProviderDisplayName(params.provider);
        const isDeviceCode = DEVICE_CODE_PROVIDERS.has(params.provider);
        const waitMs = wakeRes?.woken || wakeRes?.state === 'pending' || wakeRes?.state === 'stopping' ? 55_000 : 18_000;
        const deadline = Date.now() + waitMs;
        while (Date.now() < deadline) {
            await new Promise((r) => setTimeout(r, 400));
            const latest = await db.userVideoAgentAuthSession.findUnique({ where: { id: session.id } });
            if (!latest) break;
            if (latest.status === 'awaiting_code' && latest.authUrl) {
                return {
                    sessionId: latest.id,
                    provider: params.provider,
                    authUrl: latest.authUrl,
                    deviceCode: extractDeviceCodeFromError(latest.error),
                    authFlowType: isDeviceCode ? 'device_code' : 'oauth_code',
                    instructions: buildLiveAuthInstructions(params.provider),
                    expiresAt: expiresAt.toISOString(),
                };
            }
            if (latest.status === 'failed') {
                throw new VideoAgentError(502, 'AUTH_START_FAILED', latest.error || `Failed to start ${providerName} login.`);
            }
        }
        throw new VideoAgentError(
            503,
            'RENDER_WORKER_OFFLINE',
            `Live sign-in worker could not reach ${providerName} right now. Retry in a moment, or use Kilo / OpenCode ($0) or the API Key tab.`
        );
    }

    const { authUrl, instructions } = buildAuthInstructions(params.provider, stateNonce);
    const session = await db.userVideoAgentAuthSession.create({
        data: {
            userId: params.userId,
            projectId: scopedProjectId,
            provider: params.provider,
            status: 'awaiting_code',
            authUrl,
            stateNonce,
            expiresAt,
        },
    });

    return {
        sessionId: session.id,
        provider: params.provider,
        authUrl,
        deviceCode: null,
        authFlowType: 'oauth_code',
        instructions,
        expiresAt: expiresAt.toISOString(),
    };
}

export async function getAgentAuthSessionStatus(params: {
    userId: string;
    provider?: VideoAgentProvider;
    sessionId: string;
    projectId?: string | null;
}) {
    const db = prisma as any;
    const requestedProjectId = normalizeProjectId(params.projectId);
    const session = await db.userVideoAgentAuthSession.findFirst({
        where: {
            id: params.sessionId,
            userId: params.userId,
            ...(params.provider ? { provider: params.provider } : {}),
            ...(requestedProjectId ? { projectId: requestedProjectId } : {}),
        },
    });
    if (!session) {
        throw new VideoAgentError(404, 'AUTH_SESSION_NOT_FOUND', 'Authorization session not found.');
    }

    const resolvedProvider = normalizeProvider(String(params.provider || session.provider));
    const deviceCode = extractDeviceCodeFromError(session.error);
    const errorMessage = deviceCode ? null : session.error || null;
    let account: PublicAgentAccount | null = null;
    if (session.status === 'completed') {
        const scopedProjectId = normalizeProjectId(session.projectId || requestedProjectId);
        const row = await db.userVideoAgentAccount.findUnique({
            where: {
                userId_projectId_provider: {
                    userId: params.userId,
                    projectId: scopedProjectId,
                    provider: resolvedProvider,
                },
            },
            select: PUBLIC_ACCOUNT_SELECT,
        });
        if (row) account = toPublicAccount(resolvedProvider, row);
    }

    return {
        sessionId: session.id,
        provider: resolvedProvider,
        status: String(session.status),
        authUrl: session.authUrl || null,
        deviceCode,
        error: errorMessage,
        completed: session.status === 'completed',
        account,
    };
}

export async function connectFreeTierAgent(params: {
    userId: string;
    provider: VideoAgentProvider;
    projectId?: string | null;
    accountLabel?: string;
}) {
    if (!FREE_TIER_INSTANT_PROVIDERS.has(params.provider)) {
        throw new VideoAgentError(
            400,
            'FREE_TIER_NOT_DIRECT',
            `${getProviderDisplayName(params.provider)} requires sign-in or an API key.`
        );
    }
    const scopedProjectId = normalizeProjectId(params.projectId);
    const defaultFreeLabel =
        params.provider === 'OPENCODE' ? 'OpenCode Shared Starter ($0)' : 'Kilo Shared Starter ($0)';
    const resolvedLabel = sanitizeAccountLabel(params.accountLabel) || defaultFreeLabel;
    const { encrypted, keyId } = encryptCredentialBundle(
        { mode: 'free_tier', linkedAt: new Date().toISOString() },
        { userId: params.userId, provider: params.provider }
    );

    const db = prisma as any;
    const existingCount = await db.userVideoAgentAccount.count({
        where: { userId: params.userId, projectId: scopedProjectId, status: 'CONNECTED' },
    });
    const account = await db.userVideoAgentAccount.upsert({
        where: {
            userId_projectId_provider: {
                userId: params.userId,
                projectId: scopedProjectId,
                provider: params.provider,
            },
        },
        update: {
            authMode: 'free_tier',
            accountLabel: resolvedLabel,
            status: 'CONNECTED',
            credentialBundleEnc: encrypted,
            credentialKeyId: keyId,
            tokenExpiresAt: null,
            lastError: null,
            quotaExhaustedAt: null,
            quotaResetAt: null,
            lastQuotaMessage: null,
            ...(existingCount === 0 ? { isDefault: true } : {}),
        },
        create: {
            userId: params.userId,
            projectId: scopedProjectId,
            provider: params.provider,
            authMode: 'free_tier',
            accountLabel: resolvedLabel,
            status: 'CONNECTED',
            credentialBundleEnc: encrypted,
            credentialKeyId: keyId,
            isDefault: existingCount === 0,
        },
    });
    await bumpNamespaceVersion(`va_accts:${params.userId}`);
    return toPublicAccount(params.provider, account);
}

export async function completeAgentAuthSession(params: {
    userId: string;
    provider: VideoAgentProvider;
    sessionId: string;
    projectId?: string | null;
    authCode?: string;
    sessionBundle?: Record<string, unknown>;
    accountLabel?: string;
    tokenExpiresAt?: string;
}) {
    const db = prisma as any;
    const requestedProjectId = normalizeProjectId(params.projectId);
    const session = await db.userVideoAgentAuthSession.findFirst({
        where: {
            id: params.sessionId,
            userId: params.userId,
            provider: params.provider,
            ...(requestedProjectId ? { projectId: requestedProjectId } : {}),
        },
    });
    if (!session) {
        throw new VideoAgentError(404, 'AUTH_SESSION_NOT_FOUND', 'Authorization session not found.');
    }
    if (session.status === 'completed') {
        throw new VideoAgentError(409, 'AUTH_SESSION_USED', 'Authorization session has already been completed.');
    }
    if (new Date(session.expiresAt).getTime() <= Date.now()) {
        await db.userVideoAgentAuthSession.update({
            where: { id: session.id },
            data: { status: 'expired' },
        });
        throw new VideoAgentError(410, 'AUTH_SESSION_EXPIRED', 'Authorization session expired. Please try connecting again.');
    }

    const code = (params.authCode || '').trim();
    if (!code && !params.sessionBundle) {
        throw new VideoAgentError(400, 'AUTH_CODE_REQUIRED', 'Please provide the authorization code or session bundle.');
    }

    // For live CLI OAuth code exchange, hand encrypted code to worker
    if (
        (params.provider === 'ANTIGRAVITY' || params.provider === 'CLAUDE_CODE' || params.provider === 'DEVIN') &&
        code &&
        !code.startsWith('sk-ant-oat') &&
        !/^(cog_|apk_|dvn_)/i.test(code) &&
        !params.sessionBundle
    ) {
        const { encrypted: codeEnc } = encryptCredentialBundle(
            { authCode: code, accountLabel: params.accountLabel || null },
            { userId: params.userId, provider: params.provider }
        );
        await db.userVideoAgentAuthSession.update({
            where: { id: session.id },
            data: { authCodeEnc: codeEnc, status: 'submitting_code', error: null },
        });

        const providerName = getProviderDisplayName(params.provider);
        const scopedProjectId = normalizeProjectId(session.projectId || requestedProjectId);
        const deadline = Date.now() + 25_000;
        while (Date.now() < deadline) {
            await new Promise((r) => setTimeout(r, 500));
            const latest = await db.userVideoAgentAuthSession.findUnique({ where: { id: session.id } });
            if (!latest) break;
            if (latest.status === 'completed') {
                const account = await db.userVideoAgentAccount.findUnique({
                    where: {
                        userId_projectId_provider: {
                            userId: params.userId,
                            projectId: scopedProjectId,
                            provider: params.provider,
                        },
                    },
                });
                return toPublicAccount(params.provider, account);
            }
            if (latest.status === 'failed') {
                throw new VideoAgentError(400, 'AUTH_EXCHANGE_FAILED', latest.error || `${providerName} sign-in code failed.`);
            }
        }
        throw new VideoAgentError(504, 'AUTH_EXCHANGE_TIMEOUT', `Sign-in for ${providerName} took too long. Please try again.`);
    }

    const scopedProjectId = normalizeProjectId(session.projectId || requestedProjectId);
    const bundlePayload: Record<string, unknown> = params.sessionBundle
        ? { ...params.sessionBundle, linkedAt: new Date().toISOString() }
        : {
              authCode: code,
              stateNonce: session.stateNonce,
              exchangePending: true,
              linkedAt: new Date().toISOString(),
          };

    const { encrypted, keyId } = encryptCredentialBundle(bundlePayload, {
        userId: params.userId,
        provider: params.provider,
    });

    const existingCount = await db.userVideoAgentAccount.count({
        where: { userId: params.userId, projectId: scopedProjectId, status: 'CONNECTED' },
    });

    const resolvedLabel =
        sanitizeAccountLabel(params.accountLabel) ||
        extractAccountIdentityFromBundle(bundlePayload) ||
        null;

    const account = await db.userVideoAgentAccount.upsert({
        where: {
            userId_projectId_provider: {
                userId: params.userId,
                projectId: scopedProjectId,
                provider: params.provider,
            },
        },
        update: {
            authMode: 'oauth_session',
            ...(resolvedLabel ? { accountLabel: resolvedLabel } : {}),
            status: 'CONNECTED',
            credentialBundleEnc: encrypted,
            credentialKeyId: keyId,
            tokenExpiresAt: params.tokenExpiresAt ? new Date(params.tokenExpiresAt) : null,
            lastError: null,
            quotaExhaustedAt: null,
            quotaResetAt: null,
            lastQuotaMessage: null,
            ...(existingCount === 0 ? { isDefault: true } : {}),
        },
        create: {
            userId: params.userId,
            projectId: scopedProjectId,
            provider: params.provider,
            authMode: 'oauth_session',
            accountLabel: resolvedLabel,
            status: 'CONNECTED',
            credentialBundleEnc: encrypted,
            credentialKeyId: keyId,
            tokenExpiresAt: params.tokenExpiresAt ? new Date(params.tokenExpiresAt) : null,
            isDefault: existingCount === 0,
        },
    });

    await db.userVideoAgentAuthSession.update({
        where: { id: session.id },
        data: { status: 'completed', completedAt: new Date() },
    });

    await bumpNamespaceVersion(`va_accts:${params.userId}`);
    return toPublicAccount(params.provider, account);
}

function classifyVerifyFailure(
    providerLabel: string,
    status: number,
    rawText: string,
): VideoAgentError {
    const lower = rawText.toLowerCase();
    const isQuotaOrCredits =
        status === 402 ||
        /insufficient[_\s]?quota|credit balance|credits?\s*(are\s*)?(too low|exhausted|empty|insufficient|unavailable|depleted)|exceeded your current quota|billing|payment required|resource[_\s]?exhausted|out of credits|quota exceeded/.test(
            lower,
        );
    if (isQuotaOrCredits) {
        return new VideoAgentError(
            402,
            'INSUFFICIENT_CREDITS',
            `Credits are not available in this ${providerLabel} account. Add credits or connect another AI account.`,
        );
    }
    const isInvalidAuth =
        status === 401 ||
        status === 403 ||
        /invalid[_\s]?api[_\s]?key|api_key_invalid|incorrect api key|invalid x-api-key|authentication|unauthorized|bad credentials|invalid token|permission denied/.test(
            lower,
        );
    if (isInvalidAuth) {
        return new VideoAgentError(
            400,
            'INVALID_API_KEY',
            `The API key for ${providerLabel} is invalid or unauthorized.`,
        );
    }
    if (status === 404 || /model.*(not found|does not exist|not supported|unknown)/.test(lower)) {
        return new VideoAgentError(
            400,
            'INVALID_MODEL',
            `The selected model is not available on this ${providerLabel} key.`,
        );
    }
    if (status === 429) {
        return new VideoAgentError(
            429,
            'INSUFFICIENT_CREDITS',
            `Rate limit or credits exhausted for this ${providerLabel} account.`,
        );
    }
    return new VideoAgentError(
        400,
        'KEY_VERIFICATION_FAILED',
        `Could not verify ${providerLabel} key (HTTP ${status}). Check your key and try again.`,
    );
}

export async function verifyAgentCredentialLive(params: {
    provider: VideoAgentProvider;
    apiKey: string;
    email?: string | null;
    gatewayId?: string | null;
    baseUrl?: string | null;
    model?: string | null;
}): Promise<{ ok: true; statusMessage: string; detectedLabel?: string }> {
    const providerLabel = getProviderDisplayName(params.provider);
    const key = params.apiKey.trim();
    const base = (params.baseUrl || '').trim().replace(/\/+$/, '');
    const signal = AbortSignal.timeout(8500);

    try {
        // 1. OpenAI-compatible gateway (AI Studio, OpenRouter, NVIDIA NIM, Groq, SambaNova, Cerebras, Cloudflare, Custom URL)
        if (base) {
            if (base.includes('openrouter.ai')) {
                const authRes = await fetch(`${base}/auth/key`, {
                    method: 'GET',
                    headers: { Authorization: `Bearer ${key}`, Accept: 'application/json' },
                    signal,
                });
                const authText = await authRes.text().catch(() => '');
                if (!authRes.ok) {
                    throw classifyVerifyFailure('OpenRouter', authRes.status, authText);
                }
                try {
                    const parsed: any = JSON.parse(authText);
                    const rem = parsed?.data?.limit_remaining;
                    if (typeof rem === 'number' && rem <= 0 && parsed?.data?.is_free_tier === false) {
                        throw new VideoAgentError(
                            402,
                            'INSUFFICIENT_CREDITS',
                            'Credits are not available in this OpenRouter account (0 remaining balance).',
                        );
                    }
                } catch (e) {
                    if (e instanceof VideoAgentError) throw e;
                }
            }

            const probeModel =
                (params.model || '').trim() ||
                (params.gatewayId
                    ? FREE_BYOK_GATEWAY_PRESETS.find((g) => g.id === params.gatewayId)?.defaultModel
                    : '') ||
                'gpt-4o-mini';

            const res = await fetch(`${base}/chat/completions`, {
                method: 'POST',
                headers: {
                    Authorization: `Bearer ${key}`,
                    'Content-Type': 'application/json',
                    Accept: 'application/json',
                },
                body: JSON.stringify({
                    model: probeModel,
                    messages: [{ role: 'user', content: 'hi' }],
                    max_tokens: 1,
                }),
                signal,
            });
            if (!res.ok) {
                const text = await res.text().catch(() => '');
                throw classifyVerifyFailure(providerLabel, res.status, text);
            }
            return { ok: true, statusMessage: 'Connected and running' };
        }

        // 2. Native provider endpoints when user connects directly without a gateway URL
        switch (params.provider) {
            case 'CLAUDE_CODE': {
                const model = (params.model || '').trim() || 'claude-3-5-haiku-latest';
                const res = await fetch('https://api.anthropic.com/v1/messages', {
                    method: 'POST',
                    headers: {
                        'x-api-key': key,
                        'anthropic-version': '2023-06-01',
                        'Content-Type': 'application/json',
                    },
                    body: JSON.stringify({
                        model,
                        max_tokens: 1,
                        messages: [{ role: 'user', content: 'hi' }],
                    }),
                    signal,
                });
                if (!res.ok) {
                    throw classifyVerifyFailure(providerLabel, res.status, await res.text().catch(() => ''));
                }
                return { ok: true, statusMessage: 'Connected and running' };
            }
            case 'ANTIGRAVITY':
            case 'GEMINI_CLI': {
                const model = (params.model || '').trim() || 'gemini-2.5-flash';
                const url = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(key)}`;
                const res = await fetch(url, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({
                        contents: [{ parts: [{ text: 'hi' }] }],
                        generationConfig: { maxOutputTokens: 1 },
                    }),
                    signal,
                });
                if (!res.ok) {
                    throw classifyVerifyFailure(providerLabel, res.status, await res.text().catch(() => ''));
                }
                return { ok: true, statusMessage: 'Connected and running' };
            }
            case 'CODEX_CLI': {
                const model = (params.model || '').trim() || 'gpt-4o-mini';
                const res = await fetch('https://api.openai.com/v1/chat/completions', {
                    method: 'POST',
                    headers: {
                        Authorization: `Bearer ${key}`,
                        'Content-Type': 'application/json',
                    },
                    body: JSON.stringify({
                        model,
                        messages: [{ role: 'user', content: 'hi' }],
                        max_tokens: 1,
                    }),
                    signal,
                });
                if (!res.ok) {
                    throw classifyVerifyFailure(providerLabel, res.status, await res.text().catch(() => ''));
                }
                return { ok: true, statusMessage: 'Connected and running' };
            }
            case 'MISTRAL_VIBE': {
                const model = (params.model || '').trim() || 'mistral-small-latest';
                const res = await fetch('https://api.mistral.ai/v1/chat/completions', {
                    method: 'POST',
                    headers: {
                        Authorization: `Bearer ${key}`,
                        'Content-Type': 'application/json',
                    },
                    body: JSON.stringify({
                        model,
                        messages: [{ role: 'user', content: 'hi' }],
                        max_tokens: 1,
                    }),
                    signal,
                });
                if (!res.ok) {
                    throw classifyVerifyFailure(providerLabel, res.status, await res.text().catch(() => ''));
                }
                return { ok: true, statusMessage: 'Connected and running' };
            }
            case 'GITHUB_COPILOT': {
                const res = await fetch('https://api.github.com/user', {
                    method: 'GET',
                    headers: {
                        Authorization: `Bearer ${key}`,
                        Accept: 'application/vnd.github+json',
                        'User-Agent': 'Trimqa-Studio',
                    },
                    signal,
                });
                if (!res.ok) {
                    throw classifyVerifyFailure(providerLabel, res.status, await res.text().catch(() => ''));
                }
                const ghUser: any = await res.json().catch(() => ({}));
                return {
                    ok: true,
                    statusMessage: 'Connected and running',
                    detectedLabel: ghUser?.email || ghUser?.login || undefined,
                };
            }
            case 'DEVIN': {
                const res = await fetch('https://api.devin.ai/v1/sessions?limit=1', {
                    method: 'GET',
                    headers: { Authorization: `Bearer ${key}`, Accept: 'application/json' },
                    signal,
                });
                if (!res.ok) {
                    throw classifyVerifyFailure(providerLabel, res.status, await res.text().catch(() => ''));
                }
                return { ok: true, statusMessage: 'Connected and running' };
            }
            case 'ROVO_DEV': {
                const auth = Buffer.from(`${(params.email || '').trim()}:${key}`).toString('base64');
                const res = await fetch('https://api.atlassian.com/me', {
                    method: 'GET',
                    headers: { Authorization: `Basic ${auth}`, Accept: 'application/json' },
                    signal,
                });
                if (!res.ok) {
                    throw classifyVerifyFailure(providerLabel, res.status, await res.text().catch(() => ''));
                }
                return { ok: true, statusMessage: 'Connected and running' };
            }
            case 'KILO_CODE': {
                const res = await fetch('https://api.kilocode.ai/api/openrouter/auth/key', {
                    method: 'GET',
                    headers: { Authorization: `Bearer ${key}`, Accept: 'application/json' },
                    signal,
                });
                if (!res.ok) {
                    throw classifyVerifyFailure(providerLabel, res.status, await res.text().catch(() => ''));
                }
                return { ok: true, statusMessage: 'Connected and running' };
            }
            default: {
                // CLI engines without a standalone public REST endpoint require selecting a gateway/URL if verifying live,
                // or default to Google AI Studio / OpenRouter when user passes a raw AIza / sk-or key.
                if (key.startsWith('AIza')) {
                    return verifyAgentCredentialLive({
                        provider: 'GEMINI_CLI',
                        apiKey: key,
                        email: params.email,
                        model: params.model,
                    });
                }
                if (key.startsWith('sk-or-')) {
                    return verifyAgentCredentialLive({
                        provider: params.provider,
                        apiKey: key,
                        email: params.email,
                        gatewayId: 'openrouter_free',
                        baseUrl: 'https://openrouter.ai/api/v1',
                        model: params.model || 'openrouter/free',
                    });
                }
                if (key.startsWith('nvapi-')) {
                    return verifyAgentCredentialLive({
                        provider: params.provider,
                        apiKey: key,
                        email: params.email,
                        gatewayId: 'nvidia_nim',
                        baseUrl: 'https://integrate.api.nvidia.com/v1',
                        model: params.model || 'qwen/qwen3-coder-480b-a35b-instruct',
                    });
                }
                if (key.startsWith('gsk_')) {
                    return verifyAgentCredentialLive({
                        provider: params.provider,
                        apiKey: key,
                        email: params.email,
                        gatewayId: 'groq_cloud',
                        baseUrl: 'https://api.groq.com/openai/v1',
                        model: params.model || 'qwen/qwen3-32b',
                    });
                }
                if (key.startsWith('sk-ant-')) {
                    return verifyAgentCredentialLive({
                        provider: 'CLAUDE_CODE',
                        apiKey: key,
                        email: params.email,
                        model: params.model,
                    });
                }
                if (key.startsWith('sk-')) {
                    return verifyAgentCredentialLive({
                        provider: 'CODEX_CLI',
                        apiKey: key,
                        email: params.email,
                        model: params.model,
                    });
                }
                throw new VideoAgentError(
                    400,
                    'GATEWAY_OR_URL_REQUIRED',
                    `Select an API provider/gateway preset (AI Studio, OpenRouter, NVIDIA NIM, Groq, or Custom URL) so Trimqa can test your ${providerLabel} key and credits.`,
                );
            }
        }
    } catch (err: any) {
        if (err instanceof VideoAgentError) throw err;
        throw new VideoAgentError(
            400,
            'PROVIDER_UNREACHABLE',
            `Could not reach ${providerLabel} to verify key and credits. Check your key/connection and try again.`,
        );
    }
}

export async function connectAgentApiKey(params: {
    userId: string;
    provider: VideoAgentProvider;
    projectId?: string | null;
    apiKey: string;
    accountLabel?: string;
    gatewayId?: string;
    baseUrl?: string;
    model?: string;
    accountId?: string;
    email?: string;
    verifyLive?: boolean;
}) {
    const trimmedKey = String(params.apiKey || '').trim();
    if (trimmedKey.length < 12) {
        throw new VideoAgentError(400, 'INVALID_API_KEY', 'Please enter a valid API key.');
    }

    const gateway = resolveGatewayConfig({
        gatewayId: params.gatewayId,
        baseUrl: params.baseUrl,
        model: params.model,
        accountId: params.accountId,
    });
    if (gateway.gatewayId === 'cloudflare_workers_ai' && !gateway.accountId) {
        throw new VideoAgentError(
            400,
            'GATEWAY_ACCOUNT_ID_REQUIRED',
            'Cloudflare Workers AI requires your Cloudflare Account ID.'
        );
    }
    if (gateway.baseUrl) {
        let parsedUrl: URL;
        try {
            parsedUrl = new URL(gateway.baseUrl);
        } catch {
            throw new VideoAgentError(400, 'INVALID_GATEWAY_URL', 'Gateway Base URL must be a valid HTTPS URL.');
        }
        if (parsedUrl.protocol !== 'https:') {
            throw new VideoAgentError(400, 'INVALID_GATEWAY_URL', 'Gateway Base URL must start with https://.');
        }
        try {
            await assertSafePublicUrl(gateway.baseUrl);
        } catch (ssrfErr: any) {
            throw new VideoAgentError(
                400,
                'INVALID_GATEWAY_URL',
                ssrfErr?.message || 'Gateway Base URL points to a restricted or private network address.'
            );
        }
    }
    const cleanEmail = String(params.email || '').trim();
    if (params.provider === 'ROVO_DEV' && !cleanEmail.includes('@')) {
        throw new VideoAgentError(
            400,
            'ROVO_EMAIL_REQUIRED',
            'Atlassian Rovo Dev requires your Atlassian account email alongside the API token.'
        );
    }

    const isUnderTestRunner =
        process.env.NODE_ENV === 'test' ||
        process.execArgv.includes('--test') ||
        process.argv.some((a) => a === '--test' || a.endsWith('.test.ts'));
    const shouldVerifyLive =
        typeof params.verifyLive === 'boolean' ? params.verifyLive : !isUnderTestRunner;
    let verifiedDetectedLabel: string | undefined;
    if (shouldVerifyLive) {
        const verified = await verifyAgentCredentialLive({
            provider: params.provider,
            apiKey: trimmedKey,
            email: cleanEmail || undefined,
            gatewayId: gateway.gatewayId,
            baseUrl: gateway.baseUrl,
            model: gateway.model,
        });
        verifiedDetectedLabel = verified.detectedLabel;
    }

    const scopedProjectId = normalizeProjectId(params.projectId);
    const { encrypted, keyId } = encryptCredentialBundle(
        {
            apiKey: trimmedKey,
            ...(gateway.gatewayId ? { gatewayId: gateway.gatewayId } : {}),
            ...(gateway.baseUrl ? { baseUrl: gateway.baseUrl } : {}),
            ...(gateway.model ? { model: gateway.model } : {}),
            ...(gateway.accountId ? { accountId: gateway.accountId } : {}),
            ...(cleanEmail ? { email: cleanEmail } : {}),
            linkedAt: new Date().toISOString(),
        },
        { userId: params.userId, provider: params.provider }
    );

    const db = prisma as any;
    const existingCount = await db.userVideoAgentAccount.count({
        where: { userId: params.userId, projectId: scopedProjectId, status: 'CONNECTED' },
    });

    const gatewayPresetName = gateway.gatewayId
        ? FREE_BYOK_GATEWAY_PRESETS.find((g) => g.id === gateway.gatewayId)?.shortName
        : null;
    const cleanKeyLabel =
        sanitizeAccountLabel(params.accountLabel) ||
        (cleanEmail ? cleanEmail : null) ||
        verifiedDetectedLabel ||
        (gatewayPresetName ? `${gatewayPresetName} (..${trimmedKey.slice(-4)})` : `API Key (..${trimmedKey.slice(-4)})`);

    const account = await db.userVideoAgentAccount.upsert({
        where: {
            userId_projectId_provider: {
                userId: params.userId,
                projectId: scopedProjectId,
                provider: params.provider,
            },
        },
        update: {
            authMode: 'api_key',
            accountLabel: cleanKeyLabel,
            status: 'CONNECTED',
            credentialBundleEnc: encrypted,
            credentialKeyId: keyId,
            tokenExpiresAt: null,
            lastError: null,
            quotaExhaustedAt: null,
            quotaResetAt: null,
            lastQuotaMessage: null,
            ...(existingCount === 0 ? { isDefault: true } : {}),
        },
        create: {
            userId: params.userId,
            projectId: scopedProjectId,
            provider: params.provider,
            authMode: 'api_key',
            accountLabel: cleanKeyLabel,
            status: 'CONNECTED',
            credentialBundleEnc: encrypted,
            credentialKeyId: keyId,
            isDefault: existingCount === 0,
        },
    });

    await bumpNamespaceVersion(`va_accts:${params.userId}`);
    return toPublicAccount(params.provider, account);
}

export async function setDefaultAgentProvider(params: {
    userId: string;
    provider: VideoAgentProvider;
    projectId?: string | null;
}) {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const target = await db.userVideoAgentAccount.findFirst({
        where: {
            userId: params.userId,
            projectId: scopedProjectId,
            provider: params.provider,
            status: 'CONNECTED',
        },
        select: PUBLIC_ACCOUNT_SELECT,
    });
    if (!target) {
        throw new VideoAgentError(404, 'AGENT_NOT_CONNECTED', 'Connect this provider before setting it as default.');
    }

    await db.$transaction([
        db.userVideoAgentAccount.updateMany({
            where: { userId: params.userId, projectId: scopedProjectId },
            data: { isDefault: false },
        }),
        db.userVideoAgentAccount.update({
            where: { id: target.id },
            data: { isDefault: true },
            select: { id: true },
        }),
    ]);

    await bumpNamespaceVersion(`va_accts:${params.userId}`);
    return toPublicAccount(params.provider, { ...target, isDefault: true });
}

export async function disconnectAgentProvider(params: {
    userId: string;
    provider: VideoAgentProvider;
    projectId?: string | null;
}) {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const existing = await db.userVideoAgentAccount.findFirst({
        where: {
            userId: params.userId,
            projectId: scopedProjectId,
            provider: params.provider,
        },
        select: PUBLIC_ACCOUNT_SELECT,
    });
    if (!existing) {
        return toPublicAccount(params.provider, undefined);
    }

    const updated = await db.userVideoAgentAccount.update({
        where: { id: existing.id },
        data: {
            status: 'DISCONNECTED',
            credentialBundleEnc: null,
            tokenExpiresAt: null,
            accountLabel: null,
            isDefault: false,
            lastError: null,
            quotaExhaustedAt: null,
            quotaResetAt: null,
            lastQuotaMessage: null,
        },
        select: PUBLIC_ACCOUNT_SELECT,
    });

    // If that was the default provider, promote another connected provider in THIS project only.
    if (existing.isDefault) {
        const fallback = await db.userVideoAgentAccount.findFirst({
            where: { userId: params.userId, projectId: scopedProjectId, status: 'CONNECTED' },
            select: { id: true },
        });
        if (fallback) {
            await db.userVideoAgentAccount.update({
                where: { id: fallback.id },
                data: { isDefault: true },
                select: { id: true },
            });
        }
    }

    await bumpNamespaceVersion(`va_accts:${params.userId}`);
    return toPublicAccount(params.provider, updated);
}

export async function enqueueRenderJobId(jobId: string): Promise<void> {
    void WorkerAutoscalerService.wakeForRenderDemand('video_render_enqueue').catch(() => {});
    try {
        if (redis && redis.status === 'ready') {
            await redis.rpush(RENDER_QUEUE_KEY, jobId);
            const q = getRenderBullQueue();
            if (q) {
                await q.add('render', { jobId }, { jobId }).catch(() => {});
            }
        }
    } catch {
        // Render worker also polls Postgres for QUEUED jobs as a resilient fallback.
    }
}

export async function selectBestProjectAgentAccount(
    db: any,
    params: {
        userId: string;
        projectId: string;
        preferredProvider?: VideoAgentProvider;
        excludeAccountIds?: Set<string>;
        now?: Date;
    }
): Promise<{ account: any; switchedFrom: VideoAgentProvider | null }> {
    const now = params.now ?? new Date();
    const excluded = params.excludeAccountIds ?? new Set<string>();
    const scopedProjectId = normalizeProjectId(params.projectId);

    const fetchAccounts = async () => {
        if (typeof db.userVideoAgentAccount.findMany === 'function') {
            return (
                (await db.userVideoAgentAccount
                    .findMany({
                        where: {
                            userId: params.userId,
                            projectId: scopedProjectId,
                        },
                        select: PUBLIC_ACCOUNT_SELECT,
                    })
                    .catch(() => [])) || []
            );
        }
        if (typeof db.userVideoAgentAccount.findFirst === 'function') {
            const single = await db.userVideoAgentAccount.findFirst({
                where: {
                    userId: params.userId,
                    projectId: scopedProjectId,
                    ...(params.preferredProvider ? { provider: params.preferredProvider } : {}),
                    status: 'CONNECTED',
                },
                select: PUBLIC_ACCOUNT_SELECT,
            });
            return single ? [single] : [];
        }
        return [];
    };

    let allAccounts: any[];
    if (typeof db.userVideoAgentAccount.findMany === 'function') {
        const acctVer = await getNamespaceVersion(`va_accts:${params.userId}`).catch(() => '1');
        allAccounts = await getOrSetCacheJson<any[]>(
            `va:accts:v${acctVer}:${params.userId}:${scopedProjectId || '_root'}`,
            25,
            async () => {
                let rows = await fetchAccounts();
                const hasConnectedHealthy = rows.some(
                    (a: any) =>
                        a &&
                        a.status === 'CONNECTED' &&
                        !excluded.has(String(a.id)) &&
                        !getAccountQuotaStatus(a, now).quotaExhausted,
                );
                const hasStarters =
                    rows.some((a: any) => String(a?.provider) === 'KILO_CODE') &&
                    rows.some((a: any) => String(a?.provider) === 'OPENCODE');
                if (!hasConnectedHealthy && !hasStarters) {
                    const mutated = await ensureDefaultStarterAgents(db, params.userId, scopedProjectId, rows);
                    if (mutated) rows = await fetchAccounts();
                }
                return rows;
            },
            { l1CapSec: 6 },
        );
    } else {
        allAccounts = await fetchAccounts();
    }

    const connectedAccounts = allAccounts.filter((a) => a && a.status === 'CONNECTED');

    const candidates = connectedAccounts.filter((a) => a && a.status === 'CONNECTED' && !excluded.has(String(a.id)));
    if (candidates.length === 0) {
        throw new VideoAgentError(
            409,
            'AGENT_NOT_CONNECTED',
            'Please connect an AI CLI engine in this project (Configure CLI Agents or AI Studio) before creating a video.'
        );
    }

    const healthy = candidates.filter((a) => !getAccountQuotaStatus(a, now).quotaExhausted);
    if (healthy.length === 0) {
        const primary =
            (params.preferredProvider && candidates.find((a) => a.provider === params.preferredProvider)) ||
            candidates.find((a) => a.isDefault) ||
            candidates[0];
        const quotaState = getAccountQuotaStatus(primary, now);
        const providerName = getProviderDisplayName(primary.provider as VideoAgentProvider);
        const onlyFreeModelsExhausted = candidates.every((c) => c.authMode === 'free_tier');
        if (onlyFreeModelsExhausted) {
            throw new VideoAgentError(
                429,
                'AGENT_QUOTA_REACHED',
                'Free AI model credits are exhausted for now. Please connect your own AI account to continue.'
            );
        }
        const waitText = quotaState.quotaRemainingSeconds
            ? ` Resets in ${formatDurationWait(quotaState.quotaRemainingSeconds * 1000)}.`
            : '';
        throw new VideoAgentError(
            429,
            'AGENT_QUOTA_REACHED',
            `${providerName} credits are exhausted for this linked account.${waitText} Connect another CLI engine or try again once quota resets.`
        );
    }

    const sortByPriority = (list: any[]) =>
        [...list].sort((a, b) => {
            if (Boolean(a.isDefault) !== Boolean(b.isDefault)) return a.isDefault ? -1 : 1;
            return providerPriorityRank(String(a.provider)) - providerPriorityRank(String(b.provider));
        });

    if (params.preferredProvider) {
        const exact = healthy.find((a) => a.provider === params.preferredProvider);
        if (exact) {
            return { account: exact, switchedFrom: null };
        }
        // Preferred provider is exhausted or disconnected — automatically switch to best healthy connected provider in this project.
        const fallback = sortByPriority(healthy)[0];
        return { account: fallback, switchedFrom: params.preferredProvider };
    }

    const best = sortByPriority(healthy)[0];
    return { account: best, switchedFrom: null };
}

export async function createRenderJob(params: {
    userId: string;
    provider?: VideoAgentProvider;
    prompt: string;
    instructions?: Record<string, unknown>;
    sourceAssetUrls?: string[];
    projectId?: string | null;
    calendarPieceId?: string | null;
    parentJobId?: string | null;
    styleId?: string | null;
    skipBillingRecheck?: boolean;
    activeExtraProjectsCount?: number;
}) {
    const rawPrompt = String(params.prompt || '').trim();
    const rawMode = String((params.instructions as any)?.inputMode || '').toLowerCase().trim();
    const rawSourceAssets = Array.isArray((params.instructions as any)?.sourceAssets)
        ? ((params.instructions as any).sourceAssets as any[])
        : [];
    const effectivePrompt = rawPrompt.length >= 5
        ? rawPrompt
        : rawMode === 'voice' || rawMode === 'audio' || rawSourceAssets.some((a) => String(a?.category || '') === 'audio')
            ? 'Create crisp 2D animated visuals, kinetic typography captions, and motion cards synced accurately to my uploaded voiceover audio.'
            : rawMode === 'video' || rawSourceAssets.some((a) => String(a?.category || '') === 'video')
                ? 'Enhance my attached video clip with crisp 2D motion graphics, dynamic hook framing, animated visual callout cards, and synchronized high-contrast captions while keeping my spoken voice clear.'
                : rawPrompt;

    const prompt = assertVideoOnlyPrompt(effectivePrompt, {
        isRevision: Boolean(params.parentJobId),
        hasConfigChanges:
            Boolean(params.parentJobId) &&
            Array.isArray((params.instructions as any)?.revisionPlan?.changedFields) &&
            ((params.instructions as any).revisionPlan.changedFields as unknown[]).length > 0,
    });

    const rawInstructionsObj =
        params.instructions && typeof params.instructions === 'object' ? { ...params.instructions } : {};
    if (rawMode === 'audio') {
        rawInstructionsObj.inputMode = 'voice';
    }
    if ((rawInstructionsObj.inputMode === 'video' || rawMode === 'video') && !rawInstructionsObj.aspectRatio) {
        rawInstructionsObj.aspectRatio = 'original';
    }
    const effectiveInstructionsInput = applyRecreateReferenceIntent(
        prompt,
        rawInstructionsObj,
        (params.instructions as any)?.sourceAssets,
    );

    const { instructions: validatedInstructions, assets: validatedAssets } = validateJobInstructionsAndAssets({
        userId: params.userId,
        instructions: effectiveInstructionsInput,
        sourceAssets: (effectiveInstructionsInput as any)?.sourceAssets,
    });

    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);

    const resolvedSourceUrls = validatedAssets.length > 0
        ? validatedAssets.map((a) => a.url)
        : (Array.isArray(params.sourceAssetUrls) ? params.sourceAssetUrls.slice(0, 24).map(String) : []);
    const requestFingerprint = computeRenderRequestFingerprint({
        userId: params.userId,
        projectId: scopedProjectId || null,
        prompt,
        sourceAssetUrls: resolvedSourceUrls,
        inputMode: String((validatedInstructions as any)?.inputMode || ''),
        aspectRatio: String((validatedInstructions as any)?.aspectRatio || ''),
    });
    (validatedInstructions as any).requestFingerprint = requestFingerprint;

    const RUNNING_STATUSES = ['PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING'];
    const shouldLoadMemory = (validatedInstructions as any).usePersonalMemory !== false;

    // Run independent pre-flight checks in parallel BEFORE entering the atomic per-user transaction.
    const [, , globalQueued, preloadedEntitlements, preloadedLearning] = await Promise.all([
        validatedAssets.length > 0
            ? StudioLibraryService.assertLibraryAssetsReady(params.userId, validatedAssets.map((a) => a.key || a.url))
            : Promise.resolve(),
        scopedProjectId && !params.skipBillingRecheck
            ? assertProjectActiveForBilling(db, params.userId, scopedProjectId)
            : Promise.resolve(),
        typeof db.videoRenderJob?.count === 'function'
            ? getOrSetCacheJson<number>(
                  'va:global_queued:v1',
                  3,
                  () => db.videoRenderJob.count({ where: { status: 'QUEUED' } }).catch(() => 0),
                  { l1CapSec: 2 },
              ).catch(() => 0)
            : Promise.resolve(0),
        typeof params.activeExtraProjectsCount === 'number'
            ? Promise.resolve({ activeExtraProjectsCount: params.activeExtraProjectsCount })
            : getCachedProjectEntitlements(db, params.userId).catch(() => null),
        shouldLoadMemory
            ? loadProjectVideoContextAndMemory({ userId: params.userId, projectId: scopedProjectId }).catch(() => null)
            : Promise.resolve(null),
    ]);

    if (Number(globalQueued || 0) >= MAX_GLOBAL_QUEUED_RENDERS) {
        throw new VideoAgentError(
            429,
            'RENDER_QUEUE_BUSY',
            'Our render cluster queue is currently full. Please retry in a couple of minutes.',
        );
    }

    const useBrandIdentity = (validatedInstructions as any).useBrandIdentity !== false;
    if (preloadedLearning) {
        if (useBrandIdentity && (preloadedLearning.brandContext || preloadedLearning.learnedPreferencesMd)) {
            (validatedInstructions as any).projectContext = {
                ...(preloadedLearning.brandContext || { projectId: scopedProjectId }),
                useBrandIdentity: true,
                learnedPreferencesMd: preloadedLearning.learnedPreferencesMd,
                preferenceBullets: preloadedLearning.preferenceBullets,
                preferredVoiceId: preloadedLearning.preferredVoiceId,
                preferredAspectRatio: preloadedLearning.preferredAspectRatio,
                preferredStyleName: preloadedLearning.preferredStyleName,
            };
        } else if (!useBrandIdentity) {
            (validatedInstructions as any).projectContext = {
                projectId: scopedProjectId,
                ...(preloadedLearning.brandContext?.projectName ? { projectName: preloadedLearning.brandContext.projectName } : {}),
                useBrandIdentity: false,
            };
        }
        if (
            useBrandIdentity &&
            !params.styleId &&
            !(validatedInstructions as any).editingStyle &&
            preloadedLearning.learnedPreferencesMd &&
            !(validatedInstructions as any).personalStyleMemory
        ) {
            (validatedInstructions as any).personalStyleMemory = preloadedLearning.learnedPreferencesMd;
        }
    } else if (!useBrandIdentity) {
        (validatedInstructions as any).projectContext = {
            projectId: scopedProjectId,
            useBrandIdentity: false,
        };
    }

    let reusableFailedJob: any = null;
    if (!params.parentJobId && params.calendarPieceId && typeof db.videoRenderJob?.findFirst === 'function') {
        const existingCalendarJob = await db.videoRenderJob
            .findFirst({
                where: {
                    userId: params.userId,
                    calendarPieceId: params.calendarPieceId,
                    status: { in: [...ACTIVE_JOB_STATUSES, 'COMPLETED'] },
                },
                orderBy: { queuedAt: 'desc' },
                select: { id: true, status: true, outputVideoUrl: true },
            })
            .catch(() => null);
        if (existingCalendarJob) {
            throw new VideoAgentError(
                409,
                'VIDEO_ALREADY_EXISTS',
                'A video is already created for this calendar item. Edit the existing video or delete it first to recreate.',
                {
                    existingJobId: existingCalendarJob.id,
                    existingStatus: existingCalendarJob.status,
                    calendarPieceId: params.calendarPieceId,
                }
            );
        }
        reusableFailedJob = await db.videoRenderJob
            .findFirst({
                where: {
                    userId: params.userId,
                    calendarPieceId: params.calendarPieceId,
                    status: { in: ['FAILED', 'CANCELLED'] },
                },
                orderBy: { queuedAt: 'desc' },
                select: { id: true, status: true },
            })
            .catch(() => null);
    }

    if (reusableFailedJob?.id && typeof db.videoRenderJob?.update === 'function') {
        return resumeRenderJob({
            userId: params.userId,
            jobId: String(reusableFailedJob.id),
            projectId: scopedProjectId || null,
            provider: params.provider,
            prompt,
        });
    }

    let effectiveConcurrencyLimit = MAX_CONCURRENT_ACTIVE_JOBS_PER_USER;
    if (preloadedEntitlements) {
        effectiveConcurrencyLimit = Math.min(2 + preloadedEntitlements.activeExtraProjectsCount, 5);
    }

    const sortedTargetUrls = [...resolvedSourceUrls].map((u) => String(u).trim()).filter(Boolean).sort();
    const normalizedTargetPrompt = prompt.trim().toLowerCase().replace(/\s+/g, ' ');
    const isMatchingJob = (c: any) => {
        const cIns = c?.instructions && typeof c.instructions === 'object' ? (c.instructions as Record<string, any>) : {};
        if (typeof cIns.requestFingerprint === 'string' && cIns.requestFingerprint === requestFingerprint) {
            return true;
        }
        const cPrompt = String(c?.prompt || '').trim().toLowerCase().replace(/\s+/g, ' ');
        const cUrls = Array.isArray(c?.sourceAssetUrls)
            ? [...c.sourceAssetUrls].map((u: any) => String(u || '').trim()).filter(Boolean).sort()
            : [];
        return (
            cPrompt === normalizedTargetPrompt &&
            JSON.stringify(cUrls) === JSON.stringify(sortedTargetUrls) &&
            String(c?.projectId || '') === scopedProjectId
        );
    };

    const txOutcome: any = await withAtomicUserTransaction(db, params.userId, async (txDb) => {
        const jobModel = txDb.videoRenderJob || db.videoRenderJob;
        let runningCount = 0;
        let queuedCount = 0;
        let projectRunningCount = 0;
        let projectQueuedCount = 0;

        if (typeof jobModel?.findMany === 'function') {
            const runningSet = new Set(RUNNING_STATUSES);
            const activeOrDoneSet = new Set<string>([...ACTIVE_JOB_STATUSES, 'COMPLETED']);
            const userJobs: any[] = await jobModel
                .findMany({
                    where: {
                        userId: params.userId,
                        OR: [
                            { status: { in: [...RUNNING_STATUSES, 'QUEUED'] } },
                            {
                                projectId: scopedProjectId || null,
                                status: { in: [...ACTIVE_JOB_STATUSES, 'COMPLETED', 'FAILED', 'CANCELLED'] },
                            },
                        ],
                    },
                    orderBy: { queuedAt: 'desc' },
                    take: 65,
                    select: {
                        id: true,
                        status: true,
                        prompt: true,
                        sourceAssetUrls: true,
                        instructions: true,
                        projectId: true,
                        parentJobId: true,
                    },
                })
                .catch(() => []);

            if (!params.parentJobId && !params.calendarPieceId) {
                const hit = userJobs.find(
                    (c: any) =>
                        activeOrDoneSet.has(String(c?.status)) &&
                        normalizeProjectId(c?.projectId) === scopedProjectId &&
                        isMatchingJob(c),
                );
                if (hit) {
                    throw new VideoAgentError(
                        409,
                        'VIDEO_ALREADY_EXISTS',
                        'This video is already created. Edit the existing video or delete it before creating a new one.',
                        { existingJobId: hit.id, existingStatus: hit.status },
                    );
                }

                const failedMatch = userJobs.find(
                    (c: any) =>
                        !c?.parentJobId &&
                        (c?.status === 'FAILED' || c?.status === 'CANCELLED') &&
                        normalizeProjectId(c?.projectId) === scopedProjectId &&
                        isMatchingJob(c),
                );
                if (failedMatch?.id && typeof db.videoRenderJob?.update === 'function') {
                    return { __reuseJobId: String(failedMatch.id) };
                }
            }

            for (const row of userJobs) {
                const st = String(row?.status || '');
                const sameProject = scopedProjectId && normalizeProjectId(row?.projectId) === scopedProjectId;
                if (runningSet.has(st)) {
                    runningCount += 1;
                    if (sameProject) projectRunningCount += 1;
                } else if (st === 'QUEUED') {
                    queuedCount += 1;
                    if (sameProject) projectQueuedCount += 1;
                }
            }
        } else {
            [runningCount, queuedCount, projectRunningCount, projectQueuedCount] = await Promise.all([
                jobModel.count({
                    where: { userId: params.userId, status: { in: RUNNING_STATUSES } },
                }),
                jobModel.count({
                    where: { userId: params.userId, status: 'QUEUED' },
                }),
                scopedProjectId
                    ? jobModel.count({
                          where: { userId: params.userId, projectId: scopedProjectId, status: { in: RUNNING_STATUSES } },
                      })
                    : Promise.resolve(0),
                scopedProjectId
                    ? jobModel.count({
                          where: { userId: params.userId, projectId: scopedProjectId, status: 'QUEUED' },
                      })
                    : Promise.resolve(0),
            ]);
        }
        const totalInFlight = Number(runningCount || 0) + Number(queuedCount || 0);
        if (totalInFlight >= MAX_PENDING_QUEUE_PER_USER) {
            throw new VideoAgentError(
                429,
                'TOO_MANY_PENDING_JOBS',
                `You already have ${totalInFlight} videos queued. Wait for some pending renders to finish first.`
            );
        }

        const { account, switchedFrom } = await selectBestProjectAgentAccount(txDb, {
            userId: params.userId,
            projectId: scopedProjectId,
            preferredProvider: params.provider,
        });

        const projectBusy = Number(projectRunningCount || 0) > 0 || Number(projectQueuedCount || 0) > 0;
        const queuePosition = scopedProjectId
            ? Number(projectQueuedCount || 0) + 1
            : Number(queuedCount || 0) + 1;
        const switchNote = switchedFrom
            ? ` (auto-switched from ${getProviderDisplayName(switchedFrom)} to ${getProviderDisplayName(account.provider as VideoAgentProvider)})`
            : '';
        const initialProgressMessage = projectBusy
            ? `Pending (#${queuePosition})${switchNote} — waiting for current video in this project...`
            : totalInFlight >= effectiveConcurrencyLimit || Number(queuedCount || 0) > 0
                ? `Pending (#${queuePosition})${switchNote} — waiting for current renders to finish...`
                : `Queued to start${switchNote}...`;

        if (switchedFrom) {
            (validatedInstructions as any).autoSelectedFallback = {
                requestedProvider: switchedFrom,
                selectedProvider: account.provider,
                at: new Date().toISOString(),
            };
        }

        if (params.parentJobId) {
            const parent = await jobModel.findFirst({
                where: {
                    id: params.parentJobId,
                    userId: params.userId,
                },
                select: { id: true, projectId: true },
            });
            if (!parent || normalizeProjectId(parent.projectId) !== scopedProjectId) {
                throw new VideoAgentError(404, 'PARENT_JOB_NOT_FOUND', 'Original render job not found in this project.');
            }
        }

        return jobModel.create({
            data: {
                userId: params.userId,
                agentAccountId: account.id,
                provider: account.provider,
                parentJobId: params.parentJobId || null,
                styleId: params.styleId || null,
                projectId: params.projectId || null,
                calendarPieceId: params.calendarPieceId || null,
                prompt,
                instructions: validatedInstructions,
                sourceAssetUrls: validatedAssets.length > 0
                    ? validatedAssets.map((a) => a.url)
                    : (Array.isArray(params.sourceAssetUrls) ? params.sourceAssetUrls.slice(0, 24) : []),
                status: 'QUEUED',
                progressPercent: 0,
                progressMessage: initialProgressMessage,
            },
        });
    });

    if (txOutcome?.__reuseJobId) {
        return resumeRenderJob({
            userId: params.userId,
            jobId: String(txOutcome.__reuseJobId),
            projectId: scopedProjectId || null,
            provider: params.provider,
            prompt,
        });
    }

    const job = txOutcome;
    await enqueueRenderJobId(job.id);
    await bumpNamespaceVersion(`va_jobs:${params.userId}`);
    const etaMap = job.status === 'QUEUED' ? await computeLiveQueueEtasForDb(db).catch(() => null) : null;
    return toPublicJob(job, etaMap?.get(String(job.id)) ?? null);
}

function extractPublicFailureReason(row: any): string | null {
    const status = String(row?.status || '').toUpperCase();
    if (status && status !== 'FAILED' && status !== 'CANCELLED') {
        return null;
    }
    const rawMsg = typeof row?.errorMessage === 'string' ? row.errorMessage.trim() : '';
    const isGeneric =
        !rawMsg ||
        rawMsg === 'Could not finish creating your video. Tap Continue to resume.' ||
        rawMsg === 'Paused. Tap Continue to resume.';
    const snippet = typeof row?.logsSnippet === 'string' ? row.logsSnippet.trim() : '';
    if (!isGeneric) return rawMsg;
    if (!snippet) return rawMsg || null;

    const cleaned = snippet
        .replace(/https?:\/\/[^\s]*keys\/[^\s]*/gi, '[redacted-key-url]')
        .replace(/sk-[A-Za-z0-9_-]{12,}/g, '[redacted-key]')
        .replace(/\r/g, '');
    const lower = cleaned.toLowerCase();
    if (lower.includes('cli-native') || lower.includes('failed to map segment from shared object')) {
        return 'CLI native addon could not load inside sandbox (/tmp noexec). Retry on updated worker or switch AI model.';
    }
    if (lower.includes('spawn ffmpeg enoent')) {
        return 'FFmpeg binary was unavailable on the worker while finalizing HLS/MP4 media.';
    }
    if (lower.includes('exit 124') || lower.includes('timed out')) {
        return 'Render timed out after reaching sandbox time limit. Tap Continue to resume from your saved checkpoint.';
    }
    const lines = cleaned
        .split('\n')
        .map((l) => l.trim())
        .filter(
            (l) =>
                l &&
                !/^=+$/.test(l) &&
                !/^>/.test(l) &&
                !/^at\s+/.test(l) &&
                !/^\[render-final\]\s*Completed\b/i.test(l) &&
                !/^\[enhance-media\]\s*Post-render/i.test(l)
        );
    const priorityLine =
        lines.find((l) => /^(?:error|failed|fatal|exception|unprocess|remotion|ffmpeg|agent_no_output)/i.test(l)) ||
        lines[lines.length - 1] ||
        lines[0];
    const summary = (priorityLine || rawMsg)
        .replace(/^Sandbox render failed\s*\([^)]*\)\s*:\s*/i, '')
        .replace(/^Error:\s*/i, '')
        .trim();
    return summary ? summary.slice(0, 420) : rawMsg || null;
}

export function toPublicJob(row: any, queueEta?: LiveQueueEtaEntry | null) {
    const ins = row?.instructions && typeof row.instructions === 'object' ? (row.instructions as Record<string, any>) : {};
    const socialCopy = ins.generatedSocialCopy && typeof ins.generatedSocialCopy === 'object' ? ins.generatedSocialCopy : null;
    const socialTitle =
        typeof socialCopy?.title === 'string' &&
        socialCopy.title.trim() &&
        !isRenderDirectiveText(socialCopy.title)
            ? socialCopy.title.trim()
            : null;
    const socialCaption =
        typeof socialCopy?.caption === 'string' &&
        socialCopy.caption.trim() &&
        !isRenderDirectiveText(socialCopy.caption)
            ? socialCopy.caption.trim()
            : null;
    const revisionPlan = ins.revisionPlan && typeof ins.revisionPlan === 'object' ? ins.revisionPlan : null;
    const editSummary =
        row.parentJobId || revisionPlan
            ? {
                  tier: typeof revisionPlan?.tier === 'string' ? revisionPlan.tier : 'layer_update',
                  changedFields: Array.isArray(revisionPlan?.changedFields)
                      ? revisionPlan.changedFields.map(String)
                      : [],
                  revisionPrompt:
                      typeof ins.revisionPrompt === 'string' && ins.revisionPrompt.trim()
                          ? ins.revisionPrompt.trim()
                          : row.prompt,
              }
            : null;
    return {
        id: row.id,
        provider: row.provider,
        parentJobId: row.parentJobId || null,
        rootJobId: typeof ins.rootJobId === 'string' && ins.rootJobId.trim() ? ins.rootJobId.trim() : (row.parentJobId || row.id),
        rootPrompt:
            typeof ins.rootPrompt === 'string' && ins.rootPrompt.trim()
                ? ins.rootPrompt.trim()
                : row.prompt,
        styleId: row.styleId || null,
        projectId: row.projectId || null,
        calendarPieceId: row.calendarPieceId || null,
        prompt: row.prompt,
        jobType: typeof ins.jobType === 'string' ? ins.jobType : null,
        captionEditorOutputs: ins.captionEditorOutputs && typeof ins.captionEditorOutputs === 'object' ? ins.captionEditorOutputs : null,
        instructions: row.instructions || {},
        socialTitle,
        socialCaption,
        status: row.status,
        progressPercent: Number(row.progressPercent || 0),
        progressMessage:
            row.status === 'QUEUED' && queueEta?.queueLabel
                ? queueEta.queueLabel
                : (row.progressMessage || null),
        queuePosition: row.status === 'QUEUED' ? (queueEta?.queuePosition ?? null) : null,
        aheadCount: row.status === 'QUEUED' ? (queueEta?.aheadCount ?? null) : null,
        estimatedStartSec: row.status === 'QUEUED' ? (queueEta?.estimatedStartSec ?? null) : null,
        estimatedTotalSec: row.status === 'QUEUED' ? (queueEta?.estimatedTotalSec ?? null) : null,
        queueLabel: row.status === 'QUEUED' ? (queueEta?.queueLabel ?? null) : null,
        attemptCount: Number(row.attemptCount || 0),
        errorCode: row.status === 'FAILED' ? (row.errorCode || null) : null,
        errorMessage: row.status === 'FAILED' ? extractPublicFailureReason(row) : null,
        outputVideoUrl: row.outputVideoUrl || null,
        outputThumbnailUrl: row.outputThumbnailUrl || null,
        hasSourceBundle: Boolean(row.sourceBundleKey),
        durationMs: row.durationMs ?? null,
        computeDurationMs: row.computeDurationMs ?? null,
        fileSizeBytes: row.fileSizeBytes ?? null,
        isRevised: Boolean(row.parentJobId),
        revisionCount: Number(row?._count?.revisions ?? row?.revisionCount ?? 0),
        versionNumber: Number(row?.versionNumber || (row.parentJobId ? 2 : 1)),
        versionCount: Number(row?.versionCount || (row?._count?.revisions ? Number(row._count.revisions) + 1 : 1)),
        editSummary,
        versions: Array.isArray(row?.versions) ? row.versions : undefined,
        createdAt: row.queuedAt ? new Date(row.queuedAt).toISOString() : null,
        queuedAt: row.queuedAt ? new Date(row.queuedAt).toISOString() : null,
        startedAt: row.startedAt ? new Date(row.startedAt).toISOString() : null,
        completedAt: row.completedAt ? new Date(row.completedAt).toISOString() : null,
        updatedAt: row.updatedAt ? new Date(row.updatedAt).toISOString() : null,
    };
}

function buildRenderFamilyGroups(rows: any[]) {
    const byId = new Map<string, any>(rows.map((r) => [String(r.id), r]));
    const sameProject = (a: any, b: any) =>
        normalizeProjectId(a?.projectId) === normalizeProjectId(b?.projectId);
    const resolveRootId = (row: any): string => {
        const ins = row?.instructions && typeof row.instructions === 'object' ? row.instructions : {};
        if (typeof ins.rootJobId === 'string' && ins.rootJobId.trim()) {
            const explicitRoot = byId.get(ins.rootJobId.trim());
            if (explicitRoot && sameProject(row, explicitRoot)) {
                return ins.rootJobId.trim();
            }
        }
        let curr = row;
        const seen = new Set<string>();
        while (curr?.parentJobId && !seen.has(String(curr.id))) {
            seen.add(String(curr.id));
            const parent = byId.get(String(curr.parentJobId));
            if (!parent || !sameProject(row, parent)) break;
            curr = parent;
        }
        return String(curr?.id || row.id);
    };

    const families = new Map<string, any[]>();
    for (const r of rows) {
        const rootId = resolveRootId(r);
        const familyKey = `${normalizeProjectId(r?.projectId)}::${rootId}`;
        const list = families.get(familyKey) || [];
        list.push(r);
        families.set(familyKey, list);
    }

    const enrichedById = new Map<string, any>();
    const latestPerFamily: any[] = [];

    for (const [familyKey, members] of families.entries()) {
        const rootId = familyKey.split('::').slice(1).join('::');
        const chrono = [...members].sort((a, b) => {
            const ta = a.queuedAt ? new Date(a.queuedAt).getTime() : 0;
            const tb = b.queuedAt ? new Date(b.queuedAt).getTime() : 0;
            return ta !== tb ? ta - tb : String(a.id).localeCompare(String(b.id));
        });
        const rootRow = chrono[0];
        const total = chrono.length;
        const versionSummaries = chrono.map((m, idx) => {
            const mIns = m?.instructions && typeof m.instructions === 'object' ? m.instructions : {};
            const revPlan = mIns.revisionPlan && typeof mIns.revisionPlan === 'object' ? mIns.revisionPlan : null;
            return {
                id: String(m.id),
                parentJobId: m.parentJobId ? String(m.parentJobId) : null,
                rootJobId: rootId,
                versionNumber: idx + 1,
                isOriginal: idx === 0,
                isRevised: idx > 0,
                prompt: String(m.prompt || ''),
                editPrompt:
                    idx > 0
                        ? String(mIns.revisionPrompt || m.prompt || '')
                        : String(m.prompt || ''),
                changedFields: Array.isArray(revPlan?.changedFields) ? revPlan.changedFields.map(String) : [],
                tier: typeof revPlan?.tier === 'string' ? revPlan.tier : (idx === 0 ? 'original' : 'layer_update'),
                styleName: typeof mIns.style === 'string' ? mIns.style : null,
                voiceId: typeof mIns.voiceId === 'string' ? mIns.voiceId : null,
                aspectRatio: typeof mIns.aspectRatio === 'string' ? mIns.aspectRatio : null,
                provider: String(m.provider || 'ANTIGRAVITY'),
                status: String(m.status || 'COMPLETED'),
                progressPercent: Number(m.progressPercent || 0),
                progressMessage: m.progressMessage || null,
                outputVideoUrl: m.outputVideoUrl || null,
                outputThumbnailUrl: m.outputThumbnailUrl || null,
                durationMs: m.durationMs ?? null,
                fileSizeBytes: m.fileSizeBytes ?? null,
                createdAt: m.queuedAt ? new Date(m.queuedAt).toISOString() : null,
                completedAt: m.completedAt ? new Date(m.completedAt).toISOString() : null,
                updatedAt: m.updatedAt ? new Date(m.updatedAt).toISOString() : null,
            };
        });

        chrono.forEach((m, idx) => {
            const pub = toPublicJob({
                ...m,
                versionNumber: idx + 1,
                versionCount: total,
                instructions: {
                    ...(m.instructions && typeof m.instructions === 'object' ? m.instructions : {}),
                    rootJobId: rootId,
                    rootPrompt: String(rootRow?.prompt || m.prompt || ''),
                },
                versions: [...versionSummaries].reverse(),
            });
            pub.isRevised = total > 1 || Boolean(m.parentJobId);
            pub.revisionCount = Math.max(0, total - 1);
            enrichedById.set(String(m.id), pub);
        });

        const latestMember = chrono[chrono.length - 1];
        const latestPub = enrichedById.get(String(latestMember.id));
        if (latestPub) latestPerFamily.push(latestPub);
    }

    latestPerFamily.sort((a, b) => {
        const ta = a.queuedAt ? new Date(a.queuedAt).getTime() : 0;
        const tb = b.queuedAt ? new Date(b.queuedAt).getTime() : 0;
        return tb - ta;
    });

    return { enrichedById, latestPerFamily };
}

export async function listUserRenderJobs(params: {
    userId: string;
    projectId?: string | null;
    limit?: number;
    grouped?: boolean;
}) {
    const db = prisma as any;
    const take = Math.min(Math.max(Number(params.limit || 25), 1), 100);
    const scopedProjectId = normalizeProjectId(params.projectId);
    const grouped = Boolean(params.grouped);
    const ver = await getNamespaceVersion(`va_jobs:${params.userId}`);
    return getOrSetCacheJson(
        `va:jobs:list:v${ver}:${params.userId}:${scopedProjectId || 'all'}:${take}:${grouped ? 1 : 0}`,
        12,
        async () => {
            const fetchTake = grouped ? Math.max(take * 4, 100) : Math.max(take, 60);
            const rows: any[] = await db.videoRenderJob.findMany({
                where: scopedProjectId
                    ? { userId: params.userId, projectId: scopedProjectId }
                    : { userId: params.userId },
                include: { _count: { select: { revisions: true } } },
                orderBy: { queuedAt: 'desc' },
                take: fetchTake,
            });
            const hasQueued = rows.some((r) => r.status === 'QUEUED');
            const etaMap = hasQueued ? await computeLiveQueueEtasForDb(db) : new Map<string, LiveQueueEtaEntry>();
            const applyEta = (pub: any) => {
                if (!pub || pub.status !== 'QUEUED') return pub;
                const eta = etaMap.get(String(pub.id));
                if (!eta) return pub;
                return {
                    ...pub,
                    progressMessage: eta.queueLabel,
                    queuePosition: eta.queuePosition,
                    aheadCount: eta.aheadCount,
                    estimatedStartSec: eta.estimatedStartSec,
                    estimatedTotalSec: eta.estimatedTotalSec,
                    queueLabel: eta.queueLabel,
                };
            };
            const { enrichedById, latestPerFamily } = buildRenderFamilyGroups(rows);
            if (grouped) {
                return latestPerFamily.slice(0, take).map(applyEta);
            }
            return rows.slice(0, take).map((r) => applyEta(enrichedById.get(String(r.id)) || toPublicJob(r)));
        },
        { l1CapSec: 4 },
    );
}

export async function getJobVersionHistory(params: {
    userId: string;
    jobId: string;
    projectId?: string | null;
}) {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const rows: any[] = await db.videoRenderJob.findMany({
        where: scopedProjectId
            ? { userId: params.userId, projectId: scopedProjectId }
            : { userId: params.userId },
        include: { _count: { select: { revisions: true } } },
        orderBy: { queuedAt: 'desc' },
        take: 200,
    });
    const { enrichedById } = buildRenderFamilyGroups(rows);
    const found = enrichedById.get(params.jobId);
    if (!found) {
        throw new VideoAgentError(404, 'JOB_NOT_FOUND', 'Render job not found.');
    }
    return {
        rootJobId: found.rootJobId,
        rootPrompt: found.rootPrompt,
        versionCount: found.versionCount,
        versions: found.versions || [],
    };
}

export async function getUserRenderJob(params: {
    userId: string;
    jobId: string;
    projectId?: string | null;
}) {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const row = await db.videoRenderJob.findFirst({
        where: {
            id: params.jobId,
            userId: params.userId,
            ...(scopedProjectId ? { projectId: scopedProjectId } : {}),
        },
        include: { _count: { select: { revisions: true } } },
    });
    if (!row || (params.projectId !== undefined && normalizeProjectId(row.projectId) !== scopedProjectId)) {
        throw new VideoAgentError(404, 'JOB_NOT_FOUND', 'Render job not found.');
    }
    const etaMap = row.status === 'QUEUED' ? await computeLiveQueueEtasForDb(db) : null;
    return toPublicJob(row, etaMap?.get(String(row.id)) ?? null);
}

export async function cancelUserRenderJob(params: {
    userId: string;
    jobId: string;
    projectId?: string | null;
}) {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const row = await db.videoRenderJob.findFirst({
        where: {
            id: params.jobId,
            userId: params.userId,
            ...(scopedProjectId ? { projectId: scopedProjectId } : {}),
        },
    });
    if (!row || (params.projectId !== undefined && normalizeProjectId(row.projectId) !== scopedProjectId)) {
        throw new VideoAgentError(404, 'JOB_NOT_FOUND', 'Render job not found.');
    }
    if (['COMPLETED', 'FAILED', 'CANCELLED'].includes(String(row.status))) {
        return toPublicJob(row);
    }
    const updated = await db.videoRenderJob.update({
        where: { id: row.id },
        data: {
            status: 'CANCELLED',
            progressMessage: 'Cancelled by user.',
            completedAt: new Date(),
        },
    });
    // Wake worker immediately so any next pending job in this project can start without waiting.
    const nextQueued = await db.videoRenderJob
        .findFirst({
            where: {
                userId: params.userId,
                ...(scopedProjectId ? { projectId: scopedProjectId } : {}),
                status: 'QUEUED',
            },
            orderBy: { queuedAt: 'asc' },
            select: { id: true },
        })
        .catch(() => null);
    if (nextQueued?.id) {
        await enqueueRenderJobId(String(nextQueued.id));
    }
    await bumpNamespaceVersion(`va_jobs:${params.userId}`);
    return toPublicJob(updated);
}

const ACTIVE_JOB_STATUSES = [
    'QUEUED',
    'PREPARING_SANDBOX',
    'PLANNING',
    'GENERATING_SCENES',
    'RENDERING',
    'UPLOADING',
];

async function isR2AssetReferencedElsewhere(params: {
    db: any;
    r2Key: string;
    publicUrl?: string | null;
    excludeJobId?: string;
    excludeJobIds?: string[];
}): Promise<boolean> {
    const { db, r2Key, publicUrl, excludeJobId, excludeJobIds } = params;
    const excluded = excludeJobIds?.length
        ? excludeJobIds
        : excludeJobId
          ? [excludeJobId]
          : [];
    const jobRef = await db.videoRenderJob
        .findFirst({
            where: {
                ...(excluded.length ? { id: { notIn: excluded } } : {}),
                OR: [
                    { outputVideoKey: r2Key },
                    { outputThumbnailKey: r2Key },
                    { sourceBundleKey: r2Key },
                ],
            },
            select: { id: true },
        })
        .catch(() => null);
    if (jobRef) return true;

    const urlsToCheck = [publicUrl].filter((u): u is string => Boolean(u && u.trim()));
    if (urlsToCheck.length > 0 && db.socialPost?.findFirst) {
        const postRef = await db.socialPost
            .findFirst({
                where: {
                    OR: [
                        { finalVideoUrl: { in: urlsToCheck } },
                        { thumbnailUrl: { in: urlsToCheck } },
                    ],
                },
                select: { id: true },
            })
            .catch(() => null);
        if (postRef) return true;
    }

    if (urlsToCheck.length > 0 && db.calendarContentPiece?.findFirst) {
        const pieceRef = await db.calendarContentPiece
            .findFirst({
                where: {
                    OR: [
                        { finalVideoUrl: { in: urlsToCheck } },
                        { thumbnailUrl: { in: urlsToCheck } },
                    ],
                },
                select: { id: true },
            })
            .catch(() => null);
        if (pieceRef) return true;
    }

    return false;
}

export async function deleteUserRenderJob(params: {
    userId: string;
    jobId: string;
    projectId?: string | null;
    deleteFamily?: boolean;
}) {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const row = await db.videoRenderJob.findFirst({
        where: {
            id: params.jobId,
            userId: params.userId,
        },
    });
    if (!row) {
        throw new VideoAgentError(404, 'JOB_NOT_FOUND', 'Render job not found.');
    }
    const rowProjectId = normalizeProjectId(row.projectId);
    if (scopedProjectId && rowProjectId && rowProjectId !== scopedProjectId) {
        throw new VideoAgentError(404, 'JOB_NOT_FOUND', 'Render job not found.');
    }

    let targets: any[] = [row];
    if (params.deleteFamily) {
        const userRows: any[] = await db.videoRenderJob
            .findMany({
                where: {
                    userId: params.userId,
                    ...(rowProjectId ? { projectId: rowProjectId } : {}),
                },
                select: {
                    id: true,
                    parentJobId: true,
                    calendarPieceId: true,
                    status: true,
                    outputVideoKey: true,
                    outputVideoUrl: true,
                    outputThumbnailKey: true,
                    outputThumbnailUrl: true,
                    sourceBundleKey: true,
                    instructions: true,
                },
            })
            .catch(() => [row]);

        if (Array.isArray(userRows) && userRows.length > 0) {
            const byId = new Map<string, any>();
            for (const item of userRows) {
                if (item?.id) byId.set(String(item.id), item);
            }
            if (!byId.has(String(row.id))) byId.set(String(row.id), row);

            const resolveRoot = (startId: string): string => {
                let curr = byId.get(startId);
                const seen = new Set<string>([startId]);
                while (curr?.parentJobId && byId.has(String(curr.parentJobId)) && !seen.has(String(curr.parentJobId))) {
                    seen.add(String(curr.parentJobId));
                    curr = byId.get(String(curr.parentJobId));
                }
                if (curr?.id) return String(curr.id);
                const insRoot =
                    curr?.instructions && typeof curr.instructions === 'object'
                        ? String(curr.instructions.rootJobId || '')
                        : '';
                return insRoot || startId;
            };

            const targetRoot = resolveRoot(String(row.id));
            const matched = userRows.filter((item) => {
                const itemId = String(item.id);
                if (itemId === String(row.id)) return true;
                if (resolveRoot(itemId) === targetRoot) return true;
                const insRoot =
                    item?.instructions && typeof item.instructions === 'object'
                        ? String(item.instructions.rootJobId || '')
                        : '';
                return Boolean(insRoot && insRoot === targetRoot);
            });
            if (matched.length > 0) {
                targets = matched;
            }
        }
    }

    const targetIds = targets.map((t) => String(t.id));
    if (targets.some((t) => ACTIVE_JOB_STATUSES.includes(String(t.status)))) {
        throw new VideoAgentError(
            409,
            'JOB_ACTIVE',
            'Cannot delete an active rendering job. Cancel it first.'
        );
    }

    const skippedSharedKeys: string[] = [];
    if (isR2Configured()) {
        const seenKeys = new Set<string>();
        const candidates: Array<{ key: string; url: string | null }> = [];
        for (const t of targets) {
            for (const entry of [
                t.outputVideoKey
                    ? { key: String(t.outputVideoKey), url: t.outputVideoUrl ? String(t.outputVideoUrl) : null }
                    : null,
                t.outputThumbnailKey
                    ? { key: String(t.outputThumbnailKey), url: t.outputThumbnailUrl ? String(t.outputThumbnailUrl) : null }
                    : null,
                t.sourceBundleKey ? { key: String(t.sourceBundleKey), url: null } : null,
            ]) {
                if (entry && !seenKeys.has(entry.key)) {
                    seenKeys.add(entry.key);
                    candidates.push(entry);
                }
            }
        }

        for (const item of candidates) {
            const referenced = await isR2AssetReferencedElsewhere({
                db,
                r2Key: item.key,
                publicUrl: item.url,
                excludeJobIds: targetIds,
            });
            if (referenced) {
                skippedSharedKeys.push(item.key);
            } else {
                await deleteObjectFromR2(item.key).catch(() => {});
            }
        }
    }

    if (typeof db.videoRenderJob.deleteMany === 'function' && targetIds.length > 1) {
        // Break parent pointers first inside family before deleteMany to guarantee zero self-FK constraint errors
        if (typeof db.videoRenderJob.updateMany === 'function') {
            await db.videoRenderJob
                .updateMany({
                    where: { id: { in: targetIds }, userId: params.userId },
                    data: { parentJobId: null },
                })
                .catch(() => {});
        }
        await db.videoRenderJob.deleteMany({
            where: { id: { in: targetIds }, userId: params.userId },
        });
    } else {
        await db.videoRenderJob.delete({ where: { id: row.id } });
    }

    for (const t of targets) {
        if (t.calendarPieceId && typeof db.calendarContentPiece?.updateMany === 'function') {
            await db.calendarContentPiece
                .updateMany({
                    where: {
                        id: t.calendarPieceId,
                        userId: params.userId,
                        ...(t.outputVideoUrl ? { finalVideoUrl: String(t.outputVideoUrl) } : {}),
                    },
                    data: { finalVideoUrl: null, status: 'planned' },
                })
                .catch(() => {});
        }
    }
    if (typeof db.videoCalendarAutomation?.updateMany === 'function') {
        await db.videoCalendarAutomation
            .updateMany({
                where: { userId: params.userId, renderJobId: { in: targetIds } },
                data: { renderJobId: null },
            })
            .catch(() => {});
    }
    if (typeof db.sharedLink?.deleteMany === 'function') {
        await db.sharedLink
            .deleteMany({
                where: { userId: params.userId, targetType: 'video_render', targetId: { in: targetIds } },
            })
            .catch(() => {});
    }
    return { deleted: true, id: row.id, deletedIds: targetIds, skippedSharedKeys };
}

export async function deleteUserJobCheckpoint(params: {
    userId: string;
    jobId: string;
    projectId?: string | null;
}) {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const row = await db.videoRenderJob.findFirst({
        where: {
            id: params.jobId,
            userId: params.userId,
            ...(scopedProjectId ? { projectId: scopedProjectId } : {}),
        },
    });
    if (!row || (params.projectId !== undefined && normalizeProjectId(row.projectId) !== scopedProjectId)) {
        throw new VideoAgentError(404, 'JOB_NOT_FOUND', 'Render job not found.');
    }
    if (ACTIVE_JOB_STATUSES.includes(String(row.status))) {
        throw new VideoAgentError(
            409,
            'JOB_ACTIVE',
            'Cannot delete checkpoint while this job is actively rendering.'
        );
    }
    if (!row.sourceBundleKey) {
        return { deleted: false, id: row.id, skippedShared: false };
    }

    const bundleKey = String(row.sourceBundleKey);
    let skippedShared = false;
    const activeChild = await db.videoRenderJob
        .findFirst({
            where: {
                parentJobId: row.id,
                status: { in: ACTIVE_JOB_STATUSES },
            },
            select: { id: true },
        })
        .catch(() => null);
    const referencedElsewhere =
        Boolean(activeChild) ||
        (await isR2AssetReferencedElsewhere({
            db,
            r2Key: bundleKey,
            excludeJobId: row.id,
        }));

    if (referencedElsewhere) {
        skippedShared = true;
    } else if (isR2Configured()) {
        await deleteObjectFromR2(bundleKey).catch(() => {});
    }

    await db.videoRenderJob.update({
        where: { id: row.id },
        data: { sourceBundleKey: null },
    });
    return { deleted: true, id: row.id, skippedShared };
}

export async function batchDeleteUserRenderItems(params: {
    userId: string;
    jobIds: string[];
    target: 'history' | 'checkpoints';
    projectId?: string | null;
}) {
    const uniqueIds = Array.from(new Set((params.jobIds || []).map((s) => String(s).trim()).filter(Boolean))).slice(0, 100);
    const scopedProjectId = params.projectId !== undefined ? normalizeProjectId(params.projectId) : undefined;
    const deletedIds: string[] = [];
    const skippedActiveIds: string[] = [];
    const skippedSharedKeys: string[] = [];

    for (const jobId of uniqueIds) {
        try {
            if (params.target === 'checkpoints') {
                const res = await deleteUserJobCheckpoint({
                    userId: params.userId,
                    jobId,
                    projectId: scopedProjectId,
                });
                if (res.deleted) deletedIds.push(jobId);
                if (res.skippedShared) skippedSharedKeys.push(jobId);
            } else {
                const res = await deleteUserRenderJob({
                    userId: params.userId,
                    jobId,
                    projectId: scopedProjectId,
                });
                deletedIds.push(jobId);
                if (res.skippedSharedKeys.length > 0) skippedSharedKeys.push(...res.skippedSharedKeys);
            }
        } catch (err: any) {
            if (err?.code === 'JOB_ACTIVE') {
                skippedActiveIds.push(jobId);
            } else if (err?.code !== 'JOB_NOT_FOUND') {
                throw err;
            }
        }
    }

    return {
        deletedIds,
        skippedActiveIds,
        skippedSharedCount: skippedSharedKeys.length,
    };
}

export async function resumeRenderJob(params: {
    userId: string;
    jobId: string;
    projectId?: string | null;
    provider?: VideoAgentProvider;
    prompt?: string;
}) {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const prev = await db.videoRenderJob.findFirst({
        where: {
            id: params.jobId,
            userId: params.userId,
            ...(scopedProjectId ? { projectId: scopedProjectId } : {}),
        },
    });
    if (!prev) {
        throw new VideoAgentError(404, 'JOB_NOT_FOUND', 'Original render job not found.');
    }
    if (typeof db.videoRenderJob?.findFirst === 'function') {
        const activeChild = await db.videoRenderJob
            .findFirst({
                where: {
                    userId: params.userId,
                    parentJobId: prev.id,
                    status: { in: ACTIVE_JOB_STATUSES },
                },
                select: { id: true, status: true },
            })
            .catch(() => null);
        if (activeChild) {
            throw new VideoAgentError(
                409,
                'REVISION_IN_PROGRESS',
                'An edit for this video is already rendering. Wait for it to finish before submitting another edit.',
                { existingJobId: activeChild.id, existingStatus: activeChild.status }
            );
        }
    }
    if (['QUEUED', 'PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING'].includes(String(prev.status))) {
        throw new VideoAgentError(409, 'JOB_ALREADY_ACTIVE', 'This render job is still active.');
    }
    if (String(prev.status) === 'COMPLETED') {
        throw new VideoAgentError(
            409,
            'VIDEO_ALREADY_EXISTS',
            'This video is already completed. Edit it using Revise or delete it before recreating.',
            { existingJobId: prev.id, existingStatus: prev.status }
        );
    }

    const prevInstructions =
        prev.instructions && typeof prev.instructions === 'object'
            ? { ...(prev.instructions as Record<string, unknown>) }
            : {};

    const RUNNING_STATUSES = ['QUEUED', 'PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING'];
    const [runningCount, queuedCount, projectRunningCount, projectQueuedCount] = await Promise.all([
        db.videoRenderJob.count({
            where: { userId: params.userId, status: { in: RUNNING_STATUSES } },
        }),
        db.videoRenderJob.count({
            where: { userId: params.userId, status: 'QUEUED' },
        }),
        scopedProjectId
            ? db.videoRenderJob.count({
                  where: { userId: params.userId, projectId: scopedProjectId, status: { in: RUNNING_STATUSES } },
              })
            : Promise.resolve(0),
        scopedProjectId
            ? db.videoRenderJob.count({
                  where: { userId: params.userId, projectId: scopedProjectId, status: 'QUEUED' },
              })
            : Promise.resolve(0),
    ]);
    const totalInFlight = Number(runningCount || 0) + Number(queuedCount || 0);
    if (totalInFlight >= MAX_PENDING_QUEUE_PER_USER) {
        throw new VideoAgentError(
            429,
            'TOO_MANY_PENDING_JOBS',
            `You already have ${totalInFlight} videos queued. Wait for some pending renders to finish first.`
        );
    }

    const effectiveProjectId = normalizeProjectId(prev.projectId) || scopedProjectId;
    const { account, switchedFrom } = await selectBestProjectAgentAccount(db, {
        userId: params.userId,
        projectId: effectiveProjectId,
        preferredProvider: params.provider,
    });

    const projectBusy = Number(projectRunningCount || 0) > 0 || Number(projectQueuedCount || 0) > 0;
    const queuePosition = effectiveProjectId
        ? Number(projectQueuedCount || 0) + 1
        : Number(queuedCount || 0) + 1;
    const switchNote = switchedFrom
        ? ` (auto-switched from ${getProviderDisplayName(switchedFrom)} to ${getProviderDisplayName(account.provider as VideoAgentProvider)})`
        : '';
    const hasCheckpoint = Boolean(prev.sourceBundleKey);
    const initialProgressMessage = projectBusy
        ? `Pending (#${queuePosition})${switchNote} — waiting for current video in this project...`
        : hasCheckpoint
            ? `Resuming from saved checkpoint${switchNote}...`
            : `Queued to resume${switchNote}...`;

    const nextInstructions: Record<string, unknown> = {
        ...prevInstructions,
        resumeCheckpoint: hasCheckpoint,
        resumedFromJobId: prev.id,
    };
    if (switchedFrom) {
        nextInstructions.autoSelectedFallback = {
            requestedProvider: switchedFrom,
            selectedProvider: account.provider,
            at: new Date().toISOString(),
        };
    }

    const nextPrompt =
        params.prompt && params.prompt.trim().length >= 8
            ? params.prompt.trim()
            : String(prev.prompt || '');

    // Update the failed/paused job row IN PLACE so the UI reuses and updates the exact same card
    // instead of leaving an orphaned Failed card behind alongside a second new card.
    const updatedJob =
        typeof db.videoRenderJob?.update === 'function'
            ? await db.videoRenderJob.update({
                  where: { id: prev.id },
                  data: {
                      agentAccountId: account.id,
                      provider: account.provider,
                      prompt: nextPrompt,
                      instructions: nextInstructions,
                      status: 'QUEUED',
                      progressPercent: 0,
                      progressMessage: initialProgressMessage,
                      attemptCount: 0,
                      errorCode: null,
                      errorMessage: null,
                      logsSnippet: null,
                      outputVideoKey: null,
                      outputVideoUrl: null,
                      outputThumbnailKey: null,
                      outputThumbnailUrl: null,
                      startedAt: null,
                      completedAt: null,
                      queuedAt: new Date(),
                  },
              })
            : await createRenderJob({
                  userId: params.userId,
                  provider: params.provider,
                  parentJobId: prev.id,
                  styleId: prev.styleId || null,
                  projectId: prev.projectId || null,
                  calendarPieceId: prev.calendarPieceId || null,
                  prompt: nextPrompt,
                  instructions: nextInstructions,
                  sourceAssetUrls: Array.isArray(prev.sourceAssetUrls) ? prev.sourceAssetUrls : [],
              });

    if (prev.calendarPieceId) {
        await db.videoCalendarAutomation
            .updateMany({
                where: { calendarPieceId: prev.calendarPieceId, userId: params.userId },
                data: { renderJobId: updatedJob.id, status: 'RENDERING', lastError: null },
            })
            .catch(() => {});
    }

    if (typeof db.videoRenderJob?.update === 'function') {
        await enqueueRenderJobId(updatedJob.id);
    }
    await bumpNamespaceVersion(`va_jobs:${params.userId}`);
    const etaMap = updatedJob.status === 'QUEUED' ? await computeLiveQueueEtasForDb(db).catch(() => null) : null;
    return toPublicJob(updatedJob, etaMap?.get(String(updatedJob.id)) ?? null);
}

export type RevisionTier = 'surgical_edit' | 'layer_update' | 'style_or_canvas_overhaul';

export interface RevisionPlan {
    parentJobId: string;
    hasSourceCheckpoint: boolean;
    tier: RevisionTier;
    changedFields: string[];
    preserveVoiceAndCaptions: boolean;
    preservePreEnhancedAssets: boolean;
    keepAspectGeometry: boolean;
    summary: string;
}

const VOICE_SCRIPT_REWRITE_RE =
    /\b(?:(?:change|rewrite|new|replace|edit|update|fix|improve|upgrade|use|switch|make|adjust|boost|speed\s*up|slow\s*down|faster|slower|better|good|natural|energetic|crisp)\b[^.!?\n]{0,45}\b(?:script|voiceover|narration|voice\s*model|voice|audio|tts|speech|dialogue|accent|pronunciation|speed|tempo|pace|latency)|(?:voice\s*model|voiceover|audio\s*speed|speaking\s*(?:slow|fast|lazy)|too\s*slow|lazy\s*voice|good\s*voice|better\s*voice))\b/i;

function normalizeStringList(val: unknown): string[] {
    return Array.isArray(val) ? val.map((x) => String(x || '').trim()).filter(Boolean).sort() : [];
}

/**
 * Compares parent vs revised job instructions & styleId to classify whether the CLI sandbox
 * can execute a fast surgical scene/prop edit, a layer-scoped rebuild (voice/character/BGM/SFX),
 * or a full style/aspect-ratio layout overhaul — always preserving cleaned source media when unchanged.
 */
export function computeRevisionPlan(params: {
    parentJobId: string;
    hasSourceCheckpoint: boolean;
    prompt: string;
    prevStyleId?: string | null;
    nextStyleId?: string | null;
    prevInstructions?: Record<string, unknown> | null;
    nextInstructions?: Record<string, unknown> | null;
}): RevisionPlan {
    const prev = params.prevInstructions && typeof params.prevInstructions === 'object' ? params.prevInstructions : {};
    const next = params.nextInstructions && typeof params.nextInstructions === 'object' ? params.nextInstructions : {};
    const changed: string[] = [];

    const prevAspect = String(prev.aspectRatio || '9:16');
    const nextAspect = String(next.aspectRatio || '9:16');
    if (prevAspect !== nextAspect) changed.push('aspectRatio');

    const prevMode = String(prev.inputMode || 'script');
    const nextMode = String(next.inputMode || 'script');
    if (prevMode !== nextMode) changed.push('inputMode');

    const prevStyle = String(params.prevStyleId || prev.style || 'crisp_studio');
    const nextStyle = String(params.nextStyleId || next.style || 'crisp_studio');
    if (prevStyle !== nextStyle) changed.push('style');

    const prevSkills = normalizeStringList(prev.skillIds);
    const nextSkills = normalizeStringList(next.skillIds);
    if (JSON.stringify(prevSkills) !== JSON.stringify(nextSkills)) changed.push('skills');

    const prevChar = String(prev.speakingCharacterId || '');
    const nextChar = String(next.speakingCharacterId || '');
    if (prevChar !== nextChar) changed.push('speakingCharacter');

    const prevVoiceMode = String(prev.voiceMode || 'ai_voice');
    const nextVoiceMode = String(next.voiceMode || 'ai_voice');
    const prevVoiceId = String(prev.voiceId || 'auto');
    const nextVoiceId = String(next.voiceId || 'auto');
    const prevVoiceStyle = String(prev.voiceStyle || '');
    const nextVoiceStyle = String(next.voiceStyle || '');
    const voiceChanged =
        prevVoiceMode !== nextVoiceMode ||
        prevVoiceId !== nextVoiceId ||
        prevVoiceStyle !== nextVoiceStyle;
    if (voiceChanged) changed.push('voice');

    const prevDurMode = String(prev.durationMode || 'auto');
    const nextDurMode = String(next.durationMode || 'auto');
    const prevDurSec = prevDurMode === 'auto' ? null : Number(prev.durationSec || 0);
    const nextDurSec = nextDurMode === 'auto' ? null : Number(next.durationSec || 0);
    const durationChanged = prevDurMode !== nextDurMode || prevDurSec !== nextDurSec;
    if (durationChanged) changed.push('duration');

    const enhancementChanged =
        (prev.enhanceMedia !== false) !== (next.enhanceMedia !== false) ||
        (prev.denoiseVoice !== false) !== (next.denoiseVoice !== false) ||
        (prev.enhanceBeauty !== false) !== (next.enhanceBeauty !== false) ||
        (prev.stabilizeVolume !== false) !== (next.stabilizeVolume !== false) ||
        String(prev.upscaleQuality || 'hd_1080') !== String(next.upscaleQuality || 'hd_1080');
    if (enhancementChanged) changed.push('mediaEnhancement');

    const prevAssets = JSON.stringify(prev.sourceAssets || []);
    const nextAssets = JSON.stringify(next.sourceAssets || []);
    const sourceAssetsChanged = prevAssets !== nextAssets;
    if (sourceAssetsChanged) changed.push('sourceAssets');

    for (const flag of ['useStockImages', 'useBackgroundMusic', 'useSoundEffects', 'useVideoEffects'] as const) {
        if (Boolean(prev[flag]) !== Boolean(next[flag])) {
            changed.push(flag);
        }
    }

    const overhaulKeys = new Set(['aspectRatio', 'inputMode', 'style', 'skills', 'sourceAssets']);
    const isOverhaul = changed.some((k) => overhaulKeys.has(k));
    const tier: RevisionTier = isOverhaul
        ? 'style_or_canvas_overhaul'
        : changed.length > 0
          ? 'layer_update'
          : 'surgical_edit';

    const scriptRewriteRequested = VOICE_SCRIPT_REWRITE_RE.test(String(params.prompt || ''));
    const preserveVoiceAndCaptions = !voiceChanged && !durationChanged && !sourceAssetsChanged && !scriptRewriteRequested && nextMode === prevMode;
    const preservePreEnhancedAssets = !enhancementChanged && !sourceAssetsChanged;
    const keepAspectGeometry = prevAspect === nextAspect;

    const summary =
        changed.length === 0
            ? 'Surgical edit keeping existing video layout, voiceover, and cleaned footage intact'
            : `Updated settings: ${changed.join(', ')}`;

    return {
        parentJobId: params.parentJobId,
        hasSourceCheckpoint: params.hasSourceCheckpoint,
        tier,
        changedFields: changed,
        preserveVoiceAndCaptions,
        preservePreEnhancedAssets,
        keepAspectGeometry,
        summary,
    };
}

export async function reviseRenderJob(params: {
    userId: string;
    jobId: string;
    projectId?: string | null;
    provider?: VideoAgentProvider;
    prompt: string;
    styleId?: string | null;
    instructions?: Record<string, unknown>;
    sourceAssets?: unknown[];
}) {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const prev = await db.videoRenderJob.findFirst({
        where: {
            id: params.jobId,
            userId: params.userId,
            ...(scopedProjectId ? { projectId: scopedProjectId } : {}),
        },
    });
    if (!prev) {
        throw new VideoAgentError(404, 'JOB_NOT_FOUND', 'Original render job not found.');
    }
    if (typeof db.videoRenderJob?.findFirst === 'function') {
        const activeChild = await db.videoRenderJob
            .findFirst({
                where: {
                    userId: params.userId,
                    parentJobId: prev.id,
                    status: { in: ACTIVE_JOB_STATUSES },
                },
                select: { id: true, status: true },
            })
            .catch(() => null);
        if (activeChild) {
            throw new VideoAgentError(
                409,
                'REVISION_IN_PROGRESS',
                'An edit for this video is already rendering. Wait for it to finish before submitting another edit.',
                { existingJobId: activeChild.id, existingStatus: activeChild.status }
            );
        }
    }

    const prevInstructions =
        prev.instructions && typeof prev.instructions === 'object'
            ? { ...(prev.instructions as Record<string, unknown>) }
            : {};
    const mergedInstructions: Record<string, unknown> = {
        ...prevInstructions,
        ...(params.instructions && typeof params.instructions === 'object' ? params.instructions : {}),
    };
    delete mergedInstructions.resumeCheckpoint;
    delete mergedInstructions.resumedFromJobId;
    delete mergedInstructions.generatedSocialCopy;
    delete mergedInstructions.autoSelectedFallback;

    const resolvedStyleId =
        params.styleId !== undefined ? (params.styleId || null) : (prev.styleId || null);

    // Clear stale custom editingStyle & capsule payload when clearing or switching templates without refreshed payload
    if (params.styleId === null || params.styleId === '') {
        delete mergedInstructions.editingStyle;
        delete mergedInstructions.capsuleMeta;
        delete mergedInstructions.colorGuidelines;
        delete mergedInstructions.templateId;
        delete mergedInstructions.styleId;
    }

    // Clear speaking character if disabled or switched into Video mode
    if (
        String(mergedInstructions.inputMode || '').toLowerCase() === 'video' ||
        mergedInstructions.speakingCharacterId === null ||
        mergedInstructions.speakingCharacterId === ''
    ) {
        delete mergedInstructions.speakingCharacterId;
        delete mergedInstructions.speakingCharacter;
    }

    // Clear opt-in curated stock payload if all opt-in toggles are now OFF
    if (
        mergedInstructions.useStockImages !== true &&
        mergedInstructions.useBackgroundMusic !== true &&
        mergedInstructions.useSoundEffects !== true &&
        mergedInstructions.useVideoEffects !== true
    ) {
        delete mergedInstructions.curatedStockAssets;
    }

    const revisionPlan = computeRevisionPlan({
        parentJobId: prev.id,
        hasSourceCheckpoint: Boolean(prev.sourceBundleKey),
        prompt: params.prompt,
        prevStyleId: prev.styleId || null,
        nextStyleId: resolvedStyleId,
        prevInstructions,
        nextInstructions: mergedInstructions,
    });
    mergedInstructions.revisionPlan = revisionPlan;

    if (!revisionPlan.preserveVoiceAndCaptions) {
        delete mergedInstructions.transcriptText;
    }

    const rawPrompt = String(params.prompt || '').trim();
    const effectiveRevisionPrompt =
        rawPrompt.length >= 3
            ? rawPrompt
            : revisionPlan.changedFields.length > 0
              ? `Revise this AI video (${revisionPlan.changedFields.join(', ')})`
              : rawPrompt;
    mergedInstructions.rootJobId = String(
        (prevInstructions as any).rootJobId || prev.parentJobId || prev.id
    );
    mergedInstructions.rootPrompt = String(
        (prevInstructions as any).rootPrompt || prev.prompt || effectiveRevisionPrompt
    );
    mergedInstructions.revisionPrompt = effectiveRevisionPrompt;

    const resolvedRenderMode =
        mergedInstructions.renderMode === 'normal' || mergedInstructions.renderMode === '3d' || mergedInstructions.renderMode === '2d'
            ? (mergedInstructions.renderMode as 'normal' | '2d' | '3d')
            : undefined;
    const revEditingStyle =
        mergedInstructions.editingStyle && typeof mergedInstructions.editingStyle === 'object'
            ? (mergedInstructions.editingStyle as Record<string, any>)
            : null;
    const revCapsuleMeta =
        mergedInstructions.capsuleMeta && typeof mergedInstructions.capsuleMeta === 'object'
            ? (mergedInstructions.capsuleMeta as Record<string, any>)
            : null;
    const revOverrides =
        mergedInstructions.toolOverrides &&
        typeof mergedInstructions.toolOverrides === 'object' &&
        Object.keys(mergedInstructions.toolOverrides as Record<string, unknown>).length > 0
            ? (mergedInstructions.toolOverrides as Record<string, unknown>)
            : revEditingStyle?.toolOverridesJson &&
                typeof revEditingStyle.toolOverridesJson === 'object' &&
                Object.keys(revEditingStyle.toolOverridesJson as Record<string, unknown>).length > 0
              ? (revEditingStyle.toolOverridesJson as Record<string, unknown>)
              : null;
    const toolPlan = await decideToolsForVideoJob({
        prompt: `${String(prev.prompt || '')}\nRevision instruction: ${effectiveRevisionPrompt}`.trim(),
        inputMode: typeof mergedInstructions.inputMode === 'string' ? mergedInstructions.inputMode : 'script',
        renderMode: resolvedRenderMode,
        stylePreset: typeof mergedInstructions.style === 'string' ? mergedInstructions.style : undefined,
        clipCount: Array.isArray(prev.sourceAssetUrls) ? prev.sourceAssetUrls.length : 0,
        useStockImages: mergedInstructions.useStockImages === true,
        useBackgroundMusic: mergedInstructions.useBackgroundMusic === true,
        useSoundEffects: mergedInstructions.useSoundEffects === true,
        useVideoEffects: mergedInstructions.useVideoEffects === true,
        enhanceMedia: mergedInstructions.enhanceMedia !== false,
        voiceMode: typeof mergedInstructions.voiceMode === 'string' ? mergedInstructions.voiceMode : undefined,
        hasSpeakingCharacter: Boolean(mergedInstructions.speakingCharacterId),
        allow3D: resolvedRenderMode === '3d',
        hasCapsule: Boolean(revCapsuleMeta?.hasCapsule),
        toolOverrides: revOverrides,
    });
    mergedInstructions.toolPlan = toolPlan;
    const explicitSkillIds = Array.isArray((params.instructions as any)?.skillIds)
        ? (params.instructions as any).skillIds.map(String).filter(Boolean)
        : null;
    const prevSkillIds =
        explicitSkillIds ??
        (Array.isArray(mergedInstructions.selectedSkills)
            ? (mergedInstructions.selectedSkills as any[])
                  .map((s) =>
                      s?.isCustom && s?.id
                          ? String(s.id)
                          : s?.slug
                            ? `builtin:${String(s.slug)}`
                            : ''
                  )
                  .filter(Boolean)
            : []);
    mergedInstructions.selectedSkills = await resolveSkillsForJob({
        userId: params.userId,
        projectId: prev.projectId || null,
        skillIds: prevSkillIds,
        prompt: `${String(prev.prompt || '')}\n${effectiveRevisionPrompt}`.trim(),
        renderMode: resolvedRenderMode,
        stylePreset: typeof mergedInstructions.style === 'string' ? mergedInstructions.style : undefined,
        enhanceMedia: mergedInstructions.enhanceMedia !== false,
        useStockImages: mergedInstructions.useStockImages === true,
        useSoundEffects: mergedInstructions.useSoundEffects === true,
        useVideoEffects: mergedInstructions.useVideoEffects === true,
        hasSpeakingCharacter: Boolean(mergedInstructions.speakingCharacterId),
        inputMode: typeof mergedInstructions.inputMode === 'string' ? mergedInstructions.inputMode : 'script',
        extraSkillSlugs: toolPlan.skillSlugs,
        omitBuiltInBody: true,
    });

    // Learn creator preferences & revision directives strictly inside this job's own project
    await recordVideoPreferenceSignal({
        userId: params.userId,
        projectId: prev.projectId || null,
        styleId: resolvedStyleId,
        prompt: String(prev.prompt || ''),
        revisionPrompt: effectiveRevisionPrompt,
        changedFields: revisionPlan.changedFields,
        instructions: mergedInstructions,
    }).catch(() => {});

    return createRenderJob({
        userId: params.userId,
        provider: params.provider,
        parentJobId: prev.id,
        styleId: resolvedStyleId,
        projectId: prev.projectId || null,
        calendarPieceId: prev.calendarPieceId || null,
        prompt: effectiveRevisionPrompt,
        instructions: mergedInstructions,
        sourceAssetUrls: Array.isArray(prev.sourceAssetUrls) ? prev.sourceAssetUrls : [],
    });
}

export function isRenderDirectiveText(raw: string): boolean {
    const s = String(raw || '').trim().toLowerCase();
    if (!s) return true;
    const markers = [
        'enhance my attached video clip',
        'crisp 2d motion graphics',
        'dynamic hook framing',
        'animated visual callout cards',
        'synchronized high-contrast captions',
        'while keeping my spoken voice clear',
        'render this 2d motion video',
        'create a 2d animated video',
        'create a 2d animation',
        'make a 2d animated video',
        'use remotion',
        'render-final',
    ];
    let hits = 0;
    for (const marker of markers) {
        if (s.includes(marker)) hits++;
    }
    if (
        s.startsWith('enhance my attached') ||
        s.startsWith('create a 2d animated') ||
        s.startsWith('create a 2d animation') ||
        s.startsWith('render this 2d')
    ) {
        return true;
    }
    if (s.includes('\nhook:') && (s.includes('\nscript:') || s.includes('\nvoiceover:'))) {
        return true;
    }
    return hits >= 2;
}

function extractTopicAndHookFromRawPrompt(raw: string): { topic: string; hook: string; body: string } {
    const text = String(raw || '').trim();
    if (!text) return { topic: '', hook: '', body: '' };

    let topic = '';
    const firstLine = text.split('\n')[0]?.trim() || '';
    const titlePrefixMatch = firstLine.match(/^(?:create|make|render|build)\s+a\s+2d\s+animat(?:ed|ion)\s+(?:video|reel|short)?\s*(?:for|about|on)?\s*:\s*(.+)$/i);
    if (titlePrefixMatch?.[1]) {
        topic = titlePrefixMatch[1].trim();
    } else if (!isRenderDirectiveText(firstLine)) {
        topic = firstLine;
    }

    const hookMatch = text.match(/(?:^|\n)hook\s*:\s*(.+?)(?=\n(?:script|voiceover|visuals|notes)\s*:|\n\n|$)/is);
    const hook = hookMatch?.[1]?.replace(/\s+/g, ' ').trim() || '';

    const scriptMatch = text.match(/(?:^|\n)(?:script|voiceover)\s*:\s*([\s\S]+)$/i);
    const body = scriptMatch?.[1]?.replace(/\s+/g, ' ').trim() || '';

    return { topic, hook, body };
}

function deriveKeywordHashtags(sourceText: string): string[] {
    const stopWords = new Set([
        'about', 'after', 'again', 'against', 'always', 'aren', 'because', 'before', 'being',
        'below', 'between', 'could', 'create', 'every', 'first', 'follow', 'found', 'great',
        'having', 'intense', 'never', 'other', 'paying', 'people', 'really', 'should', 'since',
        'spend', 'start', 'still', 'story', 'that', 'their', 'there', 'these', 'thing', 'think',
        'those', 'through', 'today', 'truth', 'video', 'watch', 'where', 'which', 'while',
        'would', 'wrong', 'youre', 'yours', 'yourself', 'brutal', 'script', 'animated',
    ]);
    const words = String(sourceText || '')
        .toLowerCase()
        .replace(/[^a-z0-9\s]/g, ' ')
        .split(/\s+/)
        .filter((w) => w.length >= 4 && !stopWords.has(w) && !/^\d+$/.test(w));
    const counts = new Map<string, number>();
    for (const w of words) counts.set(w, (counts.get(w) || 0) + 1);
    return Array.from(counts.entries())
        .sort((a, b) => b[1] - a[1])
        .slice(0, 4)
        .map(([w]) => `#${w}`);
}

function buildDeterministicSocialCopy(params: {
    transcriptText?: string | null;
    prompt?: string | null;
    piece?: any;
    brandVoice?: any;
    project?: any;
}): { title: string; caption: string } {
    const transcript = String(params.transcriptText || '').replace(/\s+/g, ' ').trim();
    const pieceHeadline = String(params.piece?.headline || '').trim();
    const pieceHook = String(params.piece?.videoScriptOrHooks || '').trim();
    const pieceBody = String(params.piece?.adCopyFull || '').trim();
    const parsedPrompt = extractTopicAndHookFromRawPrompt(String(params.prompt || ''));
    const cleanPrompt = isRenderDirectiveText(String(params.prompt || '')) ? '' : String(params.prompt || '').trim();

    let title = pieceHeadline || parsedPrompt.topic;
    if (!title && transcript) {
        const firstSentence = transcript.split(/[.!?\n]/).map((s) => s.trim()).find((s) => s.length >= 6) || transcript;
        title = firstSentence.slice(0, 68).trim();
    }
    if (!title && (parsedPrompt.hook || pieceHook)) {
        title = (parsedPrompt.hook || pieceHook).split(/[.!?\n]/)[0].slice(0, 68).trim();
    }
    if (!title && cleanPrompt) {
        title = cleanPrompt.split(/[.!?\n]/)[0].slice(0, 68).trim();
    }
    if (!title) {
        const brandName = String(params.project?.name || '').trim();
        title = brandName ? `${brandName} — Key Takeaways` : 'Quick Insights Worth Watching';
    }
    if (title.length > 72) title = title.slice(0, 69).trim() + '...';

    const hashtags: string[] = Array.isArray(params.brandVoice?.defaultHashtags)
        ? params.brandVoice.defaultHashtags.map((h: any) => String(h).trim()).filter(Boolean).slice(0, 4)
        : [];
    const pieceTags = String(params.piece?.hashtagsResearched || '')
        .split(/\s+/)
        .filter((t) => t.startsWith('#'))
        .slice(0, 4);
    const topicTags = deriveKeywordHashtags(`${title} ${parsedPrompt.hook} ${transcript} ${parsedPrompt.body}`);
    const mergedTags = Array.from(new Set([...pieceTags, ...hashtags, ...topicTags, '#reels', '#shorts'])).slice(0, 6);

    const cta =
        String(params.piece?.callToAction || '').trim() ||
        (Array.isArray(params.brandVoice?.standardCtas) && params.brandVoice.standardCtas[0]
            ? String(params.brandVoice.standardCtas[0]).trim()
            : 'Save this for later & follow for more.');

    const conciseHook = parsedPrompt.hook || (pieceHook ? pieceHook.split(/[.!?\n]/)[0].trim() : '') || title;
    const summarySource = pieceBody || transcript || parsedPrompt.body || cleanPrompt;
    const summarySentences = summarySource
        ? summarySource
              .split(/(?<=[.!?])\s+/)
              .map((s) => s.trim())
              .filter((s) => s.length >= 12 && s !== conciseHook)
              .slice(0, 2)
              .join(' ')
        : '';
    const conciseValue = summarySentences.slice(0, 240).trim();

    const caption = [conciseHook, conciseValue && conciseValue !== conciseHook ? conciseValue : '', cta, mergedTags.join(' ')]
        .filter(Boolean)
        .join('\n\n')
        .trim();

    return { title, caption };
}

async function readStreamUpTo(stream: NodeJS.ReadableStream, maxBytes: number): Promise<Buffer> {
    const chunks: Buffer[] = [];
    let total = 0;
    return new Promise((resolve, reject) => {
        stream.on('data', (chunk: Buffer | string) => {
            const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
            if (total + buf.length > maxBytes) {
                const remain = Math.max(0, maxBytes - total);
                if (remain > 0) chunks.push(buf.subarray(0, remain));
                (stream as any).destroy?.();
                resolve(Buffer.concat(chunks));
                return;
            }
            chunks.push(buf);
            total += buf.length;
        });
        stream.on('end', () => resolve(Buffer.concat(chunks)));
        stream.on('error', reject);
    });
}

async function fetchJobVideoSampleBuffer(row: any): Promise<Buffer | null> {
    const MAX_SAMPLE_BYTES = 16 * 1024 * 1024;
    try {
        if (row?.outputVideoKey && isR2Configured()) {
            const obj = await getR2ObjectStream(String(row.outputVideoKey));
            if (obj?.Body) {
                const buf = await readStreamUpTo(obj.Body as NodeJS.ReadableStream, MAX_SAMPLE_BYTES);
                if (buf.length > 2048) return buf;
            }
        }
    } catch {}
    try {
        if (row?.outputVideoUrl) {
            const res = await fetch(String(row.outputVideoUrl), { signal: AbortSignal.timeout(12_000) });
            if (res.ok) {
                const ab = await res.arrayBuffer();
                if (ab.byteLength > 2048 && ab.byteLength <= MAX_SAMPLE_BYTES) {
                    return Buffer.from(ab);
                }
            }
        }
    } catch {}
    return null;
}

async function transcribeVideoSampleIfNeeded(row: any, existingTranscript: string): Promise<string> {
    if (existingTranscript && existingTranscript.length >= 20) return existingTranscript;
    if (process.env.NODE_ENV === 'test') return existingTranscript;

    const openaiKey = (process.env.OPENAI_API_KEY || '').trim();
    const geminiKey = (process.env.GEMINI_API_KEY || '').trim();
    if (!openaiKey && !geminiKey) return existingTranscript;

    const buf = await fetchJobVideoSampleBuffer(row);
    if (!buf) return existingTranscript;

    if (openaiKey && buf.length <= 24 * 1024 * 1024) {
        try {
            const fd = new FormData();
            fd.append('file', new Blob([new Uint8Array(buf)], { type: 'video/mp4' }), 'video.mp4');
            fd.append('model', 'whisper-1');
            fd.append('response_format', 'json');
            const wRes = await fetch('https://api.openai.com/v1/audio/transcriptions', {
                method: 'POST',
                headers: { Authorization: `Bearer ${openaiKey}` },
                body: fd,
                signal: AbortSignal.timeout(20_000),
            });
            if (wRes.ok) {
                const wJson: any = await wRes.json().catch(() => null);
                const t = String(wJson?.text || '').replace(/\s+/g, ' ').trim();
                if (t.length >= 12) return t.slice(0, 2500);
            }
        } catch {}
    }

    if (geminiKey && buf.length <= 14 * 1024 * 1024) {
        try {
            const gRes = await fetch(
                `https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=${encodeURIComponent(geminiKey)}`,
                {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({
                        contents: [
                            {
                                parts: [
                                    { inlineData: { mimeType: 'video/mp4', data: buf.toString('base64') } },
                                    { text: 'Extract all spoken speech and main on-screen headline text from this video as concise plain text.' },
                                ],
                            },
                        ],
                    }),
                    signal: AbortSignal.timeout(20_000),
                },
            );
            if (gRes.ok) {
                const gJson: any = await gRes.json().catch(() => null);
                const t = String(gJson?.candidates?.[0]?.content?.parts?.[0]?.text || '').replace(/\s+/g, ' ').trim();
                if (t.length >= 12) return t.slice(0, 2500);
            }
        } catch {}
    }

    return existingTranscript;
}

export async function generateSocialCopyForJob(params: {
    userId: string;
    jobId: string;
    projectId?: string | null;
    force?: boolean;
}): Promise<{ title: string; caption: string }> {
    const db = prisma as any;
    const scopedProjectId = normalizeProjectId(params.projectId);
    const row = await db.videoRenderJob.findFirst({
        where: {
            id: params.jobId,
            userId: params.userId,
            ...(scopedProjectId ? { projectId: scopedProjectId } : {}),
        },
    });
    if (!row) {
        throw new VideoAgentError(404, 'JOB_NOT_FOUND', 'Render job not found.');
    }

    const ins: Record<string, any> =
        row.instructions && typeof row.instructions === 'object' ? { ...(row.instructions as Record<string, any>) } : {};

    const cached = ins.generatedSocialCopy;
    if (
        !params.force &&
        cached &&
        typeof cached.title === 'string' &&
        typeof cached.caption === 'string' &&
        cached.title.trim().length > 2 &&
        cached.caption.trim().length > 10 &&
        !isRenderDirectiveText(cached.title) &&
        !isRenderDirectiveText(cached.caption)
    ) {
        return { title: cached.title.trim(), caption: cached.caption.trim() };
    }

    const [piece, project, brandVoice] = await Promise.all([
        row.calendarPieceId
            ? db.calendarContentPiece?.findUnique?.({ where: { id: row.calendarPieceId } }).catch(() => null)
            : Promise.resolve(null),
        row.projectId
            ? db.project?.findUnique?.({ where: { id: row.projectId }, select: { id: true, name: true, description: true } }).catch(() => null)
            : Promise.resolve(null),
        row.projectId
            ? db.brandVoiceProfile?.findFirst?.({ where: { projectId: row.projectId } }).catch(() => null)
            : Promise.resolve(null),
    ]);

    const parsedPrompt = extractTopicAndHookFromRawPrompt(String(row.prompt || ''));
    let transcriptText = String(ins.transcriptText || ins.videoScript || ins.voiceoverScript || parsedPrompt.body || '').trim();
    if (!transcriptText && row.status === 'COMPLETED') {
        transcriptText = await transcribeVideoSampleIfNeeded(row, transcriptText);
        if (transcriptText) {
            ins.transcriptText = transcriptText;
        }
    }

    const cleanTopic = parsedPrompt.topic || (isRenderDirectiveText(String(row.prompt || '')) ? '' : String(row.prompt || '').trim());
    const systemPrompt = [
        'You write high-converting, SEO-optimized social video titles and captions for Instagram Reels, YouTube Shorts, Facebook Reels, and LinkedIn.',
        'CRITICAL: NEVER echo, paraphrase, or paste internal render instructions or raw headings like "Create a 2D animated video for:", "Hook:", "Script:", or the verbatim full spoken script.',
        'Return strictly JSON with two keys: "title" (4-10 punchy keyword-rich words, max 72 chars, no quotes) and "caption" (engaging opening hook, 2-3 crisp takeaway sentences with natural SEO keywords, strong CTA, and 4-6 relevant topic hashtags at the end).',
    ].join('\n');

    const userContext = JSON.stringify({
        spokenTranscript: transcriptText || null,
        plannedHeadline: piece?.headline || null,
        plannedScriptOrHook: piece?.videoScriptOrHooks || parsedPrompt.hook || null,
        plannedCopy: piece?.adCopyFull || null,
        creatorTopic: cleanTopic || null,
        brandName: project?.name || null,
        brandDescription: project?.description || null,
        tone: brandVoice?.tone || null,
        targetAudience: brandVoice?.targetAudience || null,
        defaultHashtags: brandVoice?.defaultHashtags || [],
        standardCtas: brandVoice?.standardCtas || [],
        forbiddenWords: brandVoice?.forbiddenWords || [],
    });

    let generated: { title: string; caption: string } | null = null;
    const openaiKey = (process.env.OPENAI_API_KEY || '').trim();
    const geminiKey = (process.env.GEMINI_API_KEY || '').trim();

    if (openaiKey && process.env.NODE_ENV !== 'test') {
        try {
            const res = await fetch('https://api.openai.com/v1/chat/completions', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${openaiKey}` },
                body: JSON.stringify({
                    model: 'gpt-4o-mini',
                    response_format: { type: 'json_object' },
                    temperature: 0.55,
                    messages: [
                        { role: 'system', content: systemPrompt },
                        { role: 'user', content: userContext },
                    ],
                }),
                signal: AbortSignal.timeout(15_000),
            });
            if (res.ok) {
                const j: any = await res.json();
                const parsed = JSON.parse(j?.choices?.[0]?.message?.content || '{}');
                if (parsed?.title && parsed?.caption && !isRenderDirectiveText(parsed.title) && !isRenderDirectiveText(parsed.caption)) {
                    generated = {
                        title: String(parsed.title).trim().slice(0, 90),
                        caption: String(parsed.caption).trim().slice(0, 2200),
                    };
                }
            }
        } catch {}
    }

    if (!generated && geminiKey && process.env.NODE_ENV !== 'test') {
        try {
            const res = await fetch(
                `https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=${encodeURIComponent(geminiKey)}`,
                {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({
                        generationConfig: { responseMimeType: 'application/json', temperature: 0.55 },
                        contents: [{ parts: [{ text: `${systemPrompt}\n\nContext:\n${userContext}` }] }],
                    }),
                    signal: AbortSignal.timeout(15_000),
                },
            );
            if (res.ok) {
                const j: any = await res.json();
                const parsed = JSON.parse(j?.candidates?.[0]?.content?.parts?.[0]?.text || '{}');
                if (parsed?.title && parsed?.caption && !isRenderDirectiveText(parsed.title) && !isRenderDirectiveText(parsed.caption)) {
                    generated = {
                        title: String(parsed.title).trim().slice(0, 90),
                        caption: String(parsed.caption).trim().slice(0, 2200),
                    };
                }
            }
        } catch {}
    }

    if (!generated) {
        generated = buildDeterministicSocialCopy({ transcriptText, prompt: row.prompt, piece, brandVoice, project });
    }

    ins.generatedSocialCopy = {
        ...generated,
        generatedAt: new Date().toISOString(),
    };
    await db.videoRenderJob.update({
        where: { id: row.id },
        data: { instructions: ins },
    }).catch(() => {});

    return generated;
}

export async function tryFailoverExhaustedJobInBackend(
    db: any,
    job: any,
    now: Date = new Date()
): Promise<{ switched: boolean; nextProvider?: VideoAgentProvider }> {
    if (!job || job.status !== 'FAILED' || job.errorCode !== 'AGENT_QUOTA_REACHED') {
        return { switched: false };
    }
    const inst =
        job.instructions && typeof job.instructions === 'object'
            ? { ...(job.instructions as Record<string, any>) }
            : {};
    const prevTried: string[] = Array.isArray(inst.triedAccountIds)
        ? inst.triedAccountIds.map((x: unknown) => String(x)).filter(Boolean)
        : [];
    const triedSet = new Set<string>([...prevTried, ...(job.agentAccountId ? [String(job.agentAccountId)] : [])]);

    try {
        const { account } = await selectBestProjectAgentAccount(db, {
            userId: job.userId,
            projectId: String(job.projectId || ''),
            excludeAccountIds: triedSet,
            now,
        });
        const fromLabel = getProviderDisplayName((job.provider || 'ANTIGRAVITY') as VideoAgentProvider);
        const toLabel = getProviderDisplayName(account.provider as VideoAgentProvider);
        const prevHistory = Array.isArray(inst.failoverHistory) ? inst.failoverHistory : [];
        await db.videoRenderJob.update({
            where: { id: job.id },
            data: {
                status: 'QUEUED',
                agentAccountId: account.id,
                provider: account.provider,
                errorCode: null,
                errorMessage: null,
                completedAt: null,
                progressMessage: `Switched to ${toLabel} (${fromLabel} credits exhausted) — resuming automatically...`,
                instructions: {
                    ...inst,
                    resumeCheckpoint: Boolean(job.sourceBundleKey),
                    failoverFromAccountId: job.agentAccountId || null,
                    triedAccountIds: Array.from(triedSet),
                    failoverHistory: [
                        ...prevHistory,
                        {
                            fromProvider: job.provider,
                            fromAccountId: job.agentAccountId || null,
                            toProvider: account.provider,
                            toAccountId: account.id,
                            reason: 'AGENT_QUOTA_REACHED',
                            at: now.toISOString(),
                        },
                    ],
                },
            },
        });
        await enqueueRenderJobId(job.id);
        return { switched: true, nextProvider: account.provider as VideoAgentProvider };
    } catch {
        return { switched: false };
    }
}

export async function notifyJobOutcome(job: {
    id: string;
    userId: string;
    projectId?: string | null;
    agentAccountId?: string | null;
    provider?: string | null;
    status: string;
    errorCode?: string | null;
    errorMessage?: string | null;
    outputVideoUrl?: string | null;
    outputThumbnailUrl?: string | null;
    calendarPieceId?: string | null;
    sourceBundleKey?: string | null;
    instructions?: unknown;
}): Promise<void> {
    if (job.status === 'FAILED' && job.errorCode === 'AGENT_QUOTA_REACHED') {
        const switched = await tryFailoverExhaustedJobInBackend(prisma as any, job).catch(() => ({ switched: false }));
        if (switched.switched) {
            return;
        }
    }
    let handledByCalendarAuto: { automationId: string; postId: string } | null = null;
    try {
        // Lazy require prevents circular initialization between calendar service & video-agent service
        // eslint-disable-next-line @typescript-eslint/no-var-requires
        const { handleCalendarVideoOutcome } = require('./video-agent-calendar.service');
        handledByCalendarAuto = await handleCalendarVideoOutcome(job);
    } catch (calErr: any) {
        console.warn('[video-agent] Calendar automation outcome hook error:', calErr?.message || calErr);
    }

    if (job.status === 'COMPLETED') {
        const jobIns =
            job.instructions && typeof job.instructions === 'object'
                ? (job.instructions as Record<string, any>)
                : undefined;
        await recordVideoPreferenceSignal({
            userId: job.userId,
            projectId: job.projectId ? String(job.projectId) : null,
            instructions: jobIns,
        }).catch(() => {});
        await generateSocialCopyForJob({
            userId: job.userId,
            jobId: job.id,
        }).catch(() => {});
        if (handledByCalendarAuto) return; // Calendar automation already sent rich auto-scheduled/published push
        const route = `/video-agent/${job.id}`;
        await NotificationService.dispatch({
            userId: job.userId,
            projectId: job.projectId ? String(job.projectId) : null,
            type: 'video_render_completed',
            title: 'Your AI video is ready!',
            message: 'Tap to watch, save, or post your rendered animation.',
            route,
            link: route,
            dedupeKey: `render_done:${job.id}`,
            data: {
                jobId: job.id,
            },
        }).catch(() => {});
    } else if (job.status === 'FAILED') {
        const route = `/video-agent/${job.id}`;
        if (job.errorCode === 'AGENT_QUOTA_REACHED') {
            const db = prisma as any;
            const account = job.agentAccountId
                ? await db.userVideoAgentAccount
                      .findUnique({
                          where: { id: job.agentAccountId },
                          select: { provider: true, quotaResetAt: true },
                      })
                      .catch(() => null)
                : null;
            const quota = account ? getAccountQuotaStatus({ quotaExhaustedAt: new Date(), quotaResetAt: account.quotaResetAt }) : null;
            const provName = getProviderDisplayName((account?.provider || job.provider) as VideoAgentProvider);
            const waitStr =
                quota?.quotaRemainingSeconds && quota.quotaRemainingSeconds > 0
                    ? ` Resets in ${formatDurationWait(quota.quotaRemainingSeconds * 1000)}.`
                    : '';
            await NotificationService.dispatch({
                userId: job.userId,
                projectId: job.projectId ? String(job.projectId) : null,
                type: 'video_render_failed',
                title: `${provName} credits exhausted`,
                message: `Your video progress was saved!${waitStr} Connect a new account now to continue immediately, or wait until quota refreshes.`,
                route,
                link: route,
                dedupeKey: `render_quota:${job.id}`,
                data: {
                    errorCode: 'AGENT_QUOTA_REACHED',
                    jobId: job.id,
                    quotaResetAt: account?.quotaResetAt ? new Date(account.quotaResetAt).toISOString() : '',
                },
            }).catch(() => {});
            return;
        }
        await NotificationService.dispatch({
            userId: job.userId,
            projectId: job.projectId ? String(job.projectId) : null,
            type: 'video_render_failed',
            title: 'AI video render paused',
            message: job.errorMessage || 'Tap to view details and continue your video.',
            route,
            link: route,
            dedupeKey: `render_fail:${job.id}`,
            data: {
                errorCode: job.errorCode || 'RENDER_FAILED',
                jobId: job.id,
            },
        }).catch(() => {});
    }
}
