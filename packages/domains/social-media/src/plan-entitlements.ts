export type PaidPlanId = 'starter_500' | 'creator_1000' | 'pro_1500';
export type PlanId = 'trial' | PaidPlanId;
export type ExternalPlanId = 'trimqa_starter_monthly' | 'trimqa_pro_monthly' | 'trimqa_scale_monthly';
export type ExternalPlanTier = 'STARTER' | 'PRO' | 'SCALE';

export type PlanFeatureKey =
    | 'video_2d'
    | 'video_3d'
    | 'carousel_brand_custom'
    | 'shorts_caption_editing'
    | 'auto_post'
    | 'autopilot'
    | 'content_automation'
    | 'shared_content'
    | 'engagement_comment_funnel'
    | 'engagement_existing_post'
    | 'trend_check_my_content'
    | 'trend_create_from_trends'
    | 'trend_draft_from_idea'
    | 'trend_generate_identity'
    | 'ai_command_center'
    | 'library_url_import'
    | 'teleprompter'
    | 'multi_platform'
    | 'extra_projects';

export interface PlanDefinition {
    id: PaidPlanId;
    externalPlanId: ExternalPlanId;
    planTier: ExternalPlanTier;
    name: string;
    badge: string;
    tagline: string;
    priceInr: number;
    billingDays: number;
    includedProjects: number;
    baseVideosPerMonth: number;
    videosPerExtraProject: number;
    maxVideoDurationSec: number;
    maxRevisionsPerVideo: number;
    maxConnectedPlatforms: number | null;
    maxCalendarsPerMonth: number | null;
    maxCarouselsPerMonth: number | null;
    maxTextPostsPerMonth: number | null;
    allowDeleteCreatedVideos: boolean;
    allowedFeatures: ReadonlySet<PlanFeatureKey>;
    highlights: readonly string[];
}

export const STARTER_ALLOWED_FEATURES: ReadonlySet<PlanFeatureKey> = new Set<PlanFeatureKey>([
    'video_2d',
    'shorts_caption_editing',
    'engagement_comment_funnel',
    'trend_check_my_content',
    'trend_create_from_trends',
    'ai_command_center',
    'library_url_import',
    'teleprompter',
]);

export const CREATOR_AND_PRO_ALLOWED_FEATURES: ReadonlySet<PlanFeatureKey> = new Set<PlanFeatureKey>([
    'video_2d',
    'video_3d',
    'carousel_brand_custom',
    'shorts_caption_editing',
    'auto_post',
    'autopilot',
    'content_automation',
    'shared_content',
    'engagement_comment_funnel',
    'engagement_existing_post',
    'trend_check_my_content',
    'trend_create_from_trends',
    'trend_draft_from_idea',
    'trend_generate_identity',
    'ai_command_center',
    'library_url_import',
    'teleprompter',
    'multi_platform',
    'extra_projects',
]);

export const ALL_PLAN_FEATURE_KEYS: readonly PlanFeatureKey[] = Array.from(CREATOR_AND_PRO_ALLOWED_FEATURES);

