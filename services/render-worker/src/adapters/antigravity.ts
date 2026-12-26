import { spawn } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { AgentProviderAdapter, SandboxCredentialMaterial } from './types';
import { TAR_CREDENTIAL_EXCLUDES } from './tar-excludes';

function extractTarB64(b64: string, destDir: string): Promise<void> {
    return new Promise((resolve, reject) => {
        const tmpTar = path.join(os.tmpdir(), `agy-restore-${Date.now()}-${Math.random().toString(36).slice(2)}.tar.gz`);
        fs.writeFileSync(tmpTar, Buffer.from(b64, 'base64'));
        const untar = spawn('tar', ['-xzf', tmpTar, '-C', destDir]);
        untar.on('close', (c) => {
            fs.rmSync(tmpTar, { force: true });
            c === 0 ? resolve() : reject(new Error(`tar extract failed (${c})`));
        });
        untar.on('error', (err) => {
            fs.rmSync(tmpTar, { force: true });
            reject(err);
        });
    });
}

function packHomeB64(srcDir: string): Promise<string> {
    return new Promise((resolve, reject) => {
        const tmpTar = path.join(os.tmpdir(), `agy-save-${Date.now()}-${Math.random().toString(36).slice(2)}.tar.gz`);
        const tar = spawn('tar', ['--ignore-failed-read', '--warning=no-file-changed', '-czf', tmpTar, ...TAR_CREDENTIAL_EXCLUDES, '-C', srcDir, '.']);
        tar.on('close', (c) => {
            try {
                if (c !== 0 && c !== 1) return reject(new Error(`tar pack failed (${c})`));
                const b64 = fs.readFileSync(tmpTar).toString('base64');
                resolve(b64);
            } finally {
                fs.rmSync(tmpTar, { force: true });
            }
        });
        tar.on('error', reject);
    });
}

export const antigravityAdapter: AgentProviderAdapter = {
    provider: 'ANTIGRAVITY',
    async prepareCredentials(
        homeDir: string,
        bundle: Record<string, unknown>,
        authMode: string
    ): Promise<SandboxCredentialMaterial> {
        const env: Record<string, string> = {
            AGENT_PROVIDER: 'ANTIGRAVITY',
            HOME: '/home/renderuser',
            XDG_CONFIG_HOME: '/home/renderuser/.config',
        };

        if (authMode === 'api_key' && typeof bundle.apiKey === 'string') {
            env.GEMINI_API_KEY = bundle.apiKey;
        } else if (typeof bundle.homeTarB64 === 'string') {
            await extractTarB64(bundle.homeTarB64, homeDir);
        } else if (typeof bundle.serviceAccountJson === 'string') {
            const configDir = path.join(homeDir, '.gemini', 'antigravity-cli');
            await fs.promises.mkdir(configDir, { recursive: true, mode: 0o700 });
            const saPath = path.join(configDir, 'sa.json');
            await fs.promises.writeFile(saPath, bundle.serviceAccountJson, { mode: 0o600 });
            env.GOOGLE_APPLICATION_CREDENTIALS = '/home/renderuser/.gemini/antigravity-cli/sa.json';
        } else if (typeof bundle.settingsJson === 'string') {
            const configDir = path.join(homeDir, '.gemini', 'antigravity-cli');
            await fs.promises.mkdir(configDir, { recursive: true, mode: 0o700 });
            await fs.promises.writeFile(path.join(configDir, 'settings.json'), bundle.settingsJson, { mode: 0o600 });
        } else if (typeof bundle.sessionJson === 'string') {
            const configDir = path.join(homeDir, '.gemini', 'antigravity-cli');
            await fs.promises.mkdir(configDir, { recursive: true, mode: 0o700 });
            await fs.promises.writeFile(path.join(configDir, 'session.json'), bundle.sessionJson, { mode: 0o600 });
        }

        return {
            env,
            async captureUpdatedBundle(dir: string, previous: Record<string, unknown>) {
                if (typeof previous.homeTarB64 === 'string') {
                    const updatedB64 = await packHomeB64(dir).catch(() => null);
                    if (updatedB64 && updatedB64 !== previous.homeTarB64) {
                        return { ...previous, homeTarB64: updatedB64, refreshedAt: new Date().toISOString() };
                    }
                    return null;
                }
                const sessionFile = path.join(dir, '.gemini', 'antigravity-cli', 'session.json');
                try {
                    const updated = await fs.promises.readFile(sessionFile, 'utf8');
                    if (updated && updated !== previous.sessionJson) {
                        return { ...previous, sessionJson: updated, refreshedAt: new Date().toISOString() };
                    }
                } catch {
                    // No updated session written
                }
                return null;
            },
        };
    },
};
