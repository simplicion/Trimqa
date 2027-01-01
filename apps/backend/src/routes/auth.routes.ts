import crypto from 'crypto';
import { Router, Request, Response, NextFunction } from 'express';
import jwt from 'jsonwebtoken';
import { prisma, getSharedCacheAdapter } from '@workspace/db';
import { redis } from '../config/redis';
import { protect, AuthenticatedRequest } from '../middleware/auth';
import { SocialBillingService } from '../api/v1/social-media/billing/social-billing.service';
import { clearActiveSession, createSessionId, isSessionActive, setActiveSession } from '../services/session/active-session.service';
import {
    invalidateCanonicalUserCache,
    resolveCanonicalUser,
    serializePublicUser,
} from '../services/identity/canonical-user';
import { hashPassword, validateGuidedPassword, verifyPassword } from '../services/auth/password.service';
import { EmailDeliveryError, sendAuthOtpEmail } from '../services/auth/auth-email.service';
import { issueOtp, OtpError, verifyOtp } from '../services/auth/otp.service';

const router = Router();
const pendingGoogleCodes = new Map<string, { userId: string; email: string; expiresAtMs: number }>();
const authRateMemory = new Map<string, { count: number; resetAtMs: number }>();

function createAuthRateLimiter(bucketName: string, maxPerWindow: number, windowSec = 60) {
    return async (req: Request, res: Response, next: NextFunction) => {
        try {
            const ip = String(req.ip || req.socket?.remoteAddress || 'unknown').trim();
            const rawEmail = typeof req.body?.email === 'string' ? req.body.email.trim().toLowerCase() : '';
            const scope = rawEmail ? `${ip}:${rawEmail}` : ip;
            const key = `auth:rl:${bucketName}:${scope}`;

            const adapter = getSharedCacheAdapter();
            let count = 0;
            if (adapter) {
                count = await adapter.incrEx(key, windowSec);
            } else {
                const now = Date.now();
                if (authRateMemory.size > 10_000) authRateMemory.clear();
                const entry = authRateMemory.get(key);
                if (!entry || entry.resetAtMs <= now) {
                    authRateMemory.set(key, { count: 1, resetAtMs: now + windowSec * 1000 });
                    count = 1;
                } else {
                    entry.count += 1;
                    count = entry.count;
                }
            }

            if (count > maxPerWindow) {
                res.setHeader('Retry-After', String(windowSec));
                return res.status(429).json({
                    success: false,
                    code: 'RATE_LIMITED',
                    error: 'Too many authentication attempts. Please wait a minute and try again.',
                    retryAfterSec: windowSec,
                });
            }
        } catch {
            // Non-blocking fallback
        }
        return next();
    };
}

const otpSendLimiter = createAuthRateLimiter('otp-send', 6, 60);
const otpVerifyLimiter = createAuthRateLimiter('otp-verify', 12, 60);
const loginLimiter = createAuthRateLimiter('login', 15, 60);
const resetPasswordLimiter = createAuthRateLimiter('reset-pw', 10, 60);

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

function getGoogleOAuthCreds() {
    const clientId = (process.env.GOOGLE_CLIENT_ID || process.env.YOUTUBE_CLIENT_ID || '').trim();
    const clientSecret = (process.env.GOOGLE_CLIENT_SECRET || process.env.YOUTUBE_CLIENT_SECRET || '').trim();
    return { clientId, clientSecret };
}

function getGoogleCallbackUrl(req: Request): string {
    const override = process.env.GOOGLE_AUTH_REDIRECT_URI?.trim();
    if (override) return override;
    const base = (
        process.env.SOCIAL_OAUTH_CALLBACK_BASE_URL ||
        process.env.API_BASE_URL ||
        `${req.protocol}://${req.get('host') || 'localhost:4007'}`
    )
        .trim()
        .replace(/\/+$/, '');
    return `${base}/api/auth/google/callback`;
}

function sanitizeAppReturnUri(raw: unknown): string {
    const candidate = typeof raw === 'string' ? raw.trim() : '';
    if (!candidate) return 'workspace180://oauth/callback';
    if (
        candidate.startsWith('workspace180://oauth/callback') ||
        candidate.startsWith('180social://oauth-callback')
    ) {
        return candidate;
    }
    try {
        const u = new URL(candidate);
        const h = u.hostname.toLowerCase();
        if (
            h === 'localhost' ||
            h === '127.0.0.1' ||
            h === '10.0.2.2' ||
            (u.protocol === 'https:' && (h === '180workspace.com' || h.endsWith('.180workspace.com')))
        ) {
            return candidate;
        }
    } catch {}
    return 'workspace180://oauth/callback';
}

