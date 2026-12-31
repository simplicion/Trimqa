import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import {
    BUILT_IN_VIDEO_SKILLS,
    SANDBOX_TOOL_CAPABILITIES,
    resolveBuiltInSkillsForJob,
} from './video-agent-skills-catalog';

test('built-in skills catalog has unique slugs and valid markdown instructions', () => {
    const slugs = new Set<string>();
    assert.ok(BUILT_IN_VIDEO_SKILLS.length >= 34, 'Expected expanded 2D/3D/physics/audio/CGI catalog');
    for (const s of BUILT_IN_VIDEO_SKILLS) {
        assert.ok(!slugs.has(s.slug), `Duplicate slug: ${s.slug}`);
        slugs.add(s.slug);
        assert.ok(s.name.length >= 3);
        assert.ok(s.description.length >= 10);
        assert.ok(s.instructionsMd.length >= 40, `Instructions too short for ${s.slug}`);
        assert.ok(Array.isArray(s.tags) && s.tags.length >= 1);
    }
});

test('includes 8 base building-block skills including autonomous router, Shortcraft retention, Voice Language Intelligence, and all 19 3D realism concepts', () => {
    const base = BUILT_IN_VIDEO_SKILLS.filter((s) => s.isBase);
    assert.equal(base.length, 8);
    assert.ok(base.some((s) => s.slug === 'base-autonomous-skill-router'));
    assert.ok(base.some((s) => s.slug === 'base-shortcraft-retention'));
    assert.ok(base.some((s) => s.slug === 'base-voice-language-intelligence'));
    assert.ok(BUILT_IN_VIDEO_SKILLS.some((s) => s.slug === 'reel-caption-sync-engine'));
    assert.ok(BUILT_IN_VIDEO_SKILLS.some((s) => s.source === 'video_editing'));
    assert.ok(BUILT_IN_VIDEO_SKILLS.some((s) => s.source === 'rahul_vidat'));
    assert.ok(BUILT_IN_VIDEO_SKILLS.some((s) => s.slug === 'reel-image2pipe-renderer'));

    const threeD = BUILT_IN_VIDEO_SKILLS.find((s) => s.slug === '3d-pbr-cinematic-engine');
    const worldRealism = BUILT_IN_VIDEO_SKILLS.find((s) => s.slug === '3d-world-realism-shaders');
    assert.ok(threeD && threeD.category === '3d_cgi');
    assert.ok(worldRealism && worldRealism.category === '3d_cgi');

    const combined3dMd = `${threeD.instructionsMd}\n${worldRealism.instructionsMd}`;
    for (const concept of [
        /Displacement Mapping/i,
        /Fractal/i,
        /Alpha Masking/i,
        /Procedural/i,
        /Normal/i,
        /Roughness/i,
        /PCFSoftShadowMap/i,
        /N8AO/i,
        /Reflector/i,
        /Flow Map/i,
        /Caustics/i,
        /Subsurface Scattering/i,
        /Fresnel Rim/i,
        /Volumetric/i,
        /Fire/i,
        /Bloom/i,
        /ACES/i,
    ]) {
        assert.match(combined3dMd, concept);
    }
});

test('semantic auto-selector automatically attaches matching 3D, physics, math, audio, and CGI skills from prompt alone', () => {
    const world = resolveBuiltInSkillsForJob({
        prompt: 'Build a realistic jungle cabin near reflective water with mist, fractal trees, physics boulders, and roaring fire SFX',
    });
    const slugs = new Set(world.resolved.map((s) => s.slug));
    assert.ok(slugs.has('base-autonomous-skill-router'));
    assert.ok(slugs.has('3d-pbr-cinematic-engine'));
    assert.ok(slugs.has('3d-world-realism-shaders'));
    assert.ok(slugs.has('r3f-postprocessing-pipeline'));
    assert.ok(slugs.has('rapier-physics-simulation'));
    assert.ok(slugs.has('tonejs-and-procedural-sfx'));

    const mathLottie = resolveBuiltInSkillsForJob({
        prompt: 'Create a Manim calculus theorem explainer with Lottie icon animations, MoviePy cuts, and Blender .glb badge',
    });
    const mSlugs = new Set(mathLottie.resolved.map((s) => s.slug));
    assert.ok(mSlugs.has('manim-math-and-geometry'));
    assert.ok(mSlugs.has('lottie-and-framer-motion'));
    assert.ok(mSlugs.has('moviepy-python-compositor'));
    assert.ok(mSlugs.has('blender-headless-cgi'));
});

