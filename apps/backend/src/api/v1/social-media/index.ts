import { Router } from 'express';
import contentCalendarRoutes from './content-calendar/content-calendar.routes';
import socialPostRoutes from './posts/social-post.routes';
import socialAccountRoutes from './accounts/social-account.routes';
import brandVoiceRoutes from './brand-voice/brand-voice.routes';
import socialInboxRoutes from './inbox/social-inbox.routes';
import socialProjectRoutes from './projects/social-project.routes';
import calendarPieceRoutes from './calendar-pieces/calendar-piece.routes';
import autopilotRoutes from './autopilot/autopilot.routes';
import trendLabRoutes from './trend-lab/trend-lab.routes';
import creativeRoutes from './creative/creative.routes';
import contentAutomationRoutes from './automation/content-automation.routes';
import notificationsRoutes from './notifications/notifications.routes';
import engagementRoutes from './engagement/engagement.routes';
import agentOsRoutes from './projects/agent-os.routes';
import managerRoutes from './manager/manager.routes';
import studioLibraryRoutes from './library/studio-library.routes';
import socialBillingRoutes from './billing/social-billing.routes';
import platformTeamRoutes from './platform-team/platform-team.routes';
import cloudAiRoutes from './ai/cloud-ai.routes';
import sharedContentRoutes from './shared-content/shared-content.routes';
import shareRoutes from './share/share.routes';
import captionTemplatesRoutes from '../media-editor/caption-templates.routes';
import authRoutes from '../../../routes/auth.routes';
import { requireActiveSubscriptionOrPass } from '../../../middleware/creator-access-guard';
import { requireActiveProjectBilling } from '../../../middleware/project-billing-guard';
import { requirePlanFeature } from '../../../middleware/plan-feature-guard';

const router = Router();

// Dedicated Auth routes for Social Studio
router.use('/auth', authRoutes);

// Creator billing & notifications remain reachable even when subscription/projects are paused
router.use('/billing', socialBillingRoutes);
router.use('/notifications', notificationsRoutes);

// ─────────────────────────────────────────────────────────────────────────────
// STRICT ENFORCEMENT: All downstream creation, studio and publishing features
// require an active monthly subscription or active daily pass!
// ─────────────────────────────────────────────────────────────────────────────
router.use(requireActiveSubscriptionOrPass);

// Platform Team: craft tools, AI drafting and monitoring for Instagram / LinkedIn / YouTube / X / Facebook
router.use('/platform-team/:platform', requireActiveProjectBilling, platformTeamRoutes);

// Autopilot (WS2) is mounted before the generic project routes so /projects/:id/autopilot/* reaches it.
router.use('/projects/:id/autopilot', requireActiveProjectBilling, requirePlanFeature('autopilot'), autopilotRoutes);
// Trend Lab: research a topic, read the report, create a script from it (behind the subscription guard).
router.use('/projects/:id/trend-lab', requireActiveProjectBilling, trendLabRoutes);
// Creative engine (WS3): carousels / static posts, also before the generic project routes.
router.use('/projects/:id/creative', requireActiveProjectBilling, creativeRoutes);
// Automated Carousel & Text Post publishing settings, capabilities, manual trigger & history.
router.use('/projects/:id/automation', requireActiveProjectBilling, requirePlanFeature('content_automation'), contentAutomationRoutes);
// Social OS: run inspector, media index/search, agent memory (/projects/:id/agent-runs, /media-*, /agent-memory).
router.use('/projects/:id', requireActiveProjectBilling, agentOsRoutes);
router.use('/projects/:id/*', requireActiveProjectBilling);
router.use('/projects', socialProjectRoutes);
router.use('/content-calendar', requireActiveProjectBilling, contentCalendarRoutes);
router.use('/posts', requireActiveProjectBilling, socialPostRoutes);
router.use('/calendar-pieces', requireActiveProjectBilling, calendarPieceRoutes);
router.use('/accounts', requireActiveProjectBilling, socialAccountRoutes);
router.use('/brand-voice', requireActiveProjectBilling, brandVoiceRoutes);
router.use('/inbox', requireActiveProjectBilling, socialInboxRoutes);
router.use('/engagement', requireActiveProjectBilling, engagementRoutes);
router.use('/manager', requireActiveProjectBilling, managerRoutes);
router.use('/library', requireActiveProjectBilling, studioLibraryRoutes);
router.use('/shared-content', requireActiveProjectBilling, requirePlanFeature('shared_content'), sharedContentRoutes);
router.use('/share', requirePlanFeature('shared_content'), shareRoutes);
router.use('/caption-templates', captionTemplatesRoutes);
router.use('/ai', cloudAiRoutes);

export default router;