function escapeHtml(raw: string): string {
    return raw
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

function isValidEmail(email: string): boolean {
    return /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(email);
}

async function getUserProjectCount(userId: string): Promise<number> {
    try {
        if ((prisma as any).project?.count) {
            return await (prisma as any).project.count({ where: { userId, deletedAt: null } });
        }
    } catch {}
    return 0;
}

async function storeGoogleAuthCode(userId: string, email: string): Promise<string> {
    const code = crypto.randomBytes(24).toString('hex');
    const payload = { userId, email, expiresAtMs: Date.now() + 5 * 60 * 1000 };
    pendingGoogleCodes.set(code, payload);
    if (pendingGoogleCodes.size > 5000) {
        const first = pendingGoogleCodes.keys().next().value;
        if (first) pendingGoogleCodes.delete(first);
    }
    if (redis && redis.status === 'ready') {
        await redis.set(`auth:google-code:${code}`, JSON.stringify(payload), 'EX', 300).catch(() => {});
    }
    return code;
}

async function consumeGoogleAuthCode(code: string): Promise<{ userId: string; email: string } | null> {
    if (!code) return null;
    let payload = pendingGoogleCodes.get(code) || null;
    pendingGoogleCodes.delete(code);

    if (!payload && redis && redis.status === 'ready') {
        try {
            const raw = await redis.get(`auth:google-code:${code}`);
            if (raw) payload = JSON.parse(raw);
            await redis.del(`auth:google-code:${code}`);
        } catch {}
    } else if (redis && redis.status === 'ready') {
        await redis.del(`auth:google-code:${code}`).catch(() => {});
    }

    if (!payload || payload.expiresAtMs <= Date.now()) return null;
    return { userId: payload.userId, email: payload.email };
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
        purpose: 'access',
        sid,
    };

    const accessToken = jwt.sign(payload, getJwtSecret(), { expiresIn: '30d' });
    const refreshToken = jwt.sign({ id: uid, tokenType: 'refresh', sid }, getJwtRefreshSecret(), { expiresIn: '365d' });

    return { accessToken, refreshToken, expiresIn: 30 * 24 * 3600 };
}

async function buildAuthResponse(user: any, existingSid?: string) {
    const projectCount = await getUserProjectCount(String(user.id));
    const publicUser = serializePublicUser(user, { projectCount });
    const tokens = await mintTokens(publicUser, existingSid);
    return {
        token: tokens.accessToken,
        accessToken: tokens.accessToken,
        refreshToken: tokens.refreshToken,
        tokenType: 'Bearer',
        expiresIn: tokens.expiresIn,
        needsPasswordSetup: publicUser.needsPasswordSetup,
        needsOnboarding: publicUser.needsOnboarding,
        user: publicUser,
    };
}

function sendKnownAuthError(res: Response, err: any, fallback: string) {
    if (err instanceof OtpError || err instanceof EmailDeliveryError) {
        return res.status(err.statusCode).json({
            success: false,
            code: err.code,
            error: err.message,
            ...(err instanceof OtpError && err.retryAfterSec ? { retryAfterSec: err.retryAfterSec } : {}),
        });
    }
    return res.status(500).json({ success: false, error: err?.message || fallback });
}

// GET /api/auth/config (public non-secret capabilities & Google Client ID)
router.get('/config', (_req: Request, res: Response) => {
    const { clientId, clientSecret } = getGoogleOAuthCreds();
    return res.json({
        success: true,
        googleClientId: clientId,
        googleAuthEnabled: Boolean(clientId && clientSecret),
        emailOtpEnabled: true,
        legacySsoRemoved: true,
    });
});

// POST /api/auth/signup/send-otp
router.post('/signup/send-otp', otpSendLimiter, async (req: Request, res: Response) => {
    try {
        const email = typeof req.body?.email === 'string' ? req.body.email.trim().toLowerCase() : '';
        if (!email || !isValidEmail(email)) {
            return res.status(400).json({ success: false, code: 'INVALID_EMAIL', error: 'Enter a valid email address.' });
        }

        const db = prisma as any;
        const existing = await db.user?.findFirst?.({ where: { email } }).catch(() => null);
        if (existing && !existing.deletedAt && existing.password) {
            return res.status(409).json({
                success: false,
                code: 'EMAIL_ALREADY_EXISTS',
                error: 'An account with this email already exists. Please sign in or reset your password.',
            });
        }

        const { otp, expiresInSec } = await issueOtp(email, 'signup');
        await sendAuthOtpEmail(email, otp, 'signup');

        return res.json({
            success: true,
            email,
            expiresInSec,
            message: '6-digit verification code sent to your email.',
        });
    } catch (err: any) {
        return sendKnownAuthError(res, err, 'Could not send verification code.');
    }
});

// POST /api/auth/signup/verify-otp
router.post('/signup/verify-otp', otpVerifyLimiter, async (req: Request, res: Response) => {
    try {
        const email = typeof req.body?.email === 'string' ? req.body.email.trim().toLowerCase() : '';
        const otp = typeof req.body?.otp === 'string' ? req.body.otp.trim() : '';
        if (!email || !isValidEmail(email)) {
            return res.status(400).json({ success: false, code: 'INVALID_EMAIL', error: 'Enter a valid email address.' });
        }

        await verifyOtp(email, 'signup', otp);

        const signupToken = jwt.sign(
            { purpose: 'email_signup', email, verified: true },
            getJwtSecret(),
            { expiresIn: '30m' },
        );

        return res.json({
            success: true,
            email,
            signupToken,
        });
    } catch (err: any) {
        return sendKnownAuthError(res, err, 'OTP verification failed.');
    }
});

