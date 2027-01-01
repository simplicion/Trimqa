import { ChildProcessWithoutNullStreams, spawn } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { decryptCredentialBundle, encryptCredentialBundle } from './vault';
import { TAR_CREDENTIAL_EXCLUDES } from './adapters/tar-excludes';
import { getProviderDisplayName } from './adapters/types';
import { acquireHostContainerSlot, hasHostContainerHeadroom, setFastLaneDemand } from './host-container-semaphore';

const SANDBOX_IMAGE = process.env.RENDER_SANDBOX_IMAGE || 'trimqa/render-sandbox:latest';

let cachedImageReady: { ok: boolean; checkedAtMs: number } = { ok: false, checkedAtMs: 0 };

async function hasSandboxImage(forceRefresh = false): Promise<boolean> {
    const now = Date.now();
    const ttlMs = cachedImageReady.ok ? 60_000 : 8_000;
    if (!forceRefresh && cachedImageReady.checkedAtMs > 0 && now - cachedImageReady.checkedAtMs < ttlMs) {
        return cachedImageReady.ok;
    }
    const ok = await new Promise<boolean>((resolve) => {
        const p = spawn('docker', ['image', 'inspect', SANDBOX_IMAGE, '--format', '{{.Id}}'], { stdio: 'ignore' });
        const timer = setTimeout(() => {
            try {
                p.kill('SIGKILL');
            } catch {
                // ignore
            }
            resolve(false);
        }, 4000);
        p.on('close', (code) => {
            clearTimeout(timer);
            resolve(code === 0);
        });
        p.on('error', () => {
            clearTimeout(timer);
            resolve(false);
        });
    });
    cachedImageReady = { ok, checkedAtMs: now };
    return ok;
}

export function formatAuthStartFailureMessage(providerName: string, rawStderr: string): string {
    const clean = String(rawStderr || '').replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '').trim();
    if (/unable to find image|pull access denied|cannot connect to the docker daemon|is the docker daemon running/i.test(clean)) {
        return 'Render worker is updating its container environment right now. Please try again in a minute, or use Kilo / OpenCode / API Key.';
    }
    const lastLine = clean
        .split(/\r?\n/)
        .map((l) => l.trim())
        .filter(Boolean)
        .slice(-2)
        .join(' ')
        .slice(0, 220);
    return lastLine ? `Could not start ${providerName} sign-in: ${lastLine}` : `Could not start ${providerName} sign-in right now.`;
}

type InteractiveProvider =
    | 'ANTIGRAVITY'
    | 'CLAUDE_CODE'
    | 'DEVIN'
    | 'CODEX_CLI'
    | 'KILO_CODE'
    | 'GITHUB_COPILOT';

const INTERACTIVE_PROVIDERS: readonly InteractiveProvider[] = [
    'ANTIGRAVITY',
    'CLAUDE_CODE',
    'DEVIN',
    'CODEX_CLI',
    'KILO_CODE',
    'GITHUB_COPILOT',
];

const DEVICE_CODE_PROVIDERS = new Set<InteractiveProvider>(['CODEX_CLI', 'KILO_CODE', 'GITHUB_COPILOT']);

interface LiveAuthHandle {
    sessionId: string;
    userId: string;
    projectId: string;
    provider: InteractiveProvider;
    isDeviceCode: boolean;
    homeDir: string;
    containerName: string;
    proc: ChildProcessWithoutNullStreams;
    expiresAtMs: number;
    exited: boolean;
    completing: boolean;
    exitCode: number | null;
    logs: string;
    lastAutoPromptAtMs: number;
    fileWatchTimer?: NodeJS.Timeout;
    semaphoreRelease?: () => void;
}

const activeSessions = new Map<string, LiveAuthHandle>();

async function cleanupHandle(sessionId: string): Promise<void> {
    const h = activeSessions.get(sessionId);
    if (!h) return;
    activeSessions.delete(sessionId);
    if (h.fileWatchTimer) {
        clearInterval(h.fileWatchTimer);
        h.fileWatchTimer = undefined;
    }
    try {
        spawn('docker', ['kill', h.containerName], { stdio: 'ignore' });
    } catch {
        // ignore
    }
    try {
        h.proc.kill('SIGKILL');
    } catch {
        // ignore
    }
    try {
        h.semaphoreRelease?.();
    } catch {
        // ignore
    }
    setFastLaneDemand(activeSessions.size > 0, 'auth');
    await fs.promises.rm(h.homeDir, { recursive: true, force: true }).catch(() => {});
}