test('exported /opt/video-skills disk catalog and CAPABILITIES.json are 100% in sync with BUILT_IN_VIDEO_SKILLS', () => {
    const dir = path.resolve(process.cwd(), '../../services/render-worker/sandbox/video-skills');
    const diskDir = fs.existsSync(dir)
        ? dir
        : path.resolve(process.cwd(), 'services/render-worker/sandbox/video-skills');
    assert.ok(fs.existsSync(path.join(diskDir, 'INDEX.md')), 'Missing exported INDEX.md');
    const cap = JSON.parse(fs.readFileSync(path.join(diskDir, 'CAPABILITIES.json'), 'utf8'));
    assert.equal(cap.totalSkills, BUILT_IN_VIDEO_SKILLS.length);
    assert.equal(cap.tools.length, SANDBOX_TOOL_CAPABILITIES.length);
    for (const toolId of [
        'remotion',
        'ffmpeg',
        'auto_editor',
        'gsap',
        'hyperframes',
        'openverse',
        'shortcraft',
        'motionmaxxing',
        'tts_whisper',
        'rbx_story_engine',
        'engineering_cutaway_3d',
        'gl_html_renderer',
        'audio_qa_suite',
    ]) {
        assert.ok(
            cap.tools.some((t: any) => t.id === toolId),
            `CAPABILITIES.json missing tool ${toolId}`
        );
    }

    const rbxAndEng = resolveBuiltInSkillsForJob({
        prompt: 'Create a blocky Roblox-style storyworld and a 3D cutaway pipe turbine with sailor.glb, tighten pauses, and verify final contact sheet',
    });
    const reSlugs = new Set(rbxAndEng.resolved.map((s) => s.slug));
    assert.ok(reSlugs.has('3d-blocky-story-engine'));
    assert.ok(reSlugs.has('3d-engineering-cutaway-kit'));
    assert.ok(reSlugs.has('audio-pacing-sfx-mastering'));
    assert.ok(reSlugs.has('visual-qa-and-contact-sheet'));
    const catalogSlugs = new Set(BUILT_IN_VIDEO_SKILLS.map((s) => s.slug));
    const diskSkillFiles = fs
        .readdirSync(diskDir)
        .filter((f) => f.endsWith('.md') && f !== 'INDEX.md')
        .map((f) => f.replace(/\.md$/, ''));
    for (const s of BUILT_IN_VIDEO_SKILLS) {
        assert.ok(fs.existsSync(path.join(diskDir, `${s.slug}.md`)), `Missing skill file ${s.slug}.md`);
    }
    for (const diskSlug of diskSkillFiles) {
        assert.ok(catalogSlugs.has(diskSlug), `Orphan skill markdown on disk missing from catalog: ${diskSlug}.md`);
    }
    for (const tool of SANDBOX_TOOL_CAPABILITIES) {
        for (const rec of tool.recommendedSkills) {
            assert.ok(
                catalogSlugs.has(rec),
                `Tool "${tool.id}" references missing skill slug "${rec}" in recommendedSkills`
            );
        }
    }
});

test('auto-attaches media-upscale-voice-beauty when enhanceMedia is enabled and omits when disabled', () => {
    const enabled = resolveBuiltInSkillsForJob({ prompt: 'Create a 2D explainer video' });
    assert.ok(enabled.resolved.some((s) => s.slug === 'media-upscale-voice-beauty'));

    const disabled = resolveBuiltInSkillsForJob({ prompt: 'Create a 2D explainer video', enhanceMedia: false });
    assert.equal(disabled.resolved.some((s) => s.slug === 'media-upscale-voice-beauty'), false);
});

test('auto-attaches newly added RBX blocky 3D, engineering cutaway, HTML WebGL, and audio/QA skills cleanly and respects simplicity opt-out', () => {
    const rbx = resolveBuiltInSkillsForJob({ prompt: 'Create a Roblox blocky storyworld video with rule world suspense' });
    assert.ok(rbx.resolved.some((s) => s.slug === '3d-blocky-story-engine'));

    const eng = resolveBuiltInSkillsForJob({ prompt: 'Build a 3D turbine engineering cutaway with animated pipes and flow arrows using sailor.glb' });
    assert.ok(eng.resolved.some((s) => s.slug === '3d-engineering-cutaway-kit'));

    const glHtml = resolveBuiltInSkillsForJob({ prompt: 'Render a standalone Three.js index.html window.frame(t) scene via gl-html-render with libass SRT' });
    assert.ok(glHtml.resolved.some((s) => s.slug === 'webgl-html-frame-renderer'));

    const audioQa = resolveBuiltInSkillsForJob({ prompt: 'Generate Urdu voiceover, tighten pauses, mix SFX from sfx-library, and run qa-score + verify-final' });
    assert.ok(audioQa.resolved.some((s) => s.slug === 'audio-pacing-sfx-mastering'));
    assert.ok(audioQa.resolved.some((s) => s.slug === 'visual-qa-and-contact-sheet'));

    const optOut = resolveBuiltInSkillsForJob({ prompt: 'Simple 2D flat explainer about a Roblox pipe mechanism, no 3D' });
    assert.equal(optOut.resolved.some((s) => s.slug === '3d-blocky-story-engine'), false);
    assert.equal(optOut.resolved.some((s) => s.slug === '3d-engineering-cutaway-kit'), false);
});