// POST /api/auth/signup/complete
router.post('/signup/complete', async (req: Request, res: Response) => {
    try {
        const signupToken = typeof req.body?.signupToken === 'string' ? req.body.signupToken.trim() : '';
        const password = req.body?.password;
        const rawName = typeof req.body?.name === 'string' ? req.body.name.trim() : '';

        if (!signupToken) {
            return res.status(400).json({ success: false, code: 'SIGNUP_TOKEN_REQUIRED', error: 'Verify your email with OTP first.' });
        }

        let tokenData: any;
        try {
            tokenData = jwt.verify(signupToken, getJwtSecret());
        } catch {
            return res.status(401).json({ success: false, code: 'SIGNUP_TOKEN_INVALID', error: 'Verification session expired. Verify your email again.' });
        }

        if (tokenData?.purpose !== 'email_signup' || !tokenData?.verified || !tokenData?.email) {
            return res.status(401).json({ success: false, code: 'SIGNUP_TOKEN_INVALID', error: 'Invalid signup verification token.' });
        }

        const pwCheck = validateGuidedPassword(password);
        if (!pwCheck.valid) {
            return res.status(400).json({ success: false, code: 'WEAK_PASSWORD', error: pwCheck.errors[0], details: pwCheck.errors });
        }

        const normalizedEmail = String(tokenData.email).trim().toLowerCase();
        const db = prisma as any;
        const existing = await db.user?.findFirst?.({ where: { email: normalizedEmail } }).catch(() => null);
        if (existing && !existing.deletedAt && existing.password) {
            return res.status(409).json({
                success: false,
                code: 'EMAIL_ALREADY_EXISTS',
                error: 'An account with this email already exists. Please sign in.',
            });
        }

        const passwordHash = hashPassword(password);
        const displayName = rawName || normalizedEmail.split('@')[0] || 'Creator';

        let userRecord: any;
        if (existing) {
            userRecord = await db.user.update({
                where: { id: existing.id },
                data: {
                    password: passwordHash,
                    name: rawName || existing.name || displayName,
                    emailVerifiedAt: new Date(),
                    deletedAt: null,
                    authProvider: existing.authProvider === 'google' ? 'both' : 'email',
                    ...(typeof req.body?.phone === 'string' && req.body.phone.trim() ? { phone: req.body.phone.trim().slice(0, 32) } : {}),
                    ...(typeof req.body?.country === 'string' && req.body.country.trim() ? { country: req.body.country.trim().slice(0, 80) } : {}),
                },
            });
        } else {
            const now = Date.now();
            userRecord = await db.user.create({
                data: {
                    id: crypto.randomUUID(),
                    email: normalizedEmail,
                    name: displayName,
                    password: passwordHash,
                    emailVerifiedAt: new Date(),
                    authProvider: 'email',
                    onboardingCompleted: false,
                    role: 'user',
                    // AutoPay 1-day ₹1 trial starts only after the user creates their first project and selects a plan on the paywall.
                    subscriptionStatus: 'pending_plan',
                    trialEndDate: null,
                    billingMetadata: { signupAt: new Date(now).toISOString(), trialGrantedOnce: false },
                    ...(typeof req.body?.phone === 'string' && req.body.phone.trim() ? { phone: req.body.phone.trim().slice(0, 32) } : {}),
                    ...(typeof req.body?.country === 'string' && req.body.country.trim() ? { country: req.body.country.trim().slice(0, 80) } : {}),
                },
            });
        }

        return res.status(201).json(await buildAuthResponse(userRecord));
    } catch (err: any) {
        console.error('[auth/signup/complete] error:', err);
        return res.status(500).json({ success: false, error: err?.message || 'Account creation failed' });
    }
});

// POST /api/auth/login (Email & Password verification against Trimqa DB)
router.post('/login', loginLimiter, async (req: Request, res: Response) => {
    try {
        const { email, password } = req.body || {};
        if (!email || typeof email !== 'string' || !email.trim()) {
            return res.status(400).json({ success: false, error: 'Email is required' });
        }
        if (!password || typeof password !== 'string') {
            return res.status(400).json({ success: false, error: 'Password is required' });
        }

        const normalizedEmail = email.trim().toLowerCase();
        const db = prisma as any;
        const user = await db.user?.findFirst?.({ where: { email: normalizedEmail } }).catch(() => null);

        if (!user || user.deletedAt) {
            return res.status(401).json({
                success: false,
                code: 'INVALID_CREDENTIALS',
                error: 'Invalid email or password.',
            });
        }

        if (!user.password) {
            return res.status(403).json({
                success: false,
                code: 'PASSWORD_SETUP_REQUIRED',
                error: 'This account uses Google Sign-In and does not have a password yet. Continue with Google or reset your password via OTP.',
            });
        }

        if (!verifyPassword(password, user.password)) {
            return res.status(401).json({
                success: false,
                code: 'INVALID_CREDENTIALS',
                error: 'Invalid email or password.',
            });
        }

        return res.json(await buildAuthResponse(user));
    } catch (err: any) {
        console.error('[auth/login] error:', err);
        return res.status(500).json({ success: false, error: err.message || 'Login failed' });
    }
});

