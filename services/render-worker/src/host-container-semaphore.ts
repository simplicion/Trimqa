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

export function parseMemoryLimitMb(memSpec: string | number | undefined, fallbackMb = 2800): number {
    if (typeof memSpec === 'number' && Number.isFinite(memSpec) && memSpec > 0) {
        return Math.round(memSpec);
    }
    const raw = String(memSpec || '').trim().toLowerCase();
    const match = raw.match(/^(\d+(?:\.\d+)?)\s*(g|gb|m|mb)?$/);
    if (!match) return fallbackMb;
    const val = Number(match[1]);
    if (!Number.isFinite(val) || val <= 0) return fallbackMb;
    const unit = match[2] || 'm';
    return unit.startsWith('g') ? Math.round(val * 1024) : Math.round(val);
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
const HOST_SYSTEM_RESERVE_MB = Math.max(
    800,
    Number(process.env.HOST_SYSTEM_RESERVE_MB || 1400),
);

export function getHostSafeMemoryBudgetMb(totalMemBytes: number = os.totalmem()): number {
    const totalMb = Math.floor(totalMemBytes / (1024 * 1024));
    return Math.max(2500, totalMb - HOST_SYSTEM_RESERVE_MB);
}

let activeContainers = 0;
let activeFastContainers = 0;
let reservedMemoryMb = 0;
const fastDemandSources = new Set<string>();
const waiters: Array<{ lane: ContainerLane; memoryMb: number; wake: () => void }> = [];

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
    reservedMemoryMb: number;
    budgetMemoryMb: number;
    queued: number;
    freeMemMb: number;
} {
    return {
        active: activeContainers,
        activeFast: activeFastContainers,
        max: HOST_MAX_CONTAINERS,
        fastReserve: HOST_FAST_LANE_SLOTS,
        reservedMemoryMb,
        budgetMemoryMb: getHostSafeMemoryBudgetMb(),
        queued: waiters.length,
        freeMemMb: Math.round(os.freemem() / (1024 * 1024)),
    };
}

export function hasHostContainerHeadroom(
    lane: ContainerLane = 'heavy',
    requestedMemoryMb?: number,
    totalMemBytes?: number,
): boolean {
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
    const reqMb = Math.max(256, Math.round(requestedMemoryMb ?? (lane === 'fast' ? 2500 : 2800)));
    if (activeContainers > 0) {
        if (reservedMemoryMb + reqMb > getHostSafeMemoryBudgetMb(totalMemBytes)) {
            return false;
        }
        const freeMb = os.freemem() / (1024 * 1024);
        if (freeMb < MIN_FREE_MB_FOR_CONCURRENT_CONTAINER) return false;
    }
    return true;
}

function drainWaiters() {
    // Fast-lane tasks wake ahead of heavy tasks when slots open.
    while (waiters.length > 0) {
        const fastIdx = waiters.findIndex((w) => w.lane === 'fast' && hasHostContainerHeadroom('fast', w.memoryMb));
        if (fastIdx >= 0) {
            const [item] = waiters.splice(fastIdx, 1);
            item.wake();
            continue;
        }
        const idx = waiters.findIndex((w) => hasHostContainerHeadroom(w.lane, w.memoryMb));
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
    requestedMemoryMb?: number,
): Promise<{ release: () => void; cancelled: boolean }> {
    const slotMemMb = Math.max(256, Math.round(requestedMemoryMb ?? (lane === 'fast' ? 2500 : 2800)));
    while (!hasHostContainerHeadroom(lane, slotMemMb)) {
        if (isCancelled && (await isCancelled().catch(() => false))) {
            return { release: () => {}, cancelled: true };
        }
        await new Promise<void>((resolve) => {
            const entry = {
                lane,
                memoryMb: slotMemMb,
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
    reservedMemoryMb += slotMemMb;
    if (lane === 'fast') activeFastContainers += 1;
    let released = false;
    const release = () => {
        if (released) return;
        released = true;
        activeContainers = Math.max(0, activeContainers - 1);
        reservedMemoryMb = Math.max(0, reservedMemoryMb - slotMemMb);
        if (lane === 'fast') activeFastContainers = Math.max(0, activeFastContainers - 1);
        drainWaiters();
    };
    if (process.env.DEBUG_HOST_SEMAPHORE === 'true') {
        console.log(`[host-semaphore] Acquired ${lane} slot for ${label} (${activeContainers}/${HOST_MAX_CONTAINERS})`);
    }
    return { release, cancelled: false };
}
