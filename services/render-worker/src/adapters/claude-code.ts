import { spawn } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { AgentProviderAdapter, SandboxCredentialMaterial } from './types';
import { TAR_CREDENTIAL_EXCLUDES } from './tar-excludes';

function extractTarB64(b64: string, destDir: string): Promise<void> {
    return new Promise((resolve, reject) => {
        const tmpTar = path.join(os.tmpdir(), `claude-restore-${Date.now()}-${Math.random().toString(36).slice(2)}.tar.gz`);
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
        const tmpTar = path.join(os.tmpdir(), `claude-save-${Date.now()}-${Math.random().toString(36).slice(2)}.tar.gz`);
        const tar = spawn('tar', ['--ignore-failed-read', '--warning=no-file-changed', '-czf', tmpTar, ...TAR_CREDENTIAL_EXCLUDES, '-C', srcDir, '.']);
        tar.on('close', (c) => {
            try {
                if (c !== 0 && c !== 1) return reject(new Error(`tar pack failed (${c})`));
                resolve(fs.readFileSync(tmpTar).toString('base64'));
            } finally {
                fs.rmSync(tmpTar, { force: true });
            }
        });
        tar.on('error', reject);
    });
}

export const claudeCodeAdapter: AgentProviderAdapter = {
    provider: 'CLAUDE_CODE',
    async prepareCredentials(
        homeDir: string,
        bundle: Record<string, unknown>,
        authMode: string
    ): Promise<SandboxCredentialMaterial> {
        const env: Record<string, string> = {
            AGENT_PROVIDER: 'CLAUDE_CODE',
            HOME: '/home/renderuser',
            XDG_CONFIG_HOME: '/home/renderuser/.config',
        };

        if (authMode === 'api_key' && typeof bundle.apiKey === 'string') {
            env.ANTHROPIC_API_KEY = bundle.apiKey;
        } else {
            if (typeof bundle.homeTarB64 === 'string') {
                await extractTarB64(bundle.homeTarB64, homeDir);
            }
            if (typeof bundle.oauthToken === 'string') {
                env.CLAUDE_CODE_OAUTH_TOKEN = bundle.oauthToken;
            } else if (typeof bundle.authCode === 'string' && bundle.authCode.startsWith('sk-ant-oat')) {
                env.CLAUDE_CODE_OAUTH_TOKEN = bundle.authCode;
            } else if (typeof bundle.credentialsJson === 'string') {
                const targetDir = path.join(homeDir, '.claude');
                await fs.promises.mkdir(targetDir, { recursive: true, mode: 0o700 });
                await fs.promises.writeFile(path.join(targetDir, '.credentials.json'), bundle.credentialsJson, { mode: 0o600 });
            } else if (typeof bundle.configTarballB64 === 'string') {
                const targetDir = path.join(homeDir, '.claude');
                await fs.promises.mkdir(targetDir, { recursive: true, mode: 0o700 });
                await fs.promises.writeFile(path.join(targetDir, 'session.json'), JSON.stringify(bundle), { mode: 0o600 });
            }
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
                const credsFile = path.join(dir, '.claude', '.credentials.json');
                try {
                    const updated = await fs.promises.readFile(credsFile, 'utf8');
                    if (updated && updated !== previous.credentialsJson) {
                        return { ...previous, credentialsJson: updated, refreshedAt: new Date().toISOString() };
                    }
                } catch {
                    // No updated credentials written
                }
                return null;
            },
        };
    },
};
