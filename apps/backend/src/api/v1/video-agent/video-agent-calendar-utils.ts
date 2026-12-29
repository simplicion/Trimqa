import { PUBLISH_CAPABILITIES } from '@workspace/social-media';

export type CalendarContentKind = 'text' | 'carousel' | 'video';

export interface CalendarTriggerSchedule {
    scheduledPostAt: Date;
    triggerAt: Date;
    postingTime: string;
    leadMinutes: number;
    timezone: string;
}

export interface PlatformEligibilityItem {
    platform: string;
    accountId: string;
    accountName: string;
    username: string | null;
    reauthRequired: boolean;
    eligibleFor: Record<CalendarContentKind, boolean>;
    reasons: Record<CalendarContentKind, string | null>;
}

/** Canonicalizes CalendarContentPiece.contentType into text | carousel | video. */
export function normalizeCalendarContentType(rawType?: string | null): CalendarContentKind {
    const t = String(rawType || '').toLowerCase().trim();
    if (t.includes('carousel') || t === 'slides') return 'carousel';
    if (t.includes('reel') || t.includes('video') || t.includes('short') || t.includes('tiktok')) return 'video';
    return 'text';
}

/** Priority within same scheduled date: Text (1) -> Carousel (2) -> Video (3). */
export function contentPriorityOrder(kind: CalendarContentKind): number {
    switch (kind) {
        case 'text':
            return 1;
        case 'carousel':
            return 2;
        case 'video':
        default:
            return 3;
    }
}

export function normalizeCapabilityPlatformKey(raw: string): string {
    const p = String(raw || '').toLowerCase().trim();
    if (p === 'youtube_shorts' || p === 'youtube-shorts') return 'youtube';
    if (p.startsWith('insta')) return 'instagram';
    if (p === 'fb') return 'facebook';
    return p;
}

/** Checks whether a connected platform account genuinely supports [kind] using PUBLISH_CAPABILITIES. */
export function evaluateAccountCompatibility(
    account: {
        id: string;
        platform: string;
        accountName?: string | null;
        username?: string | null;
        platformAccountId?: string | null;
        reauthRequired?: boolean | null;
        isActive?: boolean | null;
        metadata?: any;
    },
    kind: CalendarContentKind
): { eligible: boolean; reason: string | null } {
    const plat = normalizeCapabilityPlatformKey(account.platform);
    const label = plat ? plat[0].toUpperCase() + plat.slice(1) : 'Platform';
    if (account.isActive === false) {
        return { eligible: false, reason: `${label} account is inactive.` };
    }
    if (account.reauthRequired) {
        return { eligible: false, reason: `${label} requires reconnect (re-auth).` };
    }

    // Check granted OAuth scopes / integration metadata when recorded on account
    const meta = account.metadata && typeof account.metadata === 'object' ? account.metadata : {};
    const scopesRaw: string[] = Array.isArray(meta.scopes)
        ? meta.scopes.map((s: any) => String(s).toLowerCase())
        : typeof meta.scope === 'string'
            ? meta.scope.split(/[\s,]+/).map((s: string) => s.toLowerCase()).filter(Boolean)
            : [];

    if (plat === 'linkedin') {
        const urn = String(account.platformAccountId || '');
        if (urn && !/^urn:li:(person|organization):/.test(urn)) {
            return { eligible: false, reason: 'LinkedIn author URN is invalid; reconnect LinkedIn.' };
        }
        if (scopesRaw.length > 0 && !scopesRaw.some((s) => s.includes('w_member_social') || s.includes('w_organization_social'))) {
            return { eligible: false, reason: 'LinkedIn account is missing publishing scope (w_member_social).' };
        }
    } else if (plat === 'instagram' && scopesRaw.length > 0) {
        if (!scopesRaw.some((s) => s.includes('instagram_content_publish') || s.includes('instagram_basic'))) {
            return { eligible: false, reason: 'Instagram account lacks content publishing permission.' };
        }
    }

    const cap = (PUBLISH_CAPABILITIES as Record<string, any>)[plat];
    if (!cap) {
        return { eligible: false, reason: `${label} is not supported for automated publishing.` };
    }

    if (kind === 'text') {
        if (!cap.canPublishText) {
            return {
                eligible: false,
                reason:
                    plat === 'instagram'
                        ? 'Instagram API does not support text-only posts (media required).'
                        : plat === 'youtube'
                            ? 'YouTube Community text posts API is unavailable.'
                            : `${label} does not support text-only posts.`,
            };
        }
        return { eligible: true, reason: null };
    }

    if (kind === 'carousel') {
        if (!cap.canPublishCarousel) {
            return {
                eligible: false,
                reason:
                    plat === 'youtube'
                        ? 'YouTube does not support multi-image carousel posts via Data API v3.'
                        : `${label} does not support carousel posts.`,
            };
        }
        return { eligible: true, reason: null };
    }

    // video
    if (!cap.canPublishVideo) {
        return { eligible: false, reason: `${label} does not support video publishing.` };
    }
    return { eligible: true, reason: null };
}

