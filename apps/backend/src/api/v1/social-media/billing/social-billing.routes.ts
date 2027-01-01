import { Router, Request, Response } from 'express';
import { protect } from '../../../../middleware/auth';
import { SocialBillingService } from './social-billing.service';

const router = Router();

function extractUserFromRequest(req: Request): { id: string; email?: string } {
    const user = (req as any).user;
    if (user?.id) {
        return { id: String(user.id), email: user.email };
    }
    return { id: 'creator_user' };
}

/**
 * GET /api/v1/social-media/billing/status
 * Check trial status, active subscription, or recharge pass (requires verified identity).
 */
router.get('/status', protect, async (req: Request, res: Response) => {
    try {
        const user = extractUserFromRequest(req);
        const status = await SocialBillingService.getBillingStatus(user.id, user.email);
        return res.json({ success: true, ...status });
    } catch (error: any) {
        console.error('[SocialBillingRoutes] Error getting status:', error);
        return res.status(500).json({ success: false, error: 'BILLING_STATUS_FAILED', message: 'Could not verify billing status.' });
    }
});

/**
 * GET /api/v1/social-media/billing/plans
 * Get available creator plans (Monthly & Daily Recharge Pass)
 */
router.get('/plans', async (req: Request, res: Response) => {
    try {
        const plans = await SocialBillingService.getPlans();
        return res.json({ success: true, plans });
    } catch (error: any) {
        console.error('[SocialBillingRoutes] Error getting plans:', error);
        return res.status(500).json({ success: false, error: 'BILLING_PLANS_FAILED', message: 'Could not load subscription plans.' });
    }
});

/**
 * POST /api/v1/social-media/billing/checkout
 * Initiate checkout for either monthly subscription (₹1,499/mo) or custom pass (~₹54/day, >=28d => monthly)
 */
router.post('/checkout', protect, async (req: Request, res: Response) => {
    try {
        const user = extractUserFromRequest(req);
        const userEmail = user.email || `${user.id}@180workspace.com`;

        const { type, planId, days, returnUrl, checkoutKind, projectIds, slotCount } = req.body || {};
        const checkout = await SocialBillingService.createCheckout(user.id, userEmail, {
            type: type === 'recharge' ? 'recharge' : 'monthly',
            planId: typeof planId === 'string' ? planId : undefined,
            days: days ? parseInt(days, 10) : undefined,
            returnUrl,
            checkoutKind,
            projectIds: Array.isArray(projectIds) ? projectIds : undefined,
            slotCount: slotCount !== undefined ? parseInt(slotCount, 10) : undefined,
        });

        return res.json({ success: true, ...checkout });
    } catch (error: any) {
        console.error('[SocialBillingRoutes] Error creating checkout:', error);
        const status = Number(error?.statusCode);
        const httpStatus = Number.isInteger(status) && status >= 400 && status < 600 ? status : 500;
        return res.status(httpStatus).json({
            success: false,
            error: error?.code || 'CHECKOUT_FAILED',
            message: error?.message || 'Checkout creation failed',
        });
    }
});

/**
 * POST /api/v1/social-media/billing/activate
 * Verifies a settled 180 Pay session before unlocking access (prevents unverified self-activation).
 */
router.post('/activate', protect, async (req: Request, res: Response) => {
    try {
        const user = extractUserFromRequest(req);
        const { sessionId, type, planId, days, amount } = req.body || {};

        if (typeof sessionId === 'string' && sessionId.trim().length > 0) {
            const verification = await SocialBillingService.verifyCheckoutSession(
                sessionId.trim(),
                user.id,
                user.email
            );
            if (!verification.settled) {
                return res.status(402).json({
                    success: false,
                    error: 'PAYMENT_NOT_SETTLED',
                    message: 'Payment session is not settled yet.',
                    status: verification.status,
                });
            }
            const status = await SocialBillingService.getBillingStatus(user.id, user.email);
            return res.json({
                success: true,
                pass: verification.pass,
                extraActivation: verification.extraActivation,
                ...status,
            });
        }

        const allowUnverifiedDev =
            process.env.NODE_ENV !== 'production' &&
            process.env.ALLOW_UNVERIFIED_BILLING_ACTIVATE === 'true';
        if (!allowUnverifiedDev) {
            return res.status(402).json({
                success: false,
                error: 'PAYMENT_VERIFICATION_REQUIRED',
                message: 'A settled 180 Pay sessionId is required to activate access.',
            });
        }

        const pass = await SocialBillingService.activatePass(user.id, {
            type: type === 'recharge' ? 'recharge' : 'monthly',
            planId: typeof planId === 'string' ? planId : undefined,
            days: days ? parseInt(days, 10) : undefined,
            amount: amount ? parseFloat(amount) : undefined,
            userEmail: user.email,
        });

        const status = await SocialBillingService.getBillingStatus(user.id, user.email);
        return res.json({ success: true, pass, ...status });
    } catch (error: any) {
        console.error('[SocialBillingRoutes] Error activating pass:', error);
        return res.status(500).json({ success: false, error: 'ACTIVATION_FAILED', message: 'Could not activate subscription.' });
    }
});

