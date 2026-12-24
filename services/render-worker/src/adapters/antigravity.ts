import fs from 'fs';
import path from 'path';
import { AgentProviderAdapter, SandboxCredentialMaterial } from './types';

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