// PTY bridge script for CLI token/auth flows so stdin/stdout work headlessly without a TTY
function buildPtyBridgePy(cmdArgs: string[]): string {
    const argvLiteral = JSON.stringify(cmdArgs);
    return `
import pty, os, select, sys, fcntl, termios, struct
args = ${argvLiteral}
pid, fd = pty.fork()
if pid == 0:
    os.execvp(args[0], args)
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 60, 1200, 0, 0))
stdin_fd = sys.stdin.fileno()
stdin_open = True
while True:
    watch = [fd] + ([stdin_fd] if stdin_open else [])
    r, _, _ = select.select(watch, [], [], 0.25)
    if stdin_fd in r:
        data = os.read(stdin_fd, 4096)
        if not data:
            stdin_open = False
        else:
            os.write(fd, data.replace(b"\\n", b"\\r"))
    if fd in r:
        try:
            out = os.read(fd, 8192)
            if not out:
                break
            sys.stdout.buffer.write(out)
            sys.stdout.buffer.flush()
        except OSError:
            break
    finished, status = os.waitpid(pid, os.WNOHANG)
    if finished:
        sys.exit(os.waitstatus_to_exitcode(status))
`;
}

const CLAUDE_PTY_BRIDGE_PY = buildPtyBridgePy(['claude', 'setup-token']);
const DEVIN_PTY_BRIDGE_PY = buildPtyBridgePy(['devin', 'auth', 'login', '--force-manual-token-flow']);
const CODEX_PTY_BRIDGE_PY = buildPtyBridgePy(['codex', 'login', '--device-auth']);
const KILO_PTY_BRIDGE_PY = buildPtyBridgePy(['kilo', 'account', 'login', '--device']);
const COPILOT_PTY_BRIDGE_PY = buildPtyBridgePy(['copilot', 'login', '--device-code']);

function spawnAuthContainerProcess(provider: InteractiveProvider, dockerBaseArgs: string[]): ChildProcessWithoutNullStreams {
    const ptyScriptByProvider: Partial<Record<InteractiveProvider, string>> = {
        CLAUDE_CODE: CLAUDE_PTY_BRIDGE_PY,
        DEVIN: DEVIN_PTY_BRIDGE_PY,
        CODEX_CLI: CODEX_PTY_BRIDGE_PY,
        KILO_CODE: KILO_PTY_BRIDGE_PY,
        GITHUB_COPILOT: COPILOT_PTY_BRIDGE_PY,
    };
    const script = ptyScriptByProvider[provider];
    if (script) {
        return spawn('docker', [
            ...dockerBaseArgs,
            '-e',
            'TERM=xterm',
            '--entrypoint',
            'python3',
            SANDBOX_IMAGE,
            '-u',
            '-c',
            script,
        ]);
    }
    return spawn('docker', [...dockerBaseArgs, '--entrypoint', 'agy', SANDBOX_IMAGE, 'login', '--no-browser']);
}

function extractDeviceAuthDetails(provider: InteractiveProvider, rawLogs: string): { url: string | null; code: string | null } {
    const clean = rawLogs.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '');
    const urlPattern =
        provider === 'CLAUDE_CODE'
            ? /https:\/\/claude\.ai\/oauth\/authorize\?[^\s\x07\x1b]+/
            : provider === 'DEVIN'
              ? /https:\/\/[a-z0-9.-]*devin\.ai\/[^\s\x07\x1b]+/
              : provider === 'CODEX_CLI'
                ? /https:\/\/(?:auth\.openai\.com|chatgpt\.com)[^\s\x07\x1b]+/
                : provider === 'GITHUB_COPILOT'
                  ? /https:\/\/github\.com\/login\/device[^\s\x07\x1b]*/
                  : provider === 'KILO_CODE'
                    ? /https:\/\/[a-z0-9.-]*(?:kilo\.ai|kilocode\.ai|app\.kilo\.ai|kiloapps\.io)[^\s\x07\x1b]+/
                    : /https:\/\/accounts\.google\.com\/[^\s]+/;
    const urlMatch = clean.match(urlPattern) || clean.match(/https:\/\/[^\s\x07\x1b]+/);
    if (!urlMatch) return { url: null, code: null };
    const codeMatch =
        clean.match(/(?:code|enter)[:\s]+([A-Z0-9]{4,5}-[A-Z0-9]{4,5})/i) ||
        clean.match(/\b([A-Z0-9]{4,5}-[A-Z0-9]{4,5})\b/);
    return {
        url: urlMatch[0],
        code: codeMatch ? codeMatch[1].toUpperCase() : null,
    };
}

