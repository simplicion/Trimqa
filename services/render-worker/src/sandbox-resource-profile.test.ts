import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { ensurePersistentWebpackCacheDir, resolveSandboxResourceProfile, runIsolatedRenderJob, SandboxRenderError } from './sandbox-runner';

test('resolveSandboxResourceProfile gives 2D jobs 2800m/2 CPUs and heavy 3D jobs 3800m/3 CPUs on 4-core 8GB nodes', () => {
    const p2d = resolveSandboxResourceProfile({
        prompt: 'Explain SaaS onboarding in 5 kinetic cards',
        instructions: { stylePreset: 'clean_light', toolPlan: { archetype: 'saas_bento_explainer', selectedTools: ['remotion', 'gsap'] } },
        cpuCount: 4,
        totalMemBytes: 8_000_000_000,
        env: {},
    });
    assert.equal(p2d.workloadClass, '2d');
    assert.equal(p2d.memory, '2800m');
    assert.equal(p2d.cpus, '2');

    const p3d = resolveSandboxResourceProfile({
        prompt: 'Build a realistic 3D turbine cutaway with metallic shaders',
        instructions: { stylePreset: '3d_studio', toolPlan: { archetype: 'cinematic_3d_physics', selectedTools: ['blender', 'threejs_r3f_postprocessing'] } },
        cpuCount: 4,
        totalMemBytes: 8_000_000_000,
        env: {},
    });
    assert.equal(p3d.workloadClass, '3d');
    assert.equal(p3d.memory, '3800m');
    assert.equal(p3d.cpus, '3');
});

test('resolveSandboxResourceProfile honors explicit overrides and simplicity 2D override', () => {
    const simple = resolveSandboxResourceProfile({
        prompt: 'Explain 3D printing concepts in a simple 2d flat text only video',
        instructions: {},
        cpuCount: 4,
        totalMemBytes: 8_000_000_000,
        env: {},
    });
    assert.equal(simple.workloadClass, '2d');
    assert.equal(simple.memory, '2800m');

    const custom = resolveSandboxResourceProfile({
        prompt: 'Any 3d scene',
        instructions: {},
        cpuCount: 4,
        totalMemBytes: 8_000_000_000,
        env: { RENDER_SANDBOX_MEMORY: '4500m', RENDER_SANDBOX_CPUS: '3' },
    });
    assert.equal(custom.memory, '4500m');
    assert.equal(custom.cpus, '3');
});

test('ensurePersistentWebpackCacheDir creates dir and prunes oldest entries above limit', () => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'trimqa-wp-test-'));
    try {
        const oldFile = path.join(tmp, 'old.bin');
        const newFile = path.join(tmp, 'new.bin');
        fs.writeFileSync(oldFile, Buffer.alloc(1024));
        const past = new Date(Date.now() - 60_000);
        fs.utimesSync(oldFile, past, past);
        fs.writeFileSync(newFile, Buffer.alloc(1024));

        const dir = ensurePersistentWebpackCacheDir(tmp, 1500);
        assert.equal(dir, tmp);
        assert.equal(fs.existsSync(oldFile), false, 'oldest cache entry pruned above maxBytes');
        assert.equal(fs.existsSync(newFile), true, 'newest cache entry preserved');
    } finally {
        fs.rmSync(tmp, { recursive: true, force: true });
    }
});

test('runIsolatedRenderJob blocks caption_editor jobs from entering the Cloud CLI Sandbox', async () => {
    await assert.rejects(
        () =>
            runIsolatedRenderJob({
                job: {
                    id: 'j_cap_1',
                    userId: 'u_1',
                    provider: 'antigravity',
                    prompt: 'caption edit',
                    instructions: { jobType: 'caption_editor' },
                } as any,
                account: null,
            }),
        (err: unknown) => err instanceof SandboxRenderError && err.message.includes('CAPTION_EDITOR_ON_DEVICE_ONLY'),
    );
});