export const TRIMQA_PLAN_CATALOG: Record<PaidPlanId, PlanDefinition> = {
    starter_500: {
        id: 'starter_500',
        externalPlanId: 'trimqa_starter_monthly',
        planTier: 'STARTER',
        name: 'Starter',
        badge: 'SOLO CREATOR',
        tagline: 'Upload, shoot, rewrite & create 35 short videos, 35 carousels & 35 text posts/month.',
        priceInr: 499,
        billingDays: 30,
        includedProjects: 1,
        baseVideosPerMonth: 35,
        videosPerExtraProject: 0,
        maxVideoDurationSec: 90,
        maxRevisionsPerVideo: 1,
        maxConnectedPlatforms: 1,
        maxCalendarsPerMonth: 1,
        maxCarouselsPerMonth: 35,
        maxTextPostsPerMonth: 35,
        allowDeleteCreatedVideos: false,
        allowedFeatures: STARTER_ALLOWED_FEATURES,
        highlights: [
            '35 Short Videos / mo (2D & Captions, max 90s each)',
            '35 Carousels & 35 Text Posts / mo',
            '1 Active Project · Any 1 Connected Platform',
            '1 Content Calendar · 1 Revision per video',
            'AI Command Center, URL Import & Teleprompter',
            'Comment Funnel Auto-DM, Trend Lab & Manual Share',
        ],
    },
    creator_1000: {
        id: 'creator_1000',
        externalPlanId: 'trimqa_pro_monthly',
        planTier: 'PRO',
        name: 'Creator',
        badge: 'ALL FEATURES',
        tagline: 'Everything in Starter plus 3D AI Studio, Shared Content & Direct Automation.',
        priceInr: 999,
        billingDays: 30,
        includedProjects: 1,
        baseVideosPerMonth: 45,
        videosPerExtraProject: 35,
        maxVideoDurationSec: 180,
        maxRevisionsPerVideo: 3,
        maxConnectedPlatforms: null,
        maxCalendarsPerMonth: null,
        maxCarouselsPerMonth: null,
        maxTextPostsPerMonth: null,
        allowDeleteCreatedVideos: false,
        allowedFeatures: CREATOR_AND_PRO_ALLOWED_FEATURES,
        highlights: [
            'Everything in Starter, plus:',
            '45 AI Videos / mo (2D, 3D & Captions, max 3 min)',
            'Unlimited Content Calendars · 3 Revisions per video',
            'All Social Platforms Connected on 1 Brand Project',
            'Shared Content, Direct Auto-Post & Autopilot',
            'Existing Post Auto-DM, Full Trend Lab · Extra projects ₹650',
        ],
    },
    pro_1500: {
        id: 'pro_1500',
        externalPlanId: 'trimqa_scale_monthly',
        planTier: 'SCALE',
        name: 'Pro',
        badge: 'MOST POPULAR',
        tagline: 'Everything in Starter & Creator with 2 Projects & 80 AI Videos/month bundled.',
        priceInr: 1499,
        billingDays: 30,
        includedProjects: 2,
        baseVideosPerMonth: 80, // 45 base + 35 included for the 2nd project
        videosPerExtraProject: 35,
        maxVideoDurationSec: 180,
        maxRevisionsPerVideo: 3,
        maxConnectedPlatforms: null,
        maxCalendarsPerMonth: null,
        maxCarouselsPerMonth: null,
        maxTextPostsPerMonth: null,
        allowDeleteCreatedVideos: false,
        allowedFeatures: CREATOR_AND_PRO_ALLOWED_FEATURES,
        highlights: [
            'Everything in Starter & Creator, plus:',
            '2 Active Projects Included (Save ₹150 / mo)',
            '80 AI Videos / mo (45 + 35 bundled, max 3 min)',
            '3 Revisions per video · Unlimited Carousels & Calendars',
            'Every Extra ₹650 Project adds +35 AI Videos / mo',
            'Full AI Studio (Normal, 2D & 3D), Autopilot & Priority Render Queue',
        ],
    },
};

export const TRIAL_VIDEO_QUOTA = 2;

export const TRIAL_PLAN_RULES = {
    id: 'trial' as const,
    name: '48-Hour AutoPay Trial',
    includedProjects: 1,
    baseVideosPerMonth: TRIAL_VIDEO_QUOTA,
    videosPerExtraProject: 0,
    maxVideoDurationSec: 90,
    maxRevisionsPerVideo: 1,
    maxConnectedPlatforms: 1,
    maxCalendarsPerMonth: 1,
    maxCarouselsPerMonth: 5,
    maxTextPostsPerMonth: 5,
    allowDeleteCreatedVideos: false,
    allowedFeatures: STARTER_ALLOWED_FEATURES,
};

export function isValidPaidPlanId(value: unknown): value is PaidPlanId {
    return value === 'starter_500' || value === 'creator_1000' || value === 'pro_1500';
}

export function normalizePaidPlanId(raw: unknown): PaidPlanId {
    if (isValidPaidPlanId(raw)) return raw;
    const s = String(raw || '').toLowerCase().trim();
    if (
        s === 'starter' ||
        s === 'starter_499' ||
        s === 'trimqa_starter_monthly' ||
        s === '500' ||
        s === '499' ||
        s === 'basic'
    ) {
        return 'starter_500';
    }
    if (
        s === 'creator' ||
        s === 'creator_999' ||
        s === 'trimqa_pro_monthly' ||
        s === '1000' ||
        s === '999' ||
        s === 'growth'
    ) {
        return 'creator_1000';
    }
    if (
        s === 'pro' ||
        s === 'pro_1499' ||
        s === 'trimqa_scale_monthly' ||
        s === 'scale' ||
        s === '1500' ||
        s === '1499'
    ) {
        return 'pro_1500';
    }
    // Legacy monthly/recharge passes default to pro_1500 so existing paid users are grandfathered cleanly
    return 'pro_1500';
}

export function getExternalPlanMeta(planId: PaidPlanId): {
    externalPlanId: ExternalPlanId;
    planTier: ExternalPlanTier;
    recurringAmountInr: number;
    checkoutTitle: string;
} {
    const def = TRIMQA_PLAN_CATALOG[planId];
    return {
        externalPlanId: def.externalPlanId,
        planTier: def.planTier,
        recurringAmountInr: def.priceInr,
        checkoutTitle: `Trimqa ${def.name} Plan`,
    };
}

