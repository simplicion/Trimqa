import { Request, Response, NextFunction } from 'express';
import { prisma } from '@workspace/db';
import { assertProjectActiveForBilling, ProjectPausedBillingError } from '@workspace/social-media';

const MUTATING_METHODS = new Set(['POST', 'PUT', 'PATCH', 'DELETE']);

/**
 * Enforces that mutating requests targeting a specific projectId cannot operate on a paused project
 * (PAUSED_UNPAID or BASE_PLAN_EXPIRED). GET/read-only views and DELETE /projects/:id itself stay open.
 */
export async function requireActiveProjectBilling(req: Request, res: Response, next: NextFunction) {
    if (!MUTATING_METHODS.has(req.method.toUpperCase())) {
        return next();
    }

    const userId = (req as any).user?.id;
    if (!userId) return next();

    const fullPath = `${req.baseUrl || ''}${req.path || ''}`;
    // Always allow deleting a project so users can free up Base Plan slots cleanly.
    if (req.method.toUpperCase() === 'DELETE' && /\/projects\/[^/]+\/?$/.test(fullPath)) {
        return next();
    }

    const isProjectScopedRoute = /\/projects\/[^/]+/.test(fullPath);
    const paramProjectId = req.params?.projectId || (isProjectScopedRoute ? req.params?.id : undefined);
    const bodyProjectId = req.body && typeof req.body === 'object' ? req.body.projectId : undefined;
    const queryProjectId = req.query?.projectId;

    const projectId =
        (typeof paramProjectId === 'string' && paramProjectId.trim()) ||
        (typeof bodyProjectId === 'string' && bodyProjectId.trim()) ||
        (typeof queryProjectId === 'string' && queryProjectId.trim()) ||
        undefined;

    if (!projectId) {
        return next();
    }

    try {
        // Reuse billing summary already loaded by `requireActiveSubscriptionOrPass` on this request when available
        const cachedBilling = (req as any).__billingStatus;
        const projectsBilling: Array<any> | undefined = Array.isArray(cachedBilling?.projectsBilling)
            ? cachedBilling.projectsBilling
            : undefined;
        if (projectsBilling) {
            const matched = projectsBilling.find((p) => String(p?.projectId) === projectId);
            if (matched) {
                if (matched.isPaused) {
                    throw new ProjectPausedBillingError({
                        projectId: String(matched.projectId),
                        name: String(matched.name || 'Untitled Project'),
                        pauseReason: matched.pauseReason || 'EXTRA_PROJECT_UNPAID',
                    });
                }
                return next();
            }
        }
        await assertProjectActiveForBilling(prisma, String(userId), projectId);
        return next();
    } catch (err: any) {
        if (err instanceof ProjectPausedBillingError || err?.code === 'PROJECT_PAUSED_BILLING') {
            return res.status(402).json({
                success: false,
                code: 'PROJECT_PAUSED_BILLING',
                error: err.message,
                details: err.details,
            });
        }
        return next(err);
    }
}