// POST /api/auth/google (Verifies native Google SDK ID token directly with Google)
router.post('/google', async (req: Request, res: Response) => {
    try {
        const { idToken } = req.body || {};
        if (!idToken || typeof idToken !== 'string' || !idToken.trim()) {
            return res.status(400).json({ success: false, error: 'idToken is required' });
        }

        let verifiedPayload: any = null;
        try {
            const verifyRes = await fetch(
                `https://oauth2.googleapis.com/tokeninfo?id_token=${encodeURIComponent(idToken.trim())}`,
            );
            if (verifyRes.ok) {
                verifiedPayload = await verifyRes.json();
            }
        } catch (netErr: any) {
            console.warn('[auth/google] tokeninfo verification error:', netErr.message);
        }

        if (!verifiedPayload?.email || verifiedPayload?.email_verified === 'false' || verifiedPayload?.email_verified === false) {
            return res.status(401).json({
                success: false,
                code: 'INVALID_GOOGLE_TOKEN',
                error: 'Invalid or unverified Google ID token',
            });
        }

        const { clientId } = getGoogleOAuthCreds();
        if (clientId && verifiedPayload.aud && verifiedPayload.aud !== clientId) {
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
            authProvider: 'google',
            emailVerifiedAt: new Date(),
            updateProfile: true,
            createIfMissing: true,
            grantNewAccountTrial: false,
        });

        const userObj = canonical || {
            id: uId || `google_${Date.now()}`,
            email: normalizedEmail,
            name: uName,
            photoUrl: verifiedPayload.picture,
            authProvider: 'google',
            emailVerifiedAt: new Date(),
            onboardingCompleted: false,
        };

        return res.json(await buildAuthResponse(userObj));
    } catch (err: any) {
        console.error('[auth/google] error:', err);
        return res.status(500).json({ success: false, error: err.message || 'Google login failed' });
    }
});

// GET /api/auth/google/start (Direct Google OAuth 2.0 browser flow using GOOGLE_CLIENT_ID & GOOGLE_CLIENT_SECRET)
router.get('/google/start', (req: Request, res: Response) => {
    const { clientId, clientSecret } = getGoogleOAuthCreds();
    if (!clientId || !clientSecret) {
        return res.status(503).json({
            success: false,
            code: 'GOOGLE_OAUTH_NOT_CONFIGURED',
            error: 'Google OAuth credentials are not configured on the server.',
        });
    }

    const appRedirectUri = sanitizeAppReturnUri(req.query.redirectUri);
    const state = jwt.sign(
        { purpose: 'google_oauth', appRedirectUri, nonce: crypto.randomBytes(12).toString('hex') },
        getJwtSecret(),
        { expiresIn: '10m' },
    );

    const authUrl = new URL('https://accounts.google.com/o/oauth2/v2/auth');
    authUrl.searchParams.set('client_id', clientId);
    authUrl.searchParams.set('redirect_uri', getGoogleCallbackUrl(req));
    authUrl.searchParams.set('response_type', 'code');
    authUrl.searchParams.set('scope', 'openid email profile');
    authUrl.searchParams.set('access_type', 'offline');
    authUrl.searchParams.set('prompt', 'select_account');
    authUrl.searchParams.set('state', state);

    return res.redirect(302, authUrl.toString());
});

