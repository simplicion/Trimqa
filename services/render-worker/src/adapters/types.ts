export type AgentProviderId =
    | 'CLAUDE_CODE'
    | 'ANTIGRAVITY'
    | 'DEVIN'
    | 'CODEX_CLI'
    | 'KIRO_CLI'
    | 'CLINE_CLI'
    | 'GOOSE_CLI'
    | 'KILO_CODE'
    | 'GITHUB_COPILOT'
    | 'GEMINI_CLI'
    | 'OPENCODE'
    | 'QWEN_CODE'
    | 'AIDER_CLI'
    | 'MISTRAL_VIBE'
    | 'ROVO_DEV';

export const PROVIDER_PRIORITY_ORDER: readonly AgentProviderId[] = [
    'ANTIGRAVITY',
    'CLAUDE_CODE',
    'DEVIN',
    'CODEX_CLI',
    'KIRO_CLI',
    'CLINE_CLI',
    'GOOSE_CLI',
    'KILO_CODE',
    'GITHUB_COPILOT',
    'GEMINI_CLI',
    'OPENCODE',
    'QWEN_CODE',
    'AIDER_CLI',
    'MISTRAL_VIBE',
    'ROVO_DEV',
];

export const PROVIDER_DISPLAY_NAMES: Record<AgentProviderId, string> = {
    ANTIGRAVITY: 'Google Antigravity',
    CLAUDE_CODE: 'Claude Code',
    DEVIN: 'Devin',
    CODEX_CLI: 'OpenAI Codex CLI',
    KIRO_CLI: 'AWS Kiro CLI',
    CLINE_CLI: 'Cline CLI',
    GOOSE_CLI: 'Goose CLI (Block)',
    KILO_CODE: 'Kilo Code',
    GITHUB_COPILOT: 'GitHub Copilot CLI',
    GEMINI_CLI: 'Gemini CLI',
    OPENCODE: 'OpenCode',
    QWEN_CODE: 'Qwen Code (BYOK)',
    AIDER_CLI: 'Aider CLI',
    MISTRAL_VIBE: 'Mistral Vibe',
    ROVO_DEV: 'Atlassian Rovo Dev',
};

export function getProviderDisplayName(provider: AgentProviderId | string): string {
    const upper = String(provider || '').toUpperCase() as AgentProviderId;
    return PROVIDER_DISPLAY_NAMES[upper] || String(provider || '');
}

export function providerPriorityRank(provider: string): number {
    const idx = PROVIDER_PRIORITY_ORDER.indexOf(String(provider || '').toUpperCase() as AgentProviderId);
    return idx === -1 ? 999 : idx;
}

export interface SandboxCredentialMaterial {
    env: Record<string, string>;
    captureUpdatedBundle: (
        homeDir: string,
        previousBundle: Record<string, unknown>
    ) => Promise<Record<string, unknown> | null>;
}

export interface AgentProviderAdapter {
    readonly provider: AgentProviderId;
    prepareCredentials(
        homeDir: string,
        bundle: Record<string, unknown>,
        authMode: string
    ): Promise<SandboxCredentialMaterial>;
}