async function startInteractiveLoginSession(prisma: any, session: any): Promise<void> {
    const claimed = await prisma.userVideoAgentAuthSession.updateMany({
        where: { id: session.id, status: 'pending' },
        data: { status: 'starting' },
    });
    if (claimed.count === 0) return;

    const rawProvider = String(session.provider || '').toUpperCase();
    const provider: InteractiveProvider = INTERACTIVE_PROVIDERS.includes(rawProvider as InteractiveProvider)
        ? (rawProvider as InteractiveProvider)
        : 'ANTIGRAVITY';

    if (!(await hasSandboxImage(true))) {
        await prisma.userVideoAgentAuthSession
            .updateMany({
                where: { id: session.id, status: 'starting' },
                data: {
                    status: 'failed',
                    authCodeEnc: null,
                    error: formatAuthStartFailureMessage(getProviderDisplayName(provider), 'unable to find image'),
                },
            })
            .catch(() => {});
        return;
    }

    const isDeviceCode = DEVICE_CODE_PROVIDERS.has(provider);
    const homeDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), `trimqa-auth-${session.id.slice(0, 8)}-`));
    await Promise.all(
        ['.codex', '.copilot', '.claude', '.gemini', '.local/share/kilo', '.config/kilo'].map((sub) =>
            fs.promises.mkdir(path.join(homeDir, sub), { recursive: true })
        )
    );
    const containerName = `trimqa-auth-${session.id.slice(0, 12)}`;

    const uid = typeof process.getuid === 'function' ? process.getuid() : 1000;
    const gid = typeof process.getgid === 'function' ? process.getgid() : 1000;

    const dockerBaseArgs = [
        'run',
        '--rm',
        '-i',
        '--user', `${uid}:${gid}`,
        '--name', containerName,
        '--cpus', '1',
        '--memory', '1g',
        '--security-opt', 'no-new-privileges',
        '-v', `${homeDir}:/home/renderuser`,
        '-e', 'HOME=/home/renderuser',
        '-e', 'XDG_CACHE_HOME=/home/renderuser/.cache',
        '-e', 'XDG_DATA_HOME=/home/renderuser/.local/share',
        '-e', 'XDG_CONFIG_HOME=/home/renderuser/.config',
        '-e', 'COPILOT_HOME=/home/renderuser/.copilot',
        '-e', 'CODEX_HOME=/home/renderuser/.codex',
        '-e', 'COPILOT_ALLOW_PLAINTEXT=1',
    ];

    setFastLaneDemand(true, 'auth');
    const slot = await acquireHostContainerSlot(`auth:${session.id.slice(0, 8)}`, undefined, 'fast');
    if (slot.cancelled) {
        slot.release();
        return;
    }

    let proc: ChildProcessWithoutNullStreams;
    try {
        proc = spawnAuthContainerProcess(provider, dockerBaseArgs);
    } catch (spawnErr: any) {
        slot.release();
        await fs.promises.rm(homeDir, { recursive: true, force: true }).catch(() => {});
        throw spawnErr;
    }

    const handle: LiveAuthHandle = {
        sessionId: session.id,
        userId: session.userId,
        projectId: String(session.projectId || '').trim(),
        provider,
        isDeviceCode,
        homeDir,
        containerName,
        proc,
        expiresAtMs: new Date(session.expiresAt).getTime(),
        exited: false,
        completing: false,
        exitCode: null,
        logs: '',
        lastAutoPromptAtMs: 0,
        semaphoreRelease: slot.release,
    };
    activeSessions.set(session.id, handle);

    let urlPublished = false;
    let codePublished = false;
    const onChunk = async (chunk: Buffer) => {
        handle.logs += chunk.toString('utf8');
        const cleanLogs = handle.logs.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '');

        // Headless Linux containers lack GNOME Keyring/libsecret, so CLIs like GitHub Copilot
        // prompt for plaintext storage confirmation after browser approval. Auto-confirm cleanly.
        if (
            isDeviceCode &&
            urlPublished &&
            !handle.completing &&
            Date.now() - handle.lastAutoPromptAtMs > 1800 &&
            /(?:plaintext|config\.json|save\s+credentials|store\s+token|continue\?|press\s+enter|\(y\/n\)|\[y\/n\])/i.test(
                cleanLogs.slice(-400)
            )
        ) {
            handle.lastAutoPromptAtMs = Date.now();
            try {
                handle.proc.stdin.write('y\n');
            } catch {
                // ignore closed stdin
            }
        }

        const details = extractDeviceAuthDetails(provider, handle.logs);
        if (!details.url) return;
        const shouldUpdate = !urlPublished || (isDeviceCode && Boolean(details.code) && !codePublished);
        if (!shouldUpdate) return;
        urlPublished = true;
        if (details.code) codePublished = true;
        await prisma.userVideoAgentAuthSession
            .update({
                where: { id: session.id },
                data: {
                    authUrl: details.url,
                    status: 'awaiting_code',
                    error: details.code ? `DEVICE_CODE:${details.code}` : null,
                },
            })
            .catch(() => {});
    };
    proc.stdout.on('data', (c) => void onChunk(c));
    proc.stderr.on('data', (c) => void onChunk(c));
    if (isDeviceCode) {
        handle.fileWatchTimer = setInterval(() => {
            if (!urlPublished || handle.completing || handle.exited) return;
            void detectSavedDeviceCredential(provider, homeDir, handle.logs).then((saved) => {
                if (saved && !handle.completing) {
                    setTimeout(() => {
                        if (!handle.completing) {
                            void finalizeDeviceCodeSession(prisma, handle, true);
                        }
                    }, 700);
                }
            });
        }, 1500);
    }
    proc.on('close', (code) => {
        handle.exited = true;
        handle.exitCode = code ?? 1;
        if (isDeviceCode && !handle.completing) {
            void finalizeDeviceCodeSession(prisma, handle, false);
            return;
        }
        if (!urlPublished && !handle.completing) {
            const label = getProviderDisplayName(provider);
            const msg = formatAuthStartFailureMessage(label, handle.logs);
            void prisma.userVideoAgentAuthSession
                .updateMany({
                    where: { id: session.id, status: { in: ['pending', 'starting'] } },
                    data: { status: 'failed', authCodeEnc: null, error: msg },
                })
                .catch(() => {});
            void cleanupHandle(session.id);
        }
    });

    // Fail fast if no URL appeared within 18s (npm-installed CLIs may need cold start)
    setTimeout(() => {
        if (!urlPublished && !handle.completing) {
            const label = getProviderDisplayName(provider);
            void prisma.userVideoAgentAuthSession
                .updateMany({
                    where: { id: session.id, status: 'starting' },
                    data: {
                        status: 'failed',
                        error: `Could not capture ${label} sign-in link right now.`,
                    },
                })
                .catch(() => {});
            void cleanupHandle(session.id);
        }
    }, 18_000);
}

