import crypto from 'crypto';
import { Request, Response, NextFunction } from 'express';
import jwt from 'jsonwebtoken';
import { prisma, requestContext } from '@workspace/db';
import { isSessionActive } from '../services/session/active-session.service';
import { resolveCanonicalUser } from '../services/identity/canonical-user';

export interface AuthenticatedUser {
    id: string;
    ssoId?: string;
    email: string;
    role: string;
    name?: string;
    [key: string]: any;
}

export interface AuthenticatedRequest extends Request {
    user?: AuthenticatedUser;
}

// Short-lived in-memory cache of online-verified 180 Core SSO tokens (bounded by token exp & 5 min max)
const verifiedSsoCache = new Map<string, { payload: any; expiresAtMs: number }>();

export function clearAuthTokenCache(): void {
    verifiedSsoCache.clear();
}

function getJwtSecret(): string {
    const secret = process.env.JWT_SECRET || process.env.JWT_ACCESS_SECRET;
    if (secret && secret.trim().length > 0) return secret;
    if (process.env.NODE_ENV === 'production') {
        throw new Error('JWT_SECRET must be configured in production.');
    }
    return '180_social_studio_jwt_secret_dev';
}

type VerifySsoResult =
    | { status: 'ok'; payload: any }
    | { status: 'invalid' }
    | { status: 'unavailable' };

async function verify180CoreSsoToken(token: string): Promise<VerifySsoResult> {
    const unverified = jwt.decode(token) as any;
    if (unverified?.exp && typeof unverified.exp === 'number' && unverified.exp * 1000 <= Date.now()) {
        const expiredErr: any = new Error('Token expired');
        expiredErr.name = 'TokenExpiredError';
        throw expiredErr;
    }

    const identitySecret = process.env.IDENTITY_JWT_SECRET || process.env.IDENTITY_JWT_PUBLIC_KEY;
    if (identitySecret && identitySecret.trim().length > 0) {
        try {
            return { status: 'ok', payload: jwt.verify(token, identitySecret) as any };
        } catch (err: any) {
            if (err?.name === 'TokenExpiredError') throw err;
        }
    }

    const tokenHash = crypto.createHash('sha256').update(token).digest('hex');
    const cached = verifiedSsoCache.get(tokenHash);
    if (cached && cached.expiresAtMs > Date.now()) {
        return { status: 'ok', payload: cached.payload };
    }
    verifiedSsoCache.delete(tokenHash);

    const identityServer = (process.env.IDENTITY_SERVER_URL || 'https://api.180core.cloud').replace(/\/+$/, '');
    const endpoints = [
        `${identityServer}/api/oauth/userinfo`,
        `${identityServer}/api/v1/auth/userinfo`,
    ];

    let sawTransientError = false;
    let sawExplicitReject = false;

    for (const url of endpoints) {
        try {
            const controller = new AbortController();
            const timer = setTimeout(() => controller.abort(), 5000);
            const res = await fetch(url, {
                headers: { Authorization: `Bearer ${token}` },
                signal: controller.signal,
            }).finally(() => clearTimeout(timer));

            if (res.ok) {
                const body: any = await res.json();
                const profile = body?.user || body;
                const uid = profile?.id || profile?.userId || profile?.sub;
                const uemail = profile?.email;
                if (uid || uemail) {
                    const normalized = {
                        ...profile,
                        id: uid || uemail,
                        email: uemail,
                        role: 'user',
                        name: profile.name || profile.displayName || unverified?.name,
                    };
                    const jwtExpMs = unverified?.exp ? Number(unverified.exp) * 1000 : Date.now() + 5 * 60 * 1000;
                    const ttlUntil = Math.min(jwtExpMs, Date.now() + 5 * 60 * 1000);
                    if (verifiedSsoCache.size > 5000) verifiedSsoCache.clear();
                    verifiedSsoCache.set(tokenHash, { payload: normalized, expiresAtMs: ttlUntil });
                    return { status: 'ok', payload: normalized };
                }
            } else if (res.status === 401 || res.status === 403) {
                sawExplicitReject = true;
            } else if (res.status >= 500 || res.status === 429) {
                sawTransientError = true;
            }
        } catch {
            sawTransientError = true;
        }
    }

    if (sawTransientError && !sawExplicitReject) {
        return { status: 'unavailable' };
    }
    return { status: 'invalid' };
}

