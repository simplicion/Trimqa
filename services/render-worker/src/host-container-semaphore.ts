import os from 'os';

/**
 * Unified Host Container Semaphore shared across 2D Video Renders, Carousel Builds,
 * and Character Generation so combined Docker sandboxes never oversubscribe EC2 RAM.
 */
export function computeAutoHostContainerLimit(
    cpuCount: number = os.cpus().length,
    totalMemBytes: number = os.totalmem(),
): number {
    if (process.env.HOST_MAX_CONTAINERS) {
        const parsed = Number(process.env.HOST_MAX_CONTAINERS);
        if (Number.isFinite(parsed) && parsed >= 1) return Math.floor(parsed);
    }
    if (cpuCount >= 8 && totalMemBytes >= 14_000_000_000) return 4;
    if (cpuCount >= 4 && totalMemBytes >= 6_500_000_000) return 2;
    return 1;
}

export type ContainerLane = 'heavy' | 'fast';

export const HOST_MAX_CONTAINERS = computeAutoHostContainerLimit();
export const HOST_FAST_LANE_SLOTS = Math.max(
    0,
    Math.min(
        Math.max(0, HOST_MAX_CONTAINERS - 1),
        Number(process.env.HOST_FAST_LANE_SLOTS ?? (HOST_MAX_CONTAINERS >= 3 ? 1 : 0)),
    ),
);
const MIN_FREE_MB_FOR_CONCURRENT_CONTAINER = Math.max(
    512,
    Number(process.env.HOST_MIN_FREE_MB_PER_SLOT || 950),
);

let activeContainers = 0;
let activeFastContainers = 0;
const fastDemandSources = new Set<string>();
const waiters: Array<{ lane: ContainerLane; wake: () => void }> = [];

export function setFastLaneDemand(hasDemand: boolean, source = 'default'): void {
    const prev = fastDemandSources.size > 0;
    if (hasDemand) {
        fastDemandSources.add(source);
    } else {
        fastDemandSources.delete(source);
    }
    const next = fastDemandSources.size > 0;
    if (!next && prev) {
        drainWaiters();
    }
}

export function getHostContainerStatus(): {
    active: number;
    activeFast: number;
    max: number;
    fastReserve: number;
    queued: number;
    freeMemMb: number;
} {
    return {
        active: activeContainers,
        activeFast: activeFastContainers,
        max: HOST_MAX_CONTAINERS,
        fastReserve: HOST_FAST_LANE_SLOTS,
        queued: waiters.length,
        freeMemMb: Math.round(os.freemem() / (1024 * 1024)),
    };
}

export function hasHostContainerHeadroom(lane: ContainerLane = 'heavy'): boolean {
    if (activeContainers >= HOST_MAX_CONTAINERS) return false;
    if (lane === 'heavy' && HOST_FAST_LANE_SLOTS > 0) {
        const fastWaiting = waiters.some((w) => w.lane === 'fast');
        if ((fastDemandSources.size > 0 || fastWaiting) && activeFastContainers === 0) {
            // Reserve 1 slot so interactive CLI auth, carousels & short captions never wait behind 3D renders.
            if (activeContainers >= HOST_MAX_CONTAINERS - HOST_FAST_LANE_SLOTS) {
                return false;
            }
        }
    }
    if (activeContainers > 0) {
        const freeMb = os.freemem() / (1024 * 1024);
        if (freeMb < MIN_FREE_MB_FOR_CONCURRENT_CONTAINER) return false;
    }
    return true;
}

function drainWaiters() {
    // Fast-lane tasks wake ahead of heavy tasks when slots open.
    while (waiters.length > 0) {
        const fastIdx = waiters.findIndex((w) => w.lane === 'fast');
        if (fastIdx >= 0 && hasHostContainerHeadroom('fast')) {
            const [item] = waiters.splice(fastIdx, 1);
            item.wake();
            continue;
        }
        const idx = waiters.findIndex((w) => hasHostContainerHeadroom(w.lane));
        if (idx < 0) break;
        const [item] = waiters.splice(idx, 1);
        item.wake();
    }
}

/**
 * Acquires a host container slot, waiting cleanly with cancellation awareness if the node is at capacity.
 */
export async function acquireHostContainerSlot(
    label: string,
    isCancelled?: () => Promise<boolean>,
    lane: ContainerLane = 'heavy',
): Promise<{ release: () => void; cancelled: boolean }> {
    while (!hasHostContainerHeadroom(lane)) {
        if (isCancelled && (await isCancelled().catch(() => false))) {
            return { release: () => {}, cancelled: true };
        }
        await new Promise<void>((resolve) => {
            const entry = {
                lane,
                wake: () => {
                    clearTimeout(timer);
                    resolve();
                },
            };
            const timer = setTimeout(() => {
                const idx = waiters.indexOf(entry);
                if (idx >= 0) waiters.splice(idx, 1);
                resolve();
            }, 2500);
            waiters.push(entry);
        });
    }

    activeContainers += 1;
    if (lane === 'fast') activeFastContainers += 1;
    let released = false;
    const release = () => {
        if (released) return;
        released = true;
        activeContainers = Math.max(0, activeContainers - 1);
        if (lane === 'fast') activeFastContainers = Math.max(0, activeFastContainers - 1);
        drainWaiters();
    };
    if (process.env.DEBUG_HOST_SEMAPHORE === 'true') {
        console.log(`[host-semaphore] Acquired ${lane} slot for ${label} (${activeContainers}/${HOST_MAX_CONTAINERS})`);
    }
    return { release, cancelled: false };
}
