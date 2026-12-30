import assert from 'node:assert/strict';
import test from 'node:test';
import {
    acquireHostContainerSlot,
    computeAutoHostContainerLimit,
    getHostContainerStatus,
} from './host-container-semaphore';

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
