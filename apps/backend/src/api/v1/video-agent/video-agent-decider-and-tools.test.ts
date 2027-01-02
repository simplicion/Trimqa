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
    const directorPlan = fs.readFileSync(path.join(sandboxDir, 'director-plan.mjs'), 'utf8');
    for (const ref of [
        'REQUEST.json',
        'toolPlan',
        'director_capabilities.json',
        'director-plan',
        'gsapTimeline.ts',
        'motionPrimitives.tsx',
        'shortcraftPrimitives.tsx',
    ]) {
        assert.ok(runJob.includes(ref), `run-job.sh missing reference to ${ref}`);
    }
    assert.ok(directorPlan.includes('CAPABILITIES.json'), 'director-plan.mjs missing reference to CAPABILITIES.json');

    // Verify GSAP timeline helper enforces deterministic frame-locked seeking without wall-clock RAF
    const gsapHelper = fs.readFileSync(
        path.join(sandboxDir, 'template-remotion', 'src', 'lib', 'gsapTimeline.ts'),
        'utf8'
    );
    assert.match(gsapHelper, /gsap\.timeline\(\{\s*paused:\s*true\s*\}\)/);
    assert.match(gsapHelper, /tl\.totalTime\(/);
    assert.match(gsapHelper, /tl\.kill\(\)/);

    // Verify sandbox video-skills/INDEX.md & video-skills/CAPABILITIES.json include all newly integrated tools & skills
    const skillsIndex = fs.readFileSync(path.join(sandboxDir, 'video-skills', 'INDEX.md'), 'utf8');
    const capsJson = JSON.parse(
        fs.readFileSync(path.join(sandboxDir, 'video-skills', 'CAPABILITIES.json'), 'utf8')
    );
    const capIds = new Set((capsJson.tools || []).map((t: any) => t.id));
    for (const capId of [
        'remotion',
        'ffmpeg',
        'tts_whisper',
        'auto_editor',
        'hyperframes',
        'openverse',
        'gsap',
        'shortcraft',
        'motionmaxxing',
    ]) {
        assert.ok(capIds.has(capId), `CAPABILITIES.json missing tool ${capId}`);
    }
    for (const skillSlug of [
        'base-autonomous-skill-router',
        'base-shortcraft-retention',
        'motionmaxxing-kinetic-polish',
        'gsap-deterministic-timelines',
        'hyperframes-callout-cards',
        'reel-silence-trim',
    ]) {
        assert.ok(skillsIndex.includes(skillSlug), `video-skills/INDEX.md missing ${skillSlug}`);
        assert.ok(
            fs.existsSync(path.join(sandboxDir, 'video-skills', `${skillSlug}.md`)),
            `Missing sandbox skill file ${skillSlug}.md`
        );
    }
});

