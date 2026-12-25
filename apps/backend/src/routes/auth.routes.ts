import { Router, Request, Response } from 'express';
import jwt from 'jsonwebtoken';
import { prisma } from '@workspace/db';
import { protect, AuthenticatedRequest } from '../middleware/auth';
import { SocialBillingService } from '../api/v1/social-media/billing/social-billing.service';
import { clearActiveSession, createSessionId, isSessionActive, setActiveSession } from '../services/session/active-session.service';
import { resolveCanonicalUser, serializePublicUser } from '../services/identity/canonical-user';

const router = Router();

function getJwtSecret(): string {
    const s = process.env.JWT_SECRET || process.env.JWT_ACCESS_SECRET;
    if (s && s.trim().length > 0) return s;
    if (process.env.NODE_ENV === 'production') {
        throw new Error('JWT_SECRET must be configured in production.');
    }
    return '180_social_studio_jwt_secret_dev';
}

function getJwtRefreshSecret(): string {
    const s = process.env.JWT_REFRESH_SECRET;
    if (s && s.trim().length > 0) return s;
    if (process.env.NODE_ENV === 'production') {
        throw new Error('JWT_REFRESH_SECRET must be configured in production.');
    }
    return '180_social_studio_refresh_secret_dev';
}

async function mintTokens(user: any, existingSid?: string) {
    const sid = existingSid && existingSid.trim().length > 0 ? existingSid.trim() : createSessionId();
    const uid = String(user.id);
    await setActiveSession(uid, sid);

    const payload = {
        id: uid,
        userId: uid,
        email: user.email,
        role: 'user',
        name: user.name || user.username || user.email,
        sid,
    };

    const accessToken = jwt.sign(payload, getJwtSecret(), { expiresIn: '30d' });
    const refreshToken = jwt.sign({ id: uid, tokenType: 'refresh', sid }, getJwtRefreshSecret(), { expiresIn: '365d' });

    return { accessToken, refreshToken, expiresIn: 30 * 24 * 3600 };
}

// POST /api/auth/login
router.post('/login', async (req: Request, res: Response) => {
    try {
        const { email, password } = req.body || {};
        if (!email || typeof email !== 'string' || !email.trim()) {
            return res.status(400).json({ success: false, error: 'Email is required' });
        }

        const normalizedEmail = email.trim().toLowerCase();
        const isProd = process.env.NODE_ENV === 'production';

        if (isProd || process.env.STRICT_AUTH_LOGIN === 'true') {
            if (!password || typeof password !== 'string') {
                return res.status(400).json({ success: false, error: 'Password is required' });
            }
            const identityServer = (process.env.IDENTITY_SERVER_URL || 'https://api.180core.cloud').replace(/\/+$/, '');
            let verifiedUser: any = null;
            let remoteStatus = 401;
            for (const ep of [`${identityServer}/api/v1/auth/login`, `${identityServer}/api/auth/login`]) {
                try {
                    const remoteRes = await fetch(ep, {
                        method: 'POST',
                        headers: { 'Content-Type': 'application/json' },
                        body: JSON.stringify({ email: normalizedEmail, password }),
                    });
                    remoteStatus = remoteRes.status;
                    if (remoteRes.ok) {
                        const remoteData: any = await remoteRes.json();
                        verifiedUser = remoteData?.user || remoteData;
                        if (verifiedUser?.email || verifiedUser?.id || verifiedUser?.sub) {
                            break;
                        }
                    }
                } catch (_) {}
            }
            if (!verifiedUser || (!verifiedUser.email && !verifiedUser.id && !verifiedUser.sub)) {
                return res.status(remoteStatus === 403 ? 403 : 401).json({
                    success: false,
                    code: 'INVALID_CREDENTIALS',
                    error: 'Invalid email or password. Sign in with 180 Core OAuth or valid credentials.',
                });
            }

            const uId = verifiedUser.id || verifiedUser.sub;
            const uName = verifiedUser.name || verifiedUser.displayName || normalizedEmail.split('@')[0];
            const canonical = await resolveCanonicalUser({
                userId: uId ? String(uId) : undefined,
                email: normalizedEmail,
                name: uName,
                photoUrl: verifiedUser.avatarUrl || verifiedUser.picture,
                updateProfile: true,
                createIfMissing: true,
            });

            const publicUser = serializePublicUser(canonical || { id: String(uId || `usr_${Date.now()}`), email: normalizedEmail, name: uName });
            const tokens = await mintTokens(publicUser);
            return res.json({
                token: tokens.accessToken,
                accessToken: tokens.accessToken,
                refreshToken: tokens.refreshToken,
                tokenType: 'Bearer',
                expiresIn: tokens.expiresIn,
                user: publicUser,
            });
        }

        // Non-production dev/test lookup isolated by email
        const canonical = await resolveCanonicalUser({
            email: normalizedEmail,
            createIfMissing: true,
        });
        const publicUser = serializePublicUser(canonical || {
            id: 'creator_usr_' + Date.now(),
            email: normalizedEmail,
            name: normalizedEmail.split('@')[0],
        });
        const tokens = await mintTokens(publicUser);

        return res.json({
            token: tokens.accessToken,
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            tokenType: 'Bearer',
            expiresIn: tokens.expiresIn,
            user: publicUser,
        });
    } catch (err: any) {
        console.error('[auth/login] error:', err);
        return res.status(500).json({ success: false, error: err.message || 'Login failed' });
    }
});

