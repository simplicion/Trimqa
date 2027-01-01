import { Request, Response, NextFunction } from 'express';
import { SocialBillingService } from '../api/v1/social-media/billing/social-billing.service';

/**
 * Middleware that strictly enforces active creator subscription or unexpired daily pass.
 * Scoped strictly per authenticated user.
 */
export async function requireActiveSubscriptionOrPass(req: Request, res: Response, next: NextFunction) {
    const path = req.path || '';

    if (
        path.startsWith('/billing') ||
        path.startsWith('/auth') ||
        path.startsWith('/accounts/oauth') ||
        path.startsWith('/webhooks')
    ) {
        return next();
    }

    try {
        const user = (req as any).user;
        const userId = user?.id;
        if (!userId) {
            return res.status(401).json({ success: false, code: 'UNAUTHORIZED', error: 'Authentication required.' });
        }

        const billing = await SocialBillingService.checkAccess(String(userId), user?.email);

        if (!billing.canAccess) {
            return res.status(403).json({
                success: false,
                code: 'SUBSCRIPTION_EXPIRED',
                subscriptionExpired: true,
                error: 'Active subscription or daily pass required.',
                lockReason: billing.lockReason || 'subscriptionExpired',
                message: billing.message || 'Your creator pass or subscription has expired. Choose a plan to unlock access.',
                billingStatus: billing,
            });
        }

        (req as any).__billingStatus = billing;
        next();
    } catch (err: any) {
        console.error('[creatorAccessGuard] Error checking access:', err.message);
        if (process.env.NODE_ENV === 'production' || process.env.STRICT_BILLING_GUARD === 'true') {
            return res.status(503).json({
                success: false,
                code: 'BILLING_VERIFICATION_UNAVAILABLE',
                error: 'Unable to verify subscription status right now. Please try again.',
            });
        }
        next();
    }
}
