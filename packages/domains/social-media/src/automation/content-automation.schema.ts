import { z } from 'zod';

/**
 * Automated Carousel & Text Post publishing configuration and single-source-of-truth
 * platform capability matrix. Verified against official 2026 platform APIs:
 *   - Instagram: Carousel YES (2-10 JPEG slides, 4:5-1.91:1); Text-Only NO (media required by Graph API).
 *   - Facebook Page: Carousel/Multi-photo YES (2-30 images); Text-Only YES (/{page_id}/feed).
 *   - LinkedIn: Multi-Image YES (2-20 images; organic PDF carousels restricted on standard API tier); Text-Only YES.
 *   - YouTube: Community text/image posts API is restricted pilot-only (unavailable on standard Data API v3).
 */

export const AUTOMATION_PLATFORMS = ['instagram', 'facebook', 'linkedin', 'youtube'] as const;
export type AutomationPlatform = (typeof AUTOMATION_PLATFORMS)[number];

export interface PlatformAutomationCapability {
    platform: AutomationPlatform;
    label: string;
    supportsCarousel: boolean;
    carouselLabel: string;
    carouselNote: string;
    maxCarouselSlides: number;
    supportsTextPost: boolean;
    textPostLabel: string;
    textPostNote: string;
    requiresJpeg: boolean;
}

export const CONTENT_AUTOMATION_CAPABILITIES: readonly PlatformAutomationCapability[] = [
    {
        platform: 'instagram',
        label: 'Instagram',
        supportsCarousel: true,
        carouselLabel: 'Carousel (4:5 JPEG)',
        carouselNote: '2–10 slides at 1080×1350 JPEG. Trimqa renders and normalizes automatically.',
        maxCarouselSlides: 10,
        supportsTextPost: false,
        textPostLabel: 'Text Post',
        textPostNote: 'Not supported by Instagram API — every post requires visual media.',
        requiresJpeg: true,
    },
    {
        platform: 'facebook',
        label: 'Facebook Page',
        supportsCarousel: true,
        carouselLabel: 'Multi-Photo Post',
        carouselNote: '2–30 photos attached to a Facebook Page feed post.',
        maxCarouselSlides: 30,
        supportsTextPost: true,
        textPostLabel: 'Text Post',
        textPostNote: 'Direct text update via Facebook Page /feed endpoint.',
        requiresJpeg: false,
    },
    {
        platform: 'linkedin',
        label: 'LinkedIn',
        supportsCarousel: true,
        carouselLabel: 'Carousel (Multi-Image)',
        carouselNote: '2–20 slides as Multi-Image (organic PDF document carousels are API-restricted).',
        maxCarouselSlides: 20,
        supportsTextPost: true,
        textPostLabel: 'Text Post',
        textPostNote: 'Direct organic text post for personal profile or Company Page.',
        requiresJpeg: false,
    },
    {
        platform: 'youtube',
        label: 'YouTube',
        supportsCarousel: false,
        carouselLabel: 'Community Carousel',
        carouselNote: 'API unavailable (YouTube Community Posts API is restricted pilot-only).',
        maxCarouselSlides: 0,
        supportsTextPost: false,
        textPostLabel: 'Community Text',
        textPostNote: 'API unavailable (YouTube Community Posts API is restricted pilot-only).',
        requiresJpeg: false,
    },
] as const;

export const CAPABILITY_BY_PLATFORM: Record<AutomationPlatform, PlatformAutomationCapability> = Object.fromEntries(
    CONTENT_AUTOMATION_CAPABILITIES.map((c) => [c.platform, c]),
) as Record<AutomationPlatform, PlatformAutomationCapability>;

export const HHMM_REGEX = /^([01]\d|2[0-3]):[0-5]\d$/;

export function isValidIanaTimezone(tz: string): boolean {
    try {
        new Intl.DateTimeFormat('en-US', { timeZone: tz }).format(new Date());
        return true;
    } catch {
        return false;
    }
}

