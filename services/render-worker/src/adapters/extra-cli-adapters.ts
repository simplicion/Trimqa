import fs from 'fs';
import path from 'path';
import { AgentProviderAdapter, AgentProviderId, SandboxCredentialMaterial } from './types';
import { extractHomeTarB64, packHomeTarB64 } from './home-archive';

interface ExtraCliAdapterSpec {
    provider: AgentProviderId;
    tarPrefix: string;
    apiKeyEnvNames: string[];
    resolveExtraEnv?: (apiKey: string) => Record<string, string>;
    allowFreeTierWithoutSecret?: boolean;
    staticEnv?: Record<string, string>;
    seedHomeFiles?: (homeDir: string, bundle: Record<string, unknown>) => void;
    captureTarOnHomeAuth?: boolean;
}

function createCliAdapter(spec: ExtraCliAdapterSpec): AgentProviderAdapter {
    return {
        provider: spec.provider,
        async prepareCredentials(
            homeDir: string,
            bundle: Record<string, unknown>,
            authMode: string
        ): Promise<SandboxCredentialMaterial> {
            const normalizedMode = String(authMode || '').toLowerCase();
            const env: Record<string, string> = {
                AGENT_PROVIDER: spec.provider,
                HOME: '/home/renderuser',
                XDG_DATA_HOME: '/home/renderuser/.local/share',
                XDG_CONFIG_HOME: '/home/renderuser/.config',
                ...(spec.staticEnv || {}),
            };
            const apiKey = typeof bundle.apiKey === 'string' ? bundle.apiKey.trim() : '';
            const homeTarB64 = typeof bundle.homeTarB64 === 'string' ? bundle.homeTarB64.trim() : '';

            if (spec.seedHomeFiles) {
                spec.seedHomeFiles(homeDir, bundle);
            }

            if (normalizedMode === 'api_key' && apiKey) {
                for (const keyName of spec.apiKeyEnvNames) {
                    env[keyName] = apiKey;
                }
                if (spec.resolveExtraEnv) {
                    Object.assign(env, spec.resolveExtraEnv(apiKey));
                }
                return { env, captureUpdatedBundle: async () => null };
            }

            if (homeTarB64) {
                await extractHomeTarB64(spec.tarPrefix, homeTarB64, homeDir);
                if (spec.seedHomeFiles) {
                    spec.seedHomeFiles(homeDir, bundle);
                }
                return {
                    env,
                    captureUpdatedBundle: async (updatedHomeDir, previous) => {
                        if (!spec.captureTarOnHomeAuth) return null;
                        const updatedTarB64 = await packHomeTarB64(spec.tarPrefix, updatedHomeDir);
                        return { ...previous, homeTarB64: updatedTarB64 };
                    },
                };
            }

            if (apiKey) {
                for (const keyName of spec.apiKeyEnvNames) {
                    env[keyName] = apiKey;
                }
                if (spec.resolveExtraEnv) {
                    Object.assign(env, spec.resolveExtraEnv(apiKey));
                }
                return { env, captureUpdatedBundle: async () => null };
            }

            if (spec.allowFreeTierWithoutSecret || normalizedMode === 'free_tier' || bundle.mode === 'free_tier') {
                return {
                    env,
                    captureUpdatedBundle: async (updatedHomeDir, previous) => {
                        if (!spec.captureTarOnHomeAuth) return null;
                        const updatedTarB64 = await packHomeTarB64(spec.tarPrefix, updatedHomeDir);
                        return { ...previous, homeTarB64: updatedTarB64 };
                    },
                };
            }

            throw new Error(`No usable ${spec.provider} credentials in credential bundle.`);
        },
    };
}

export const codexCliAdapter = createCliAdapter({
    provider: 'CODEX_CLI',
    tarPrefix: 'codex',
    apiKeyEnvNames: ['OPENAI_API_KEY', 'CODEX_API_KEY'],
    staticEnv: { CODEX_HOME: '/home/renderuser/.codex' },
    captureTarOnHomeAuth: true,
    seedHomeFiles: (homeDir, bundle) => {
        if (typeof bundle.authJson === 'string' && bundle.authJson.trim()) {
            const codexDir = path.join(homeDir, '.codex');
            fs.mkdirSync(codexDir, { recursive: true });
            fs.writeFileSync(path.join(codexDir, 'auth.json'), bundle.authJson, { mode: 0o600 });
        }
    },
});

export const kiloCodeAdapter = createCliAdapter({
    provider: 'KILO_CODE',
    tarPrefix: 'kilo',
    apiKeyEnvNames: ['KILOCODE_API_KEY', 'KILO_API_KEY'],
    allowFreeTierWithoutSecret: true,
    captureTarOnHomeAuth: true,
});

export const githubCopilotAdapter = createCliAdapter({
    provider: 'GITHUB_COPILOT',
    tarPrefix: 'copilot',
    apiKeyEnvNames: ['COPILOT_GITHUB_TOKEN', 'GH_TOKEN', 'GITHUB_TOKEN'],
    staticEnv: { COPILOT_HOME: '/home/renderuser/.copilot' },
    captureTarOnHomeAuth: true,
});

export const geminiCliAdapter = createCliAdapter({
    provider: 'GEMINI_CLI',
    tarPrefix: 'gemini',
    apiKeyEnvNames: ['GEMINI_API_KEY', 'GOOGLE_API_KEY'],
    captureTarOnHomeAuth: true,
    seedHomeFiles: (homeDir) => {
        const geminiDir = path.join(homeDir, '.gemini');
        fs.mkdirSync(geminiDir, { recursive: true });
        const trustPath = path.join(geminiDir, 'trustedFolders.json');
        let existing: Record<string, string> = {};
        try {
            if (fs.existsSync(trustPath)) {
                existing = JSON.parse(fs.readFileSync(trustPath, 'utf8'));
            }
        } catch {
            existing = {};
        }
        existing['/workspace/project'] = 'TRUST_FOLDER';
        fs.writeFileSync(trustPath, JSON.stringify(existing), { mode: 0o600 });
    },
});

export const opencodeAdapter = createCliAdapter({
    provider: 'OPENCODE',
    tarPrefix: 'opencode',
    apiKeyEnvNames: ['OPENCODE_API_KEY'],
    staticEnv: { OPENCODE_DISABLE_AUTOUPDATE: '1' },
    allowFreeTierWithoutSecret: true,
    captureTarOnHomeAuth: true,
    resolveExtraEnv: (apiKey): Record<string, string> => {
        if (apiKey.startsWith('sk-ant-')) return { ANTHROPIC_API_KEY: apiKey };
        if (apiKey.startsWith('AIza')) return { GEMINI_API_KEY: apiKey };
        if (apiKey.startsWith('sk-or-')) return { OPENROUTER_API_KEY: apiKey };
        if (apiKey.startsWith('sk-')) return { OPENAI_API_KEY: apiKey };
        return {};
    },
});

export const mistralVibeAdapter = createCliAdapter({
    provider: 'MISTRAL_VIBE',
    tarPrefix: 'vibe',
    apiKeyEnvNames: ['MISTRAL_API_KEY'],
    captureTarOnHomeAuth: true,
});
