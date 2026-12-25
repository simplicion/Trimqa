import { ChildProcessWithoutNullStreams, spawn } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { decryptCredentialBundle, encryptCredentialBundle } from './vault';

const SANDBOX_IMAGE = process.env.RENDER_SANDBOX_IMAGE || 'trimqa/render-sandbox:latest';

type InteractiveProvider = 'ANTIGRAVITY' | 'CLAUDE_CODE' | 'DEVIN';

interface LiveAuthHandle {
    sessionId: string;
    userId: string;
    provider: InteractiveProvider;
    homeDir: string;
    containerName: string;
    proc: ChildProcessWithoutNullStreams;
    expiresAtMs: number;
    exited: boolean;
    completing: boolean;
    exitCode: number | null;
    logs: string;
}

const activeSessions = new Map<string, LiveAuthHandle>();

async function cleanupHandle(sessionId: string): Promise<void> {
    const h = activeSessions.get(sessionId);
    if (!h) return;
    activeSessions.delete(sessionId);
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

async function startInteractiveLoginSession(prisma: any, session: any): Promise<void> {
    const claimed = await prisma.userVideoAgentAuthSession.updateMany({
        where: { id: session.id, status: 'pending' },
        data: { status: 'starting' },
    });
    if (claimed.count === 0) return;

    const rawProvider = String(session.provider || '');
    const provider: InteractiveProvider =
        rawProvider === 'CLAUDE_CODE'
            ? 'CLAUDE_CODE'
            : rawProvider === 'DEVIN'
              ? 'DEVIN'
              : 'ANTIGRAVITY';
    const homeDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), `trimqa-auth-${session.id.slice(0, 8)}-`));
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
        '-e', 'XDG_DATA_HOME=/home/renderuser/.local/share',
    ];

    const proc =
        provider === 'CLAUDE_CODE'
            ? spawn('docker', [
                  ...dockerBaseArgs,
                  '-e', 'TERM=xterm',
                  '--entrypoint', 'python3',
                  SANDBOX_IMAGE,
                  '-u',
                  '-c',
                  CLAUDE_PTY_BRIDGE_PY,
              ])
            : provider === 'DEVIN'
              ? spawn('docker', [
                    ...dockerBaseArgs,
                    '-e', 'TERM=xterm',
                    '--entrypoint', 'python3',
                    SANDBOX_IMAGE,
                    '-u',
                    '-c',
                    DEVIN_PTY_BRIDGE_PY,
                ])
              : spawn('docker', [
                    ...dockerBaseArgs,
                    '--entrypoint', 'agy',
                    SANDBOX_IMAGE,
                    'login',
                    '--no-browser',
                ]);

    const handle: LiveAuthHandle = {
        sessionId: session.id,
        userId: session.userId,
        provider,
        homeDir,
        containerName,
        proc,
        expiresAtMs: new Date(session.expiresAt).getTime(),
        exited: false,
        completing: false,
        exitCode: null,
        logs: '',
    };
    activeSessions.set(session.id, handle);

    const urlPattern =
        provider === 'CLAUDE_CODE'
            ? /https:\/\/claude\.ai\/oauth\/authorize\?[^\s\x07\x1b]+/
            : provider === 'DEVIN'
              ? /https:\/\/[a-z0-9.-]*devin\.ai\/[^\s\x07\x1b]+/
              : /https:\/\/accounts\.google\.com\/[^\s]+/;

    let urlPublished = false;
    const onChunk = async (chunk: Buffer) => {
        handle.logs += chunk.toString('utf8');
        if (urlPublished) return;
        const m = handle.logs.match(urlPattern);
        if (m) {
            urlPublished = true;
            await prisma.userVideoAgentAuthSession
                .update({
                    where: { id: session.id },
                    data: { authUrl: m[0], status: 'awaiting_code', error: null },
                })
                .catch(() => {});
        }
    };
    proc.stdout.on('data', (c) => void onChunk(c));
    proc.stderr.on('data', (c) => void onChunk(c));
    proc.on('close', (code) => {
        handle.exited = true;
        handle.exitCode = code ?? 1;
    });

    // Fail fast if no URL appeared within 12s
    setTimeout(() => {
        if (!urlPublished) {
            const label =
                provider === 'CLAUDE_CODE' ? 'Claude' : provider === 'DEVIN' ? 'Devin' : 'Google';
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
    }, 12_000);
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
                '--exclude=.cache',
                '--exclude=.npm',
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
        const tokenMatch =
            provider === 'CLAUDE_CODE'
                ? cleanLogs.match(/sk-ant-oat[a-zA-Z0-9_-]{20,}/)
                : provider === 'DEVIN' && /^(cog_|apk_|dvn_)/i.test(authCode)
                  ? [authCode]
                  : null;
        const homeTarB64 = await packHomeTarB64(handle.homeDir);
        const bundlePayload: Record<string, unknown> = {
            homeTarB64,
            ...(tokenMatch ? { oauthToken: tokenMatch[0] } : {}),
            linkedAt: new Date().toISOString(),
        };
        const { encrypted, keyId } = encryptCredentialBundle(bundlePayload, aad);

        const scopedProjectId = String(session.projectId || '').trim();
        const existingCount = await prisma.userVideoAgentAccount.count({
            where: { userId: session.userId, projectId: scopedProjectId, status: 'CONNECTED' },
        });
        const defaultLabel =
            provider === 'CLAUDE_CODE'
                ? 'Claude Code'
                : provider === 'DEVIN'
                  ? 'Devin'
                  : 'Google Antigravity';

        await prisma.userVideoAgentAccount.upsert({
            where: { userId_projectId_provider: { userId: session.userId, projectId: scopedProjectId, provider } },
            update: {
                authMode: 'oauth_session',
                ...(accountLabelRaw ? { accountLabel: accountLabelRaw } : {}),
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
                userId: session.userId,
                projectId: scopedProjectId,
                provider,
                authMode: 'oauth_session',
                accountLabel: accountLabelRaw || defaultLabel,
                status: 'CONNECTED',
                credentialBundleEnc: encrypted,
                credentialKeyId: keyId,
                isDefault: existingCount === 0,
            },
        });

        await prisma.userVideoAgentAuthSession.update({
            where: { id: session.id },
            data: { status: 'completed', authCodeEnc: null, completedAt: new Date(), error: null },
        });
    } catch (err: any) {
        await prisma.userVideoAgentAuthSession.update({
            where: { id: session.id },
            data: { status: 'failed', authCodeEnc: null, error: String(err?.message || 'Code exchange failed').slice(0, 500) },
        });
    } finally {
        await cleanupHandle(session.id);
    }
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
                where: { provider: { in: ['ANTIGRAVITY', 'CLAUDE_CODE', 'DEVIN'] }, status: 'pending', expiresAt: { gt: new Date() } },
                take: 4,
            });
            for (const s of pending) {
                void startInteractiveLoginSession(prisma, s);
            }

            const submitting: any[] = await prisma.userVideoAgentAuthSession.findMany({
                where: { provider: { in: ['ANTIGRAVITY', 'CLAUDE_CODE', 'DEVIN'] }, status: 'submitting_code', expiresAt: { gt: new Date() } },
                take: 4,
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