// GET /api/auth/google/callback
router.get('/google/callback', async (req: Request, res: Response) => {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Referrer-Policy', 'no-referrer');

    const rawState = typeof req.query.state === 'string' ? req.query.state : '';
    let appRedirectUri = 'workspace180://oauth/callback';
    try {
        const parsed = jwt.verify(rawState, getJwtSecret()) as any;
        if (parsed?.purpose !== 'google_oauth') throw new Error('Invalid state purpose');
        appRedirectUri = sanitizeAppReturnUri(parsed.appRedirectUri);
    } catch {
        return res.status(400).type('html').send(
            '<!doctype html><meta charset="utf-8"><title>Sign-in expired</title><p><strong>Google sign-in session expired.</strong> Close this window and try again in Trimqa.</p>',
        );
    }

    const appendParam = (baseUrl: string, key: string, value: string) => {
        const sep = baseUrl.includes('?') ? '&' : '?';
        return `${baseUrl}${sep}${encodeURIComponent(key)}=${encodeURIComponent(value)}`;
    };

    const providerError = req.query.error ? String(req.query.error_description || req.query.error) : null;
    if (providerError) {
        const failRedirect = appendParam(appRedirectUri, 'googleAuthError', providerError);
        return res.status(302).setHeader('Location', failRedirect).type('html').send(
            `<!doctype html><meta charset="utf-8"><title>Google Sign-In</title><p>Cancelled or failed. <a href="${escapeHtml(failRedirect)}">Return to Trimqa</a>.</p>`,
        );
    }

    const code = typeof req.query.code === 'string' ? req.query.code.trim() : '';
    if (!code) {
        const failRedirect = appendParam(appRedirectUri, 'googleAuthError', 'Missing authorization code from Google.');
        return res.status(302).setHeader('Location', failRedirect).type('html').send(
            `<!doctype html><meta charset="utf-8"><title>Google Sign-In</title><p>Missing code. <a href="${escapeHtml(failRedirect)}">Return to Trimqa</a>.</p>`,
        );
    }

    const { clientId, clientSecret } = getGoogleOAuthCreds();
    if (!clientId || !clientSecret) {
        return res.status(503).type('html').send('<p>Google OAuth is not configured on the server.</p>');
    }

    try {
        const tokenRes = await fetch('https://oauth2.googleapis.com/token', {
            method: 'POST',
            headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
            body: new URLSearchParams({
                code,
                client_id: clientId,
                client_secret: clientSecret,
                redirect_uri: getGoogleCallbackUrl(req),
                grant_type: 'authorization_code',
            }),
        });
        const tokenJson: any = await tokenRes.json().catch(() => ({}));
        if (!tokenRes.ok || (!tokenJson.id_token && !tokenJson.access_token)) {
            const errDesc = tokenJson?.error_description || tokenJson?.error || 'Could not exchange Google code.';
            const failRedirect = appendParam(appRedirectUri, 'googleAuthError', String(errDesc));
            return res.status(302).setHeader('Location', failRedirect).type('html').send(
                `<!doctype html><meta charset="utf-8"><title>Google Sign-In Failed</title><p>${escapeHtml(String(errDesc))}. <a href="${escapeHtml(failRedirect)}">Return to Trimqa</a>.</p>`,
            );
        }

        let profile: any = null;
        if (tokenJson.access_token) {
            const uiRes = await fetch('https://www.googleapis.com/oauth2/v3/userinfo', {
                headers: { Authorization: `Bearer ${tokenJson.access_token}` },
            }).catch(() => null);
            if (uiRes?.ok) profile = await uiRes.json();
        }
        if (!profile?.email && tokenJson.id_token) {
            const tiRes = await fetch(
                `https://oauth2.googleapis.com/tokeninfo?id_token=${encodeURIComponent(tokenJson.id_token)}`,
            ).catch(() => null);
            if (tiRes?.ok) profile = await tiRes.json();
        }

        if (!profile?.email || profile?.email_verified === false || profile?.email_verified === 'false') {
            const failRedirect = appendParam(appRedirectUri, 'googleAuthError', 'Google account email is not verified.');
            return res.status(302).setHeader('Location', failRedirect).type('html').send(
                `<!doctype html><meta charset="utf-8"><title>Google Sign-In</title><p>Email not verified. <a href="${escapeHtml(failRedirect)}">Return to Trimqa</a>.</p>`,
            );
        }

        const normalizedEmail = String(profile.email).trim().toLowerCase();
        const uId = profile.sub ? `google_${profile.sub}` : undefined;
        const uName = profile.name || normalizedEmail.split('@')[0];

        const canonical = await resolveCanonicalUser({
            userId: uId,
            email: normalizedEmail,
            name: uName,
            photoUrl: profile.picture,
            authProvider: 'google',
            emailVerifiedAt: new Date(),
            updateProfile: true,
            createIfMissing: true,
            grantNewAccountTrial: false,
        });

        const oneTimeCode = await storeGoogleAuthCode(String(canonical?.id || uId), normalizedEmail);
        const successRedirect = appendParam(appRedirectUri, 'googleAuthCode', oneTimeCode);
        const androidIntentUrl = successRedirect.startsWith('workspace180://')
            ? `intent://${successRedirect.slice('workspace180://'.length)}#Intent;scheme=workspace180;package=com.workspace180.social_studio_mobile;end`
            : successRedirect;
        return res.status(302)
            .setHeader('Location', successRedirect)
            .type('html')
            .send(`<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="refresh" content="0;url=${escapeHtml(successRedirect)}"><title>Returning to Trimqa</title><style>body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#09090b;color:#fafafa;font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif;padding:24px;text-align:center}.card{max-width:360px;background:#18181b;border:1px solid #27272a;border-radius:16px;padding:24px}h2{margin:0 0 8px;font-size:20px}p{margin:0 0 18px;color:#a1a1aa;font-size:14px}a.btn{display:block;background:#2563eb;color:#fff;text-decoration:none;font-weight:700;padding:12px 16px;border-radius:12px;margin-bottom:10px}a.alt{color:#60a5fa;font-size:13px;text-decoration:none}</style></head><body><div class="card"><h2>Signed in with Google</h2><p>Returning you to Trimqa automatically...</p><a class="btn" href="${escapeHtml(successRedirect)}">Open Trimqa</a><a class="alt" href="${escapeHtml(androidIntentUrl)}">Tap here if Trimqa didn't open</a></div><script>(function(){var s=${JSON.stringify(successRedirect)};var i=${JSON.stringify(androidIntentUrl)};try{window.location.replace(s);}catch(_){}setTimeout(function(){try{window.location.replace(i);}catch(_){}},350);})();</script></body></html>`);
    } catch (err: any) {
        console.error('[auth/google/callback] error:', err);
        const failRedirect = appendParam(appRedirectUri, 'googleAuthError', err?.message || 'Google sign-in failed.');
        return res.status(302).setHeader('Location', failRedirect).type('html').send(
            `<!doctype html><meta charset="utf-8"><title>Google Sign-In Error</title><p>Error completing sign-in. <a href="${escapeHtml(failRedirect)}">Return to Trimqa</a>.</p>`,
        );
    }
});

