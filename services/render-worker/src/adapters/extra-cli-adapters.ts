import fs from 'fs';
import path from 'path';
import { AgentProviderAdapter, AgentProviderId, SandboxCredentialMaterial } from './types';
import { extractHomeTarB64, packHomeTarB64 } from './home-archive';

interface ExtraCliAdapterSpec {
    provider: AgentProviderId;
    tarPrefix: string;
    apiKeyEnvNames: string[];
    resolveExtraEnv?: (apiKey: string, bundle: Record<string, unknown>) => Record<string, string>;
    allowFreeTierWithoutSecret?: boolean;
    freeTierDefaultModel?: string;
    staticEnv?: Record<string, string>;
    seedHomeFiles?: (homeDir: string, bundle: Record<string, unknown>, authMode: string) => void;
    captureTarOnHomeAuth?: boolean;
}

function inferKeyProviderEnv(apiKey: string): Record<string, string> {
    if (apiKey.startsWith('sk-ant-')) return { ANTHROPIC_API_KEY: apiKey };
    if (apiKey.startsWith('AIza')) return { GEMINI_API_KEY: apiKey, GOOGLE_API_KEY: apiKey };
    if (apiKey.startsWith('sk-or-')) return { OPENROUTER_API_KEY: apiKey };
    if (apiKey.startsWith('gsk_')) return { GROQ_API_KEY: apiKey };
    if (apiKey.startsWith('nvapi-')) return { NVIDIA_API_KEY: apiKey };
    if (apiKey.startsWith('csk-')) return { CEREBRAS_API_KEY: apiKey };
    if (apiKey.startsWith('sk-')) return { OPENAI_API_KEY: apiKey };
    return {};
}