export function getPlanLimits(planId: PlanId) {
    if (planId === 'trial') return TRIAL_PLAN_RULES;
    return TRIMQA_PLAN_CATALOG[planId];
}

export function getIncludedProjectsForPlanId(planId: PlanId): number {
    return getPlanLimits(planId).includedProjects;
}

export function calculateMonthlyVideoQuota(planId: PlanId, activeExtraProjectCount: number = 0): number {
    const limits = getPlanLimits(planId);
    const extra = Math.max(0, Math.floor(Number.isFinite(activeExtraProjectCount) ? activeExtraProjectCount : 0));
    return limits.baseVideosPerMonth + extra * limits.videosPerExtraProject;
}

export function calculatePlanCheckoutAmountInr(planId: PaidPlanId): number {
    return TRIMQA_PLAN_CATALOG[planId].priceInr;
}

export function hasPlanFeature(planId: PlanId, feature: PlanFeatureKey): boolean {
    return getPlanLimits(planId).allowedFeatures.has(feature);
}

export function getRequiredPlanForFeature(feature: PlanFeatureKey): PaidPlanId {
    if (STARTER_ALLOWED_FEATURES.has(feature)) return 'starter_500';
    return 'creator_1000';
}

export function getLockedFeaturesForPlan(planId: PlanId): PlanFeatureKey[] {
    const allowed = getPlanLimits(planId).allowedFeatures;
    return ALL_PLAN_FEATURE_KEYS.filter((f) => !allowed.has(f));
}

const FEATURE_LABELS: Record<PlanFeatureKey, { title: string; message: string }> = {
    video_2d: { title: '2D AI Video Studio', message: '2D AI video creation requires an active Trimqa plan.' },
    video_3d: { title: '3D AI Videos', message: '3D AI videos (Three.js, Blender & PBR scenes) unlock on Creator (₹999/mo) and Pro (₹1,499/mo).' },
    carousel_brand_custom: { title: 'Brand Custom AI Carousel Templates', message: 'Cloning custom HTML/CSS carousel templates from your screenshots unlocks on Creator (₹999/mo) and Pro (₹1,499/mo).' },
    shorts_caption_editing: { title: 'Shorts Caption Editing', message: 'Shorts Caption Editing requires an active Trimqa plan.' },
    auto_post: { title: 'Direct Auto-Posting & Scheduling', message: 'Direct Auto-Posting and scheduled queues unlock on Creator (₹999/mo) and Pro (₹1,499/mo).' },
    autopilot: { title: 'Autopilot Swarm', message: 'Autonomous Autopilot campaigns unlock on Creator (₹999/mo) and Pro (₹1,499/mo).' },
    content_automation: { title: 'Daily Content Automation', message: 'Automated daily carousel & text posting unlocks on Creator (₹999/mo) and Pro (₹1,499/mo).' },
    shared_content: { title: 'Shared Content', message: 'Shared Content and reposting links unlock on Creator (₹999/mo) and Pro (₹1,499/mo).' },
    engagement_comment_funnel: { title: 'Comment Funnel Auto-DM', message: 'Comment Funnel Auto-DM requires an active Trimqa plan.' },
    engagement_existing_post: { title: 'Existing Post Automation', message: 'Automating DMs on existing published posts unlocks on Creator (₹999/mo) and Pro (₹1,499/mo).' },
    trend_check_my_content: { title: 'Check My Content', message: 'Check My Content is included in your plan.' },
    trend_create_from_trends: { title: 'Create from Trends', message: 'Create from Trends is included in your plan.' },
    trend_draft_from_idea: { title: 'Draft from Idea', message: 'Draft from Idea unlocks on Creator (₹999/mo) and Pro (₹1,499/mo).' },
    trend_generate_identity: { title: 'Generate from Identity', message: 'Generate from Identity unlocks on Creator (₹999/mo) and Pro (₹1,499/mo).' },
    ai_command_center: { title: 'AI Command Center', message: 'AI Command Center requires an active Trimqa plan.' },
    library_url_import: { title: 'URL Importer', message: 'URL Importer requires an active Trimqa plan.' },
    teleprompter: { title: 'Teleprompter Camera', message: 'Teleprompter Camera requires an active Trimqa plan.' },
    multi_platform: { title: 'Multiple Social Platforms', message: 'Starter includes 1 connected platform. Upgrade to Creator (₹999/mo) to connect all platforms.' },
    extra_projects: { title: 'Additional Projects', message: 'Extra project slots unlock on Creator (₹999/mo) or Pro (₹1,499/mo with 2 projects included).' },
};

export function describeFeatureLock(feature: PlanFeatureKey): { title: string; message: string; requiredPlanId: PaidPlanId; requiredPriceInr: number } {
    const requiredPlanId = getRequiredPlanForFeature(feature);
    const meta = FEATURE_LABELS[feature];
    return {
        title: meta.title,
        message: meta.message,
        requiredPlanId,
        requiredPriceInr: TRIMQA_PLAN_CATALOG[requiredPlanId].priceInr,
    };
}

