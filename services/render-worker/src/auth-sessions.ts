import { ChildProcessWithoutNullStreams, spawn } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { decryptCredentialBundle, encryptCredentialBundle } from './vault';

const SANDBOX_IMAGE = process.env.RENDER_SANDBOX_IMAGE || 'trimqa/render-sandbox:latest';

interface LiveAuthHandle {
    sessionId: string;
    companyId: string;
    userId: string;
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

async function startAntigravityLoginSession(prisma: any, session: any): Promise<void> {
    const claimed = await prisma.userVideoAgentAuthSession.updateMany({
        where: { id: session.id, status: 'pending' },
        data: { status: 'starting' },
    });
    if (claimed.count === 0) return;

    const homeDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), `trimqa-auth-${session.id.slice(0, 8)}-`));
    const containerName = `trimqa-auth-${session.id.slice(0, 12)}`;

    const uid = typeof process.getuid === 'function' ? process.getuid() : 1000;
    const gid = typeof process.getgid === 'function' ? process.getgid() : 1000;
    const proc = spawn('docker', [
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
        '--entrypoint', 'agy',
        SANDBOX_IMAGE,
        'login',
        '--no-browser',
    ]);

    const handle: LiveAuthHandle = {
        sessionId: session.id,
        companyId: session.companyId,
        userId: session.userId,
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

    let urlPublished = false;
    const onChunk = async (chunk: Buffer) => {
        handle.logs += chunk.toString('utf8');
        if (urlPublished) return;
        const m = handle.logs.match(/https:\/\/accounts\.google\.com\/[^\s]+/);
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

    // Fail fast if no URL appeared within 10s
    setTimeout(() => {
        if (!urlPublished) {
            void prisma.userVideoAgentAuthSession
                .updateMany({
                    where: { id: session.id, status: 'starting' },
                    data: { status: 'failed', error: `Could not capture Google sign-in URL: ${handle.logs.slice(-400)}` },
                })
                .catch(() => {});
            void cleanupHandle(session.id);
        }
    }, 10_000);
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

async function completeAntigravityLoginSession(prisma: any, session: any): Promise<void> {
    const handle = activeSessions.get(session.id);
    if (!handle || handle.exited) {
        await prisma.userVideoAgentAuthSession.update({
            where: { id: session.id },
            data: { status: 'failed', error: 'Sign-in container is no longer active. Please restart Google sign-in.' },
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
        const aad = { companyId: session.companyId, userId: session.userId, provider: 'ANTIGRAVITY' };
        const decoded = decryptCredentialBundle(session.authCodeEnc, aad);
        const authCode = String(decoded.authCode || '').trim();
        const accountLabelRaw = decoded.accountLabel ? String(decoded.accountLabel).trim() : null;

        handle.proc.stdin.write(`${authCode}\n`);
        handle.proc.stdin.end();

        // Wait up to 15s for `agy login --no-browser` to exchange the code and exit 0
        const deadline = Date.now() + 15_000;
        while (!handle.exited && Date.now() < deadline) {
            await new Promise((r) => setTimeout(r, 300));
        }

        if (!handle.exited || handle.exitCode !== 0) {
            throw new Error(`Antigravity login did not succeed: ${handle.logs.slice(-500)}`);
        }

        const homeTarB64 = await packHomeTarB64(handle.homeDir);
        const { encrypted, keyId } = encryptCredentialBundle(
            { homeTarB64, linkedAt: new Date().toISOString() },
            aad
        );

        const existingCount = await prisma.userVideoAgentAccount.count({
            where: { userId: session.userId, companyId: session.companyId, status: 'CONNECTED' },
        });

        await prisma.userVideoAgentAccount.upsert({
            where: { userId_provider: { userId: session.userId, provider: 'ANTIGRAVITY' } },
            update: {
                companyId: session.companyId,
                authMode: 'oauth_session',
                ...(accountLabelRaw ? { accountLabel: accountLabelRaw } : {}),
                status: 'CONNECTED',
                credentialBundleEnc: encrypted,
                credentialKeyId: keyId,
                lastError: null,
                ...(existingCount === 0 ? { isDefault: true } : {}),
            },
            create: {
                companyId: session.companyId,
                userId: session.userId,
                provider: 'ANTIGRAVITY',
                authMode: 'oauth_session',
                accountLabel: accountLabelRaw || 'Google Antigravity',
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
                where: { provider: 'ANTIGRAVITY', status: 'pending', expiresAt: { gt: new Date() } },
                take: 4,
            });
            for (const s of pending) {
                void startAntigravityLoginSession(prisma, s);
            }

            const submitting: any[] = await prisma.userVideoAgentAuthSession.findMany({
                where: { provider: 'ANTIGRAVITY', status: 'submitting_code', expiresAt: { gt: new Date() } },
                take: 4,
            });
            for (const s of submitting) {
                const h = activeSessions.get(s.id);
                if (h && !h.completing) {
                    void completeAntigravityLoginSession(prisma, s);
                }
            }
        } catch (err: any) {
            console.warn('[auth-sessions] poll error:', err?.message || err);
        }
    };

    return setInterval(() => void tick(), 500);
}
