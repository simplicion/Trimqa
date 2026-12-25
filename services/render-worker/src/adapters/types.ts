export type AgentProviderId = 'CLAUDE_CODE' | 'ANTIGRAVITY' | 'DEVIN';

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