test('Sandbox simulation: sfx-synth generates real 48kHz stereo WAV & HyperFrames overlay passes FFmpeg execution when installed', async () => {
    const repoRoot = findRepoRoot();
    const sfxCli = path.join(repoRoot, 'services', 'render-worker', 'sandbox', 'sfx-synth.mjs');
    const hfCli = path.join(repoRoot, 'services', 'render-worker', 'sandbox', 'hyperframes-cli.mjs');
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'trimqa_media_sim_'));

    try {
        // 1. Real sfx-synth WAV generation
        const wavPath = path.join(tmpDir, 'whoosh.wav');
        await execFileAsync('node', [sfxCli, '--preset', 'whoosh', '--duration', '0.6', '--out', wavPath]);
        assert.ok(fs.existsSync(wavPath), 'sfx-synth must write WAV file');
        const wavBuf = fs.readFileSync(wavPath);
        assert.equal(wavBuf.subarray(0, 4).toString('ascii'), 'RIFF');
        assert.equal(wavBuf.subarray(8, 12).toString('ascii'), 'WAVE');
        assert.ok(wavBuf.length > 100_000, 'Expected 48kHz stereo PCM WAV payload');

        // 1b. Live GSAP out-of-order frame evaluation parity check (mirrors gsapTimeline.ts)
        let gsapMod: any;
        try {
            gsapMod = await import('gsap');
        } catch {
            const { pathToFileURL } = await import('node:url');
            const sandboxGsapEntry = path.join(
                repoRoot,
                'services',
                'render-worker',
                'sandbox',
                'template-remotion',
                'node_modules',
                'gsap',
                'index.js'
            );
            gsapMod = await import(pathToFileURL(sandboxGsapEntry).href);
        }
        const gsap = gsapMod.default || gsapMod.gsap || gsapMod;
        const evalFrame = (frame: number, fps = 30) => {
            const state = { x: 100, scale: 0.5, opacity: 0 };
            const tl = gsap.timeline({ paused: true });
            tl.to(state, { x: 0, scale: 1, opacity: 1, duration: 0.5, ease: 'power3.out' }, 0);
            tl.totalTime(frame / fps, false);
            tl.kill();
            return { x: state.x, scale: state.scale, opacity: state.opacity };
        };
        assert.equal(evalFrame(0).opacity, 0);
        assert.deepEqual(evalFrame(15), { x: 0, scale: 1, opacity: 1 });
        assert.deepEqual(evalFrame(7), evalFrame(7));
        assert.ok(evalFrame(7).x > 0 && evalFrame(7).x < 100);

        // 2. Real HyperFrames PNG + FFmpeg overlay composition (runs when ffmpeg binary exists in PATH)
        const hfOut = await execFileAsync('node', [
            hfCli,
            '--template',
            'saas-callout',
            '--title',
            'Pipeline Verified',
            '--metric-value',
            '100%',
            '--out-dir',
            tmpDir,
            '--start',
            '0.1',
            '--duration',
            '0.8',
        ]);
        const card = JSON.parse(hfOut.stdout);
        assert.ok(card.pngPath && fs.existsSync(card.pngPath), 'HyperFrames CLI must rasterize companion PNG');
        assert.ok(card.filterComplexString.includes('.png'), 'filterComplexString should reference rasterized PNG');

        try {
            await execFileAsync('ffmpeg', ['-version']);
            const outMp4 = path.join(tmpDir, 'composed.mp4');
            const filter = String(card.filterComplexString)
                .replace('[in]', '[0:v]')
                .replace('[out]', '[vout]');
            await execFileAsync('ffmpeg', [
                '-y',
                '-f',
                'lavfi',
                '-i',
                'color=c=#FFFFFF:s=1080x1920:d=1.0:r=30',
                '-filter_complex',
                filter,
                '-map',
                '[vout]',
                '-c:v',
                'libx264',
                '-pix_fmt',
                'yuv420p',
                outMp4,
            ]);
            assert.ok(fs.existsSync(outMp4), 'FFmpeg must compose HyperFrames PNG overlay to MP4');
            assert.ok(fs.statSync(outMp4).size > 2000, 'Composed MP4 must be non-empty');
        } catch (err: any) {
            if (err?.code === 'ENOENT') {
                // Local environment without ffmpeg skips only the binary invocation while card assertions already ran
                return;
            }
            throw err;
        }
    } finally {
        fs.rmSync(tmpDir, { recursive: true, force: true });
    }
});

