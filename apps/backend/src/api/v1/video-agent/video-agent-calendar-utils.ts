export interface CalendarTriggerSchedule {
    scheduledPostAt: Date;
    triggerAt: Date;
    postingTime: string;
    leadMinutes: number;
    timezone: string;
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

/** Converts wall-clock date YYYY-MM-DD + HH:mm in an IANA timezone into exact UTC Date. */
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
 * Computes exact UTC posting timestamp and creation trigger timestamp (`leadMinutes` earlier, default 30).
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
    const rawLead = params.leadMinutes === undefined || params.leadMinutes === null ? 30 : Number(params.leadMinutes);
    const leadMinutes = Number.isFinite(rawLead) ? Math.min(240, Math.max(5, Math.round(rawLead))) : 30;

    const baseDate = params.dateScheduled ? new Date(params.dateScheduled) : (params.now ?? new Date());
    const dateStr = `${baseDate.getUTCFullYear()}-${String(baseDate.getUTCMonth() + 1).padStart(2, '0')}-${String(baseDate.getUTCDate()).padStart(2, '0')}`;

    const scheduledPostAt = zonedWallClockToUtc(dateStr, postingTime, tz);
    const triggerAt = new Date(scheduledPostAt.getTime() - leadMinutes * 60_000);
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
}, durationSec = 60): string {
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

    const parts = [
        `Create a polished ${durationSec}-second 2D animated video matching this content calendar entry.`,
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
    const headline = String(piece.headline || '').trim() || String(piece.pillar || 'New Video').trim();
    const title = headline.slice(0, 95);
    const body = String(piece.adCopyFull || '').trim();
    const cta = String(piece.callToAction || '').trim();
    const rawTags = String(piece.hashtagsResearched || '').trim();
    const hashtags = rawTags
        .split(/[\s,]+/)
        .map((t) => t.trim())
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