export const CarouselAutomationSchema = z.object({
    enabled: z.boolean().default(false),
    platforms: z.array(z.string().trim().toLowerCase()).default([]),
    times: z.array(z.string().trim().regex(HHMM_REGEX, 'Use 24-hour HH:mm format')).max(3).default(['10:00']),
    accountIds: z.record(z.string(), z.string()).default({}),
    slideCount: z.number().int().min(3).max(12).default(6),
    carouselTemplateId: z.string().trim().max(120).nullable().optional().default(null),
    designPresetId: z.string().trim().max(60).nullable().optional().default(null),
    designPrompt: z.string().max(400).default(''),
    /** Deterministic canvas slides cost $0 per run; keep AI photo generation strictly opt-in. */
    useImageModel: z.boolean().default(false),
    /** Render and queue ahead of the posting clock so the creator can inspect/cancel on calendar. */
    prepareLeadMinutes: z.number().int().min(5).max(1440).default(30),
});

export const TextPostAutomationSchema = z.object({
    enabled: z.boolean().default(false),
    platforms: z.array(z.string().trim().toLowerCase()).default([]),
    times: z.array(z.string().trim().regex(HHMM_REGEX, 'Use 24-hour HH:mm format')).max(3).default(['12:30']),
    accountIds: z.record(z.string(), z.string()).default({}),
});

export const ContentAutomationConfigSchema = z.object({
    enabled: z.boolean().default(false),
    mode: z.enum(['auto_publish', 'draft_for_review']).default('draft_for_review'),
    timezone: z.string().trim().min(1).default('UTC').refine(isValidIanaTimezone, 'Invalid IANA timezone'),
    daysOfWeek: z.array(z.number().int().min(0).max(6)).min(1).default([1, 2, 3, 4, 5]),
    carousel: CarouselAutomationSchema.default({
        enabled: false,
        platforms: [],
        times: ['10:00'],
        accountIds: {},
        slideCount: 6,
        carouselTemplateId: null,
        designPresetId: null,
        designPrompt: '',
        useImageModel: false,
        prepareLeadMinutes: 30,
    }),
    textPost: TextPostAutomationSchema.default({
        enabled: false,
        platforms: [],
        times: ['12:30'],
        accountIds: {},
    }),
    sourceMode: z.enum(['calendar_only', 'calendar_or_generate']).default('calendar_only'),
    maxAutoPostsPerDay: z.number().int().min(1).max(6).default(2),
    notifyOnAutoPost: z.boolean().default(true),
    pausedReason: z.string().nullable().default(null),
});

export type ContentAutomationConfig = z.infer<typeof ContentAutomationConfigSchema>;

export const DEFAULT_CONTENT_AUTOMATION_CONFIG: ContentAutomationConfig = ContentAutomationConfigSchema.parse({});

export function readContentAutomationConfig(metadata: unknown, fallbackTimezone = 'UTC'): ContentAutomationConfig {
    let obj: Record<string, any> = {};
    if (typeof metadata === 'string') {
        try { obj = JSON.parse(metadata) || {}; } catch { obj = {}; }
    } else if (metadata && typeof metadata === 'object' && !Array.isArray(metadata)) {
        obj = metadata as Record<string, any>;
    }
    const raw = obj.contentAutomation && typeof obj.contentAutomation === 'object' ? obj.contentAutomation : {};
    const parsed = ContentAutomationConfigSchema.safeParse({
        timezone: isValidIanaTimezone(fallbackTimezone) ? fallbackTimezone : 'UTC',
        ...raw,
    });
    if (parsed.success) return parsed.data;
    return ContentAutomationConfigSchema.parse({ timezone: isValidIanaTimezone(fallbackTimezone) ? fallbackTimezone : 'UTC' });
}