test('End-to-end tool routing: selectedTools -> toolPlan.skillSlugs -> resolved skills -> sandbox-runner materialization', async () => {
    const { resolveBuiltInSkillsForJob } = await import('./video-agent-skills-catalog');
    const plan = await decideToolsForVideoJob({
        prompt: 'Explain AI growth metrics with Hormozi counters, silence cuts, and viral countdown hook',
        inputMode: 'video',
        clipCount: 1,
        useStockImages: true,
        useBackgroundMusic: true,
        useSoundEffects: true,
        useVideoEffects: true,
    });
    assert.ok(plan.skillSlugs.length > 0);
    const { resolved } = resolveBuiltInSkillsForJob({
        prompt: `${plan.archetype}`,
        inputMode: 'video',
        useStockImages: true,
        useSoundEffects: true,
        useVideoEffects: true,
        extraSkillSlugs: plan.skillSlugs,
    });
    const resolvedSlugs = new Set(resolved.map((s) => s.slug));
    for (const slug of plan.skillSlugs) {
        assert.ok(resolvedSlugs.has(slug), `Decider skill slug ${slug} failed to resolve`);
    }
    for (const skill of resolved) {
        assert.ok(skill.slug && skill.name && skill.category);
        assert.ok(skill.instructionsMd.trim().length > 20, `Skill ${skill.slug} missing markdown instructions`);
    }

    const repoRoot = findRepoRoot();
    const runnerSrc = fs.readFileSync(path.join(repoRoot, 'services', 'render-worker', 'src', 'sandbox-runner.ts'), 'utf8');
    assert.match(runnerSrc, /skillsDir = path\.join\(workspaceDir, 'skills'\)/);
    assert.match(runnerSrc, /toolPlan: instructionsObj\.toolPlan \|\| null/);
    assert.match(runnerSrc, /skillsIndex: '\/workspace\/skills\/INDEX\.md'/);
});