function escapeHtml(raw: unknown): string {
    return String(raw ?? '')
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

function safeCheckoutReturnUrl(raw: unknown): string {
    const fallback = '180social://oauth-callback?status=success';
    const candidate = typeof raw === 'string' ? raw.trim() : '';
    if (!candidate) return fallback;
    try {
        const parsed = new URL(candidate);
        const allowedSchemes = new Set(['180social:', 'workspace180:', 'one80:', 'socialstudio:']);
        if (allowedSchemes.has(parsed.protocol)) return candidate;
        if (parsed.protocol === 'https:' && (parsed.hostname === '180workspace.com' || parsed.hostname.endsWith('.180workspace.com'))) {
            return candidate;
        }
        if (parsed.protocol === 'http:' && (parsed.hostname === 'localhost' || parsed.hostname === '127.0.0.1')) {
            return candidate;
        }
    } catch {
        // Ignore invalid URL and return safe default
    }
    return fallback;
}

function safeJsLiteral(raw: unknown): string {
    return JSON.stringify(String(raw ?? '')).replace(/</g, '\\u003c').replace(/\u2028|\u2029/g, '');
}

/**
 * GET /api/v1/social-media/billing/pay-modal
 * In-app HTML checkout modal loaded in Flutter WebView or Web iframe.
 */
router.get('/pay-modal', (req: Request, res: Response) => {
    const { session_id, type, planId, days, amount, recurringAmount, trialDays, returnUrl, checkoutKind } = req.query;
    const isExtraCheckout =
        checkoutKind === 'extra_projects' ||
        checkoutKind === 'new_extra_slot' ||
        checkoutKind === 'base_and_extra';
    const isMonthly = type === 'monthly' || isExtraCheckout;
    const safeDays = Math.min(Math.max(Number.parseInt(String(days || '2'), 10) || 2, 1), 3650);
    const parsedTrialDays = Number.parseInt(String(trialDays || '0'), 10) || 0;
    const defaultPlanAmount = planId === 'starter_500' ? '499' : planId === 'creator_1000' ? '999' : '1499';
    const parsedRecurring = Number.parseFloat(String(recurringAmount || ''));
    const safeRecurringAmount = Number.isFinite(parsedRecurring) && parsedRecurring > 0 && parsedRecurring <= 100000
        ? String(Math.round(parsedRecurring))
        : defaultPlanAmount;
    const parsedAmount = Number.parseFloat(String(amount || ''));
    const safeAmount = Number.isFinite(parsedAmount) && parsedAmount > 0 && parsedAmount <= 100000
        ? String(Math.round(parsedAmount))
        : (checkoutKind === 'extra_projects' || checkoutKind === 'new_extra_slot' ? '650' : (isMonthly ? defaultPlanAmount : '375'));
    const safeSessionId = String(session_id || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 128);
    const basePlanTitle = planId === 'starter_500'
        ? 'Trimqa Starter Monthly (₹499)'
        : planId === 'creator_1000'
          ? 'Trimqa Creator Monthly (₹999)'
          : 'Trimqa Pro Monthly (₹1,499)';
    const planTitle = checkoutKind === 'new_extra_slot'
        ? 'Trimqa +1 Extra Project Slot (+35 Videos)'
        : checkoutKind === 'extra_projects'
          ? 'Trimqa Extra Project Reactivation'
          : checkoutKind === 'base_and_extra'
            ? 'Trimqa Base + Extra Projects'
            : (isMonthly ? basePlanTitle : `Creator Recharge Pass (${safeDays} Days)`);
    const priceDisplay = `₹${safeAmount}`;
    const retUrl = safeCheckoutReturnUrl(returnUrl);

    const html = `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
  <title>180 Pay Sovereign Checkout</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body {
      background: #09090b;
      color: #fafafa;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      display: flex;
      flex-direction: column;
      align-items: center;
      justify-content: center;
      min-height: 100vh;
      padding: 24px 16px;
    }
    .card {
      background: #121217;
      border: 1px solid rgba(255, 255, 255, 0.12);
      border-radius: 20px;
      max-width: 420px;
      width: 100%;
      padding: 28px 24px;
      text-align: center;
      box-shadow: 0 16px 40px rgba(0,0,0,0.6);
    }
    .badge {
      display: inline-block;
      padding: 4px 12px;
      background: rgba(59, 130, 246, 0.15);
      border: 1px solid rgba(59, 130, 246, 0.4);
      color: #60a5fa;
      border-radius: 20px;
      font-size: 11px;
      font-weight: 700;
      letter-spacing: 0.5px;
      margin-bottom: 16px;
    }
    .icon {
      width: 56px;
      height: 56px;
      background: linear-gradient(135deg, #2563eb, #3b82f6);
      border-radius: 16px;
      display: flex;
      align-items: center;
      justify-content: center;
      margin: 0 auto 16px auto;
      box-shadow: 0 8px 24px rgba(37, 99, 235, 0.35);
    }
    .title { font-size: 20px; font-weight: 700; margin-bottom: 8px; }
    .price { font-size: 32px; font-weight: 800; color: #38bdf8; margin: 12px 0 20px 0; }
    .features { text-align: left; margin-bottom: 24px; font-size: 13px; color: #a1a1aa; line-height: 1.8; }
    .features li { list-style: none; margin-bottom: 6px; }
    .features li::before { content: "✓ "; color: #10b981; font-weight: bold; }
    .btn {
      width: 100%;
      padding: 14px 20px;
      border-radius: 12px;
      background: #2563eb;
      color: #ffffff;
      font-size: 15px;
      font-weight: 700;
      border: none;
      cursor: pointer;
      transition: all 0.2s;
    }
    .btn:active { transform: scale(0.98); }
    .footer { font-size: 11px; color: #71717a; margin-top: 14px; }
  </style>
</head>
<body>
  <div class="card">
    <div class="icon">
      <svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="white" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">
        <rect x="2" y="5" width="20" height="14" rx="2"/>
        <line x1="2" y1="10" x2="22" y2="10"/>
      </svg>
    </div>
    <div class="badge">180 PAY SOVEREIGN BILLING</div>
    <div class="title">${escapeHtml(planTitle)}</div>
    <div class="price">${escapeHtml(priceDisplay)}</div>
    <ul class="features">
      <li>Autonomous Autopilot Content Swarm</li>
      <li>AI Video Director & Kinetic Auto-Captions</li>
      <li>Multi-Platform Direct Publishing</li>
      <li>${parsedTrialDays > 0 ? `48-Hour Trial (${parsedTrialDays * 24}h) · AutoPay ₹${escapeHtml(safeRecurringAmount)}/mo after trial` : (isMonthly ? '30 Days Full Access' : `Exact ${safeDays * 24} Hours Active Access`)}</li>
    </ul>
    <button class="btn" id="confirmBtn" onclick="completePayment()">Confirm & Unlock Access</button>
    <div class="footer">🔒 Encrypted 256-bit Sovereign Payment Gateway</div>
  </div>

  <script>
    function completePayment() {
      const btn = document.getElementById('confirmBtn');
      btn.innerText = 'Activating Access...';
      btn.disabled = true;

      // PostMessage to parent Flutter web or webview
      const payload = {
        type: '180_PAY_SUCCESS',
        sessionId: ${safeJsLiteral(safeSessionId)},
        amount: ${safeJsLiteral(safeAmount)},
        isSuccess: true
      };

      try {
        if (window.parent && window.parent !== window) {
          window.parent.postMessage(JSON.stringify(payload), '*');
        }
      } catch(e) {}

      // Notify native app via custom URL redirect
      const targetUrl = ${safeJsLiteral(retUrl)};
      setTimeout(() => {
        window.location.href = targetUrl;
      }, 400);
    }
  </script>
</body>
</html>`;

    res.setHeader('Content-Type', 'text/html');
    return res.send(html);
});

/**
 * POST /api/v1/social-media/billing/cancel
 * Cancels the active plan/subscription (no refund issued; requires explicit confirmation flag).
 */
router.post('/cancel', protect, async (req: Request, res: Response) => {
    try {
        const user = extractUserFromRequest(req);
        if (req.body?.confirmNoRefund !== true) {
            return res.status(400).json({
                success: false,
                error: 'NO_REFUND_CONFIRMATION_REQUIRED',
                message: 'Please confirm that you understand cancelling does not issue any refund.',
            });
        }
        const result = await SocialBillingService.cancelSubscription(
            user.id,
            user.email,
            typeof req.body?.reason === 'string' ? req.body.reason : undefined
        );
        return res.json({ success: true, ...result });
    } catch (error: any) {
        const status = Number(error?.statusCode);
        const httpStatus = Number.isInteger(status) && status >= 400 && status < 600 ? status : 500;
        return res.status(httpStatus).json({
            success: false,
            error: error?.code || 'CANCEL_FAILED',
            message: error?.message || 'Failed to cancel subscription',
        });
    }
});

/**
 * GET /api/v1/social-media/billing/sessions/:sessionId/status
 * Poll or verify a 180 Pay checkout session and unlock creator pass once settled.
 */
router.get('/sessions/:sessionId/status', protect, async (req: Request, res: Response) => {
    try {
        const user = extractUserFromRequest(req);
        const result = await SocialBillingService.verifyCheckoutSession(
            req.params.sessionId,
            user.id,
            user.email
        );
        return res.json({ success: true, ...result });
    } catch (error: any) {
        console.error('[SocialBillingRoutes] Session status check error:', error);
        const status = Number(error?.statusCode);
        const httpStatus = Number.isInteger(status) && status >= 400 && status < 600 ? status : 502;
        return res.status(httpStatus).json({
            success: false,
            error: error?.code || 'SESSION_STATUS_FAILED',
            message: error.message,
        });
    }
});

/**
 * GET /api/v1/social-media/billing/subscription
 * Inspect active AutoPay subscription state.
 */
router.get('/subscription', protect, async (req: Request, res: Response) => {
    try {
        const user = extractUserFromRequest(req);
        const result = await SocialBillingService.getRemoteSubscription(user.id, user.email);
        return res.json({ success: true, ...result });
    } catch (error: any) {
        return res.status(500).json({ success: false, error: 'SUBSCRIPTION_FETCH_FAILED', message: error?.message || 'Failed to load subscription.' });
    }
});

/**
 * POST /api/v1/social-media/billing/subscription/pause
 */
router.post('/subscription/pause', protect, async (req: Request, res: Response) => {
    try {
        const user = extractUserFromRequest(req);
        const result = await SocialBillingService.pauseSubscription(user.id, user.email);
        return res.json({ success: true, ...result });
    } catch (error: any) {
        const status = Number(error?.statusCode);
        return res.status(Number.isInteger(status) && status >= 400 && status < 600 ? status : 500).json({
            success: false,
            error: error?.code || 'PAUSE_FAILED',
            message: error?.message || 'Failed to pause subscription.',
        });
    }
});

/**
 * POST /api/v1/social-media/billing/subscription/resume
 */
router.post('/subscription/resume', protect, async (req: Request, res: Response) => {
    try {
        const user = extractUserFromRequest(req);
        const result = await SocialBillingService.resumeSubscription(user.id, user.email);
        return res.json({ success: true, ...result });
    } catch (error: any) {
        const status = Number(error?.statusCode);
        return res.status(Number.isInteger(status) && status >= 400 && status < 600 ? status : 500).json({
            success: false,
            error: error?.code || 'RESUME_FAILED',
            message: error?.message || 'Failed to resume subscription.',
        });
    }
});

/**
 * POST /api/v1/social-media/billing/welcome-seen
 * Marks the first-time 1-day trial celebration claimed / welcome tour completed on the server.
 */
router.post('/welcome-seen', protect, async (req: Request, res: Response) => {
    try {
        const user = extractUserFromRequest(req);
        const rawAction = String(req.body?.action || 'completed').trim().toLowerCase();
        const action: 'claimed' | 'completed' | 'skipped' =
            rawAction === 'claimed' || rawAction === 'skipped' ? rawAction : 'completed';
        const result = await SocialBillingService.markWelcomeTourSeen(user.id, action, user.email);
        return res.json({ success: true, ...result });
    } catch (error: any) {
        console.error('[SocialBillingRoutes] Error saving welcome-seen:', error);
        return res.status(500).json({ success: false, error: 'WELCOME_SEEN_FAILED', message: 'Could not save welcome state.' });
    }
});

/**
 * Public Webhook Handler for 180 Pay
 */
export async function socialBillingWebhookHandler(req: Request, res: Response) {
    try {
        const rawBody = (req as any).rawBody || req.body;
        const result = await SocialBillingService.handleWebhook(rawBody, req.headers as Record<string, any>);
        return res.status(200).json(result);
    } catch (error: any) {
        console.error('[SocialBillingRoutes] Webhook error:', error);
        const status = error?.statusCode === 401 ? 401 : 400;
        return res.status(status).json({ success: false, error: error.message });
    }
}

// Mount webhook on the router as well for consistency
router.post('/webhook', socialBillingWebhookHandler);

export default router;
