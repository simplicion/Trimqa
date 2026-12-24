import crypto from 'crypto';

const ALGORITHM = 'aes-256-gcm';
const IV_LENGTH = 12;
const AUTH_TAG_LENGTH = 16;

function getVaultKey(): { key: Buffer; keyId: string } {
    const raw = (process.env.VIDEO_AGENT_VAULT_KEY || '').trim();
    if (!raw) {
        throw new Error('VIDEO_AGENT_VAULT_KEY is required by render-worker.');
    }
    const keyId = (process.env.VIDEO_AGENT_VAULT_KEY_ID || 'v1').trim();
    if (/^[0-9a-fA-F]{64}$/.test(raw)) {
        return { key: Buffer.from(raw, 'hex'), keyId };
    }
    try {
        const b64 = Buffer.from(raw, 'base64');
        if (b64.length === 32) {
            return { key: b64, keyId };
        }
    } catch {
        // Fall through
    }
    return { key: crypto.createHash('sha256').update(raw, 'utf8').digest(), keyId };
}

export function encryptCredentialBundle(
    payload: Record<string, unknown>,
    aadContext: { userId: string; companyId: string; provider: string }
): { encrypted: string; keyId: string } {
    const { key, keyId } = getVaultKey();
    const iv = crypto.randomBytes(IV_LENGTH);
    const cipher = crypto.createCipheriv(ALGORITHM, key, iv, { authTagLength: AUTH_TAG_LENGTH });
    cipher.setAAD(Buffer.from(`${aadContext.companyId}:${aadContext.userId}:${aadContext.provider}`, 'utf8'));

    const plaintext = Buffer.from(JSON.stringify(payload), 'utf8');
    const ciphertext = Buffer.concat([cipher.update(plaintext), cipher.final()]);
    const authTag = cipher.getAuthTag();

    return {
        encrypted: [keyId, iv.toString('base64'), authTag.toString('base64'), ciphertext.toString('base64')].join(':'),
        keyId,
    };
}

export function decryptCredentialBundle(
    encrypted: string,
    aadContext: { userId: string; companyId: string; provider: string }
): Record<string, unknown> {
    const { key } = getVaultKey();
    const parts = String(encrypted || '').split(':');
    if (parts.length !== 4) {
        throw new Error('Invalid encrypted credential bundle format.');
    }
    const [, ivB64, tagB64, dataB64] = parts;
    const iv = Buffer.from(ivB64, 'base64');
    const authTag = Buffer.from(tagB64, 'base64');
    const ciphertext = Buffer.from(dataB64, 'base64');

    const decipher = crypto.createDecipheriv(ALGORITHM, key, iv, { authTagLength: AUTH_TAG_LENGTH });
    decipher.setAAD(Buffer.from(`${aadContext.companyId}:${aadContext.userId}:${aadContext.provider}`, 'utf8'));
    decipher.setAuthTag(authTag);

    const decrypted = Buffer.concat([decipher.update(ciphertext), decipher.final()]);
    return JSON.parse(decrypted.toString('utf8'));
}
