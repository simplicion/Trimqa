import { Request, Response } from 'express';
import { getNamespaceVersion, getOrSetCacheJson, prisma } from '@workspace/db';
import { SocialDomainError, isPublishError, notFound } from '@workspace/social-media';

function redactSensitiveMessage(raw: any): string {
    const msg = String(raw || 'Unexpected error');
    if (/incorrect api key|invalid api key|api_key|api key.*provided/i.test(msg)) {
        return 'AI service is temporarily unavailable. Please try again in a moment.';
    }
    return msg
        .replace(/sk-[a-zA-Z0-9_*-]{8,}/g, 'sk-***')
        .replace(/gsk_[a-zA-Z0-9_*-]{8,}/g, 'gsk_***')
        .replace(/AIza[0-9A-Za-z_-]{16,}/g, 'AIza***')
        .replace(/([?&]api_key=)[^&\s]+/gi, '$1***')
        .replace(/Bearer\s+[A-Za-z0-9._-]{12,}/gi, 'Bearer ***');
}

/**
 * Error responses for the social-media routes. Typed errors keep their status and code (PublishError,
 * SocialDomainError and other `{ code, statusCode }` errors with a 4xx/503 status); anything else is logged
 * server-side and answered with a generic 500 so Prisma / provider internals never reach the client.
 */
export function sendRouteError(res: Response, error: any, scope: string) {
    if (isPublishError(error)) {
        return res.status(error.httpStatus).json({ success: false, code: error.code, error: redactSensitiveMessage(error.message), platform: error.platform, details: error.details });
    }
    const status = Number(error?.statusCode);
    if (error?.code && Number.isInteger(status) && status >= 400 && status < 600 && status !== 500) {
        return res.status(status).json({
            success: false,
            code: error.code,
            error: redactSensitiveMessage(error.message),
            message: redactSensitiveMessage(error.message),
            ...(error.feature ? { feature: error.feature } : {}),
            ...(error.currentPlanId ? { currentPlanId: error.currentPlanId } : {}),
            ...(error.requiredPlanId ? { requiredPlanId: error.requiredPlanId } : {}),
            ...(error.requiredPriceInr !== undefined ? { requiredPriceInr: error.requiredPriceInr } : {}),
            ...(error.name === 'PlanFeatureLockedError' || String(error.code).startsWith('PLAN_') ? { upgradeRequired: true } : {}),
            ...(error.details ? { details: error.details } : {}),
        });
    }
    // Logged in full here; the client gets no internals (a Prisma message carries the query and the database host).
    console.error(`[social-media:${scope}] unexpected error`, error);
    return res.status(500).json({ success: false, code: 'INTERNAL', error: 'Unexpected error', message: 'Unexpected error' });
}

/** The caller's verified userId from the JWT only (never a header, body or query value). */
export const userOfRequest = (req: Request): string | undefined => (req as any).user?.id || undefined;

/**
 * Resolves and strictly validates project scope at the HTTP boundary:
 *  - If `projectId` is present, verifies ownership and `deletedAt == null` (`404 Project not found` otherwise).
 *  - If `projectId` is omitted and `requiredIfUserHasProjects` is enabled, rejects accounts that already own
 *    active projects (`400 PROJECT_ID_REQUIRED`) so no request can silently dump or mutate across projects.
 */
export async function resolveHttpProjectScope(
    req: Request,
    userId: string,
    opts: { fromBody?: boolean; requiredIfUserHasProjects?: boolean; allowMissing?: boolean } = {},
): Promise<string | null> {
    const raw =
        (opts.fromBody ? req.body?.projectId : undefined) ??
        req.query?.projectId ??
        req.body?.projectId;
    const projectId = typeof raw === 'string' ? raw.trim() : raw != null ? String(raw).trim() : '';
    const db = prisma as any;
    if (projectId) {
        const ver = await getNamespaceVersion(`proj:${userId}`).catch(() => '1');
        const owned = await getOrSetCacheJson<boolean>(
            `proj:scope:v${ver}:${userId}:${projectId}`,
            20,
            async () => {
                const row = await db.project?.findFirst?.({
                    where: { id: projectId, userId, deletedAt: null },
                    select: { id: true },
                });
                return Boolean(row?.id);
            },
            { l1CapSec: 5, shouldCache: (v) => v === true },
        );
        if (!owned) throw notFound('Project');
        return projectId;
    }
    if (opts.requiredIfUserHasProjects && !opts.allowMissing) {
        const ver = await getNamespaceVersion(`proj:${userId}`).catch(() => '1');
        const anyOwned = await getOrSetCacheJson<boolean>(
            `proj:has_any:v${ver}:${userId}`,
            20,
            async () => {
                const row = await db.project?.findFirst?.({
                    where: { userId, deletedAt: null },
                    select: { id: true },
                });
                return Boolean(row?.id);
            },
            { l1CapSec: 5 },
        );
        if (anyOwned) {
            throw new SocialDomainError(
                'PROJECT_ID_REQUIRED',
                400,
                'projectId is required for strict project isolation.',
            );
        }
    }
    return null;
}