function injectGatewayAndKeyEnv(
    env: Record<string, string>,
    bundle: Record<string, unknown>,
    apiKey: string,
    spec: ExtraCliAdapterSpec
): void {
    for (const keyName of spec.apiKeyEnvNames) {
        env[keyName] = apiKey;
    }
    Object.assign(env, inferKeyProviderEnv(apiKey));

    const gatewayId = typeof bundle.gatewayId === 'string' ? bundle.gatewayId.trim().toLowerCase() : '';
    const baseUrl = typeof bundle.baseUrl === 'string' ? bundle.baseUrl.trim() : '';
    const model = typeof bundle.model === 'string' ? bundle.model.trim() : '';
    const accountId = typeof bundle.accountId === 'string' ? bundle.accountId.trim() : '';
    const email = typeof bundle.email === 'string' ? bundle.email.trim() : '';

    if (baseUrl) {
        env.OPENAI_BASE_URL = baseUrl;
        env.OPENAI_API_BASE = baseUrl;
        if (!env.OPENAI_API_KEY) env.OPENAI_API_KEY = apiKey;
    }
    if (model) {
        env.TRIMQA_AGENT_MODEL = model;
        env.OPENAI_MODEL = model;
    }
    if (gatewayId === 'google_ai_studio') {
        env.GEMINI_API_KEY = apiKey;
        env.GOOGLE_API_KEY = apiKey;
    } else if (gatewayId === 'openrouter_free') {
        env.OPENROUTER_API_KEY = apiKey;
    } else if (gatewayId === 'nvidia_nim') {
        env.NVIDIA_API_KEY = apiKey;
    } else if (gatewayId === 'groq_cloud') {
        env.GROQ_API_KEY = apiKey;
    } else if (gatewayId === 'sambanova') {
        env.SAMBANOVA_API_KEY = apiKey;
    } else if (gatewayId === 'cerebras') {
        env.CEREBRAS_API_KEY = apiKey;
    } else if (gatewayId === 'cloudflare_workers_ai') {
        env.CLOUDFLARE_API_KEY = apiKey;
        if (accountId) env.CLOUDFLARE_ACCOUNT_ID = accountId;
    }

    if (email) {
        env.TRIMQA_ROVO_EMAIL = email;
        env.ATLASSIAN_USERNAME = email;
    }
    if (spec.resolveExtraEnv) {
        Object.assign(env, spec.resolveExtraEnv(apiKey, bundle));
    }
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
                spec.seedHomeFiles(homeDir, bundle, normalizedMode);
            }

            if (normalizedMode === 'api_key' && apiKey) {
                injectGatewayAndKeyEnv(env, bundle, apiKey, spec);
                return { env, captureUpdatedBundle: async () => null };
            }

            if (homeTarB64) {
                await extractHomeTarB64(spec.tarPrefix, homeTarB64, homeDir);
                if (spec.seedHomeFiles) {
                    spec.seedHomeFiles(homeDir, bundle, normalizedMode);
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
                injectGatewayAndKeyEnv(env, bundle, apiKey, spec);
                return { env, captureUpdatedBundle: async () => null };
            }

            if (spec.allowFreeTierWithoutSecret || normalizedMode === 'free_tier' || bundle.mode === 'free_tier') {
                if (spec.freeTierDefaultModel && !env.TRIMQA_AGENT_MODEL) {
                    env.TRIMQA_AGENT_MODEL = spec.freeTierDefaultModel;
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

export const kiroCliAdapter = createCliAdapter({
    provider: 'KIRO_CLI',
    tarPrefix: 'kiro',
    apiKeyEnvNames: ['KIRO_API_KEY'],
    captureTarOnHomeAuth: true,
});

export const clineCliAdapter = createCliAdapter({
    provider: 'CLINE_CLI',
    tarPrefix: 'cline',
    apiKeyEnvNames: ['OPENAI_API_KEY', 'CLINE_API_KEY'],
    staticEnv: { CLINE_DATA_DIR: '/home/renderuser/.cline/data' },
    captureTarOnHomeAuth: true,
    seedHomeFiles: (homeDir, bundle) => {
        const apiKey = typeof bundle.apiKey === 'string' ? bundle.apiKey.trim() : '';
        if (!apiKey) return;
        const clineDir = path.join(homeDir, '.cline');
        const settingsDir = path.join(clineDir, 'data', 'settings');
        fs.mkdirSync(settingsDir, { recursive: true });
        const model = typeof bundle.model === 'string' && bundle.model.trim() ? bundle.model.trim() : 'gemini-2.5-flash';
        const baseUrl = typeof bundle.baseUrl === 'string' ? bundle.baseUrl.trim() : '';
        fs.writeFileSync(
            path.join(clineDir, 'config.json'),
            JSON.stringify({ apiProvider: 'openai', openAiBaseUrl: baseUrl || undefined, openAiModelId: model }, null, 2),
            { mode: 0o600 }
        );
        fs.writeFileSync(
            path.join(settingsDir, 'providers.json'),
            JSON.stringify(
                {
                    'openai-compatible': {
                        settings: {
                            provider: 'openai-compatible',
                            baseUrl: baseUrl || 'https://api.openai.com/v1',
                            apiKey,
                            modelId: model,
                        },
                        updatedAt: new Date().toISOString(),
                        tokenSource: 'manual',
                    },
                },
                null,
                2
            ),
            { mode: 0o600 }
        );
    },
});

export const gooseCliAdapter = createCliAdapter({
    provider: 'GOOSE_CLI',
    tarPrefix: 'goose',
    apiKeyEnvNames: ['OPENAI_API_KEY'],
    captureTarOnHomeAuth: true,
    seedHomeFiles: (homeDir, bundle) => {
        const model = typeof bundle.model === 'string' ? bundle.model.trim() : '';
        const baseUrl = typeof bundle.baseUrl === 'string' ? bundle.baseUrl.trim() : '';
        const gatewayId = typeof bundle.gatewayId === 'string' ? bundle.gatewayId.trim().toLowerCase() : '';
        const provider =
            gatewayId === 'google_ai_studio'
                ? 'google'
                : gatewayId === 'openrouter_free'
                  ? 'openrouter'
                  : 'openai';
        const cfgDir = path.join(homeDir, '.config', 'goose');
        fs.mkdirSync(cfgDir, { recursive: true });
        const cfgPath = path.join(cfgDir, 'config.yaml');
        if (!fs.existsSync(cfgPath)) {
            const lines = [`GOOSE_PROVIDER: ${provider}`];
            if (model) lines.push(`GOOSE_MODEL: ${model}`);
            if (baseUrl && provider === 'openai') lines.push(`OPENAI_HOST: ${baseUrl}`);
            fs.writeFileSync(cfgPath, lines.join('\n') + '\n', { mode: 0o600 });
        }
    },
});

export const kiloCodeAdapter = createCliAdapter({
    provider: 'KILO_CODE',
    tarPrefix: 'kilo',
    apiKeyEnvNames: ['KILOCODE_API_KEY', 'KILO_API_KEY'],
    allowFreeTierWithoutSecret: true,
    freeTierDefaultModel: 'kilo/kilo-auto/free',
    captureTarOnHomeAuth: true,
    resolveExtraEnv: (_apiKey, bundle): Record<string, string> => {
        const model = typeof bundle.model === 'string' ? bundle.model.trim() : '';
        const baseUrl = typeof bundle.baseUrl === 'string' ? bundle.baseUrl.trim() : '';
        if (baseUrl && model) {
            return { TRIMQA_AGENT_MODEL: model.startsWith('custom/') ? model : `custom/${model}` };
        }
        return {};
    },
    seedHomeFiles: (homeDir, bundle, authMode) => {
        const model = typeof bundle.model === 'string' ? bundle.model.trim() : '';
        const baseUrl = typeof bundle.baseUrl === 'string' ? bundle.baseUrl.trim() : '';
        if (authMode === 'api_key' && baseUrl && model) {
            const cfgDir = path.join(homeDir, '.config', 'kilo');
            fs.mkdirSync(cfgDir, { recursive: true });
            fs.writeFileSync(
                path.join(cfgDir, 'kilo.json'),
                JSON.stringify(
                    {
                        $schema: 'https://app.kilo.ai/config.json',
                        provider: {
                            custom: {
                                npm: '@ai-sdk/openai-compatible',
                                options: { baseURL: baseUrl, apiKey: '{env:OPENAI_API_KEY}' },
                                models: { [model]: { name: model } },
                            },
                        },
                        model: model.startsWith('custom/') ? model : `custom/${model}`,
                    },
                    null,
                    2
                ),
                { mode: 0o600 }
            );
        }
    },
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
    resolveExtraEnv: (_apiKey, bundle): Record<string, string> => {
        const model = typeof bundle.model === 'string' ? bundle.model.trim() : '';
        const baseUrl = typeof bundle.baseUrl === 'string' ? bundle.baseUrl.trim() : '';
        if (baseUrl && model) {
            return { TRIMQA_AGENT_MODEL: model.startsWith('custom/') ? model : `custom/${model}` };
        }
        return {};
    },
    seedHomeFiles: (homeDir, bundle, authMode) => {
        const model = typeof bundle.model === 'string' ? bundle.model.trim() : '';
        const baseUrl = typeof bundle.baseUrl === 'string' ? bundle.baseUrl.trim() : '';
        if (authMode === 'api_key' && baseUrl && model) {
            const cfgDir = path.join(homeDir, '.config', 'opencode');
            fs.mkdirSync(cfgDir, { recursive: true });
            fs.writeFileSync(
                path.join(cfgDir, 'opencode.json'),
                JSON.stringify({
                    $schema: 'https://opencode.ai/config.json',
                    provider: {
                        custom: {
                            npm: '@ai-sdk/openai-compatible',
                            options: { baseURL: baseUrl, apiKey: '{env:OPENAI_API_KEY}' },
                            models: { [model]: { name: model } },
                        },
                    },
                    model: model.startsWith('custom/') ? model : `custom/${model}`,
                }, null, 2),
                { mode: 0o600 }
            );
        }
    },
});

export const qwenCodeAdapter = createCliAdapter({
    provider: 'QWEN_CODE',
    tarPrefix: 'qwen',
    apiKeyEnvNames: ['OPENAI_API_KEY', 'QWEN_API_KEY'],
    captureTarOnHomeAuth: true,
});

export const aiderCliAdapter = createCliAdapter({
    provider: 'AIDER_CLI',
    tarPrefix: 'aider',
    apiKeyEnvNames: ['OPENAI_API_KEY'],
    staticEnv: { AIDER_ANALYTICS: 'false' },
    captureTarOnHomeAuth: true,
    resolveExtraEnv: (_apiKey, bundle): Record<string, string> => {
        const model = typeof bundle.model === 'string' ? bundle.model.trim() : '';
        const gatewayId = typeof bundle.gatewayId === 'string' ? bundle.gatewayId.trim().toLowerCase() : '';
        if (!model) return {};
        if (gatewayId === 'openrouter_free' && !model.startsWith('openrouter/')) {
            return { TRIMQA_AGENT_MODEL: `openrouter/${model}` };
        }
        if (gatewayId === 'groq_cloud' && !model.startsWith('groq/')) {
            return { TRIMQA_AGENT_MODEL: `groq/${model}` };
        }
        if (gatewayId === 'google_ai_studio' && !model.startsWith('gemini/')) {
            return { TRIMQA_AGENT_MODEL: `gemini/${model}` };
        }
        return {};
    },
});

export const mistralVibeAdapter = createCliAdapter({
    provider: 'MISTRAL_VIBE',
    tarPrefix: 'vibe',
    apiKeyEnvNames: ['MISTRAL_API_KEY'],
    captureTarOnHomeAuth: true,
});

export const rovoDevAdapter = createCliAdapter({
    provider: 'ROVO_DEV',
    tarPrefix: 'rovodev',
    apiKeyEnvNames: ['ATLASSIAN_API_TOKEN'],
    captureTarOnHomeAuth: true,
});