// POST /api/auth/google
router.post('/google', async (req: Request, res: Response) => {
    try {
        const { idToken } = req.body || {};
        if (!idToken || typeof idToken !== 'string' || !idToken.trim()) {
            return res.status(400).json({ success: false, error: 'idToken is required' });
        }

        let verifiedPayload: any = null;
        try {
            const verifyRes = await fetch(
                `https://oauth2.googleapis.com/tokeninfo?id_token=${encodeURIComponent(idToken.trim())}`
            );
            if (verifyRes.ok) {
                verifiedPayload = await verifyRes.json();
            }
        } catch (netErr: any) {
            console.warn('[auth/google] tokeninfo verification error:', netErr.message);
        }

        if (!verifiedPayload?.email || verifiedPayload?.email_verified === 'false') {
            return res.status(401).json({
                success: false,
                code: 'INVALID_GOOGLE_TOKEN',
                error: 'Invalid or unverified Google ID token',
            });
        }

        const expectedAud = process.env.GOOGLE_CLIENT_ID;
        if (expectedAud && verifiedPayload.aud && verifiedPayload.aud !== expectedAud) {
            return res.status(401).json({
                success: false,
                code: 'GOOGLE_AUDIENCE_MISMATCH',
                error: 'Google token audience mismatch',
            });
        }

        const normalizedEmail = String(verifiedPayload.email).trim().toLowerCase();
        const uId = verifiedPayload.sub ? `google_${verifiedPayload.sub}` : undefined;
        const uName = verifiedPayload.name || normalizedEmail.split('@')[0];

        const canonical = await resolveCanonicalUser({
            userId: uId,
            email: normalizedEmail,
            name: uName,
            photoUrl: verifiedPayload.picture,
            updateProfile: true,
            createIfMissing: true,
        });

        const publicUser = serializePublicUser(canonical || {
            id: uId || `google_${Date.now()}`,
            email: normalizedEmail,
            name: uName,
            photoUrl: verifiedPayload.picture,
        });
        const tokens = await mintTokens(publicUser);

        return res.json({
            token: tokens.accessToken,
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            tokenType: 'Bearer',
            expiresIn: tokens.expiresIn,
            user: publicUser,
        });
    } catch (err: any) {
        console.error('[auth/google] error:', err);
        return res.status(500).json({ success: false, error: err.message || 'Google login failed' });
    }
});