// POST /api/auth/google/exchange
router.post('/google/exchange', async (req: Request, res: Response) => {
    try {
        const googleAuthCode = typeof req.body?.googleAuthCode === 'string' ? req.body.googleAuthCode.trim() : '';
        const entry = await consumeGoogleAuthCode(googleAuthCode);
        if (!entry) {
            return res.status(401).json({
                success: false,
                code: 'INVALID_GOOGLE_AUTH_CODE',
                error: 'Google authorization expired. Please sign in again.',
            });
        }

        const canonical = await resolveCanonicalUser({
            userId: entry.userId,
            email: entry.email,
            createIfMissing: true,
        });
        if (!canonical) {
            return res.status(401).json({ success: false, error: 'Account could not be resolved.' });
        }

        return res.json(await buildAuthResponse(canonical));
    } catch (err: any) {
        console.error('[auth/google/exchange] error:', err);
        return res.status(500).json({ success: false, error: err?.message || 'Google sign-in failed' });
    }
});

// POST /api/auth/setup-password (Authenticated: sets guided password after Google Sign-Up)
router.post('/setup-password', protect, async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = req.user?.id;
        if (!userId) return res.status(401).json({ success: false, error: 'Authentication required.' });

        const pwCheck = validateGuidedPassword(req.body?.password);
        if (!pwCheck.valid) {
            return res.status(400).json({ success: false, code: 'WEAK_PASSWORD', error: pwCheck.errors[0], details: pwCheck.errors });
        }

        const db = prisma as any;
        const existing = await db.user?.findFirst?.({ where: { id: userId } }).catch(() => null);
        if (!existing) return res.status(404).json({ success: false, error: 'User not found.' });

        const nextName = typeof req.body?.name === 'string' && req.body.name.trim().length >= 2
            ? req.body.name.trim().slice(0, 80)
            : existing.name;

        const updated = await db.user.update({
            where: { id: userId },
            data: {
                password: hashPassword(req.body.password),
                name: nextName,
                authProvider: existing.authProvider === 'google' ? 'both' : (existing.authProvider || 'email'),
                emailVerifiedAt: existing.emailVerifiedAt || new Date(),
            },
        });

        const projectCount = await getUserProjectCount(userId);
        return res.json({
            success: true,
            user: serializePublicUser(updated, { projectCount }),
        });
    } catch (err: any) {
        console.error('[auth/setup-password] error:', err);
        return res.status(500).json({ success: false, error: err?.message || 'Could not save password' });
    }
});

// PUT /api/auth/profile (Authenticated: updates Name + basic onboarding info & onboardingCompleted)
router.put('/profile', protect, async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = req.user?.id;
        if (!userId) return res.status(401).json({ success: false, error: 'Authentication required.' });

        const db = prisma as any;
        const existing = await db.user?.findFirst?.({ where: { id: userId } }).catch(() => null);
        if (!existing) return res.status(404).json({ success: false, error: 'User not found.' });

        const patch: Record<string, any> = {};
        if (typeof req.body?.name === 'string') {
            const name = req.body.name.trim();
            if (name.length < 2) {
                return res.status(400).json({ success: false, error: 'Full name must be at least 2 characters.' });
            }
            patch.name = name.slice(0, 80);
        }
        if (typeof req.body?.username === 'string') {
            const uname = req.body.username.trim().replace(/^@+/, '').toLowerCase();
            if (uname.length > 0) {
                if (!/^[a-z0-9._-]{3,30}$/.test(uname)) {
                    return res.status(400).json({ success: false, error: 'Handle must be 3-30 lowercase letters, numbers, dots, hyphens or underscores.' });
                }
                const taken = await db.user?.findFirst?.({ where: { username: uname, id: { not: userId } } }).catch(() => null);
                if (taken) {
                    return res.status(409).json({ success: false, code: 'USERNAME_TAKEN', error: 'That creator handle is already in use.' });
                }
                patch.username = uname;
            } else {
                patch.username = null;
            }
        }
        if (typeof req.body?.phone === 'string') patch.phone = req.body.phone.trim().slice(0, 32) || null;
        if (typeof req.body?.bio === 'string') patch.bio = req.body.bio.trim().slice(0, 280) || null;
        if (typeof req.body?.city === 'string') patch.city = req.body.city.trim().slice(0, 80) || null;
        if (typeof req.body?.country === 'string') patch.country = req.body.country.trim().slice(0, 80) || null;
        if (req.body?.onboardingCompleted === true) patch.onboardingCompleted = true;

        const updated = Object.keys(patch).length > 0
            ? await db.user.update({ where: { id: userId }, data: patch })
            : existing;
        const projectCount = await getUserProjectCount(userId);
        return res.json({
            success: true,
            user: serializePublicUser(updated, { projectCount }),
        });
    } catch (err: any) {
        console.error('[auth/profile] error:', err);
        return res.status(500).json({ success: false, error: err?.message || 'Failed to update profile' });
    }
});

