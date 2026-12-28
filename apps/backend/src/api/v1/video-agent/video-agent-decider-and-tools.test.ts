import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { test } from 'node:test';

import {
    classifyVideoArchetype,
    buildDeterministicToolPlan,
    decideToolsForVideoJob,
} from './video-agent-tool-decider';

const execFileAsync = promisify(execFile);

function findRepoRoot(): string {
    let dir = process.cwd();
    for (let i = 0; i < 6; i++) {
        if (fs.existsSync(path.join(dir, 'services', 'render-worker', 'sandbox'))) {
            return dir;
        }
        dir = path.dirname(dir);
    }
    throw new Error('Could not locate repo root from ' + process.cwd());
}

test('AI Tool Decider classifies all 6 video archetypes and selects only demanded tools', async () => {
    // 1) Talking-head clip -> FFmpeg + Auto-Editor + HyperFrames + Shortcraft + Whisper (keepOriginalAudio)
    const talking = buildDeterministicToolPlan({
        prompt: 'Polish my uploaded camera vlog with tight jump cuts and stat cards',
        inputMode: 'video',
        clipCount: 2,
    });
    assert.equal(talking.archetype, 'talking_head_reel');
    assert.equal(talking.respectOptOuts.keepOriginalAudio, true);
    assert.ok(talking.selectedTools.includes('auto_editor'));
    assert.ok(talking.selectedTools.includes('ffmpeg'));
    assert.ok(talking.selectedTools.includes('hyperframes'));
    assert.ok(talking.selectedTools.includes('shortcraft'));
    assert.ok(talking.skillSlugs.includes('reel-silence-trim'));

    // 2) SaaS bento explainer -> Remotion + GSAP + Motionmaxxing + Lottie + Piper/Whisper
    const saas = buildDeterministicToolPlan({
        prompt: 'Create a bright white Bento SaaS dashboard explainer showing automated CRM bookings',
        inputMode: 'script',
    });
    assert.equal(saas.archetype, 'saas_bento_explainer');
    assert.ok(saas.selectedTools.includes('gsap'));
    assert.ok(saas.selectedTools.includes('motionmaxxing'));
    assert.ok(saas.selectedTools.includes('remotion'));
    assert.ok(saas.skillSlugs.includes('gsap-deterministic-timelines'));
    assert.ok(saas.skillSlugs.includes('motionmaxxing-kinetic-polish'));
    assert.ok(saas.skillSlugs.includes('bento-ui-saas-explainer'));

    // 3) Documentary B-roll montage -> Openverse + MoviePy + HyperFrames + FFmpeg
    const doc = buildDeterministicToolPlan({
        prompt: 'Tell the 45-second documentary history of solar batteries with archival photos',
        inputMode: 'script',
    });
    assert.equal(doc.archetype, 'documentary_broll_montage');
    assert.ok(doc.selectedTools.includes('openverse'));
    assert.ok(doc.selectedTools.includes('moviepy'));
    assert.ok(doc.selectedTools.includes('hyperframes'));

    // 4) 3D physics cinematic world -> Three.js + Rapier3D + Blender + SFX
    const threeD = buildDeterministicToolPlan({
        prompt: 'Build a realistic 3D canyon scene with falling boulders and water caustics',
        inputMode: 'script',
        stylePreset: '3d_studio',
    });
    assert.equal(threeD.archetype, 'cinematic_3d_physics');
    assert.ok(threeD.selectedTools.includes('threejs_r3f_postprocessing'));
    assert.ok(threeD.selectedTools.includes('rapier3d'));
    assert.ok(threeD.selectedTools.includes('blender'));

    // 5) Math proof explainer -> Manim + Remotion + GSAP
    const math = buildDeterministicToolPlan({
        prompt: 'Explain Euler identity and calculus derivatives like 3Blue1Brown',
        inputMode: 'script',
    });
    assert.equal(math.archetype, 'math_proof_explainer');
    assert.ok(math.selectedTools.includes('manim'));

    // 6) Viral short story -> Shortcraft + Motionmaxxing + HyperFrames
    assert.equal(classifyVideoArchetype({ prompt: '3 morning habits changing my focus' }), 'viral_short_story');

    // Explicit opt-out override ("simple 2d", enhanceMedia: false) prevents heavy 3D/upscale bloat
    const simpleOptOut = buildDeterministicToolPlan({
        prompt: 'Simple 2D flat explainer about falling dominoes, no 3D please',
        enhanceMedia: false,
        useStockImages: false,
    });
    assert.equal(simpleOptOut.respectOptOuts.allow3D, false);
    assert.equal(simpleOptOut.respectOptOuts.allowEnhanceMedia, false);
    assert.equal(simpleOptOut.selectedTools.includes('threejs_r3f_postprocessing'), false);
    assert.equal(simpleOptOut.selectedTools.includes('enhance_upscale'), false);
});

