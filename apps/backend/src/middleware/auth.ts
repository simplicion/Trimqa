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

export function clearAuthTokenCache(): void {
    // No-op: external 180 Core token verification cache removed with direct Trimqa JWT auth.
}

function getJwtSecret(): string {
    const secret = process.env.JWT_SECRET || process.env.JWT_ACCESS_SECRET;
    if (secret && secret.trim().length > 0) return secret;
    if (process.env.NODE_ENV === 'production') {
        throw new Error('JWT_SECRET must be configured in production.');
    }
    return '180_social_studio_jwt_secret_dev';
}

/**
 * Verifies the Trimqa Bearer JWT and attaches the canonical user identity to req.user.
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
            return res.status(401).json({ success: false, error: 'Invalid or expired token.' });
        }

        const tokenUserId = decoded.id || decoded.userId || decoded.sub;
        const tokenEmail = decoded.email ? String(decoded.email).trim().toLowerCase() : undefined;

        if (decoded?.purpose && decoded.purpose !== 'access') {
            return res.status(401).json({
                success: false,
                code: 'INVALID_TOKEN_PURPOSE',
                error: 'This verification token cannot be used for API authentication.',
            });
        }

        if (!tokenUserId && !tokenEmail) {
            return res.status(401).json({ success: false, error: 'Invalid token subject.' });
        }

        if (
            decoded.sid &&
            tokenUserId &&
            !(await isSessionActive(String(tokenUserId), String(decoded.sid), typeof decoded.iat === 'number' ? decoded.iat : undefined))
        ) {
            return res.status(401).json({
                success: false,
                code: 'SESSION_REVOKED',
                error: 'Session was signed out. Please log in again.',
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
