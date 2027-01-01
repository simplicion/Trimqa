import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import http from 'http';
import jwt from 'jsonwebtoken';
import { prisma } from '@workspace/db';
import authRoutes from './auth.routes';
import { clearAuthTokenCache, protect } from '../middleware/auth';
import { setAuthEmailSender, AuthEmailMessage } from '../services/auth/auth-email.service';
import { clearMemoryOtpStore } from '../services/auth/otp.service';
import { hashPassword } from '../services/auth/password.service';

async function withServer(app: express.Express, fn: (base: string) => Promise<void>) {
    const server = http.createServer(app);
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    const addr = server.address() as { port: number };
    try {
        await fn(`http://127.0.0.1:${addr.port}`);
    } finally {
        server.closeAllConnections?.();
        await new Promise<void>((resolve) => server.close(() => resolve()));
    }
}

function makeFakeAuthDb() {
    const users = new Map<string, any>();
    const otps: any[] = [];
    const projects: any[] = [];

    const userDelegate = {
        findFirst: async ({ where }: any) => {
            if (!where) return null;
            for (const u of users.values()) {
                if (where.OR && Array.isArray(where.OR)) {
                    const hit = where.OR.some((c: any) => (c.id && u.id === c.id) || (c.ssoId && u.ssoId === c.ssoId));
                    if (hit) return u;
                }
                if (where.username && u.username === where.username) {
                    if (where.id?.not && u.id === where.id.not) continue;
                    return u;
                }
                if (where.email && u.email === String(where.email).toLowerCase()) return u;
                if (where.id && typeof where.id === 'string' && u.id === where.id) return u;
            }
            return null;
        },
        findUnique: async ({ where }: any) => {
            if (where?.id) return Array.from(users.values()).find((u) => u.id === where.id) || null;
            if (where?.email) return users.get(String(where.email).toLowerCase()) || null;
            return null;
        },
        create: async ({ data }: any) => {
            const row = {
                billingMetadata: {},
                onboardingCompleted: false,
                authProvider: 'email',
                ...data,
                email: String(data.email).toLowerCase(),
            };
            users.set(row.email, row);
            return row;
        },
        update: async ({ where, data }: any) => {
            let row = where?.id ? Array.from(users.values()).find((u) => u.id === where.id) : null;
            if (!row && where?.email) row = users.get(String(where.email).toLowerCase());
            if (!row) throw new Error('User not found');
            Object.assign(row, data);
            users.set(row.email, row);
            return row;
        },
    };

    const authOtpCodeDelegate = {
        findFirst: async ({ where }: any) => {
            const matches = otps
                .filter(
                    (o) =>
                        o.email === where.email &&
                        o.purpose === where.purpose &&
                        (where.consumedAt === undefined || o.consumedAt === where.consumedAt),
                )
                .sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime());
            return matches[0] || null;
        },
        updateMany: async ({ where, data }: any) => {
            for (const o of otps) {
                if (
                    o.email === where.email &&
                    o.purpose === where.purpose &&
                    (where.consumedAt === undefined || o.consumedAt === where.consumedAt)
                ) {
                    Object.assign(o, data);
                }
            }
            return { count: 1 };
        },
        create: async ({ data }: any) => {
            const rec = { id: `otp_${otps.length + 1}`, createdAt: new Date(), consumedAt: null, ...data };
            otps.push(rec);
            return rec;
        },
        update: async ({ where, data }: any) => {
            const rec = otps.find((o) => o.id === where.id);
            if (rec) Object.assign(rec, data);
            return rec;
        },
    };

    const projectDelegate = {
        count: async ({ where }: any) =>
            projects.filter((p) => p.userId === where.userId && p.deletedAt == null).length,
    };

    return { users, otps, projects, userDelegate, authOtpCodeDelegate, projectDelegate };
}

