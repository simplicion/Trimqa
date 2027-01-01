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

test('setFastLaneDemand tracks sources independently without clobbering', async () => {
    setFastLaneDemand(true, 'carousel');
    setFastLaneDemand(true, 'character');
    setFastLaneDemand(false, 'character');
    const held: Array<{ release: () => void }> = [];
    try {
        const status = getHostContainerStatus();
        assert.equal(status.fastReserve, HOST_FAST_LANE_SLOTS);
        if (status.max >= 3 && status.fastReserve >= 1) {
            for (let i = 0; i < status.max - status.fastReserve; i++) {
                held.push(await acquireHostContainerSlot(`heavy-src-${i}`, undefined, 'heavy'));
            }
            // Even though 'character' cleared its flag, 'carousel' demand MUST remain active!
            assert.equal(hasHostContainerHeadroom('heavy'), false);
            assert.equal(hasHostContainerHeadroom('fast'), true);
            setFastLaneDemand(false, 'carousel');
            assert.equal(hasHostContainerHeadroom('heavy'), true);
        }
    } finally {
        for (const h of held) h.release();
        setFastLaneDemand(false, 'carousel');
        setFastLaneDemand(false, 'character');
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

test('RAM budget prevents 2nd heavy 3D container (3800m) from colliding on an 8GB host while allowing overflow to queue cleanly', async () => {
    const simulated8GbBytes = 7941 * 1024 * 1024;
    // Budget on 7941 MB host with 1400 MB reserve is 6541 MB
    assert.equal(hasHostContainerHeadroom('heavy', 3800, simulated8GbBytes), true);
    const first3d = await acquireHostContainerSlot('3d-job-1', undefined, 'heavy', 3800);
    try {
        // 3800 + 3800 = 7600 MB > 6541 MB -> 2nd 3D job MUST wait in queue instead of OOMing!
        assert.equal(hasHostContainerHeadroom('heavy', 3800, simulated8GbBytes), false);
        // If capacity >= 2, a lightweight fast job (2500m) only uses 3800 + 2500 = 6300 <= 6541 MB
        if (getHostContainerStatus().max >= 2) {
            assert.equal(hasHostContainerHeadroom('fast', 2500, simulated8GbBytes), true);
        }
    } finally {
        first3d.release();
        assert.equal(getHostContainerStatus().reservedMemoryMb, 0);
    }
});
