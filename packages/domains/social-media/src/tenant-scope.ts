/**
 * User-scoping helpers shared by the social-media services.
 *
 * Services look records up with `findFirst({ where: { id, userId } })` and write with
 * `updateMany` / `deleteMany` carrying the same `userId` scope, answering 404 when nothing matches.
 */

/** Typed error with an HTTP status; routes map `statusCode` / `code` straight to the response. */
export class SocialDomainError extends Error {
    readonly code: string;
    readonly statusCode: number;
    readonly details?: Record<string, any>;

    constructor(code: string, statusCode: number, message: string, details?: Record<string, any>) {
        super(message);
        this.name = 'SocialDomainError';
        this.code = code;
        this.statusCode = statusCode;
        this.details = details;
    }
}

export const notFound = (what: string) => new SocialDomainError('NOT_FOUND', 404, `${what} not found`);

export const isSocialDomainError = (e: unknown): e is SocialDomainError => e instanceof SocialDomainError;

/** Throws 401 when no authenticated user is known. */
export function requireUserId(userId: string | undefined | null): string {
    if (!userId) throw new SocialDomainError('UNAUTHENTICATED', 401, 'Authentication required');
    return String(userId);
}

/** @deprecated Use requireUserId */
export const requireCompanyId = requireUserId;

/** Account fields safe to embed in any response (never the legacy plaintext token columns or the vault). */
export const SAFE_ACCOUNT_SELECT = { id: true, platform: true, accountName: true, username: true, profileImageUrl: true, reauthRequired: true, isActive: true } as const;

/**
 * Server-side account reference for the token vault (id/userId/platform/reauth) and provider calls
 * (platformAccountId). Still no token columns: tokens come only from `SocialTokenVault.getAccessToken`.
 */
export const VAULT_ACCOUNT_SELECT = { ...SAFE_ACCOUNT_SELECT, userId: true, platformAccountId: true, projectId: true, metadata: true } as const;

/**
 * Calendar pieces carry a nullable `userId` (older rows may inherit from parent calendar).
 */
export const pieceScope = (id: string, userId: string) => ({ id, OR: [{ userId }, { userId: null, calendar: { userId } }] });
