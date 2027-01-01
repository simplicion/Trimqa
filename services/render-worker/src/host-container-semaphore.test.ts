import assert from 'node:assert/strict';
import test from 'node:test';
import {
    HOST_FAST_LANE_SLOTS,
    acquireHostContainerSlot,
    computeAutoHostContainerLimit,
    getHostContainerStatus,
    hasHostContainerHeadroom,
    setFastLaneDemand,
} from './host-container-semaphore';

test('Fast-Lane demand reserves 1 slot from heavy 3D/2D jobs when capacity >= 3', async () => {
    setFastLaneDemand(true);
    try {
        const status = getHostContainerStatus();
        if (status.max >= 3 && HOST_FAST_LANE_SLOTS >= 1) {
            const heavySlots = [];
            for (let i = 0; i < status.max - HOST_FAST_LANE_SLOTS; i++) {
                heavySlots.push(await acquireHostContainerSlot(`heavy-${i}`, undefined, 'heavy'));
            }
            assert.equal(hasHostContainerHeadroom('heavy'), false);
            assert.equal(hasHostContainerHeadroom('fast'), true);
            const fastSlot = await acquireHostContainerSlot('fast-carousel', undefined, 'fast');
            assert.equal(fastSlot.cancelled, false);
            fastSlot.release();
            for (const h of heavySlots) h.release();
        } else {
            assert.equal(hasHostContainerHeadroom('fast'), true);
        }
    } finally {
        setFastLaneDemand(false);
    }
});

test('computeAutoHostContainerLimit scales with CPU/RAM tiers safely', () => {
    assert.equal(computeAutoHostContainerLimit(2, 3_900_000_000), 1);
    assert.equal(computeAutoHostContainerLimit(4, 8_000_000_000), 2);
    assert.equal(computeAutoHostContainerLimit(8, 16_000_000_000), 4);
});

test('acquireHostContainerSlot serializes past HOST_MAX_CONTAINERS and respects cancellation', async () => {
    const initialMax = getHostContainerStatus().max;
    const held: Array<{ release: () => void }> = [];

    for (let i = 0; i < initialMax; i++) {
        const s = await acquireHostContainerSlot(`job-${i}`);
        assert.equal(s.cancelled, false);
        held.push(s);
    }
    assert.equal(getHostContainerStatus().active, initialMax);

    let nextAcquired = false;
    const waitingPromise = acquireHostContainerSlot('job-queued').then((slot) => {
        nextAcquired = true;
        return slot;
    });

    const cancelledPromise = acquireHostContainerSlot('job-cancelled', async () => true);

    await new Promise((r) => setTimeout(r, 40));
    assert.equal(nextAcquired, false);

    const cancelledSlot = await cancelledPromise;
    assert.equal(cancelledSlot.cancelled, true);

    held[0].release();
    const acquiredSlot = await waitingPromise;
    assert.equal(acquiredSlot.cancelled, false);
    assert.equal(getHostContainerStatus().active, initialMax);

    acquiredSlot.release();
    for (let i = 1; i < held.length; i++) {
        held[i].release();
    }
    assert.equal(getHostContainerStatus().active, 0);
});
