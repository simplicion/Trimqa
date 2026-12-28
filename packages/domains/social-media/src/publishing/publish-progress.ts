export type VariantProgressStatus = 'pending' | 'running' | 'completed' | 'failed';

export interface VariantProgressState {
    platform: string;
    percent: number;
    stage: string;
    status: VariantProgressStatus;
}

export interface PublishProgressSnapshot {
    postId: string;
    userId: string;
    overallPercent: number;
    stage: string;
    active: boolean;
    variants: Record<string, VariantProgressState>;
    updatedAt: number;
}

const TTL_MS = 15 * 60 * 1000;
const progressStore = new Map<string, PublishProgressSnapshot>();

function pruneExpired(now = Date.now()) {
    for (const [k, snap] of progressStore.entries()) {
        if (now - snap.updatedAt > TTL_MS) {
            progressStore.delete(k);
        }
    }
}

export function startPublishProgress(postId: string, userId: string, platforms: string[]): PublishProgressSnapshot {
    pruneExpired();
    const variants: Record<string, VariantProgressState> = {};
    for (const p of platforms) {
        const key = String(p).toLowerCase();
        variants[key] = {
            platform: key,
            percent: 2,
            stage: 'Preparing...',
            status: 'running',
        };
    }
    const snap: PublishProgressSnapshot = {
        postId,
        userId,
        overallPercent: platforms.length ? 2 : 100,
        stage: 'Starting publish...',
        active: platforms.length > 0,
        variants,
        updatedAt: Date.now(),
    };
    progressStore.set(postId, snap);
    return snap;
}

export function updateVariantProgress(
    postId: string,
    platform: string,
    percent: number,
    stage: string,
    status: VariantProgressStatus = 'running',
) {
    const snap = progressStore.get(postId);
    if (!snap) return;
    const key = String(platform).toLowerCase();
    const clamped = Math.max(0, Math.min(100, Math.round(percent)));
    snap.variants[key] = {
        platform: key,
        percent: clamped,
        stage,
        status,
    };
    const vals = Object.values(snap.variants);
    const total = vals.reduce((acc, v) => acc + v.percent, 0);
    snap.overallPercent = vals.length ? Math.max(1, Math.min(100, Math.round(total / vals.length))) : clamped;
    snap.stage = stage;
    snap.updatedAt = Date.now();
}

export function finishPublishProgress(postId: string, status: string, stage: string) {
    const snap = progressStore.get(postId);
    if (!snap) return;
    snap.overallPercent = 100;
    snap.stage = stage;
    snap.active = false;
    snap.updatedAt = Date.now();
    for (const v of Object.values(snap.variants)) {
        if (v.status === 'running' || v.status === 'pending') {
            v.percent = 100;
            v.status = status === 'failed' ? 'failed' : 'completed';
            if (v.stage === 'Preparing...') v.stage = stage;
        }
    }
}

export function getPublishProgress(postId: string, userId: string): PublishProgressSnapshot | null {
    pruneExpired();
    const snap = progressStore.get(postId);
    if (!snap || snap.userId !== userId) return null;
    return {
        ...snap,
        variants: { ...snap.variants },
    };
}