async function packHomeTarB64(homeDir: string): Promise<string> {
    const outTar = path.join(os.tmpdir(), `trimqa-pack-${Date.now()}-${Math.random().toString(36).slice(2)}.tar.gz`);
    try {
        await new Promise<void>((resolve, reject) => {
            const t = spawn('tar', [
                '--ignore-failed-read',
                '--warning=no-file-changed',
                '-czf',
                outTar,
                ...TAR_CREDENTIAL_EXCLUDES,
                '-C',
                homeDir,
                '.',
            ]);
            let errText = '';
            t.stderr.on('data', (d) => {
                errText += d.toString('utf8');
            });
            t.on('close', (c) => {
                if (c === 0 || c === 1) return resolve();
                reject(new Error(`tar failed (${c}): ${errText.trim()}`));
            });
            t.on('error', reject);
        });
        const buf = await fs.promises.readFile(outTar);
        return buf.toString('base64');
    } finally {
        await fs.promises.rm(outTar, { force: true }).catch(() => {});
    }
}

async function persistInteractiveAccountCredentials(
    prisma: any,
    sessionId: string,
    userId: string,
    scopedProjectId: string,
    handle: LiveAuthHandle,
    cleanLogs: string,
    authCode: string,
    accountLabelRaw: string | null
): Promise<void> {
    const provider = handle.provider;
    const aad = { userId, provider };
    const tokenMatch =
        provider === 'CLAUDE_CODE'
            ? cleanLogs.match(/sk-ant-oat[a-zA-Z0-9_-]{20,}/)
            : provider === 'DEVIN' && /^(cog_|apk_|dvn_)/i.test(authCode)
              ? [authCode]
              : null;
    const homeTarB64 = await packHomeTarB64(handle.homeDir);
    const extractedIdentity = await extractIdentityFromHomeDir(handle.homeDir, cleanLogs);
    const bundlePayload: Record<string, unknown> = {
        homeTarB64,
        ...(extractedIdentity ? { accountEmail: extractedIdentity } : {}),
        ...(tokenMatch ? { oauthToken: tokenMatch[0] } : {}),
        linkedAt: new Date().toISOString(),
    };
    const { encrypted, keyId } = encryptCredentialBundle(bundlePayload, aad);

    const existingCount = await prisma.userVideoAgentAccount.count({
        where: { userId, projectId: scopedProjectId, status: 'CONNECTED' },
    });
    const defaultLabel = getProviderDisplayName(provider);
    const resolvedLabel = accountLabelRaw || extractedIdentity || defaultLabel;

    await prisma.userVideoAgentAccount.upsert({
        where: { userId_projectId_provider: { userId, projectId: scopedProjectId, provider } },
        update: {
            authMode: 'oauth_session',
            accountLabel: resolvedLabel,
            status: 'CONNECTED',
            credentialBundleEnc: encrypted,
            credentialKeyId: keyId,
            lastError: null,
            quotaExhaustedAt: null,
            quotaResetAt: null,
            lastQuotaMessage: null,
            ...(existingCount === 0 ? { isDefault: true } : {}),
        },
        create: {
            userId,
            projectId: scopedProjectId,
            provider,
            authMode: 'oauth_session',
            accountLabel: resolvedLabel,
            status: 'CONNECTED',
            credentialBundleEnc: encrypted,
            credentialKeyId: keyId,
            isDefault: existingCount === 0,
        },
    });

    await prisma.userVideoAgentAuthSession.update({
        where: { id: sessionId },
        data: { status: 'completed', authCodeEnc: null, completedAt: new Date(), error: null },
    });
}