// POST /api/auth/onboarding/project (Authenticated: allows creating the very first brand project during onboarding before post-project plan selection)
router.post('/onboarding/project', protect, async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = req.user?.id;
        if (!userId) return res.status(401).json({ success: false, error: 'Authentication required.' });

        const db = prisma as any;
        const userRecord = await db.user?.findUnique?.({ where: { id: userId } }).catch(() => null);
        const existingCount = await getUserProjectCount(userId);
        if (existingCount > 0) {
            return res.status(403).json({
                success: false,
                code: 'ONBOARDING_PROJECT_ALREADY_CREATED',
                error: 'Initial onboarding project already exists. Activate a plan to create additional projects.',
            });
        }

        const billingStatus = await SocialBillingService.getBillingStatus(userId).catch(() => null);
        const accountStatus = String(userRecord?.subscriptionStatus || '').toLowerCase();
        const isBlockedExpired = (accountStatus === 'expired' || accountStatus === 'suspended') && !billingStatus?.canAccess;
        if (isBlockedExpired) {
            return res.status(403).json({
                success: false,
                code: 'SUBSCRIPTION_EXPIRED',
                error: 'Subscription required. Choose a Trimqa plan to continue.',
            });
        }

        const SocialMediaModule = require('@workspace/social-media');
        const projectService =
            SocialMediaModule.SocialProjectService || SocialMediaModule.default?.SocialProjectService;
        if (!projectService?.createProject) {
            return res.status(500).json({ success: false, error: 'Project service unavailable.' });
        }

        const project = await projectService.createProject(req.body || {}, userId, userId);
        await db.user?.update?.({
            where: { id: userId },
            data: { onboardingCompleted: true },
        }).catch(() => {});

        return res.status(201).json({ success: true, project });
    } catch (err: any) {
        if (err?.code === 'PLAN_FEATURE_LOCKED' || err?.name === 'PlanFeatureLockedError') {
            return res.status(403).json({
                success: false,
                code: err.code,
                feature: err.feature,
                currentPlanId: err.currentPlanId,
                requiredPlanId: err.requiredPlanId,
                requiredPriceInr: err.requiredPriceInr,
                upgradeRequired: true,
                error: err.message,
                message: err.message,
            });
        }
        if (err?.code === 'PROJECT_LIMIT_REACHED') {
            return res.status(403).json({
                success: false,
                code: 'PROJECT_LIMIT_REACHED',
                upgradeRequired: true,
                error: err.message,
                message: err.message,
            });
        }
        if (err?.name === 'BrandConsciousnessError') {
            return res.status(err.status || 400).json({
                success: false,
                error: err.code || 'BRAND_CONSCIOUSNESS_FAILED',
                message: err.message,
                ...(err.details ? { details: err.details } : {}),
            });
        }
        return res.status(400).json({ success: false, error: err?.message || 'Could not create onboarding project.' });
    }
});

// POST /api/auth/forgot-password (Sends 6-digit password reset OTP via email)
router.post('/forgot-password', otpSendLimiter, async (req: Request, res: Response) => {
    try {
        const email = typeof req.body?.email === 'string' ? req.body.email.trim().toLowerCase() : '';
        if (!email || !isValidEmail(email)) {
            return res.status(400).json({ success: false, code: 'INVALID_EMAIL', error: 'Enter a valid email address.' });
        }

        const db = prisma as any;
        const existing = await db.user?.findFirst?.({ where: { email } }).catch(() => null);
        if (existing && !existing.deletedAt) {
            const { otp } = await issueOtp(email, 'reset_password');
            await sendAuthOtpEmail(email, otp, 'reset_password');
        }

        return res.json({
            success: true,
            email,
            expiresInSec: 600,
            message: 'If an account exists for this email, a 6-digit reset code has been sent.',
        });
    } catch (err: any) {
        return sendKnownAuthError(res, err, 'Could not dispatch password reset code.');
    }
});

// POST /api/auth/forgot-password/verify-otp
router.post('/forgot-password/verify-otp', otpVerifyLimiter, async (req: Request, res: Response) => {
    try {
        const email = typeof req.body?.email === 'string' ? req.body.email.trim().toLowerCase() : '';
        const otp = typeof req.body?.otp === 'string' ? req.body.otp.trim() : '';
        if (!email || !isValidEmail(email)) {
            return res.status(400).json({ success: false, code: 'INVALID_EMAIL', error: 'Enter a valid email address.' });
        }

        await verifyOtp(email, 'reset_password', otp);

        const resetToken = jwt.sign(
            { purpose: 'password_reset', email, verified: true },
            getJwtSecret(),
            { expiresIn: '15m' },
        );

        return res.json({
            success: true,
            email,
            resetToken,
        });
    } catch (err: any) {
        return sendKnownAuthError(res, err, 'Could not verify reset code.');
    }
});