test('Direct Auth E2E: Email OTP signup -> guided password -> profile onboarding -> login -> forgot password reset', async () => {
    const orig = {
        user: (prisma as any).user,
        authOtpCode: (prisma as any).authOtpCode,
        project: (prisma as any).project,
        nodeEnv: process.env.NODE_ENV,
        googleClientId: process.env.GOOGLE_CLIENT_ID,
        googleClientSecret: process.env.GOOGLE_CLIENT_SECRET,
    };
    const fakeDb = makeFakeAuthDb();
    (prisma as any).user = fakeDb.userDelegate;
    (prisma as any).authOtpCode = fakeDb.authOtpCodeDelegate;
    (prisma as any).project = fakeDb.projectDelegate;
    process.env.GOOGLE_CLIENT_ID = 'test-google-client.apps.googleusercontent.com';
    process.env.GOOGLE_CLIENT_SECRET = 'test-google-secret';
    clearMemoryOtpStore();
    clearAuthTokenCache();

    const sentEmails: AuthEmailMessage[] = [];
    setAuthEmailSender(async (msg) => {
        sentEmails.push(msg);
    });

    const app = express();
    app.use(express.json());
    app.use('/api/auth', authRoutes);
    app.get('/api/protected-ping', protect, (req: any, res) => res.json({ ok: true, userId: req.user.id }));

    try {
        await withServer(app, async (base) => {
            // 0. Public config & legacy SSO deprecation
            const cfgRes = await fetch(`${base}/api/auth/config`).then((r) => r.json() as Promise<any>);
            assert.equal(cfgRes.googleAuthEnabled, true);
            assert.equal(cfgRes.emailOtpEnabled, true);
            assert.equal(cfgRes.legacySsoRemoved, true);

            const legacySso = await fetch(`${base}/api/auth/sso-exchange`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ token: 'old_sso' }),
            });
            assert.equal(legacySso.status, 410);

            // 1. Send 6-digit signup OTP
            const sendRes = await fetch(`${base}/api/auth/signup/send-otp`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'creator@trimqa.app' }),
            });
            assert.equal(sendRes.status, 200);
            assert.equal(sentEmails.length, 1);
            assert.equal(sentEmails[0].purpose, 'signup');
            assert.match(sentEmails[0].otp, /^\d{6}$/);

            // Resend within cooldown returns 429
            const cooldownRes = await fetch(`${base}/api/auth/signup/send-otp`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'creator@trimqa.app' }),
            });
            assert.equal(cooldownRes.status, 429);

            // Wrong OTP rejected
            const badOtp = await fetch(`${base}/api/auth/signup/verify-otp`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'creator@trimqa.app', otp: '000000' }),
            });
            assert.equal(badOtp.status, 400);

            // Valid OTP returns signupToken
            const verifyRes = await fetch(`${base}/api/auth/signup/verify-otp`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'creator@trimqa.app', otp: sentEmails[0].otp }),
            });
            assert.equal(verifyRes.status, 200);
            const verifyJson: any = await verifyRes.json();
            assert.ok(verifyJson.signupToken);

            // 2. Weak password rejected, guided valid password succeeds and needsOnboarding = true
            const weakRes = await fetch(`${base}/api/auth/signup/complete`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ signupToken: verifyJson.signupToken, password: 'short' }),
            });
            assert.equal(weakRes.status, 400);

            const completeRes = await fetch(`${base}/api/auth/signup/complete`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({
                    signupToken: verifyJson.signupToken,
                    password: 'CreatorPass2026',
                    name: 'Riya Studio',
                }),
            });
            assert.equal(completeRes.status, 201);
            const completeJson: any = await completeRes.json();
            assert.ok(completeJson.accessToken);
            assert.ok(completeJson.refreshToken);
            assert.equal(completeJson.needsPasswordSetup, false);
            assert.equal(completeJson.needsOnboarding, true);

            // Duplicate signup blocked with 409
            const dupOtp = await fetch(`${base}/api/auth/signup/send-otp`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'creator@trimqa.app' }),
            });
            assert.equal(dupOtp.status, 409);

            // 3. Complete onboarding basic profile
            const profRes = await fetch(`${base}/api/auth/profile`, {
                method: 'PUT',
                headers: {
                    'Content-Type': 'application/json',
                    Authorization: `Bearer ${completeJson.accessToken}`,
                },
                body: JSON.stringify({
                    name: 'Riya Patel',
                    username: '@riya_creates',
                    country: 'India',
                    phone: '+919999999999',
                    bio: '2D reels creator',
                    onboardingCompleted: true,
                }),
            });
            assert.equal(profRes.status, 200);
            const profJson: any = await profRes.json();
            assert.equal(profJson.user.name, 'Riya Patel');
            assert.equal(profJson.user.username, 'riya_creates');
            assert.equal(profJson.user.needsOnboarding, false);

            // 4. Email & Password Login
            const wrongLogin = await fetch(`${base}/api/auth/login`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'creator@trimqa.app', password: 'WrongPass99' }),
            });
            assert.equal(wrongLogin.status, 401);

            const okLogin = await fetch(`${base}/api/auth/login`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'creator@trimqa.app', password: 'CreatorPass2026' }),
            });
            assert.equal(okLogin.status, 200);
            const loginJson: any = await okLogin.json();
            assert.equal(loginJson.needsOnboarding, false);

            // 5. Forgot Password -> 6-digit OTP -> Verify -> Reset -> revokes old sessions & accepts new password
            const forgotRes = await fetch(`${base}/api/auth/forgot-password`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'creator@trimqa.app' }),
            });
            assert.equal(forgotRes.status, 200);
            assert.equal(sentEmails.length, 2);
            assert.equal(sentEmails[1].purpose, 'reset_password');

            const resetVerify = await fetch(`${base}/api/auth/forgot-password/verify-otp`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'creator@trimqa.app', otp: sentEmails[1].otp }),
            });
            assert.equal(resetVerify.status, 200);
            const { resetToken }: any = await resetVerify.json();
            assert.ok(resetToken);

            const resetPass = await fetch(`${base}/api/auth/reset-password`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ resetToken, newPassword: 'NewCreatorPass99' }),
            });
            assert.equal(resetPass.status, 200);

            // Old password now fails; new password works; old session token was revoked
            const oldLogin = await fetch(`${base}/api/auth/login`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'creator@trimqa.app', password: 'CreatorPass2026' }),
            });
            assert.equal(oldLogin.status, 401);

            const revokedSession = await fetch(`${base}/api/protected-ping`, {
                headers: { Authorization: `Bearer ${loginJson.accessToken}` },
            });
            assert.equal(revokedSession.status, 401);

            const newLogin = await fetch(`${base}/api/auth/login`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'creator@trimqa.app', password: 'NewCreatorPass99' }),
            });
            assert.equal(newLogin.status, 200);
        });
    } finally {
        setAuthEmailSender(null);
        (prisma as any).user = orig.user;
        (prisma as any).authOtpCode = orig.authOtpCode;
        (prisma as any).project = orig.project;
        process.env.NODE_ENV = orig.nodeEnv;
        process.env.GOOGLE_CLIENT_ID = orig.googleClientId;
        process.env.GOOGLE_CLIENT_SECRET = orig.googleClientSecret;
    }
});

