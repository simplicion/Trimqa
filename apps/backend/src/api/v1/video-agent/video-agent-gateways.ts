export type FreeByokGatewayId =
    | 'google_ai_studio'
    | 'openrouter_free'
    | 'nvidia_nim'
    | 'groq_cloud'
    | 'sambanova'
    | 'cerebras'
    | 'cloudflare_workers_ai'
    | 'custom_openai';

export interface ByokGatewayPreset {
    id: FreeByokGatewayId;
    name: string;
    shortName: string;
    baseUrl: string;
    defaultModel: string;
    keyPrefixHint: string;
    signupUrl: string;
    freeLimitsNote: string;
    requiresAccountId?: boolean;
}

export const FREE_BYOK_GATEWAY_PRESETS: readonly ByokGatewayPreset[] = [
    {
        id: 'google_ai_studio',
        name: 'Google AI Studio ($0 Free)',
        shortName: 'AI Studio',
        baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
        defaultModel: 'gemini-2.5-flash',
        keyPrefixHint: 'AIza...',
        signupUrl: 'https://aistudio.google.com/apikey',
        freeLimitsNote: '$0, no card · 1M+ token context · personal daily Gemini Flash quota',
    },
    {
        id: 'openrouter_free',
        name: 'OpenRouter (:free Gateway)',
        shortName: 'OpenRouter',
        baseUrl: 'https://openrouter.ai/api/v1',
        defaultModel: 'openrouter/free',
        keyPrefixHint: 'sk-or-v1-...',
        signupUrl: 'https://openrouter.ai/keys',
        freeLimitsNote: '$0, no card (20 RPM / 50 RPD; 1,000 RPD once $10 lifetime balance exists)',
    },
    {
        id: 'nvidia_nim',
        name: 'NVIDIA NIM ($0 Developer)',
        shortName: 'NVIDIA NIM',
        baseUrl: 'https://integrate.api.nvidia.com/v1',
        defaultModel: 'qwen/qwen3-coder-480b-a35b-instruct',
        keyPrefixHint: 'nvapi-...',
        signupUrl: 'https://build.nvidia.com/',
        freeLimitsNote: '$0, no card · 40 RPM personal quota across Qwen, DeepSeek & Llama',
    },
    {
        id: 'groq_cloud',
        name: 'GroqCloud ($0 Fast Inference)',
        shortName: 'GroqCloud',
        baseUrl: 'https://api.groq.com/openai/v1',
        defaultModel: 'qwen/qwen3-32b',
        keyPrefixHint: 'gsk_...',
        signupUrl: 'https://console.groq.com/keys',
        freeLimitsNote: '$0, no card · 10-30 RPM · ~200K tokens/day ultra-fast LPU',
    },
    {
        id: 'sambanova',
        name: 'SambaNova Cloud ($0 Free)',
        shortName: 'SambaNova',
        baseUrl: 'https://api.sambanova.ai/v1',
        defaultModel: 'Qwen3-32B',
        keyPrefixHint: 'Paste SambaNova API key',
        signupUrl: 'https://cloud.sambanova.ai/',
        freeLimitsNote: '$0 cardless · 20 RPM / 20 RPD (~200K tokens/day) best for Aider/lean edits',
    },
    {
        id: 'cerebras',
        name: 'Cerebras Inference (Free Trial)',
        shortName: 'Cerebras',
        baseUrl: 'https://api.cerebras.ai/v1',
        defaultModel: 'qwen-3-coder-480b',
        keyPrefixHint: 'csk-...',
        signupUrl: 'https://cloud.cerebras.ai/',
        freeLimitsNote: 'Developer free trial credits · extreme token throughput',
    },
    {
        id: 'cloudflare_workers_ai',
        name: 'Cloudflare Workers AI ($0)',
        shortName: 'Cloudflare AI',
        baseUrl: 'https://api.cloudflare.com/client/v4/accounts/{ACCOUNT_ID}/ai/v1',
        defaultModel: '@cf/qwen/qwen2.5-coder-32b-instruct',
        keyPrefixHint: 'CF Workers AI token',
        signupUrl: 'https://dash.cloudflare.com/',
        freeLimitsNote: '$0 Workers Free plan · 10,000 Neurons/day personal quota',
        requiresAccountId: true,
    },
    {
        id: 'custom_openai',
        name: 'Custom OpenAI / Azure / Local URL',
        shortName: 'Custom URL',
        baseUrl: '',
        defaultModel: '',
        keyPrefixHint: 'sk-... or Azure / Foundry key',
        signupUrl: '',
        freeLimitsNote: 'Connect Azure AI Foundry, vLLM, Ollama, or any OpenAI-compatible API',
    },
];

export const FREE_BYOK_GATEWAY_MAP = new Map<FreeByokGatewayId, ByokGatewayPreset>(
    FREE_BYOK_GATEWAY_PRESETS.map((g) => [g.id, g])
);

export function normalizeGatewayId(raw?: string | null): FreeByokGatewayId | null {
    const clean = String(raw || '').trim().toLowerCase().replace(/-/g, '_');
    if (!clean) return null;
    return FREE_BYOK_GATEWAY_MAP.has(clean as FreeByokGatewayId)
        ? (clean as FreeByokGatewayId)
        : null;
}

export function resolveGatewayConfig(params: {
    gatewayId?: string | null;
    baseUrl?: string | null;
    model?: string | null;
    accountId?: string | null;
}): {
    gatewayId: FreeByokGatewayId | null;
    baseUrl: string | null;
    model: string | null;
    accountId: string | null;
} {
    const gatewayId = normalizeGatewayId(params.gatewayId);
    const preset = gatewayId ? FREE_BYOK_GATEWAY_MAP.get(gatewayId) : undefined;
    const accountId = String(params.accountId || '').trim() || null;
    let baseUrl = String(params.baseUrl || '').trim() || (preset?.baseUrl ? preset.baseUrl : null);
    if (baseUrl && baseUrl.includes('{ACCOUNT_ID}') && accountId) {
        baseUrl = baseUrl.replace(/\{ACCOUNT_ID\}/g, accountId);
    }
    const model = String(params.model || '').trim() || (preset?.defaultModel ? preset.defaultModel : null);
    return { gatewayId, baseUrl, model, accountId };
}