export async function detectSavedDeviceCredential(
    provider: InteractiveProvider,
    homeDir: string,
    rawLogs = ''
): Promise<boolean> {
    const cleanLogs = rawLogs.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '');
    const candidatesByProvider: Partial<Record<InteractiveProvider, string[]>> = {
        GITHUB_COPILOT: [
            path.join(homeDir, '.copilot', 'config.json'),
            path.join(homeDir, '.copilot', 'hosts.json'),
            path.join(homeDir, '.config', 'gh', 'hosts.yml'),
        ],
        CODEX_CLI: [path.join(homeDir, '.codex', 'auth.json')],
        KILO_CODE: [
            path.join(homeDir, '.local', 'share', 'kilo', 'auth.json'),
            path.join(homeDir, '.local', 'share', 'kilo', 'account.json'),
            path.join(homeDir, '.config', 'kilo', 'auth.json'),
            path.join(homeDir, '.config', 'kilo', 'account.json'),
            path.join(homeDir, '.config', 'kilo', 'kilo.json'),
        ],
    };

    for (const file of candidatesByProvider[provider] || []) {
        const raw = await fs.promises.readFile(file, 'utf8').catch(() => '');
        if (!raw || raw.trim().length < 8) continue;
        if (
            /(?:oauth_token|access_token|refresh_token|logged_in_users|id_token|tokens|copilot_token|gho_|ghu_|api_key|apiKey)/i.test(
                raw
            )
        ) {
            return true;
        }
    }

    if (
        provider === 'GITHUB_COPILOT' &&
        /(?:successfully authenticated|logged in as|you're all set)/i.test(cleanLogs)
    ) {
        return true;
    }
    return false;
}