export function evaluatePlatformEligibilityForAccounts(accounts: any[]): PlatformEligibilityItem[] {
    return (accounts || []).map((acc) => {
        const textCheck = evaluateAccountCompatibility(acc, 'text');
        const carouselCheck = evaluateAccountCompatibility(acc, 'carousel');
        const videoCheck = evaluateAccountCompatibility(acc, 'video');
        return {
            platform: normalizeCapabilityPlatformKey(acc.platform),
            accountId: String(acc.id),
            accountName: String(acc.accountName || acc.platform || ''),
            username: acc.username ? String(acc.username) : null,
            reauthRequired: Boolean(acc.reauthRequired),
            eligibleFor: {
                text: textCheck.eligible,
                carousel: carouselCheck.eligible,
                video: videoCheck.eligible,
            },
            reasons: {
                text: textCheck.reason,
                carousel: carouselCheck.reason,
                video: videoCheck.reason,
            },
        };
    });
}

/** Validates H:m / HH:mm format and defaults safely to 18:00. */
export function normalizePostingTime(raw?: string | null): string {
    const m = String(raw || '').trim().match(/^(\d{1,2}):(\d{1,2})$/);
    if (!m) return '18:00';
    const hh = Math.min(23, Math.max(0, Number(m[1])));
    const mm = Math.min(59, Math.max(0, Number(m[2])));
    return `${String(hh).padStart(2, '0')}:${String(mm).padStart(2, '0')}`;
}

function getTzParts(date: Date, timeZone: string) {
    const fmt = new Intl.DateTimeFormat('en-US', {
        timeZone,
        year: 'numeric',
        month: '2-digit',
        day: '2-digit',
        hour: '2-digit',
        minute: '2-digit',
        second: '2-digit',
        hour12: false,
    });
    const parts = Object.fromEntries(fmt.formatToParts(date).map((p) => [p.type, p.value]));
    return {
        year: Number(parts.year),
        month: Number(parts.month),
        day: Number(parts.day),
        hour: Number(parts.hour === '24' ? '0' : parts.hour),
        minute: Number(parts.minute),
        second: Number(parts.second),
    };
}

/** Converts wall-clock date YYYY-MM-DD + HH:mm in an IANA timezone into exact UTC Date (DST-safe). */
export function zonedWallClockToUtc(dateStr: string, hhmm: string, timeZone: string): Date {
    const [yy, mm, dd] = dateStr.split('-').map(Number);
    const [hh, min] = normalizePostingTime(hhmm).split(':').map(Number);
    const safeTz = (() => {
        try {
            Intl.DateTimeFormat('en-US', { timeZone }).format(new Date());
            return timeZone;
        } catch {
            return 'UTC';
        }
    })();

    const targetUtcMs = Date.UTC(yy, (mm || 1) - 1, dd || 1, hh || 0, min || 0, 0);
    let guess = targetUtcMs;
    for (let i = 0; i < 3; i++) {
        const local = getTzParts(new Date(guess), safeTz);
        const asUtcMs = Date.UTC(local.year, local.month - 1, local.day, local.hour, local.minute, local.second);
        const diff = targetUtcMs - asUtcMs;
        if (Math.abs(diff) < 1000) break;
        guess += diff;
    }
    return new Date(guess);
}

/**
 * Computes exact UTC posting timestamp and decoupled production trigger timestamp.
 * When `leadMinutes` is omitted, defaults to 0 (no artificial lead-window restriction; production runs up to 30 days ahead).
 */
export function computeCalendarTriggerSchedule(params: {
    dateScheduled?: Date | string | null;
    postingTime?: string | null;
    timezone?: string | null;
    leadMinutes?: number | null;
    now?: Date;
}): CalendarTriggerSchedule {
    const tz = String(params.timezone || 'UTC').trim() || 'UTC';
    const postingTime = normalizePostingTime(params.postingTime);
    const rawLead =
        params.leadMinutes === undefined || params.leadMinutes === null
            ? 0
            : Number(params.leadMinutes);
    const leadMinutes =
        Number.isFinite(rawLead) && rawLead > 0
            ? Math.min(240, Math.max(5, Math.round(rawLead)))
            : 0;

    const baseDate = params.dateScheduled ? new Date(params.dateScheduled) : (params.now ?? new Date());
    const dateStr = `${baseDate.getUTCFullYear()}-${String(baseDate.getUTCMonth() + 1).padStart(2, '0')}-${String(baseDate.getUTCDate()).padStart(2, '0')}`;

    const scheduledPostAt = zonedWallClockToUtc(dateStr, postingTime, tz);
    const triggerAt = leadMinutes > 0
        ? new Date(scheduledPostAt.getTime() - leadMinutes * 60_000)
        : scheduledPostAt;
    return { scheduledPostAt, triggerAt, postingTime, leadMinutes, timezone: tz };
}