test('Tool decider selects RBX engine, engineering cutaway, gl-html renderer, audio/QA suite and verifies sandbox assets on disk', async () => {
    const rbxPlan = buildDeterministicToolPlan({
        prompt: 'Create a Roblox blocky 3D Rule World story short with pause tightening and Urdu audio',
    });
    assert.equal(rbxPlan.archetype, 'cinematic_3d_physics');
    assert.ok(rbxPlan.selectedTools.includes('rbx_story_engine'));
    assert.ok(rbxPlan.selectedTools.includes('audio_qa_suite'));
    assert.ok(rbxPlan.skillSlugs.includes('3d-blocky-story-engine'));

    const engPlan = buildDeterministicToolPlan({
        prompt: '3D cutaway mechanism of a hydroelectric turbine with flow arrows, pipe animation, and window.frame(t) gl-html scene',
    });
    assert.ok(engPlan.selectedTools.includes('engineering_cutaway_3d'));
    assert.ok(engPlan.selectedTools.includes('gl_html_renderer'));

    const optOutPlan = buildDeterministicToolPlan({
        prompt: 'Simple 2D flat explainer mentioning Roblox and pipes, no 3D',
    });
    assert.equal(optOutPlan.respectOptOuts.allow3D, false);
    assert.equal(optOutPlan.selectedTools.includes('rbx_story_engine'), false);
    assert.equal(optOutPlan.selectedTools.includes('engineering_cutaway_3d'), false);
    assert.equal(optOutPlan.selectedTools.includes('gl_html_renderer'), false);

    const repoRoot = findRepoRoot();
    const sandboxRoot = path.join(repoRoot, 'services', 'render-worker', 'sandbox');
    assert.ok(fs.existsSync(path.join(sandboxRoot, '3d-assets', 'sailor.glb')));
    assert.ok(fs.existsSync(path.join(sandboxRoot, 'rbx-studio', 'package.json')));
    assert.ok(fs.existsSync(path.join(sandboxRoot, 'rbx-studio', 'remotion.config.ts')));
    assert.ok(fs.existsSync(path.join(sandboxRoot, 'template-remotion', 'src', 'lib', 'realStage.ts')));

    const credits = JSON.parse(fs.readFileSync(path.join(sandboxRoot, 'sfx-library', 'credits.json'), 'utf8'));
    assert.equal(Object.keys(credits).length, 28);
    for (const key of Object.keys(credits)) {
        assert.match(String(credits[key].licence), /(CC0|user's own sound pack)/i);
        assert.ok(fs.existsSync(path.join(sandboxRoot, 'sfx-library', `${key}.wav`)));
    }
});

test('AI Tool Decider routes blocky RBX stories, engineering cutaways, GL-HTML scenes & Urdu/SFX QA while honoring 2D opt-outs', () => {
    const rbxPlan = buildDeterministicToolPlan({
        prompt: 'Create a blocky Roblox Warning World story short in Urdu with tighten pauses',
        inputMode: 'script',
    });
    assert.equal(rbxPlan.archetype, 'cinematic_3d_physics');
    assert.ok(rbxPlan.selectedTools.includes('rbx_story_engine'));
    assert.ok(rbxPlan.selectedTools.includes('audio_qa_suite'));
    assert.ok(rbxPlan.skillSlugs.includes('3d-blocky-story-engine'));
    assert.ok(rbxPlan.skillSlugs.includes('audio-pacing-sfx-mastering'));

    const engPlan = buildDeterministicToolPlan({
        prompt: 'Build an interactive cutaway engine turbine with animated pipe flow arrows and rigged sailor.glb standing beside it',
        inputMode: 'script',
    });
    assert.equal(engPlan.archetype, 'cinematic_3d_physics');
    assert.ok(engPlan.selectedTools.includes('engineering_cutaway_3d'));
    assert.ok(engPlan.skillSlugs.includes('3d-engineering-cutaway-kit'));

    const glHtmlPlan = buildDeterministicToolPlan({
        prompt: 'Render a standalone Three.js HTML timeline exposing window.frame(t) with SRT captions via gl-html',
        inputMode: 'script',
    });
    assert.equal(glHtmlPlan.archetype, 'cinematic_3d_physics');
    assert.ok(glHtmlPlan.selectedTools.includes('gl_html_renderer'));
    assert.ok(glHtmlPlan.skillSlugs.includes('webgl-html-frame-renderer'));

    const optOut = buildDeterministicToolPlan({
        prompt: 'Simple 2D flat explainer about Roblox mechanics, no 3D please',
    });
    assert.equal(optOut.respectOptOuts.allow3D, false);
    assert.equal(optOut.selectedTools.includes('rbx_story_engine'), false);
    assert.equal(optOut.selectedTools.includes('engineering_cutaway_3d'), false);
    assert.equal(optOut.selectedTools.includes('gl_html_renderer'), false);

    // Scenic 3D ocean/lighthouse/storm + audio-less HTML loop routing and run-job.sh sync verification
    const oceanPlan = buildDeterministicToolPlan({
        prompt: 'A lonely lighthouse on a stormy sea with a paper boat riding ocean swells and lightning at night',
        inputMode: 'script',
    });
    assert.equal(oceanPlan.archetype, 'cinematic_3d_physics');
    assert.ok(oceanPlan.selectedTools.includes('threejs_r3f_postprocessing'));
    assert.ok(oceanPlan.skillSlugs.includes('3d-pbr-cinematic-engine'));
    assert.ok(oceanPlan.skillSlugs.includes('3d-world-realism-shaders'));
    assert.ok(oceanPlan.skillSlugs.includes('3d-cinematic-lookdev'));

    const audioLessHtmlPlan = buildDeterministicToolPlan({
        prompt: 'Create an audio-less Three.js loop of a glowing lighthouse in fog',
        inputMode: 'script',
    });
    assert.ok(audioLessHtmlPlan.selectedTools.includes('gl_html_renderer'));
    assert.ok(audioLessHtmlPlan.skillSlugs.includes('webgl-html-frame-renderer'));

    const repoRoot = findRepoRoot();
    const runJobSh = fs.readFileSync(path.join(repoRoot, 'services', 'render-worker', 'sandbox', 'run-job.sh'), 'utf8');
    assert.ok(runJobSh.includes('threeCinematicFx.ts'), 'run-job.sh must copy threeCinematicFx.ts alongside threeStage.ts on resumed/revised jobs');
    assert.ok(
        fs.existsSync(path.join(repoRoot, 'services', 'render-worker', 'sandbox', 'template-remotion', 'src', 'lib', 'threeCinematicFx.ts')),
        'threeCinematicFx.ts must exist in template-remotion/src/lib'
    );
});