test('Direct Auth E2E: Google Sign-Up browser OAuth & native ID token -> setup-password -> onboarding -> returning login', async () => {
    const orig = {
        user: (prisma as any).user,
        authOtpCode: (prisma as any).authOtpCode,
        project: (prisma as any).project,
        fetch: globalThis.fetch,
        googleClientId: process.env.GOOGLE_CLIENT_ID,
        googleClientSecret: process.env.GOOGLE_CLIENT_SECRET,
    };
    const fakeDb = makeFakeAuthDb();
    (prisma as any).user = fakeDb.userDelegate;
    (prisma as any).authOtpCode = fakeDb.authOtpCodeDelegate;
    (prisma as any).project = fakeDb.projectDelegate;
    process.env.GOOGLE_CLIENT_ID = 'test-google-client.apps.googleusercontent.com';
    process.env.GOOGLE_CLIENT_SECRET = 'test-google-secret';

    const app = express();
    app.use(express.json());
    app.use('/api/auth', authRoutes);

    const origFetch = orig.fetch;
    globalThis.fetch = (async (url: any, init?: any) => {
        const s = String(url);
        if (s.startsWith('https://oauth2.googleapis.com/tokeninfo')) {
            return new Response(
                JSON.stringify({
                    sub: 'g_sub_native_1',
                    email: 'native.google@trimqa.app',
                    email_verified: 'true',
                    name: 'Native Google User',
                    aud: 'test-google-client.apps.googleusercontent.com',
                }),
                { status: 200, headers: { 'Content-Type': 'application/json' } },
            );
        }
        if (s === 'https://oauth2.googleapis.com/token') {
            return new Response(
                JSON.stringify({ access_token: 'g_access_1', id_token: 'g_id_1' }),
                { status: 200, headers: { 'Content-Type': 'application/json' } },
            );
        }
        if (s === 'https://www.googleapis.com/oauth2/v3/userinfo') {
            return new Response(
                JSON.stringify({
                    sub: 'g_sub_web_1',
                    email: 'browser.google@trimqa.app',
                    email_verified: true,
                    name: 'Browser Google User',
                    picture: 'https://lh3.googleusercontent.com/avatar.png',
                }),
                { status: 200, headers: { 'Content-Type': 'application/json' } },
            );
        }
        return origFetch(url, init);
    }) as any;

    try {
        await withServer(app, async (base) => {
            // 1. Browser OAuth /google/start redirects cleanly to accounts.google.com
            const startRes = await origFetch(`${base}/api/auth/google/start?redirectUri=workspace180://oauth/callback`, {
                redirect: 'manual',
            });
            assert.equal(startRes.status, 302);
            const googleLoc = startRes.headers.get('location')!;
            const googleUrl = new URL(googleLoc);
            assert.equal(googleUrl.origin, 'https://accounts.google.com');
            assert.equal(googleUrl.searchParams.get('client_id'), 'test-google-client.apps.googleusercontent.com');
            const state = googleUrl.searchParams.get('state')!;

            // 2. Callback exchanges code with Google and deep-links with one-time googleAuthCode
            const cbRes = await origFetch(
                `${base}/api/auth/google/callback?code=google_auth_code_123&state=${encodeURIComponent(state)}`,
                { redirect: 'manual' },
            );
            assert.equal(cbRes.status, 302);
            const backLoc = cbRes.headers.get('location')!;
            assert.ok(backLoc.startsWith('workspace180://oauth/callback?googleAuthCode='));
            const googleAuthCode = new URL(backLoc).searchParams.get('googleAuthCode')!;

            // 3. Exchange googleAuthCode -> new Google user must create password & complete onboarding
            const exRes = await origFetch(`${base}/api/auth/google/exchange`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ googleAuthCode }),
            });
            assert.equal(exRes.status, 200);
            const exJson: any = await exRes.json();
            assert.equal(exJson.user.email, 'browser.google@trimqa.app');
            assert.equal(exJson.needsPasswordSetup, true);
            assert.equal(exJson.needsOnboarding, true);

            // Replaying same one-time code fails with 401
            const replay = await origFetch(`${base}/api/auth/google/exchange`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ googleAuthCode }),
            });
            assert.equal(replay.status, 401);

            // Email+password login before password setup returns 403 PASSWORD_SETUP_REQUIRED
            const prePwLogin = await origFetch(`${base}/api/auth/login`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'browser.google@trimqa.app', password: 'AnyPassword1' }),
            });
            assert.equal(prePwLogin.status, 403);
            const prePwJson: any = await prePwLogin.json();
            assert.equal(prePwJson.code, 'PASSWORD_SETUP_REQUIRED');

            // 4. Create Password after Google Sign-Up
            const setupPwRes = await origFetch(`${base}/api/auth/setup-password`, {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    Authorization: `Bearer ${exJson.accessToken}`,
                },
                body: JSON.stringify({ password: 'GoogleUserPass1', name: 'Browser Creator' }),
            });
            assert.equal(setupPwRes.status, 200);
            const setupPwJson: any = await setupPwRes.json();
            assert.equal(setupPwJson.user.needsPasswordSetup, false);
            assert.equal(setupPwJson.user.needsOnboarding, true);

            // 5. Complete Basic Onboarding
            const onbRes = await origFetch(`${base}/api/auth/profile`, {
                method: 'PUT',
                headers: {
                    'Content-Type': 'application/json',
                    Authorization: `Bearer ${exJson.accessToken}`,
                },
                body: JSON.stringify({ name: 'Browser Creator', country: 'US', onboardingCompleted: true }),
            });
            assert.equal(onbRes.status, 200);

            // 6. Subsequent login with email+password OR Google both work directly without repeating onboarding
            const retLogin = await origFetch(`${base}/api/auth/login`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email: 'browser.google@trimqa.app', password: 'GoogleUserPass1' }),
            });
            assert.equal(retLogin.status, 200);
            const retJson: any = await retLogin.json();
            assert.equal(retJson.needsPasswordSetup, false);
            assert.equal(retJson.needsOnboarding, false);

            // 7. Native Google ID token sign-up also sets needsPasswordSetup & needsOnboarding AND pending_plan (no free trial bypass)
            const nativeRes = await origFetch(`${base}/api/auth/google`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ idToken: 'valid_native_token' }),
            });
            assert.equal(nativeRes.status, 200);
            const nativeJson: any = await nativeRes.json();
            assert.equal(nativeJson.user.email, 'native.google@trimqa.app');
            assert.equal(nativeJson.needsPasswordSetup, true);
            assert.equal(nativeJson.needsOnboarding, true);
            const nativeDbUser = fakeDb.users.get('native.google@trimqa.app');
            assert.equal(nativeDbUser?.subscriptionStatus, 'pending_plan');
            assert.equal(nativeDbUser?.trialEndDate, null);
            void hashPassword;
            void jwt;
        });
    } finally {
        globalThis.fetch = orig.fetch;
        (prisma as any).user = orig.user;
        (prisma as any).authOtpCode = orig.authOtpCode;
        (prisma as any).project = orig.project;
        process.env.GOOGLE_CLIENT_ID = orig.googleClientId;
        process.env.GOOGLE_CLIENT_SECRET = orig.googleClientSecret;
    }
});