/** Extracts clean script, beats, hook, CTA, and visual notes from a CalendarContentPiece. */
export function buildCalendarPieceRenderPrompt(piece: {
    headline?: string | null;
    adCopyFull?: string | null;
    videoScriptOrHooks?: string | null;
    callToAction?: string | null;
    visualAssetsBrief?: string | null;
    platform?: string | null;
    pillar?: string | null;
}, durationSec = 60, languageHint?: { spoken?: string | null; text?: string | null }): string {
    const rawScript = String(piece.videoScriptOrHooks || '').trim();
    let parsedScript = '';
    if (rawScript.startsWith('{') || rawScript.startsWith('[')) {
        try {
            const obj = JSON.parse(rawScript);
            if (obj && typeof obj === 'object') {
                const lines: string[] = [];
                if (obj.spokenHook || obj.openingHook) lines.push(`Hook: ${obj.spokenHook || obj.openingHook}`);
                if (obj.teleprompterText) lines.push(`Spoken Script:\n${obj.teleprompterText}`);
                else if (Array.isArray(obj.timedBeats) && obj.timedBeats.length > 0) {
                    lines.push(
                        'Storyboard Beats:\n' +
                            obj.timedBeats
                                .map((b: any, i: number) => `${i + 1}. [${b.time || ''}] ${b.spoken || b.voiceover || b.text || ''} — Visual: ${b.visual || ''}`)
                                .join('\n')
                    );
                } else if (obj.coreMessage) lines.push(`Core Message: ${obj.coreMessage}`);
                if (obj.visualDirection) lines.push(`Visual Direction: ${obj.visualDirection}`);
                parsedScript = lines.join('\n\n');
            }
        } catch {
            // Fall through to raw string
        }
    }

    const langParts: string[] = [];
    if (languageHint?.spoken) {
        langParts.push(`Spoken Voiceover Language: ${languageHint.spoken}`);
    }
    if (languageHint?.text) {
        langParts.push(`On-Screen Text & Captions Language: ${languageHint.text}`);
    }

    const parts = [
        `Create a polished ${durationSec}-second 2D animated video matching this content calendar entry.`,
        langParts.length > 0 ? langParts.join(' | ') : '',
        piece.headline ? `Title/Hook: ${String(piece.headline).trim()}` : '',
        piece.pillar ? `Content Pillar: ${String(piece.pillar).trim()}` : '',
        parsedScript || (rawScript ? `Script / Talking Points:\n${rawScript}` : ''),
        piece.adCopyFull ? `Post Summary Context:\n${String(piece.adCopyFull).trim().slice(0, 600)}` : '',
        piece.visualAssetsBrief ? `Visual Brief: ${String(piece.visualAssetsBrief).trim().slice(0, 400)}` : '',
        piece.callToAction ? `End CTA: ${String(piece.callToAction).trim()}` : '',
    ]
        .filter(Boolean)
        .join('\n\n');

    return parts.slice(0, 3800);
}

/** Deterministic fallback social caption + title builder when AI provider keys aren't configured. */
export function buildFallbackPostCopy(piece: {
    headline?: string | null;
    adCopyFull?: string | null;
    callToAction?: string | null;
    hashtagsResearched?: string | null;
    pillar?: string | null;
}): { title: string; caption: string; hashtags: string[] } {
    const headline = String(piece.headline || '').trim() || String(piece.pillar || 'New Post').trim();
    const title = headline.slice(0, 95);
    const body = String(piece.adCopyFull || '').trim();
    const cta = String(piece.callToAction || '').trim();
    const rawTags = String(piece.hashtagsResearched || '').trim();
    let parsedList: string[] = [];
    if (rawTags.startsWith('[')) {
        try {
            const arr = JSON.parse(rawTags);
            if (Array.isArray(arr)) parsedList = arr.map((x) => String(x || ''));
        } catch {}
    }
    if (parsedList.length === 0 && rawTags) {
        parsedList = rawTags.replace(/[\[\]"]/g, '').split(/[\s,]+/);
    }
    const hashtags = parsedList
        .map((t) => t.trim().replace(/^["'\[\]]+|["'\[\]]+$/g, ''))
        .filter(Boolean)
        .map((t) => (t.startsWith('#') ? t : `#${t}`))
        .slice(0, 12);

    const blocks = [title];
    if (body && body !== title) blocks.push(body);
    if (cta) blocks.push(cta);
    if (hashtags.length > 0) blocks.push(hashtags.join(' '));

    return {
        title,
        caption: blocks.join('\n\n').slice(0, 2200),
        hashtags,
    };
}