/**
 * Verifies the JWT Bearer token and attaches the canonical user identity to req.user.
 * Supports locally signed JWTs and authoritatively verified 180 Core SSO tokens.
 */
export async function protect(req: AuthenticatedRequest, res: Response, next: NextFunction) {
    try {
        let token: string | undefined;
        const authHeader = req.headers.authorization;
        if (authHeader && authHeader.startsWith('Bearer ')) {
            token = authHeader.substring(7);
        } else if (req.query.token) {
            token = req.query.token as string;
        }

        if (!token) {
            return res.status(401).json({ success: false, error: 'Authentication required. Please log in.' });
        }

        const secret = getJwtSecret();
        let decoded: any;
        try {
            decoded = jwt.verify(token, secret) as any;
        } catch (verifyErr: any) {
            if (verifyErr.name === 'TokenExpiredError') {
                return res.status(401).json({ success: false, error: 'Session expired. Please refresh your token.', code: 'TOKEN_EXPIRED' });
            }
            const verifiedSso = await verify180CoreSsoToken(token);
            if (verifiedSso.status === 'unavailable') {
                return res.status(503).json({
                    success: false,
                    code: 'IDENTITY_UNAVAILABLE',
                    error: '180 Identity verification service is temporarily unreachable. Please retry.',
                });
            }
            if (verifiedSso.status !== 'ok') {
                return res.status(401).json({ success: false, error: 'Invalid or expired token.' });
            }
            decoded = verifiedSso.payload;
        }

        const tokenUserId = decoded.id || decoded.userId || decoded.sub;
        const tokenEmail = decoded.email ? String(decoded.email).trim().toLowerCase() : undefined;

        if (!tokenUserId && !tokenEmail) {
            return res.status(401).json({ success: false, error: 'Invalid token subject.' });
        }

        if (decoded.sid && tokenUserId && !(await isSessionActive(String(tokenUserId), String(decoded.sid)))) {
            return res.status(401).json({
                success: false,
                code: 'SESSION_REPLACED',
                error: 'You signed in on another session. Only one active session is allowed per account.',
            });
        }

        let canonicalUser = null;
        try {
            canonicalUser = await resolveCanonicalUser({
                userId: tokenUserId ? String(tokenUserId) : undefined,
                email: tokenEmail,
                name: decoded.name || decoded.displayName,
                createIfMissing: true,
            }, prisma);
        } catch (dbErr) {
            console.error('[auth.protect] User resolution DB lookup failed:', dbErr);
            return res.status(503).json({
                success: false,
                code: 'AUTH_STORAGE_UNAVAILABLE',
                error: 'Authentication storage is temporarily unavailable. Please retry.',
            });
        }

        if (!canonicalUser?.id) {
            return res.status(401).json({
                success: false,
                code: 'USER_IDENTITY_REQUIRED',
                error: 'No user account associated with this session.',
            });
        }

        const userId = canonicalUser.id;
        const resolvedEmail = canonicalUser.email || tokenEmail || `${userId}@180workspace.com`;
        const resolvedName = canonicalUser.name || decoded.name || decoded.displayName || (resolvedEmail.split('@')[0] || 'Creator');

        req.user = {
            id: userId,
            ssoId: canonicalUser.ssoId || undefined,
            email: resolvedEmail,
            role: 'user',
            name: resolvedName,
        };

        if (requestContext && typeof requestContext.run === 'function') {
            return requestContext.run({ userId }, () => next());
        }

        next();
    } catch (err: any) {
        if (err.name === 'TokenExpiredError') {
            return res.status(401).json({ success: false, error: 'Session expired. Please refresh your token.', code: 'TOKEN_EXPIRED' });
        }
        return res.status(401).json({ success: false, error: 'Invalid or expired token.' });
    }
}

export function requireRole(...roles: string[]) {
    return (req: any, res: Response, next: NextFunction) => {
        if (!req.user) {
            return res.status(401).json({ error: 'Authentication required' });
        }
        if (roles.length === 0 || roles.includes('user')) {
            return next();
        }
        const userRole = String(req.user.role || 'user');
        if (!roles.includes(userRole)) {
            return res.status(403).json({
                error: `Access denied. Required role(s): ${roles.join(', ')}. Your role: ${userRole}`,
            });
        }
        next();
    };
}
