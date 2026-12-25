import crypto from 'crypto';
import { prisma } from '@workspace/db';

export interface ResolveCanonicalUserInput {
    userId?: string;
    email?: string;
    name?: string;
    photoUrl?: string;
    updateProfile?: boolean;
    createIfMissing?: boolean;
}

export interface CanonicalUserRecord {
    id: string;
    ssoId?: string | null;
    email: string;
    name: string;
    role: string;
    avatarUrl?: string | null;
    photoUrl?: string | null;
    subscriptionStatus?: string | null;
    currency?: string | null;
    billingMetadata?: any;
    trialEndDate?: Date | string | null;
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

    let user: CanonicalUserRecord | null = null;

    if (candidateId) {
        user = await db.user.findFirst({
            where: {
                OR: [{ id: candidateId }, { ssoId: candidateId }],
            },
        }).catch(() => null);
    }

    if (!user && effectiveEmail) {
        user = await db.user.findFirst({
            where: { email: effectiveEmail },
        }).catch(() => null);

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

    const created = await db.user.create({
        data: {
            id: newId,
            email: safeEmail,
            name: displayName,
            role: 'user',
            ...(input.photoUrl ? { photoUrl: input.photoUrl } : {}),
            subscriptionStatus: 'trial',
            trialEndDate: new Date(Date.now() + 7 * 24 * 60 * 60 * 1000),
            billingMetadata: {},
        },
    });

    return created;
}

export function serializePublicUser(user: Partial<CanonicalUserRecord> & { id: string }) {
    const email = user.email || `${user.id}@180workspace.com`;
    const name = user.name || (email.includes('@') ? email.split('@')[0] : 'Creator');
    const photoUrl = user.photoUrl || user.avatarUrl || undefined;
    return {
        id: user.id,
        email,
        name,
        role: 'user',
        ...(photoUrl ? { imageUrl: photoUrl, photoUrl } : {}),
    };
}