// POST /oauth/token & POST /token (Handles token exchange for PKCE authorization code)
router.post(['/oauth/token', '/token'], async (req: Request, res: Response) => {
    const identityServer = process.env.IDENTITY_SERVER_URL || 'https://api.180core.cloud';
    const clientId = req.body.client_id || process.env['180_CLIENT_ID'] || process.env.CLIENT_ID;
    const clientSecret = req.body.client_secret || process.env['180_CLIENT_SECRET'] || process.env.CLIENT_SECRET;

    const payload = {
        grant_type: req.body.grant_type || 'authorization_code',
        client_id: clientId,
        client_secret: clientSecret,
        code: req.body.code,
        redirect_uri: req.body.redirect_uri,
        code_verifier: req.body.code_verifier,
    };

    const candidateEndpoints = [
        `${identityServer}/api/v1/auth/token`,
        `${identityServer}/api/oauth/token`,
        `${identityServer}/oauth/token`,
    ];

    let lastError: any = null;
    let forwardRes: any = null;
    let data: any = null;

    for (const ep of candidateEndpoints) {
        try {
            forwardRes = await fetch(ep, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify(payload),
            });
            const text = await forwardRes.text();
            try {
                data = JSON.parse(text);
            } catch {
                data = { raw: text };
            }
            if (forwardRes.ok) {
                break;
            } else {
                lastError = data;
            }
        } catch (e: any) {
            console.warn(`[oauth/token] Failed attempt on ${ep}:`, e.message);
            lastError = { error: 'network_error', message: e.message };
        }
    }

    if (!forwardRes || !forwardRes.ok || !data) {
        console.warn('[oauth/token] 180 Core token exchange failed:', lastError);
        return res.status(forwardRes?.status || 400).json(lastError || { error: 'invalid_grant', error_description: 'Failed to exchange authorization code' });
    }

    const accessToken = data.access_token || data.token;
    if (accessToken && (!data.user || !data.user.email)) {
        for (const uiUrl of [`${identityServer}/api/oauth/userinfo`, `${identityServer}/api/v1/auth/userinfo`]) {
            try {
                const userinfoRes = await fetch(uiUrl, {
                    headers: { Authorization: `Bearer ${accessToken}` },
                });
                if (userinfoRes.ok) {
                    const uiData: any = await userinfoRes.json();
                    data.user = uiData.user || uiData;
                    break;
                }
            } catch (uiErr: any) {
                console.warn(`[oauth/token] Userinfo lookup notice (${uiUrl}):`, uiErr.message);
            }
        }
    }

    if (!data.user && accessToken) {
        const claims: any = jwt.decode(accessToken);
        if (claims && (claims.id || claims.sub || claims.userId || claims.email)) {
            data.user = {
                id: claims.id || claims.sub || claims.userId,
                email: claims.email,
                name: claims.name || claims.displayName,
                avatarUrl: claims.avatarUrl || claims.picture,
            };
        }
    }

    if (data.user) {
        try {
            const uId = data.user.id || data.user.sub;
            const uEmail = data.user.email;
            const uName = data.user.name || data.user.displayName || (uEmail ? uEmail.split('@')[0] : 'Creator');
            const canonical = await resolveCanonicalUser({
                userId: uId ? String(uId) : undefined,
                email: uEmail,
                name: uName,
                photoUrl: data.user.avatarUrl || data.user.picture,
                updateProfile: true,
                createIfMissing: true,
            });
            const studioUser = serializePublicUser(canonical || {
                id: String(uId || `user_${Date.now()}`),
                email: uEmail,
                name: uName,
                photoUrl: data.user.avatarUrl || data.user.picture,
            });
            const studioTokens = await mintTokens(studioUser);
            data.sso_access_token = accessToken;
            data.sso_refresh_token = data.refresh_token;
            data.access_token = studioTokens.accessToken;
            data.accessToken = studioTokens.accessToken;
            data.token = studioTokens.accessToken;
            data.refresh_token = studioTokens.refreshToken;
            data.refreshToken = studioTokens.refreshToken;
            data.expires_in = studioTokens.expiresIn;
            data.user = studioUser;
        } catch (syncErr: any) {
            console.warn('[oauth/token] DB sync notice:', syncErr.message);
        }
    }

    return res.json(data);
});