async function finalizeDeviceCodeSession(
    prisma: any,
    handle: LiveAuthHandle,
    forceSuccess = false
): Promise<void> {
    if (handle.completing) return;
    handle.completing = true;
    if (handle.fileWatchTimer) {
        clearInterval(handle.fileWatchTimer);
        handle.fileWatchTimer = undefined;
    }
    try {
        const cleanLogs = handle.logs.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '');
        const hasCred = forceSuccess || (await detectSavedDeviceCredential(handle.provider, handle.homeDir, cleanLogs));
        if (!hasCred && handle.exitCode !== 0) {
            await prisma.userVideoAgentAuthSession.updateMany({
                where: { id: handle.sessionId, status: { in: ['starting', 'awaiting_code', 'submitting_code', 'exchanging_code'] } },
                data: {
                    status: 'failed',
                    authCodeEnc: null,
                    error: formatAuthStartFailureMessage(getProviderDisplayName(handle.provider), cleanLogs),
                },
            });
            return;
        }
        await persistInteractiveAccountCredentials(
            prisma,
            handle.sessionId,
            handle.userId,
            handle.projectId,
            handle,
            cleanLogs,
            '',
            null
        );
    } catch (err: any) {
        await prisma.userVideoAgentAuthSession
            .update({
                where: { id: handle.sessionId },
                data: {
                    status: 'failed',
                    authCodeEnc: null,
                    error: String(err?.message || 'Device sign-in failed').slice(0, 500),
                },
            })
            .catch(() => {});
    } finally {
        await cleanupHandle(handle.sessionId);
    }
}

async function completeInteractiveLoginSession(prisma: any, session: any): Promise<void> {
    const handle = activeSessions.get(session.id);
    if (!handle || handle.exited) {
        await prisma.userVideoAgentAuthSession.update({
            where: { id: session.id },
            data: { status: 'failed', error: 'Sign-in container is no longer active. Please restart sign-in.' },
        });
        await cleanupHandle(session.id);
        return;
    }
    if (handle.completing) return;
    handle.completing = true;

    const claimed = await prisma.userVideoAgentAuthSession.updateMany({
        where: { id: session.id, status: 'submitting_code' },
        data: { status: 'exchanging_code' },
    });
    if (claimed.count === 0) return;

    try {
        const provider = handle.provider;
        const aad = { userId: session.userId, provider };
        const decoded = decryptCredentialBundle(session.authCodeEnc, aad);
        const authCode = String(decoded.authCode || '').trim();
        const accountLabelRaw = decoded.accountLabel ? String(decoded.accountLabel).trim() : null;

        handle.proc.stdin.write(`${authCode}\n`);
        handle.proc.stdin.end();

        // Wait up to 20s for CLI code exchange and clean exit 0
        const deadline = Date.now() + 20_000;
        while (!handle.exited && Date.now() < deadline) {
            await new Promise((r) => setTimeout(r, 300));
        }

        if (!handle.exited || handle.exitCode !== 0) {
            throw new Error(`Sign-in did not succeed: ${handle.logs.slice(-500)}`);
        }

        const cleanLogs = handle.logs.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '');
        const scopedProjectId = String(session.projectId || '').trim();
        await persistInteractiveAccountCredentials(
            prisma,
            session.id,
            session.userId,
            scopedProjectId,
            handle,
            cleanLogs,
            authCode,
            accountLabelRaw
        );
    } catch (err: any) {
        await prisma.userVideoAgentAuthSession.update({
            where: { id: session.id },
            data: { status: 'failed', authCodeEnc: null, error: String(err?.message || 'Code exchange failed').slice(0, 500) },
        });
    } finally {
        await cleanupHandle(session.id);
    }
}

