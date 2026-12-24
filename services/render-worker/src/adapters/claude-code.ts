import fs from 'fs';
import path from 'path';
import { AgentProviderAdapter, SandboxCredentialMaterial } from './types';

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
        } else if (typeof bundle.configTarballB64 === 'string') {
            const targetDir = path.join(homeDir, '.claude');
            await fs.promises.mkdir(targetDir, { recursive: true, mode: 0o700 });
            const tarPath = path.join(targetDir, 'session.json');
            await fs.promises.writeFile(tarPath, JSON.stringify(bundle), { mode: 0o600 });
        } else if (typeof bundle.credentialsJson === 'string') {
            const targetDir = path.join(homeDir, '.claude');
            await fs.promises.mkdir(targetDir, { recursive: true, mode: 0o700 });
            await fs.promises.writeFile(path.join(targetDir, '.credentials.json'), bundle.credentialsJson, { mode: 0o600 });
        }

        return {
            env,
            async captureUpdatedBundle(dir: string, previous: Record<string, unknown>) {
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