/** Validates platform selections strictly against the official API capability matrix. */
export function validateAutomationCapabilities(config: ContentAutomationConfig): string[] {
    const errors: string[] = [];
    const carouselSet = new Set<string>();
    for (const p of config.carousel.platforms) {
        const cap = CAPABILITY_BY_PLATFORM[p as AutomationPlatform];
        if (!cap) errors.push(`Unsupported carousel platform "${p}".`);
        else if (!cap.supportsCarousel) errors.push(`${cap.label} carousel automation is not supported: ${cap.carouselNote}`);
        carouselSet.add(p);
    }
    config.carousel.platforms = Array.from(carouselSet);

    const textSet = new Set<string>();
    for (const p of config.textPost.platforms) {
        const cap = CAPABILITY_BY_PLATFORM[p as AutomationPlatform];
        if (!cap) errors.push(`Unsupported text-post platform "${p}".`);
        else if (!cap.supportsTextPost) errors.push(`${cap.label} text-only automation is not supported: ${cap.textPostNote}`);
        textSet.add(p);
    }
    config.textPost.platforms = Array.from(textSet);

    if (config.enabled && !config.carousel.enabled && !config.textPost.enabled) {
        errors.push('Enable at least Carousel or Text Post automation before turning on Auto-Post.');
    }
    if (config.enabled && config.carousel.enabled && config.carousel.platforms.length === 0) {
        errors.push('Select at least one supported platform (Instagram, Facebook, or LinkedIn) for Carousel automation.');
    }
    if (config.enabled && config.textPost.enabled && config.textPost.platforms.length === 0) {
        errors.push('Select at least one supported platform (Facebook or LinkedIn) for Text Post automation.');
    }
    if (config.carousel.enabled && config.carousel.times.length === 0) {
        errors.push('Add at least one posting time for Carousel automation.');
    }
    if (config.textPost.enabled && config.textPost.times.length === 0) {
        errors.push('Add at least one posting time for Text Post automation.');
    }
    return errors;
}

// ─── Timezone & Slot Helpers (Zero External Dependencies) ─────────────────────

export interface LocalDateParts {
    dateStr: string; // YYYY-MM-DD
    year: number;
    month: number; // 1..12
    day: number; // 1..31
    dayOfWeek: number; // 0=Sun..6=Sat
    hour: number; // 0..23
    minute: number; // 0..59
}