// POST /api/auth/sso-exchange
router.post('/sso-exchange', async (req: Request, res: Response) => {
    try {
        const rawToken = String(req.body?.token || req.body?.accessToken || '').trim();
        if (!rawToken) {
            return res.status(400).json({ success: false, error: 'SSO token is required' });
        }

        const identityServer = (process.env.IDENTITY_SERVER_URL || 'https://api.180core.cloud').replace(/\/+$/, '');
        let profile: any = null;
        let sawTransient = false;
        let sawRejected = false;

        const identitySecret = process.env.IDENTITY_JWT_SECRET || process.env.IDENTITY_JWT_PUBLIC_KEY;
        if (identitySecret && identitySecret.trim().length > 0) {
            try {
                profile = jwt.verify(rawToken, identitySecret) as any;
            } catch (err: any) {
                if (err?.name === 'TokenExpiredError') {
                    return res.status(401).json({ success: false, code: 'TOKEN_EXPIRED', error: 'SSO token expired' });
                }
            }
        }

        if (!profile) {
            for (const uiUrl of [`${identityServer}/api/oauth/userinfo`, `${identityServer}/api/v1/auth/userinfo`]) {
                try {
                    const controller = new AbortController();
                    const timer = setTimeout(() => controller.abort(), 5000);
                    const uiRes = await fetch(uiUrl, {
                        headers: { Authorization: `Bearer ${rawToken}` },
                        signal: controller.signal,
                    }).finally(() => clearTimeout(timer));
                    if (uiRes.ok) {
                        const uiData: any = await uiRes.json();
                        profile = uiData.user || uiData;
                        if (profile?.id || profile?.sub || profile?.email) break;
                    } else if (uiRes.status === 401 || uiRes.status === 403) {
                        sawRejected = true;
                    } else if (uiRes.status >= 500 || uiRes.status === 429) {
                        sawTransient = true;
                    }
                } catch {
                    sawTransient = true;
                }
            }
        }

        if (!profile || (!profile.id && !profile.sub && !profile.email)) {
            if (sawTransient && !sawRejected) {
                return res.status(503).json({
                    success: false,
                    code: 'IDENTITY_UNAVAILABLE',
                    error: '180 Identity service temporarily unavailable',
                });
            }
            return res.status(401).json({ success: false, code: 'INVALID_SSO_TOKEN', error: 'Invalid or expired SSO token' });
        }

        const uId = profile.id || profile.sub;
        const uEmail = profile.email ? String(profile.email).trim().toLowerCase() : undefined;
        const uName = profile.name || profile.displayName || (uEmail ? uEmail.split('@')[0] : 'Creator');
        const canonical = await resolveCanonicalUser({
            userId: uId ? String(uId) : undefined,
            email: uEmail,
            name: uName,
            photoUrl: profile.avatarUrl || profile.picture,
            updateProfile: true,
            createIfMissing: true,
        });

        const studioUser = serializePublicUser(canonical || {
            id: String(uId || `user_${Date.now()}`),
            email: uEmail,
            name: uName,
            photoUrl: profile.avatarUrl || profile.picture,
        });
        const tokens = await mintTokens(studioUser);

        return res.json({
            token: tokens.accessToken,
            accessToken: tokens.accessToken,
            access_token: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            refresh_token: tokens.refreshToken,
            tokenType: 'Bearer',
            expiresIn: tokens.expiresIn,
            user: studioUser,
        });
    } catch (err: any) {
        console.error('[auth/sso-exchange] error:', err);
        return res.status(500).json({ success: false, error: err.message || 'SSO exchange failed' });
    }
});

