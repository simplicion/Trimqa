export interface WorkerQuotaParseResult {
    isQuotaError: boolean;
    resetInMs: number | null;
    resetAt: Date | null;
    humanWaitLabel: string | null;
}

export function formatQuotaWaitLabel(ms: number): string {
    if (!Number.isFinite(ms) || ms <= 0) return 'now';
    const totalMinutes = Math.max(1, Math.ceil(ms / 60_000));
    const hours = Math.floor(totalMinutes / 60);
    const mins = totalMinutes % 60;
    if (hours >= 24) {
        const days = Math.floor(hours / 24);
        const remHours = hours % 24;
        return remHours > 0 ? `${days}d ${remHours}h` : `${days}d`;
    }
    if (hours > 0) {
        return mins > 0 ? `${hours}h ${mins}m` : `${hours}h`;
    }
    return `${mins}m`;
}

export function parseWorkerQuotaError(rawMessage: string, now: Date = new Date()): WorkerQuotaParseResult {
    const text = String(rawMessage || '');
    const lower = text.toLowerCase();
    const isQuotaError =
        lower.includes('quota reached') ||
        lower.includes('quota exceeded') ||
        lower.includes('quota_exhausted') ||
        lower.includes('exceeded your current quota') ||
        lower.includes('resource_exhausted') ||
        lower.includes('insufficient_quota') ||
        lower.includes('insufficient acu') ||
        lower.includes('out of acu') ||
        lower.includes('acu limit') ||
        lower.includes('out of credits') ||
        lower.includes('billing hard limit') ||
        lower.includes('rate limit') ||
        lower.includes('per-ip rate limit') ||
        lower.includes('too many requests') ||
        lower.includes('http 429') ||
        lower.includes('status 429') ||
        lower.includes('credit balance is too low') ||
        lower.includes('credits exhausted') ||
        lower.includes('free usage limit reached') ||
        lower.includes('usage limit reached') ||
        lower.includes('usage_limit_reached') ||
        lower.includes('free limit reached') ||
        lower.includes('monthly limit reached') ||
        lower.includes('daily limit reached') ||
        lower.includes('daily limit') ||
        lower.includes('key limit exceeded') ||
        lower.includes('per-api key limit') ||
        lower.includes('spending limit') ||
        lower.includes('add credits to continue') ||
        lower.includes('switch to a free model') ||
        lower.includes('insufficient credits') ||
        lower.includes('balance is exhausted') ||
        lower.includes('no remaining quota');

    if (!isQuotaError) {
        return { isQuotaError: false, resetInMs: null, resetAt: null, humanWaitLabel: null };
    }

    const compactMatch = text.match(
        /resets?\s+in\s+(?:(\d+)\s*d(?:ays?)?\s*)?(?:(\d+)\s*h(?:ours?|r)?\s*)?(?:(\d+)\s*m(?:in(?:utes?)?)?\s*)?(?:(\d+)\s*s(?:ec(?:onds?)?)?)?/i
    );
    if (compactMatch && (compactMatch[1] || compactMatch[2] || compactMatch[3] || compactMatch[4])) {
        const d = Number(compactMatch[1] || 0);
        const h = Number(compactMatch[2] || 0);
        const m = Number(compactMatch[3] || 0);
        const s = Number(compactMatch[4] || 0);
        const resetInMs = ((d * 24 + h) * 3600 + m * 60 + s) * 1000;
        if (resetInMs > 0) {
            return {
                isQuotaError: true,
                resetInMs,
                resetAt: new Date(now.getTime() + resetInMs),
                humanWaitLabel: formatQuotaWaitLabel(resetInMs),
            };
        }
    }

    const wordMatch = text.match(/(?:try again|wait|available)\s+in\s+(\d+)\s+(day|days|hour|hours|hr|hrs|minute|minutes|min|mins)/i);
    if (wordMatch) {
        const n = Number(wordMatch[1] || 0);
        const unit = wordMatch[2].toLowerCase();
        const mult = unit.startsWith('d') ? 86_400_000 : unit.startsWith('h') ? 3_600_000 : 60_000;
        const resetInMs = n * mult;
        if (resetInMs > 0) {
            return {
                isQuotaError: true,
                resetInMs,
                resetAt: new Date(now.getTime() + resetInMs),
                humanWaitLabel: formatQuotaWaitLabel(resetInMs),
            };
        }
    }

    const isoMatch = text.match(/resets?(?:\s+at)?\s+(\d{4}-\d{2}-\d{2}T[\d:.]+Z)/i);
    if (isoMatch) {
        const parsed = new Date(isoMatch[1]);
        if (!Number.isNaN(parsed.getTime()) && parsed.getTime() > now.getTime()) {
            const resetInMs = parsed.getTime() - now.getTime();
            return {
                isQuotaError: true,
                resetInMs,
                resetAt: parsed,
                humanWaitLabel: formatQuotaWaitLabel(resetInMs),
            };
        }
    }

    return { isQuotaError: true, resetInMs: null, resetAt: null, humanWaitLabel: null };
}
