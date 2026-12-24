import crypto from 'crypto';

const ALGORITHM = 'aes-256-gcm';
const IV_LENGTH = 12;
const AUTH_TAG_LENGTH = 16;

export class VaultNotConfiguredError extends Error {
    statusCode = 503;
    code = 'VAULT_NOT_CONFIGURED';
    constructor(message = 'VIDEO_AGENT_VAULT_KEY is not configured.') {
        super(message);
        this.name = 'VaultNotConfiguredError';
    }
}

export class VaultDecryptionError extends Error {
    statusCode = 500;
    code = 'VAULT_DECRYPTION_FAILED';
    constructor(message = 'Failed to decrypt video agent credential bundle.') {
        super(message);
        this.name = 'VaultDecryptionError';
    }
}

function getVaultKey(): { key: Buffer; keyId: string } {
    const raw = (process.env.VIDEO_AGENT_VAULT_KEY || '').trim();
    if (!raw) {
        throw new VaultNotConfiguredError();
    }
    const keyId = (process.env.VIDEO_AGENT_VAULT_KEY_ID || 'v1').trim();
    // Accept 32-byte base64 or 64-char hex directly; otherwise SHA-256 derive 32 bytes.
    if (/^[0-9a-fA-F]{64}$/.test(raw)) {
        return { key: Buffer.from(raw, 'hex'), keyId };
    }
    try {
        const b64 = Buffer.from(raw, 'base64');
        if (b64.length === 32) {
            return { key: b64, keyId };
        }
    } catch {
        // Fall through to SHA-256 derivation
    }
    return { key: crypto.createHash('sha256').update(raw, 'utf8').digest(), keyId };
}

export function isVaultConfigured(): boolean {
    return Boolean((process.env.VIDEO_AGENT_VAULT_KEY || '').trim());
}

/**
 * Encrypts a credential payload (JSON string or base64 tarball) with AES-256-GCM.
 * Format: `v1:<iv_b64>:<tag_b64>:<ciphertext_b64>`
 */
export function encryptCredentialBundle(
    payload: Record<string, unknown>,
    aadContext: { userId: string; companyId: string; provider: string }
): { encrypted: string; keyId: string } {
    const { key, keyId } = getVaultKey();
    const iv = crypto.randomBytes(IV_LENGTH);
    const cipher = crypto.createCipheriv(ALGORITHM, key, iv, { authTagLength: AUTH_TAG_LENGTH });
    // Bind ciphertext to the owning user, company, and provider so rows cannot be swapped.
    const aad = Buffer.from(`${aadContext.companyId}:${aadContext.userId}:${aadContext.provider}`, 'utf8');
    cipher.setAAD(aad);

    const plaintext = Buffer.from(JSON.stringify(payload), 'utf8');
    const ciphertext = Buffer.concat([cipher.update(plaintext), cipher.final()]);
    const authTag = cipher.getAuthTag();

    const encrypted = [
        keyId,
        iv.toString('base64'),
        authTag.toString('base64'),
        ciphertext.toString('base64'),
    ].join(':');

    return { encrypted, keyId };
}

/**
 * Decrypts a credential payload and verifies AAD ownership binding.
 * Any attempt to decrypt another user's ciphertext fails authentication.
 */
export function decryptCredentialBundle(
    encrypted: string,
    aadContext: { userId: string; companyId: string; provider: string }
): Record<string, unknown> {
    const { key } = getVaultKey();
    const parts = String(encrypted || '').split(':');
    if (parts.length !== 4) {
        throw new VaultDecryptionError('Invalid encrypted credential bundle format.');
    }
    const [, ivB64, tagB64, dataB64] = parts;
    try {
        const iv = Buffer.from(ivB64, 'base64');
        const authTag = Buffer.from(tagB64, 'base64');
        const ciphertext = Buffer.from(dataB64, 'base64');

        const decipher = crypto.createDecipheriv(ALGORITHM, key, iv, { authTagLength: AUTH_TAG_LENGTH });
        const aad = Buffer.from(`${aadContext.companyId}:${aadContext.userId}:${aadContext.provider}`, 'utf8');
        decipher.setAAD(aad);
        decipher.setAuthTag(authTag);

        const decrypted = Buffer.concat([decipher.update(ciphertext), decipher.final()]);
        return JSON.parse(decrypted.toString('utf8'));
    } catch {
        throw new VaultDecryptionError('Credential bundle failed integrity or ownership verification.');
    }
}

export function maskAccountLabel(raw?: string | null): string | null {
    if (!raw) return null;
    const trimmed = raw.trim();
    if (!trimmed) return null;
    const at = trimmed.indexOf('@');
    if (at > 0) {
        const local = trimmed.slice(0, at);
        const domain = trimmed.slice(at + 1);
        const visible = local.length <= 2 ? local[0] : local.slice(0, 2);
        return `${visible}***@${domain}`;
    }
    if (trimmed.length <= 4) return `${trimmed[0]}***`;
    return `${trimmed.slice(0, 3)}***`;
}