// GET /api/auth/me
router.get('/me', protect, async (req: AuthenticatedRequest, res: Response) => {
    try {
        const identityServer = process.env.IDENTITY_SERVER_URL || 'https://api.180core.cloud';

        let userId = req.user?.id;
        let email = req.user?.email;
        let name = req.user?.name;
        let avatarUrl: string | undefined;

        const authHeader = req.headers.authorization;
        if ((!email || !name || name === 'Creator') && authHeader) {
            for (const uiUrl of [`${identityServer}/api/oauth/userinfo`, `${identityServer}/api/v1/auth/userinfo`]) {
                try {
                    const userinfoRes = await fetch(uiUrl, {
                        headers: { Authorization: authHeader }
                    });
                    if (userinfoRes.ok) {
                        const uiData: any = await userinfoRes.json();
                        const profile = uiData.user || uiData;
                        if (profile) {
                            userId = profile.id || profile.sub || userId;
                            email = profile.email || email;
                            name = profile.name || profile.displayName || (profile.firstName ? `${profile.firstName} ${profile.lastName || ''}`.trim() : name);
                            avatarUrl = profile.avatarUrl || profile.picture;
                            break;
                        }
                    }
                } catch (e: any) {
                    console.warn(`[auth/me] 180 Core userinfo fetch notice (${uiUrl}):`, e.message);
                }
            }
        }

        const canonical = await resolveCanonicalUser({
            userId,
            email,
            name,
            photoUrl: avatarUrl,
            createIfMissing: true,
        });

        const userObj = serializePublicUser(canonical || {
            id: userId || 'user_active',
            email: email || `${userId || 'user'}@180workspace.com`,
            name: name || 'Creator',
            photoUrl: avatarUrl,
        });

        const billingStatus = await SocialBillingService.getBillingStatus(userObj.id, userObj.email);
        const isPaid = Boolean(billingStatus.hasActiveSubscription || billingStatus.hasActivePass);
        const canAccess = Boolean(billingStatus.canAccess);
        const subscriptionStatus = isPaid
            ? 'active'
            : billingStatus.isTrial
                ? 'trialing'
                : 'expired';
        const enabledApps = canAccess
            ? ['social-media', 'social_media', 'media-editor', 'studio']
            : [];

        return res.json({
            user: userObj,
            id: userObj.id,
            email: userObj.email,
            name: userObj.name,
            role: userObj.role,
            imageUrl: userObj.imageUrl,
            entitlements: {
                subscriptionStatus,
                isPaidPlan: isPaid,
                canAccess,
                availableApps: ['social-media', 'social_media', 'media-editor', 'studio'],
                enabledApps,
                disabledByAdmin: [],
                socialMedia: canAccess,
                mediaEditor: canAccess,
                unlimitedPublishing: isPaid,
                trialDaysRemaining: billingStatus.trialDaysRemaining,
                passDaysRemaining: billingStatus.passDaysRemaining,
            },
            billingStatus,
        });
    } catch (err: any) {
        console.error('[auth/me] error:', err);
        return res.status(500).json({ success: false, error: 'Failed to retrieve profile' });
    }
});