async function extractIdentityFromHomeDir(homeDir: string, logs: string): Promise<string | null> {
    const candidateFiles: string[] = [
        path.join(homeDir, '.gemini', 'google_accounts.json'),
        path.join(homeDir, '.gemini', 'oauth_creds.json'),
        path.join(homeDir, '.claude.json'),
        path.join(homeDir, '.claude', '.credentials.json'),
        path.join(homeDir, '.local', 'share', 'devin', 'credentials.toml'),
        path.join(homeDir, '.config', 'devin', 'credentials.toml'),
        path.join(homeDir, '.codex', 'auth.json'),
        path.join(homeDir, '.copilot', 'config.json'),
        path.join(homeDir, '.local', 'share', 'kilo', 'auth.json'),
        path.join(homeDir, '.config', 'kilo', 'auth.json'),
        path.join(homeDir, '.local', 'share', 'opencode', 'auth.json'),
    ];

    const collectFiles = async (dir: string, depth: number) => {
        if (depth > 3) return;
        const entries = await fs.promises.readdir(dir, { withFileTypes: true }).catch(() => []);
        for (const e of entries) {
            if (e.name === '.cache' || e.name === '.npm' || e.name === 'node_modules') continue;
            const full = path.join(dir, e.name);
            if (e.isDirectory()) {
                await collectFiles(full, depth + 1);
            } else if (e.isFile() && /\.(json|toml|creds)$/i.test(e.name) && !candidateFiles.includes(full)) {
                candidateFiles.push(full);
            }
        }
    };
    await collectFiles(homeDir, 0);

    const ignoredDomains = new Set(['example.com', 'anthropic.com', 'noreply.anthropic.com', 'cognition.ai']);
    const isValidEmail = (v: string) =>
        /^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$/.test(v) &&
        !ignoredDomains.has(v.split('@')[1]?.toLowerCase() || '');

    for (const file of candidateFiles) {
        const raw = await fs.promises.readFile(file, 'utf8').catch(() => '');
        if (!raw || raw.length > 256 * 1024) continue;
        if (file.endsWith('.json')) {
            try {
                const obj = JSON.parse(raw);
                for (const c of [
                    obj?.active,
                    obj?.email,
                    obj?.emailAddress,
                    obj?.accountEmail,
                    obj?.oauthAccount?.emailAddress,
                    obj?.oauthAccount?.email,
                    obj?.claudeAiOauth?.emailAddress,
                    obj?.user?.email,
                    obj?.account?.email,
                ]) {
                    if (typeof c === 'string' && isValidEmail(c.trim())) return c.trim();
                }
                for (const tok of [obj?.id_token, obj?.idToken, obj?.access_token, obj?.token]) {
                    if (typeof tok === 'string' && tok.split('.').length === 3) {
                        try {
                            const claims = JSON.parse(
                                Buffer.from(tok.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8')
                            );
                            const em = claims?.email || claims?.upn || claims?.preferred_username;
                            if (typeof em === 'string' && isValidEmail(em.trim())) return em.trim();
                        } catch {
                            // ignore malformed JWT
                        }
                    }
                }
                for (const lbl of [
                    obj?.oauthAccount?.displayName,
                    obj?.oauthAccount?.organizationName,
                    obj?.orgName,
                    obj?.username,
                    Array.isArray(obj?.logged_in_users) ? obj.logged_in_users[0]?.login : null,
                    obj?.login,
                ]) {
                    if (typeof lbl === 'string' && lbl.trim().length >= 2) return lbl.trim().slice(0, 80);
                }
            } catch {
                // ignore malformed json
            }
        }
        if (file.endsWith('.toml')) {
            const m = raw.match(/(?:^|\n)\s*(?:email|user_email|username|user|org_name|org_id)\s*=\s*["']([^"']+)["']/i);
            if (m?.[1]?.trim()) return m[1].trim().slice(0, 80);
        }
    }

    const logEmails = logs.match(/[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}/g) || [];
    for (const em of logEmails) {
        if (isValidEmail(em)) return em;
    }
    return null;
}

export function startAuthSessionWorker(prisma: any): NodeJS.Timeout {
    const tick = async () => {
        try {
            const now = Date.now();
            for (const [id, h] of activeSessions.entries()) {
                if (h.completing) continue;
                if (h.exited || h.expiresAtMs <= now) {
                    void cleanupHandle(id);
                }
            }

            const pending: any[] = await prisma.userVideoAgentAuthSession.findMany({
                where: {
                    provider: { in: [...INTERACTIVE_PROVIDERS] },
                    status: 'pending',
                    expiresAt: { gt: new Date() },
                },
                take: 6,
            });
            setFastLaneDemand(pending.length > 0 || activeSessions.size > 0, 'auth');
            for (const s of pending) {
                if (!hasHostContainerHeadroom('fast')) break;
                void startInteractiveLoginSession(prisma, s);
            }

            const submitting: any[] = await prisma.userVideoAgentAuthSession.findMany({
                where: {
                    provider: { in: [...INTERACTIVE_PROVIDERS] },
                    status: 'submitting_code',
                    expiresAt: { gt: new Date() },
                },
                take: 6,
            });
            for (const s of submitting) {
                const h = activeSessions.get(s.id);
                if (h && !h.completing) {
                    void completeInteractiveLoginSession(prisma, s);
                }
            }
        } catch (err: any) {
            console.warn('[auth-sessions] poll error:', err?.message || err);
        }
    };

    return setInterval(() => void tick(), 500);
}