test('AI Tool Decider refines selections via LLM when API key present without violating simplicity opt-out', async () => {
    const origKey = process.env.OPENAI_API_KEY;
    process.env.OPENAI_API_KEY = 'sk-test-decider';
    try {
        const plan = await decideToolsForVideoJob(
            {
                prompt: 'Simple 2D flat explainer comparing manual work vs Trimqa',
                inputMode: 'script',
            },
            {
                fetchImpl: async () =>
                    new Response(
                        JSON.stringify({
                            choices: [
                                {
                                    message: {
                                        content: JSON.stringify({
                                            additionalTools: ['hyperframes', 'threejs_r3f_postprocessing'],
                                            rationale: 'Added HyperFrames split-comparison card for clean contrast.',
                                        }),
                                    },
                                },
                            ],
                        }),
                        { status: 200, headers: { 'Content-Type': 'application/json' } }
                    ),
            }
        );
        assert.equal(plan.decidedBy, 'ai_refined');
        assert.ok(plan.selectedTools.includes('hyperframes'));
        assert.ok(plan.skillSlugs.includes('hyperframes-callout-cards'));
        // 3D suggestion from LLM must be filtered out because prompt said "Simple 2D flat"
        assert.equal(plan.selectedTools.includes('threejs_r3f_postprocessing'), false);
    } finally {
        if (origKey === undefined) delete process.env.OPENAI_API_KEY;
        else process.env.OPENAI_API_KEY = origKey;
    }
});

test('Sandbox simulation: HyperFrames CLI generates valid SVG cards & FFmpeg overlay filters across templates', async () => {
    const repoRoot = findRepoRoot();
    const cliPath = path.join(repoRoot, 'services', 'render-worker', 'sandbox', 'hyperframes-cli.mjs');
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'trimqa_hf_sim_'));
    try {
        for (const tpl of ['hormozi-counter', 'vox-explainer', 'saas-callout', 'split-comparison']) {
            const { stdout } = await execFileAsync('node', [
                cliPath,
                '--template',
                tpl,
                '--title',
                '3X Watch Time',
                '--subtitle',
                'Verified Retention Metric',
                '--metric-value',
                '+310%',
                '--tag',
                'GROWTH',
                '--out-dir',
                tmpDir,
                '--start',
                '1.5',
                '--duration',
                '4.0',
            ]);
            const parsed = JSON.parse(stdout);
            assert.equal(parsed.templateId, tpl);
            assert.ok(fs.existsSync(parsed.svgPath), `Missing SVG output for ${tpl}`);
            const svgText = fs.readFileSync(parsed.svgPath, 'utf8');
            assert.match(svgText, /<svg\b/);
            assert.match(svgText, /3X Watch Time/);
            assert.match(parsed.filterComplexString, /overlay=x='/);
            assert.match(parsed.filterComplexString, /enable='between\(t,1\.5,5\.5\)'/);
        }
    } finally {
        fs.rmSync(tmpDir, { recursive: true, force: true });
    }
});