// POST /api/auth/refresh
router.post('/refresh', async (req: Request, res: Response) => {
    try {
        const refreshToken = req.body?.refreshToken || req.body?.refresh_token;
        if (!refreshToken || typeof refreshToken !== 'string') {
            return res.status(400).json({ success: false, error: 'refreshToken is required' });
        }

        let decoded: any = null;
        let sawTransientUpstream = false;
        let sawExplicitUpstreamReject = false;

        try {
            decoded = jwt.verify(refreshToken, getJwtRefreshSecret()) as any;
        } catch {
            const identityServer = (process.env.IDENTITY_SERVER_URL || 'https://api.180core.cloud').replace(/\/+$/, '');
            const clientId = process.env['180_CLIENT_ID'] || process.env.CLIENT_ID;
            const clientSecret = process.env['180_CLIENT_SECRET'] || process.env.CLIENT_SECRET;

            for (const tokenEp of [`${identityServer}/api/oauth/token`, `${identityServer}/api/v1/auth/token`, `${identityServer}/oauth/token`]) {
                try {
                    const controller = new AbortController();
                    const timer = setTimeout(() => controller.abort(), 5000);
                    const rRes = await fetch(tokenEp, {
                        method: 'POST',
                        headers: { 'Content-Type': 'application/json' },
                        body: JSON.stringify({
                            grant_type: 'refresh_token',
                            refresh_token: refreshToken,
                            ...(clientId ? { client_id: clientId } : {}),
                            ...(clientSecret ? { client_secret: clientSecret } : {}),
                        }),
                        signal: controller.signal,
                    }).finally(() => clearTimeout(timer));

                    if (rRes.ok) {
                        const rBody: any = await rRes.json();
                        const nextAccess = rBody.access_token || rBody.token;
                        if (nextAccess) {
                            const uiRes = await fetch(`${identityServer}/api/oauth/userinfo`, {
                                headers: { Authorization: `Bearer ${nextAccess}` },
                            }).catch(() => null);
                            const uiBody: any = uiRes && uiRes.ok ? await uiRes.json() : {};
                            const profile = uiBody?.user || uiBody || {};
                            decoded = {
                                id: profile.id || profile.sub || rBody.user?.id || 'user_sso',
                                email: profile.email || rBody.user?.email,
                                name: profile.name || rBody.user?.name,
                            };
                            break;
                        }
                    } else if (rRes.status === 400 || rRes.status === 401 || rRes.status === 403) {
                        sawExplicitUpstreamReject = true;
                    } else if (rRes.status >= 500 || rRes.status === 429) {
                        sawTransientUpstream = true;
                    }
                } catch {
                    sawTransientUpstream = true;
                }
            }

            if (!decoded && !sawExplicitUpstreamReject) {
                try {
                    const resUi = await fetch(`${identityServer}/api/oauth/userinfo`, {
                        headers: { Authorization: `Bearer ${refreshToken}` },
                    });
                    if (resUi.ok) {
                        const ui: any = await resUi.json();
                        const profile = ui?.user || ui;
                        if (profile?.id || profile?.sub || profile?.email) {
                            decoded = {
                                id: profile.id || profile.sub,
                                email: profile.email,
                                name: profile.name,
                            };
                        }
                    } else if (resUi.status >= 500 || resUi.status === 429) {
                        sawTransientUpstream = true;
                    }
                } catch {
                    sawTransientUpstream = true;
                }
            }
        }

        if (!decoded) {
            if (sawTransientUpstream && !sawExplicitUpstreamReject) {
                return res.status(503).json({ success: false, code: 'IDENTITY_UNAVAILABLE', error: 'Identity server temporarily unreachable' });
            }
            return res.status(401).json({ success: false, error: 'Invalid or expired refresh token' });
        }

        if (decoded?.sid && decoded?.id && !(await isSessionActive(String(decoded.id), String(decoded.sid)))) {
            return res.status(401).json({ success: false, code: 'SESSION_REVOKED', error: 'Session was signed out.' });
        }

        const canonical = await resolveCanonicalUser({
            userId: decoded.id ? String(decoded.id) : undefined,
            email: decoded.email,
            name: decoded.name,
            createIfMissing: true,
        }).catch(() => null);

        const publicUser = serializePublicUser(canonical || {
            id: String(decoded.id),
            email: decoded.email,
            name: decoded.name,
        });
        const tokens = await mintTokens(publicUser, decoded?.sid ? String(decoded.sid) : undefined);

        return res.json({
            token: tokens.accessToken,
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            expiresIn: tokens.expiresIn,
        });
    } catch (err: any) {
        return res.status(401).json({ success: false, error: 'Invalid or expired refresh token' });
    }
});

// POST /api/auth/logout
router.post('/logout', async (req: Request, res: Response) => {
    try {
        const authHeader = req.headers.authorization;
        const raw = authHeader?.startsWith('Bearer ') ? authHeader.substring(7) : null;
        if (raw) {
            const decoded: any = jwt.decode(raw);
            if (decoded?.id) await clearActiveSession(String(decoded.id), decoded?.sid ? String(decoded.sid) : undefined);
        }
    } catch (_) {}
    return res.json({ success: true, message: 'Logged out successfully' });
});

// POST /api/auth/forgot-password
router.post('/forgot-password', (req: Request, res: Response) => {
    return res.json({ success: true, message: 'Password reset instructions dispatched' });
});

export default router;