export function getLocalDateParts(date: Date, timeZone: string): LocalDateParts {
    const safeTz = isValidIanaTimezone(timeZone) ? timeZone : 'UTC';
    const dtf = new Intl.DateTimeFormat('en-US', {
        timeZone: safeTz,
        year: 'numeric',
        month: '2-digit',
        day: '2-digit',
        weekday: 'short',
        hour: '2-digit',
        minute: '2-digit',
        hour12: false,
    });
    const parts = Object.fromEntries(dtf.formatToParts(date).map((p) => [p.type, p.value]));
    const year = Number(parts.year);
    const month = Number(parts.month);
    const day = Number(parts.day);
    let hour = Number(parts.hour);
    if (hour === 24) hour = 0;
    const minute = Number(parts.minute);
    const wdMap: Record<string, number> = { Sun: 0, Mon: 1, Tue: 2, Wed: 3, Thu: 4, Fri: 5, Sat: 6 };
    const dayOfWeek = wdMap[parts.weekday] ?? date.getUTCDay();
    const dateStr = `${String(year).padStart(4, '0')}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
    return { dateStr, year, month, day, dayOfWeek, hour, minute };
}

/**
 * Converts a local calendar date (`YYYY-MM-DD`) and wall-clock time (`HH:mm`) in an IANA timezone to a UTC Date.
 * Uses two-pass offset adjustment so DST transitions stay accurate without pulling in luxon/moment.
 */
export function zonedTimeToUtc(dateStr: string, hhmm: string, timeZone: string): Date {
    const [y, m, d] = dateStr.split('-').map(Number);
    const [hh, mm] = hhmm.split(':').map(Number);
    const safeTz = isValidIanaTimezone(timeZone) ? timeZone : 'UTC';
    const targetAsUtc = Date.UTC(y, m - 1, d, hh, mm, 0, 0);

    const offsetAt = (ts: number) => {
        const p = getLocalDateParts(new Date(ts), safeTz);
        const asUtc = Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, 0, 0);
        return asUtc - ts;
    };

    const guess1 = targetAsUtc - offsetAt(targetAsUtc);
    const guess2 = targetAsUtc - offsetAt(guess1);
    return new Date(guess2);
}

export function buildAutomationSlotKey(dateStr: string, kind: 'carousel' | 'text', hhmm: string): string {
    return `${dateStr}|${kind}|${hhmm}`;
}

export interface UpcomingAutomationSlot {
    kind: 'carousel' | 'text';
    dateStr: string;
    time: string;
    scheduledFor: string;
    platforms: string[];
    slotKey: string;
}

/** Returns the soonest upcoming automation slot within the next 8 days (or null if disabled). */
export function computeNextAutomationSlot(config: ContentAutomationConfig, now: Date = new Date()): UpcomingAutomationSlot | null {
    if (!config.enabled || config.pausedReason) return null;
    const candidates: UpcomingAutomationSlot[] = [];
    const baseLocal = getLocalDateParts(now, config.timezone);
    for (let offset = 0; offset <= 7; offset++) {
        // Step by calendar date (UTC noon anchor avoids skipping a date on 23h spring-forward DST days).
        const probeDate = new Date(Date.UTC(baseLocal.year, baseLocal.month - 1, baseLocal.day + offset, 12, 0, 0));
        const local = {
            year: probeDate.getUTCFullYear(),
            month: probeDate.getUTCMonth() + 1,
            day: probeDate.getUTCDate(),
            dayOfWeek: probeDate.getUTCDay(),
            dateStr: `${probeDate.getUTCFullYear()}-${String(probeDate.getUTCMonth() + 1).padStart(2, '0')}-${String(probeDate.getUTCDate()).padStart(2, '0')}`,
        };
        if (!config.daysOfWeek.includes(local.dayOfWeek)) continue;

        const pushSlots = (kind: 'carousel' | 'text', enabled: boolean, times: string[], platforms: string[]) => {
            if (!enabled || platforms.length === 0) return;
            for (const time of times) {
                const utc = zonedTimeToUtc(local.dateStr, time, config.timezone);
                if (utc.getTime() > now.getTime()) {
                    candidates.push({
                        kind,
                        dateStr: local.dateStr,
                        time,
                        scheduledFor: utc.toISOString(),
                        platforms,
                        slotKey: buildAutomationSlotKey(local.dateStr, kind, time),
                    });
                }
            }
        };

        pushSlots('carousel', config.carousel.enabled, config.carousel.times, config.carousel.platforms);
        pushSlots('text', config.textPost.enabled, config.textPost.times, config.textPost.platforms);
    }
    candidates.sort((a, b) => a.scheduledFor.localeCompare(b.scheduledFor));
    return candidates[0] ?? null;
}

/** Deterministic editorial palettes matching Flutter's `CarouselDesignSpec.presets`. */
export const AUTOMATION_DESIGN_PRESETS: Record<string, { background: string; surface: string; ink: string; accent: string; primary: string; label: string }> = {
    obsidian_blue: { label: 'Obsidian Blue', background: '#09090B', surface: '#141418', ink: '#FAFAFA', accent: '#0066FF', primary: '#1E293B' },
    editorial_cream: { label: 'Editorial Cream', background: '#F5F0E6', surface: '#FFFDF8', ink: '#171717', accent: '#B45309', primary: '#1E293B' },
    clean_light: { label: 'Clean Light', background: '#F8FAFC', surface: '#FFFFFF', ink: '#0F172A', accent: '#2563EB', primary: '#334155' },
    bold_sunset: { label: 'Bold Sunset', background: '#111827', surface: '#1F2937', ink: '#F9FAFB', accent: '#F97316', primary: '#374151' },
    slate_magazine: { label: 'Slate Magazine', background: '#0F172A', surface: '#1E293B', ink: '#F8FAFC', accent: '#38BDF8', primary: '#334155' },
    emerald_minimal: { label: 'Emerald Dark', background: '#090D0B', surface: '#111916', ink: '#F4FBF7', accent: '#10B981', primary: '#1F2937' },
};
