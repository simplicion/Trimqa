export type AgentProviderId =
    | 'CLAUDE_CODE'
    | 'ANTIGRAVITY'
    | 'DEVIN'
    | 'CODEX_CLI'
    | 'KILO_CODE'
    | 'GITHUB_COPILOT'
    | 'GEMINI_CLI'
    | 'OPENCODE'
    | 'MISTRAL_VIBE';

export const PROVIDER_PRIORITY_ORDER: readonly AgentProviderId[] = [
    'ANTIGRAVITY',
    'CLAUDE_CODE',
    'DEVIN',
    'CODEX_CLI',
    'KILO_CODE',
    'GITHUB_COPILOT',
    'GEMINI_CLI',
    'OPENCODE',
    'MISTRAL_VIBE',
];

export const PROVIDER_DISPLAY_NAMES: Record<AgentProviderId, string> = {
    ANTIGRAVITY: 'Google Antigravity',
    CLAUDE_CODE: 'Claude Code',
    DEVIN: 'Devin',
    CODEX_CLI: 'OpenAI Codex CLI',
    KILO_CODE: 'Kilo Code',
    GITHUB_COPILOT: 'GitHub Copilot CLI',
    GEMINI_CLI: 'Gemini CLI',
    OPENCODE: 'OpenCode',
    MISTRAL_VIBE: 'Mistral Vibe',
};

export function providerPriorityRank(provider: string): number {
    const idx = PROVIDER_PRIORITY_ORDER.indexOf(String(provider || '').toUpperCase() as AgentProviderId);
    return idx === -1 ? 999 : idx;
}

export function getProviderDisplayName(provider: string): string {
    const key = String(provider || '').toUpperCase() as AgentProviderId;
    return PROVIDER_DISPLAY_NAMES[key] || String(provider || 'AI Engine');
}

export interface SandboxCredentialMaterial {
    /** Environment variables injected ONLY into the ephemeral sandbox container */
    env: Record<string, string>;
    /** Cleanup/capture hook called after sandbox exit to persist refreshed tokens */
    captureUpdatedBundle: (homeDir: string, previous: Record<string, unknown>) => Promise<Record<string, unknown> | null>;
}

export interface AgentProviderAdapter {
    readonly provider: AgentProviderId;
    /** Materializes decrypted credentials strictly inside the job's isolated homeDir */
    prepareCredentials(homeDir: string, bundle: Record<string, unknown>, authMode: string): Promise<SandboxCredentialMaterial>;
}