export class PlanFeatureLockedError extends Error {
    status = 403;
    statusCode = 403;
    code: 'PLAN_FEATURE_LOCKED' | 'PLAN_QUOTA_EXCEEDED' | 'PLAN_DURATION_EXCEEDED' | 'PLAN_REVISION_LIMIT_REACHED';
    feature: PlanFeatureKey | 'video_quota' | 'video_duration' | 'video_revision' | 'delete_created_video';
    currentPlanId: PlanId;
    requiredPlanId: PaidPlanId;
    requiredPriceInr: number;

    constructor(params: {
        code?: 'PLAN_FEATURE_LOCKED' | 'PLAN_QUOTA_EXCEEDED' | 'PLAN_DURATION_EXCEEDED' | 'PLAN_REVISION_LIMIT_REACHED';
        feature: PlanFeatureKey | 'video_quota' | 'video_duration' | 'video_revision' | 'delete_created_video';
        currentPlanId: PlanId;
        requiredPlanId?: PaidPlanId;
        message: string;
    }) {
        super(params.message);
        this.name = 'PlanFeatureLockedError';
        this.code = params.code || 'PLAN_FEATURE_LOCKED';
        this.feature = params.feature;
        this.currentPlanId = params.currentPlanId;
        this.requiredPlanId = params.requiredPlanId || (params.currentPlanId === 'starter_500' || params.currentPlanId === 'trial' ? 'creator_1000' : 'pro_1500');
        this.requiredPriceInr = TRIMQA_PLAN_CATALOG[this.requiredPlanId].priceInr;
    }
}

export interface CycleUsageSnapshot {
    videosCreatedCount: number;
    carouselsCount: number;
    textPostsCount: number;
    calendarsCreated: number;
}

export interface PlanEntitlementsSummary {
    planId: PlanId;
    planName: string;
    priceInr: number;
    cycleKey: string | null;
    includedProjects: number;
    activeExtraProjectsCount: number;
    maxVideosPerMonth: number;
    videosRemaining: number;
    maxVideoDurationSec: number;
    maxRevisionsPerVideo: number;
    maxConnectedPlatforms: number | null;
    maxCalendarsPerMonth: number | null;
    maxCarouselsPerMonth: number | null;
    maxTextPostsPerMonth: number | null;
    allowDeleteCreatedVideos: boolean;
    allowedFeatures: PlanFeatureKey[];
    lockedFeatures: PlanFeatureKey[];
    usage: CycleUsageSnapshot;
}

export function buildPlanEntitlementsSummary(params: {
    planId: PlanId | null;
    cycleKey: string | null;
    activeExtraProjectsCount: number;
    usage?: Partial<CycleUsageSnapshot>;
}): PlanEntitlementsSummary {
    const effectivePlanId: PlanId = params.planId || 'starter_500';
    const limits = getPlanLimits(effectivePlanId);
    const maxVideosPerMonth = calculateMonthlyVideoQuota(effectivePlanId, params.activeExtraProjectsCount);
    const usage: CycleUsageSnapshot = {
        videosCreatedCount: Number(params.usage?.videosCreatedCount || 0),
        carouselsCount: Number(params.usage?.carouselsCount || 0),
        textPostsCount: Number(params.usage?.textPostsCount || 0),
        calendarsCreated: Number(params.usage?.calendarsCreated || 0),
    };
    return {
        planId: effectivePlanId,
        planName: limits.name,
        priceInr: effectivePlanId === 'trial' ? 0 : TRIMQA_PLAN_CATALOG[effectivePlanId].priceInr,
        cycleKey: params.cycleKey,
        includedProjects: limits.includedProjects,
        activeExtraProjectsCount: Math.max(0, params.activeExtraProjectsCount),
        maxVideosPerMonth,
        videosRemaining: Math.max(0, maxVideosPerMonth - usage.videosCreatedCount),
        maxVideoDurationSec: limits.maxVideoDurationSec,
        maxRevisionsPerVideo: limits.maxRevisionsPerVideo,
        maxConnectedPlatforms: limits.maxConnectedPlatforms,
        maxCalendarsPerMonth: limits.maxCalendarsPerMonth,
        maxCarouselsPerMonth: limits.maxCarouselsPerMonth,
        maxTextPostsPerMonth: limits.maxTextPostsPerMonth,
        allowDeleteCreatedVideos: limits.allowDeleteCreatedVideos,
        allowedFeatures: Array.from(limits.allowedFeatures),
        lockedFeatures: getLockedFeaturesForPlan(effectivePlanId),
        usage,
    };
}
