import crypto from 'crypto';
import { prisma, cacheDel, getOrSetCacheJson } from '@workspace/db';

export const FREE_TRIAL_DAYS = 2;
export const FREE_TRIAL_DURATION_MS = FREE_TRIAL_DAYS * 24 * 60 * 60 * 1000;

export async function createFreeTrialWelcomeNotification(
    userId: string,
    dbClient: any = prisma,
): Promise<void> {
    try {
        const notifDelegate = (dbClient as any)?.notification;
        if (!notifDelegate || typeof notifDelegate.create !== 'function') return;
        await notifDelegate.create({
            data: {
                userId,
                projectId: null,
                type: 'trial_active',
                title: '48-Hour Trial Active',
                message: 'Your 48-hour (2-day) trial is now active on Trimqa.',
                link: '/billing',
                isRead: false,
            },
        });
    } catch {
        // Non-blocking notification insert
    }
}

export interface ResolveCanonicalUserInput {
    userId?: string;
    email?: string;
    name?: string;
    photoUrl?: string;
    authProvider?: 'email' | 'google' | 'both';
    emailVerifiedAt?: Date | null;
    updateProfile?: boolean;
    createIfMissing?: boolean;
    grantNewAccountTrial?: boolean;
    skipCache?: boolean;
}

export interface CanonicalUserRecord {
    id: string;
    ssoId?: string | null;
    email: string;
    name: string;
    password?: string | null;
    emailVerifiedAt?: Date | string | null;
    authProvider?: string | null;
    onboardingCompleted?: boolean;
    username?: string | null;
    phone?: string | null;
    bio?: string | null;
    city?: string | null;
    country?: string | null;
    role: string;
    avatarUrl?: string | null;
    photoUrl?: string | null;
    subscriptionStatus?: string | null;
    currency?: string | null;
    billingMetadata?: any;
    trialEndDate?: Date | string | null;
}

export async function invalidateCanonicalUserCache(userId?: string | null, ssoId?: string | null, email?: string | null): Promise<void> {
    const keys: string[] = [];
    if (userId) keys.push(`user:canon:v1:id:${userId}`);
    if (ssoId) keys.push(`user:canon:v1:id:${ssoId}`);
    if (email) keys.push(`user:canon:v1:email:${String(email).trim().toLowerCase()}`);
    if (keys.length > 0) await cacheDel(...keys);
}

/**
 * Resolves the single canonical User row by primary id, external 180 Core `ssoId`, or lowercase email.
 * Automatically links an external `ssoId` onto a matching user by email so legacy SSO IDs and Trimqa
 * user IDs always unify to one canonical creator account (`role: "user"`).
 */
export async function resolveCanonicalUser(
    input: ResolveCanonicalUserInput,
    dbClient: any = prisma
): Promise<CanonicalUserRecord | null> {
    const db = dbClient as any;
    const isDefaultPrisma = dbClient === prisma;
    const candidateId = input.userId && input.userId !== 'undefined' && input.userId !== 'null'
        ? String(input.userId).trim()
        : undefined;
    const normalizedEmail = input.email && String(input.email).trim().length > 0
        ? String(input.email).trim().toLowerCase()
        : undefined;
    const emailFromId = !normalizedEmail && candidateId && candidateId.includes('@')
        ? candidateId.toLowerCase()
        : undefined;
    const effectiveEmail = normalizedEmail || emailFromId;

    // Fast cached read path for default middleware/billing lookups (no profile write needed)
    if (isDefaultPrisma && !input.updateProfile && !input.skipCache && candidateId) {
        const cacheKey = `user:canon:v1:id:${candidateId}`;
        const cached = await getOrSetCacheJson<CanonicalUserRecord | null>(
            cacheKey,
            60,
            async () => resolveCanonicalUserUncached(input, db, candidateId, effectiveEmail),
            { l1CapSec: 5, shouldCache: (u) => Boolean(u && u.id) },
        );
        if (cached) return cached;
    }

    const res = await resolveCanonicalUserUncached(input, db, candidateId, effectiveEmail);
    if (isDefaultPrisma && res?.id && input.updateProfile) {
        await invalidateCanonicalUserCache(res.id, res.ssoId, res.email);
    }
    return res;
}