// POST /api/auth/reset-password
router.post('/reset-password', resetPasswordLimiter, async (req: Request, res: Response) => {
    try {
        const resetToken = typeof req.body?.resetToken === 'string' ? req.body.resetToken.trim() : '';
        const newPassword = req.body?.newPassword ?? req.body?.password;
        if (!resetToken) {
            return res.status(400).json({ success: false, code: 'RESET_TOKEN_REQUIRED', error: 'Verify your reset code first.' });
        }

        let tokenData: any;
        try {
            tokenData = jwt.verify(resetToken, getJwtSecret());
        } catch {
            return res.status(401).json({ success: false, code: 'RESET_TOKEN_INVALID', error: 'Reset session expired. Request a new code.' });
        }
        if (tokenData?.purpose !== 'password_reset' || !tokenData?.verified || !tokenData?.email) {
            return res.status(401).json({ success: false, code: 'RESET_TOKEN_INVALID', error: 'Invalid password reset token.' });
        }

        const pwCheck = validateGuidedPassword(newPassword);
        if (!pwCheck.valid) {
            return res.status(400).json({ success: false, code: 'WEAK_PASSWORD', error: pwCheck.errors[0], details: pwCheck.errors });
        }

        const normalizedEmail = String(tokenData.email).trim().toLowerCase();
        const db = prisma as any;
        const user = await db.user?.findFirst?.({ where: { email: normalizedEmail } }).catch(() => null);
        if (!user || user.deletedAt) {
            return res.status(404).json({ success: false, error: 'Account not found.' });
        }

        await db.user.update({
            where: { id: user.id },
            data: {
                password: hashPassword(newPassword),
                emailVerifiedAt: user.emailVerifiedAt || new Date(),
                authProvider: user.authProvider === 'google' ? 'both' : (user.authProvider || 'email'),
            },
        });
        await clearActiveSession(String(user.id));
        await invalidateCanonicalUserCache(String(user.id), user.ssoId, user.email);

        return res.json({
            success: true,
            message: 'Password updated successfully. Please sign in with your new password.',
        });
    } catch (err: any) {
        console.error('[auth/reset-password] error:', err);
        return res.status(500).json({ success: false, error: err?.message || 'Password reset failed' });
    }
});

// Deprecated 180 Core SSO token exchange endpoints (explicitly removed)
router.post(['/sso-exchange', '/oauth/token', '/token'], (_req: Request, res: Response) => {
    return res.status(410).json({
        success: false,
        code: 'LEGACY_SSO_REMOVED',
        error: '180 Core Identity sign-in has been removed. Use Google Sign-In or Email & Password.',
    });
});

// GET /api/auth/me
router.get('/me', protect, async (req: AuthenticatedRequest, res: Response) => {
    try {
        const userId = req.user?.id;
        const email = req.user?.email;
        const name = req.user?.name;

        const canonical = await resolveCanonicalUser({
            userId,
            email,
            name,
            createIfMissing: true,
        });

        const billingStatus = await SocialBillingService.getBillingStatus(
            String(canonical?.id || userId || 'user_active'),
            canonical?.email || email,
            { skipPendingVerify: true },
        );
        const projectCount = Array.isArray((billingStatus as any).projectsBilling)
            ? (billingStatus as any).projectsBilling.length
            : await getUserProjectCount(String(canonical?.id || userId || 'user_active'));
        const userObj = serializePublicUser(
            canonical || {
                id: userId || 'user_active',
                email: email || `${userId || 'user'}@180workspace.com`,
                name: name || 'Creator',
            },
            { projectCount },
        );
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
            needsPasswordSetup: userObj.needsPasswordSetup,
            needsOnboarding: userObj.needsOnboarding,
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
        try {
            decoded = jwt.verify(refreshToken, getJwtRefreshSecret()) as any;
        } catch {
            return res.status(401).json({ success: false, error: 'Invalid or expired refresh token' });
        }

        if (!decoded?.id || decoded?.tokenType !== 'refresh') {
            return res.status(401).json({ success: false, error: 'Invalid or expired refresh token' });
        }

        if (decoded?.sid && !(await isSessionActive(String(decoded.id), String(decoded.sid)))) {
            return res.status(401).json({ success: false, code: 'SESSION_REVOKED', error: 'Session was signed out.' });
        }

        const canonical = await resolveCanonicalUser({
            userId: String(decoded.id),
            email: decoded.email,
            name: decoded.name,
            createIfMissing: true,
        }).catch(() => null);

        const projectCount = await getUserProjectCount(String(canonical?.id || decoded.id));
        const publicUser = serializePublicUser(
            canonical || {
                id: String(decoded.id),
                email: decoded.email,
                name: decoded.name,
            },
            { projectCount },
        );
        const tokens = await mintTokens(publicUser, decoded?.sid ? String(decoded.sid) : undefined);

        return res.json({
            token: tokens.accessToken,
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            expiresIn: tokens.expiresIn,
        });
    } catch {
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

export default router;
