import zlib from 'zlib';
import { maskAccountLabel } from './video-agent-vault';

const GENERIC_LABELS = new Set([
    'google antigravity',
    'antigravity',
    'claude code',
    'claude',
    'devin',
    'devin cli',
    'openai codex cli',
    'codex cli',
    'codex',
    'kilo code',
    'kilo',
    'github copilot cli',
    'github copilot',
    'copilot',
    'gemini cli',
    'gemini',
    'opencode',
    'opencode free models ($0)',
    'mistral vibe',
    'vibe',
    'connected',
    'api key',
]);

const IGNORED_EMAIL_DOMAINS = new Set([
    'example.com',
    'anthropic.com',
    'noreply.anthropic.com',
    'cognition.ai',
]);

const SECRET_PREFIX_RE = /^(sk-|AIza|cog_|apk_|dvn_|gho_|ghu_|github_pat_|ksk_|opencode_)[A-Za-z0-9_-]{8,}/;

export function isGenericOrMaskedAccountLabel(label?: string | null): boolean {
    if (!label) return true;
    const trimmed = label.trim();
    if (!trimmed) return true;
    if (GENERIC_LABELS.has(trimmed.toLowerCase())) return true;
    if (/^[^@\s]{1,3}\*\*\*@/.test(trimmed) || /^[^@\s]{1,3}\*\*\*$/.test(trimmed)) return true;
    return false;
}

/**
 * Preserves the exact logged-in email or account ID/label so creators can distinguish multiple
 * accounts, while masking raw API tokens if accidentally pasted into the label field.
 */
export function sanitizeAccountLabel(raw?: string | null): string | null {
    if (!raw) return null;
    const trimmed = String(raw).trim().replace(/\s+/g, ' ');
    if (!trimmed) return null;
    if (SECRET_PREFIX_RE.test(trimmed)) {
        return maskAccountLabel(trimmed);
    }
    return trimmed.slice(0, 120);
}

function isValidEmail(val: string): boolean {
    return /^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$/.test(val) &&
        !IGNORED_EMAIL_DOMAINS.has(val.split('@')[1]?.toLowerCase() || '');
}

function decodeJwtClaims(token: string): Record<string, unknown> | null {
    const parts = token.trim().split('.');
    if (parts.length !== 3) return null;
    try {
        const b64 = parts[1].replace(/-/g, '+').replace(/_/g, '/');
        const json = Buffer.from(b64, 'base64').toString('utf8');
        const parsed = JSON.parse(json);
        return parsed && typeof parsed === 'object' ? parsed : null;
    } catch {
        return null;
    }
}

export function extractIdentityFromStructuredText(filename: string, text: string): string | null {
    const lower = filename.toLowerCase();
    const trimmed = text.trim();
    if (!trimmed) return null;

    if (lower.endsWith('.json')) {
        try {
            const obj = JSON.parse(trimmed);
            if (obj && typeof obj === 'object') {
                const emailCandidates = [
                    obj.active,
                    obj.email,
                    obj.emailAddress,
                    obj.accountEmail,
                    obj.oauthAccount?.emailAddress,
                    obj.oauthAccount?.email,
                    obj.claudeAiOauth?.emailAddress,
                    obj.user?.email,
                    obj.account?.email,
                    Array.isArray(obj.old) ? obj.old[0] : null,
                ];
                for (const c of emailCandidates) {
                    if (typeof c === 'string' && isValidEmail(c.trim())) {
                        return c.trim();
                    }
                }
                for (const tokField of [obj.id_token, obj.idToken, obj.access_token, obj.accessToken, obj.token]) {
                    if (typeof tokField === 'string') {
                        const claims = decodeJwtClaims(tokField);
                        const claimEmail = claims?.email || claims?.upn || claims?.preferred_username;
                        if (typeof claimEmail === 'string' && isValidEmail(claimEmail.trim())) {
                            return claimEmail.trim();
                        }
                    }
                }
                const labelCandidates = [
                    obj.oauthAccount?.displayName,
                    obj.oauthAccount?.organizationName,
                    obj.orgName,
                    obj.org_name,
                    obj.username,
                    obj.user?.name,
                ];
                for (const c of labelCandidates) {
                    if (typeof c === 'string' && c.trim().length >= 2 && !isGenericOrMaskedAccountLabel(c)) {
                        return c.trim().slice(0, 80);
                    }
                }
            }
        } catch {
            // Fall through to pattern scan
        }
    }

    if (lower.endsWith('.toml')) {
        const kvMatch = trimmed.match(/(?:^|\n)\s*(?:email|user_email|username|user|org_name|org_id)\s*=\s*["']([^"']+)["']/i);
        if (kvMatch?.[1] && !isGenericOrMaskedAccountLabel(kvMatch[1])) {
            return kvMatch[1].trim().slice(0, 80);
        }
    }

    const emails = trimmed.match(/[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}/g) || [];
    for (const em of emails) {
        if (isValidEmail(em)) return em;
    }
    return null;
}