async function resolveCanonicalUserUncached(
    input: ResolveCanonicalUserInput,
    db: any,
    candidateId: string | undefined,
    effectiveEmail: string | undefined,
): Promise<CanonicalUserRecord | null> {

    let user: CanonicalUserRecord | null = null;

    if (candidateId) {
        user = await db.user.findFirst({
            where: {
                OR: [{ id: candidateId }, { ssoId: candidateId }],
            },
        });
    }

    if (!user && effectiveEmail) {
        user = await db.user.findFirst({
            where: { email: effectiveEmail },
        });

        if (user && candidateId && candidateId !== user.id && !user.ssoId) {
            try {
                const patched = await db.user.update({
                    where: { id: user.id },
                    data: {
                        ssoId: candidateId,
                        ...(input.updateProfile && input.name ? { name: input.name } : {}),
                        ...(input.updateProfile && input.photoUrl ? { photoUrl: input.photoUrl } : {}),
                    },
                });
                user = patched || { ...user, ssoId: candidateId };
            } catch {
                user = { ...user, ssoId: candidateId };
            }
            return user;
        }
    }

    if (user && input.updateProfile) {
        const patch: Record<string, any> = {};
        if (input.name && input.name !== user.name) patch.name = input.name;
        if (input.photoUrl && input.photoUrl !== user.photoUrl) patch.photoUrl = input.photoUrl;
        if (input.emailVerifiedAt && !user.emailVerifiedAt) patch.emailVerifiedAt = input.emailVerifiedAt;
        if (input.authProvider && user.authProvider && user.authProvider !== input.authProvider && user.authProvider !== 'both') {
            patch.authProvider = 'both';
        }
        if (user.role !== 'user') patch.role = 'user';
        if (Object.keys(patch).length > 0) {
            try {
                const updated = await db.user.update({
                    where: { id: user.id },
                    data: patch,
                });
                user = updated || { ...user, ...patch };
            } catch {
                user = { ...user, ...patch };
            }
        }
    }

    if (user || input.createIfMissing === false) {
        return user;
    }

    const newId = candidateId && !candidateId.includes('@') ? candidateId : crypto.randomUUID();
    const safeEmail = effectiveEmail || `${newId}@180workspace.com`;
    const displayName = input.name || (safeEmail.split('@')[0] || 'Creator');
    const grantTrial = input.grantNewAccountTrial === true;
    const now = Date.now();

    let created: CanonicalUserRecord;
    try {
        created = await db.user.create({
            data: {
                id: newId,
                email: safeEmail,
                name: displayName,
                role: 'user',
                authProvider: input.authProvider || 'email',
                ...(input.emailVerifiedAt ? { emailVerifiedAt: input.emailVerifiedAt } : {}),
                onboardingCompleted: false,
                ...(input.photoUrl ? { photoUrl: input.photoUrl } : {}),
                subscriptionStatus: grantTrial ? 'trial' : 'pending_plan',
                trialEndDate: grantTrial ? new Date(now + FREE_TRIAL_DURATION_MS) : null,
                billingMetadata: grantTrial
                    ? { trialGrantedAt: new Date(now).toISOString(), trialGrantedOnce: true }
                    : { signupAt: new Date(now).toISOString(), trialGrantedOnce: false },
            },
        });
    } catch (createErr: any) {
        // Recover cleanly from concurrent signup races while letting real DB outages surface.
        if (createErr?.code === 'P2002') {
            const existingAfterRace =
                (candidateId
                    ? await db.user.findFirst({ where: { OR: [{ id: candidateId }, { ssoId: candidateId }] } })
                    : null) ||
                (effectiveEmail ? await db.user.findFirst({ where: { email: effectiveEmail } }) : null);
            if (existingAfterRace) return existingAfterRace;
        }
        throw createErr;
    }

    if (grantTrial && created?.id) {
        await createFreeTrialWelcomeNotification(String(created.id), db);
    }

    return created;
}

export function serializePublicUser(
    user: Partial<CanonicalUserRecord> & { id: string },
    extra?: { projectCount?: number },
) {
    const email = user.email || `${user.id}@180workspace.com`;
    const name = user.name || (email.includes('@') ? email.split('@')[0] : 'Creator');
    const photoUrl = user.photoUrl || user.avatarUrl || undefined;
    const hasPassword = Boolean(user.password && String(user.password).length > 0);
    const onboardingCompleted = Boolean(
        user.onboardingCompleted || (extra?.projectCount != null && extra.projectCount > 0),
    );
    return {
        id: user.id,
        email,
        name,
        role: 'user',
        authProvider: user.authProvider || 'email',
        emailVerified: Boolean(user.emailVerifiedAt || user.authProvider === 'google'),
        hasPassword,
        needsPasswordSetup: !hasPassword,
        onboardingCompleted,
        needsOnboarding: !onboardingCompleted,
        ...(user.username ? { username: user.username } : {}),
        ...(user.phone ? { phone: user.phone } : {}),
        ...(user.bio ? { bio: user.bio } : {}),
        ...(user.city ? { city: user.city } : {}),
        ...(user.country ? { country: user.country } : {}),
        ...(photoUrl ? { imageUrl: photoUrl, photoUrl } : {}),
    };
}
