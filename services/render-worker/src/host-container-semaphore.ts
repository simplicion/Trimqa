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

export const HOST_MAX_CONTAINERS = computeAutoHostContainerLimit();
const MIN_FREE_MB_FOR_CONCURRENT_CONTAINER = Math.max(
    512,
    Number(process.env.HOST_MIN_FREE_MB_PER_SLOT || 950),
);

let activeContainers = 0;
const waiters: Array<() => void> = [];

export function getHostContainerStatus(): {
    active: number;
    max: number;
    queued: number;
    freeMemMb: number;
} {
    return {
        active: activeContainers,
        max: HOST_MAX_CONTAINERS,
        queued: waiters.length,
        freeMemMb: Math.round(os.freemem() / (1024 * 1024)),
    };
}

export function hasHostContainerHeadroom(): boolean {
    if (activeContainers >= HOST_MAX_CONTAINERS) return false;
    if (activeContainers > 0) {
        const freeMb = os.freemem() / (1024 * 1024);
        if (freeMb < MIN_FREE_MB_FOR_CONCURRENT_CONTAINER) return false;
    }
    return true;
}

function drainWaiters() {
    while (waiters.length > 0 && hasHostContainerHeadroom()) {
        const next = waiters.shift();
        if (next) next();
    }
}

/**
 * Acquires a host container slot, waiting cleanly with cancellation awareness if the node is at capacity.
 */
export async function acquireHostContainerSlot(
    label: string,
    isCancelled?: () => Promise<boolean>,
): Promise<{ release: () => void; cancelled: boolean }> {
    while (!hasHostContainerHeadroom()) {
        if (isCancelled && (await isCancelled().catch(() => false))) {
            return { release: () => {}, cancelled: true };
        }
        await new Promise<void>((resolve) => {
            const timer = setTimeout(() => {
                const idx = waiters.indexOf(wake);
                if (idx >= 0) waiters.splice(idx, 1);
                resolve();
            }, 2500);
            const wake = () => {
                clearTimeout(timer);
                resolve();
            };
            waiters.push(wake);
        });
    }

    activeContainers += 1;
    let released = false;
    const release = () => {
        if (released) return;
        released = true;
        activeContainers = Math.max(0, activeContainers - 1);
        drainWaiters();
    };
    if (process.env.DEBUG_HOST_SEMAPHORE === 'true') {
        console.log(`[host-semaphore] Acquired slot for ${label} (${activeContainers}/${HOST_MAX_CONTAINERS})`);
    }
    return { release, cancelled: false };
}