function iterateTarGzEntries(gzBuf: Buffer): Array<{ name: string; content: string }> {
    const raw = zlib.gunzipSync(gzBuf, { maxOutputLength: 8 * 1024 * 1024 });
    const entries: Array<{ name: string; content: string }> = [];
    let offset = 0;
    while (offset + 512 <= raw.length) {
        const header = raw.subarray(offset, offset + 512);
        const isZeroBlock = header.every((b) => b === 0);
        if (isZeroBlock) break;

        const rawName = header.subarray(0, 100).toString('utf8').replace(/\0.*$/, '').trim();
        const sizeStr = header.subarray(124, 136).toString('utf8').replace(/\0.*$/, '').trim();
        const typeFlag = String.fromCharCode(header[156] || 48);
        const size = parseInt(sizeStr || '0', 8);
        offset += 512;

        if (!Number.isFinite(size) || size < 0 || offset + size > raw.length) break;

        if ((typeFlag === '0' || typeFlag === '\0') && size > 0 && size <= 256 * 1024) {
            const cleanName = rawName.replace(/^\.\//, '');
            if (/\.(json|toml|creds)$/i.test(cleanName)) {
                entries.push({
                    name: cleanName,
                    content: raw.subarray(offset, offset + size).toString('utf8'),
                });
            }
        }
        offset += Math.ceil(size / 512) * 512;
    }
    return entries;
}

const PRIORITY_FILE_PATTERNS = [
    /google_accounts\.json$/i,
    /oauth_creds\.json$/i,
    /\.claude\.json$/i,
    /\.credentials\.json$/i,
    /credentials\.toml$/i,
];

/**
 * Extracts the exact logged-in email / ID from a decrypted credential bundle (including `homeTarB64`),
 * prioritizing known provider identity files before falling back to secondary metadata.
 */
export function extractAccountIdentityFromBundle(bundle: Record<string, unknown>): string | null {
    for (const key of ['accountEmail', 'email', 'userEmail', 'username', 'orgName', 'orgId']) {
        const val = bundle[key];
        if (typeof val === 'string' && val.trim() && !isGenericOrMaskedAccountLabel(val)) {
            return sanitizeAccountLabel(val);
        }
    }

    for (const tokKey of ['idToken', 'id_token', 'oauthToken', 'sessionJson', 'credentialsJson', 'credentialsToml']) {
        const raw = bundle[tokKey];
        if (typeof raw !== 'string' || !raw.trim()) continue;
        const claims = decodeJwtClaims(raw);
        const claimEmail = claims?.email || claims?.upn || claims?.preferred_username;
        if (typeof claimEmail === 'string' && isValidEmail(claimEmail.trim())) {
            return claimEmail.trim();
        }
        const ext = tokKey === 'credentialsToml' ? 'credentials.toml' : 'session.json';
        const found = extractIdentityFromStructuredText(ext, raw);
        if (found) return sanitizeAccountLabel(found);
    }

    if (typeof bundle.homeTarB64 === 'string' && bundle.homeTarB64.trim()) {
        try {
            const entries = iterateTarGzEntries(Buffer.from(bundle.homeTarB64, 'base64'));
            entries.sort((a, b) => {
                const idxA = PRIORITY_FILE_PATTERNS.findIndex((p) => p.test(a.name));
                const idxB = PRIORITY_FILE_PATTERNS.findIndex((p) => p.test(b.name));
                const rankA = idxA === -1 ? 99 : idxA;
                const rankB = idxB === -1 ? 99 : idxB;
                return rankA - rankB;
            });
            for (const entry of entries) {
                const found = extractIdentityFromStructuredText(entry.name, entry.content);
                if (found) return sanitizeAccountLabel(found);
            }
        } catch {
            // Malformed or oversized archive is ignored safely
        }
    }

    return null;
}