test('Sandbox simulation: Openverse CLI fetches commercial CC0/CC-BY media & skips NC assets cleanly', async () => {
    const repoRoot = findRepoRoot();
    const ovPath = path.join(repoRoot, 'services', 'render-worker', 'sandbox', 'openverse-fetch.mjs');
    const ovMod = await import('file://' + ovPath.replace(/\\/g, '/'));
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'trimqa_ov_sim_'));
    try {
        const fakeApiPayload = {
            results: [
                {
                    id: 'ov_cc_nc_skip',
                    title: 'Blocked NonCommercial Image',
                    url: 'https://cdn.example.com/blocked.jpg',
                    license: 'by-nc',
                    creator: 'Artist A',
                },
                {
                    id: 'ov_cc0_ok',
                    title: 'Solar Desert Array',
                    url: 'https://cdn.example.com/solar.jpg',
                    thumbnail: 'https://cdn.example.com/solar_thumb.jpg',
                    license: 'cc0',
                    creator: 'Photo B',
                    width: 1280,
                    height: 720,
                },
            ],
        };

        const fakeBytes = Buffer.alloc(1024, 0x41);
        const result = await ovMod.fetchOpenverseAssets({
            kind: 'image',
            query: 'solar desert',
            limit: 3,
            outDir: tmpDir,
            fetchImpl: async (url: string) => {
                if (url.includes('api.openverse.org')) {
                    return new Response(JSON.stringify(fakeApiPayload), { status: 200 });
                }
                return new Response(fakeBytes, { status: 200 });
            },
        });

        assert.equal(result.count, 1);
        assert.equal(result.items[0].id, 'openverse_ov_cc0_ok');
        assert.equal(result.items[0].creditRequired, false);
        assert.ok(fs.existsSync(result.manifestPath));
        assert.ok(fs.existsSync(result.items[0].localPath));
    } finally {
        fs.rmSync(tmpDir, { recursive: true, force: true });
    }
});

test('Sandbox simulation: Remotion templates, Dockerfile.sandbox wrappers, & run-job.sh wire all 9 tools consistently', () => {
    const repoRoot = findRepoRoot();
    const sandboxDir = path.join(repoRoot, 'services', 'render-worker', 'sandbox');

    const pkg = JSON.parse(fs.readFileSync(path.join(sandboxDir, 'template-remotion', 'package.json'), 'utf8'));
    assert.ok(pkg.dependencies.gsap, 'gsap must be preinstalled in template-remotion');
    assert.ok(pkg.dependencies.remotion, 'remotion must be preinstalled in template-remotion');

    for (const helper of [
        'gsapTimeline.ts',
        'motionPrimitives.tsx',
        'shortcraftPrimitives.tsx',
        'threeStage.ts',
        'rapierRig.ts',
        'SpeakingCharacter.tsx',
    ]) {
        assert.ok(
            fs.existsSync(path.join(sandboxDir, 'template-remotion', 'src', 'lib', helper)),
            `Missing template-remotion helper ${helper}`
        );
    }

    const dockerfile = fs.readFileSync(path.join(sandboxDir, 'Dockerfile.sandbox'), 'utf8');
    for (const bin of [
        'ffmpeg',
        'auto-editor',
        'hyperframe-render',
        'openverse-fetch',
        'piper',
        'manim',
        'blender',
        'sfx-synth',
    ]) {
        assert.ok(dockerfile.includes(bin), `Dockerfile.sandbox missing tool ${bin}`);
    }

    const runJob = fs.readFileSync(path.join(sandboxDir, 'run-job.sh'), 'utf8');
    for (const ref of [
        'REQUEST.json',
        'toolPlan',
        'CAPABILITIES.json',
        'gsapTimeline.ts',
        'motionPrimitives.tsx',
        'shortcraftPrimitives.tsx',
    ]) {
        assert.ok(runJob.includes(ref), `run-job.sh missing reference to ${ref}`);
    }
});
