/**
 * Phase 5 Quantitative Simulation & Verification Suite for:
 *   - Compiled @trimqa/runtime starter footprint & 3D-shim isolation
 *   - Official Templates catalog <-> sandbox base Layer 1 sync
 *   - Cold vs Warm Capsule Agent prompt budgets (bytes & tokens)
 *   - Private Per-(userId, templateId) Capsule R2 key isolation & 5 GB LRU eviction
 *   - Phase 1 Script Pre-Flight & Phase 1.5 Surgical Director across 3 Modes x 3 Tiers
 *   - Real FFmpeg + Python normal-fast-render.py multi-mode simulation (Video, Audio, Script)
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';
import { pathToFileURL } from 'node:url';

import {
    MAX_CAPSULE_CACHE_BYTES,
    buildExpectedCapsuleR2Key,
    ensurePersistentCapsuleCacheDir,
    pruneCapsuleCacheLru,
    resolveDefaultCapsuleCacheDir,
} from './sandbox-runner.js';
import {
    OFFICIAL_TEMPLATES,
    buildOfficialPreviewR2Keys,
    toPublicOfficialTemplate,
} from '../../../apps/backend/src/api/v1/video-agent/official-templates-catalog.js';
import { decideToolsForVideoJob } from '../../../apps/backend/src/api/v1/video-agent/video-agent-tool-decider.js';

const REPO_ROOT = path.resolve(import.meta.dirname, '..', '..', '..');
const SANDBOX_DIR = path.join(REPO_ROOT, 'services', 'render-worker', 'sandbox');
const DIRECTOR_PATH = path.join(SANDBOX_DIR, 'director-plan.mjs');
const FAST_RENDER_PATH = path.join(SANDBOX_DIR, 'normal-fast-render.py');
const COMPILE_RUNTIME_PATH = path.join(SANDBOX_DIR, 'compile-runtime.mjs');
const CAPABILITIES_PATH = path.join(SANDBOX_DIR, 'video-skills', 'CAPABILITIES.json');

type DirectorMod = {
    extractExplicitNarrationScript: (prompt: string, explicit?: string) => string | null;
    buildTimeLockedBeatSheet: (opts: any) => Array<Record<string, any>>;
    buildSurgicalDirectorPlan: (opts: any) => {
        directorPlan: Record<string, any>;
        tierCapabilities: { renderMode: string; tools: Array<Record<string, any>> };
    };
    buildLeanAgentPrompt: (opts: any) => string;
};

let directorModPromise: Promise<DirectorMod> | null = null;
function loadDirector(): Promise<DirectorMod> {
    if (!directorModPromise) {
        directorModPromise = import(pathToFileURL(DIRECTOR_PATH).href) as Promise<DirectorMod>;
    }
    return directorModPromise;
}

function commandExists(bin: string): boolean {
    try {
        execFileSync(bin, ['-version'], { stdio: 'ignore' });
        return true;
    } catch {
        return false;
    }
}

function resolvePythonBin(): string | null {
    for (const cand of ['python3', 'python', 'py']) {
        try {
            const args = cand === 'py' ? ['-3', '--version'] : ['--version'];
            execFileSync(cand, args, { stdio: 'ignore' });
            return cand;
        } catch {}
    }
    return null;
}

test('Phase 5.1 — Compiled @trimqa/runtime footprint & Layer 1 Official Template parity', async () => {
    const compileSrc = fs.readFileSync(COMPILE_RUNTIME_PATH, 'utf8');
    assert.ok(compileSrc.includes('BARREL_STEMS'), 'compile-runtime.mjs must export barrel entrypoints');
    assert.ok(compileSrc.includes('"@trimqa/runtime"') || compileSrc.includes("'@trimqa/runtime'") || compileSrc.includes('"."'),
        'compile-runtime.mjs must expose "." root package export');
    assert.ok(compileSrc.includes('./*'), 'compile-runtime.mjs must expose subpath exports for 3D & helper stems');
    for (const stem of [
        'captionTemplates',
        'proTemplatesCatalog',
        'gsapTimeline',
        'motionPrimitives',
        'shortcraftPrimitives',
        'HyperFrameCards',
        'SpeakingCharacter',
    ]) {
        assert.ok(compileSrc.includes(stem), `BARREL_STEMS missing expected 2D runtime stem: ${stem}`);
    }
    // 3D modules live compiled in src/lib/ (re-exported only inside 3D sandboxes) and exposed via subpath './*'
    for (const stem3d of ['threeStage.ts', 'threeCinematicFx.ts', 'realStage.ts', 'rapierRig.ts']) {
        assert.ok(
            fs.existsSync(path.join(SANDBOX_DIR, 'template-remotion', 'src', 'lib', stem3d)),
            `Missing compiled 3D runtime source module: ${stem3d}`,
        );
    }

    // Verify starter workspace core files (outside src/lib & CaptionEditorComp) are super-lean (< 200 lines total)
    const starterSrcDir = path.join(SANDBOX_DIR, 'template-remotion', 'src');
    const coreFiles = fs
        .readdirSync(starterSrcDir, { withFileTypes: true })
        .filter((d) => d.isFile() && /\.(ts|tsx)$/.test(d.name) && d.name !== 'CaptionEditorComp.tsx');
    let totalCoreLines = 0;
    for (const f of coreFiles) {
        const content = fs.readFileSync(path.join(starterSrcDir, f.name), 'utf8');
        totalCoreLines += content.split(/\r?\n/).length;
    }
    assert.ok(totalCoreLines < 200, `Expected slim core starter workspace < 200 lines, got ${totalCoreLines}`);

    // Verify Root.tsx does NOT import deleted CaptionEditorComp (split into CaptionEditorRoot.tsx)
    const rootTsx = fs.readFileSync(path.join(starterSrcDir, 'Root.tsx'), 'utf8');
    assert.ok(!rootTsx.includes('CaptionEditorComp'), 'Root.tsx must not statically import CaptionEditorComp');
    assert.ok(fs.existsSync(path.join(starterSrcDir, 'CaptionEditorRoot.tsx')));
    assert.ok(fs.existsSync(path.join(starterSrcDir, 'caption-editor-index.ts')));

    // Verify run-job.sh evicts 3D shims on normal/2d, deletes CaptionEditorRoot/Comp on AI Studio jobs,
    // AND does not gate template seeding behind `! -f /workspace/project/package.json` (P0 Warm Capsule fix)
    const runJobSh = fs.readFileSync(path.join(SANDBOX_DIR, 'run-job.sh'), 'utf8');
    assert.ok(runJobSh.includes('threeStage.ts') && runJobSh.includes('threeCinematicFx.ts') && runJobSh.includes('rapierRig.ts'));
    assert.ok(runJobSh.includes('CaptionEditorComp.tsx') && runJobSh.includes('CaptionEditorRoot.tsx'));
    assert.ok(!runJobSh.includes('if [ ! -f /workspace/project/package.json ]'), 'Warm capsule package.json must never block cp -rn starter seeding');
    assert.ok(runJobSh.includes('--force-cli'), 'Fallback from normal-fast-render must invoke director-plan --force-cli');

    // Verify all 11 Official Templates have Layer 1 base folders + R2 preview media keys
    assert.equal(OFFICIAL_TEMPLATES.length, 11);
    for (const tpl of OFFICIAL_TEMPLATES) {
        const dir = path.join(SANDBOX_DIR, 'official-templates', tpl.slug);
        assert.ok(fs.existsSync(path.join(dir, 'TEMPLATE.md')), `Missing TEMPLATE.md for ${tpl.slug}`);
        assert.ok(fs.existsSync(path.join(dir, 'src', 'theme.tokens.ts')), `Missing theme.tokens.ts for ${tpl.slug}`);
        const keys = buildOfficialPreviewR2Keys(tpl.slug);
        assert.ok(keys.videoKey.startsWith('official-templates/'));
        assert.ok(keys.thumbKey.startsWith('official-templates/'));
        const pub = toPublicOfficialTemplate(tpl);
        assert.ok(pub.previewVideoUrl && pub.previewVideoUrl.includes(tpl.slug));
        assert.ok(pub.previewThumbUrl && pub.previewThumbUrl.includes(tpl.slug));
    }
});

test('Phase 5.2 — Prompt byte/token budget (Cold <= 3.5 KB, Warm Capsule <= 1.6 KB) vs 21 KB baseline', async () => {
    const director = await loadDirector();
    const capabilitiesJson = JSON.parse(fs.readFileSync(CAPABILITIES_PATH, 'utf8'));

    const existingSkillFiles = new Set([
        '/opt/video-skills/reel-caption-sync-engine.md',
        '/opt/video-skills/2d-animation.md',
        '/opt/video-skills/gsap-deterministic-timelines.md',
        '/opt/video-skills/3d-pbr-cinematic-engine.md',
        '/opt/video-skills/rapier-physics-rig.md',
    ]);

    const captions = {
        duration: 18.4,
        words: [
            { word: 'Stop', start: 0.0, end: 0.25 },
            { word: 'writing', start: 0.26, end: 0.62 },
            { word: '21KB', start: 0.63, end: 1.02 },
            { word: 'prompts.', start: 1.03, end: 1.45 },
            { word: 'Templates', start: 2.5, end: 3.1 },
            { word: 'give', start: 3.12, end: 3.35 },
            { word: '4x', start: 3.36, end: 3.7 },
            { word: 'speed.', start: 3.71, end: 4.2 },
        ],
    };

    for (const renderMode of ['normal', '2d', '3d'] as const) {
        const coldReq = {
            prompt: 'Show why 4x faster creator workflows beat monolithic prompts.',
            styleGuide: '/workspace/style/STYLE.md',
            instructions: {
                renderMode,
                inputMode: 'script',
                aspectRatio: '9:16',
                useBrandIdentity: true,
                useStockImages: true,
                useBackgroundMusic: true,
                toolPlan: {
                    selectedTools:
                        renderMode === '3d'
                            ? ['remotion', 'threejs_r3f_postprocessing', 'rapier3d', 'gsap']
                            : ['remotion', 'gsap', 'hyperframes', 'blender', 'rapier3d'],
                    skillSlugs: [
                        'reel-caption-sync-engine',
                        '2d-animation',
                        'gsap-deterministic-timelines',
                        '3d-pbr-cinematic-engine',
                        'rapier-physics-rig',
                    ],
                },
            },
        };

        const coldPlan = director.buildSurgicalDirectorPlan({
            request: coldReq,
            capabilitiesJson,
            hasCaptions: true,
            captions,
            durationSec: 18.4,
            hasTemplateMemory: false,
            existingSkillFiles,
        });

        // Guarantee 3D tools & 3D skills never leak into normal or 2d
        const toolIds = new Set(coldPlan.tierCapabilities.tools.map((t) => String(t.id)));
        if (renderMode !== '3d') {
            assert.ok(!toolIds.has('threejs_r3f_postprocessing'), `3D capability leaked into ${renderMode}`);
            assert.ok(!toolIds.has('blender'), `Blender leaked into ${renderMode}`);
            assert.ok(!coldPlan.directorPlan.toolsAllowedForThisJob.includes('blender'));
            assert.ok(!coldPlan.directorPlan.skillsToRead.some((p: string) => p.includes('3d-')));
        } else {
            assert.ok(toolIds.has('threejs_r3f_postprocessing'));
            assert.ok(coldPlan.directorPlan.toolsAllowedForThisJob.includes('threejs_r3f_postprocessing'));
        }

        const coldPrompt = director.buildLeanAgentPrompt({
            request: coldReq,
            directorPlan: coldPlan.directorPlan,
            hasCapsule: false,
            capsuleRenderCount: 0,
            hasCaptionsJson: true,
            hasSkillsIndex: true,
            hasTemplateMd: true,
        });
        const coldBytes = Buffer.byteLength(coldPrompt, 'utf8');
        assert.ok(coldBytes <= 3500, `Cold ${renderMode} prompt exceeded 3.5 KB: ${coldBytes} bytes`);

        // Warm Capsule Delta on Video #2+
        const warmReq = {
            ...coldReq,
            instructions: {
                ...coldReq.instructions,
                capsuleMeta: { hasCapsule: true, renderCount: 3 },
            },
        };
        const warmPlan = director.buildSurgicalDirectorPlan({
            request: warmReq,
            capabilitiesJson,
            hasCaptions: true,
            captions,
            durationSec: 18.4,
            hasTemplateMemory: true,
            existingSkillFiles,
        });
        const warmPrompt = director.buildLeanAgentPrompt({
            request: warmReq,
            directorPlan: warmPlan.directorPlan,
            hasCapsule: true,
            capsuleRenderCount: 3,
            hasCaptionsJson: true,
            hasSkillsIndex: false,
            hasTemplateMd: true,
        });
        const warmBytes = Buffer.byteLength(warmPrompt, 'utf8');
        assert.ok(warmBytes <= 1650, `Warm ${renderMode} delta prompt exceeded 1.65 KB: ${warmBytes} bytes`);
        assert.ok(warmPrompt.includes('WARM CAPSULE WORKSPACE'), 'Warm prompt missing capsule reuse header');
        assert.ok(!warmPrompt.includes('Time-Locked Beat Sheet:'), 'Warm prompt should omit redundant cold beat sheet');
        assert.ok(warmBytes < coldBytes, 'Warm capsule prompt must be strictly smaller than cold init prompt');
    }
});

test('Phase 5.3 — Private Capsule Key Isolation (User 7 vs User 2) & 5 GB LRU Cache Eviction', async () => {
    const u7Tpl3 = buildExpectedCapsuleR2Key('user_7', 'proj_alpha', 'official_2d_kinetic_saas_bento');
    const u2Tpl3 = buildExpectedCapsuleR2Key('user_2', 'proj_alpha', 'official_2d_kinetic_saas_bento');
    const u7ProjB = buildExpectedCapsuleR2Key('user_7', 'proj_beta', 'official_2d_kinetic_saas_bento');
    const u7Root = buildExpectedCapsuleR2Key('user_7', null, 'official_2d_kinetic_saas_bento');

    assert.equal(u7Tpl3, 'video-agent/capsules/user_7/proj_alpha/official_2d_kinetic_saas_bento/capsule.tar.gz');
    assert.notEqual(u7Tpl3, u2Tpl3, 'Cross-user capsule keys MUST be strictly isolated');
    assert.notEqual(u7Tpl3, u7ProjB, 'Cross-project capsule keys MUST be isolated');
    assert.ok(u7Root.includes('/_root/'), 'Root project capsule key must normalize null projectId');

    // Simulate NVMe cache dir + LRU eviction threshold
    assert.ok(MAX_CAPSULE_CACHE_BYTES >= 512 * 1024 * 1024);
    const customDir = fs.mkdtempSync(path.join(os.tmpdir(), 'trimqa-cap-lru-'));
    try {
        assert.equal(resolveDefaultCapsuleCacheDir({ RENDER_CAPSULE_CACHE_DIR: customDir }), customDir);
        const dir = ensurePersistentCapsuleCacheDir(customDir, 50_000);
        assert.equal(dir, customDir);

        const c1 = path.join(customDir, 'user_1_old.tar.gz');
        const c2 = path.join(customDir, 'user_2_mid.tar.gz');
        const c3 = path.join(customDir, 'user_7_hot.tar.gz');
        fs.writeFileSync(c1, Buffer.alloc(1800, 1));
        fs.writeFileSync(c2, Buffer.alloc(1800, 2));
        fs.writeFileSync(c3, Buffer.alloc(1800, 3));

        const now = Date.now() / 1000;
        fs.utimesSync(c1, now - 300, now - 300);
        fs.utimesSync(c2, now - 150, now - 150);
        fs.utimesSync(c3, now - 10, now - 10);

        const evicted = pruneCapsuleCacheLru(customDir, 2500);
        assert.ok(evicted >= 3600, `Expected oldest two capsules evicted, evicted=${evicted}`);
        assert.equal(fs.existsSync(c1), false, 'Oldest capsule should be evicted');
        assert.equal(fs.existsSync(c2), false, 'Second oldest capsule should be evicted');
        assert.equal(fs.existsSync(c3), true, 'Most recently used User 7 capsule MUST stay hot in NVMe cache');
    } finally {
        fs.rmSync(customDir, { recursive: true, force: true });
    }
});

test('Phase 5.4 — 3 Modes (Video | Script | Audio) x 3 Tiers (Normal | 2D | 3D) Matrix + Explicit Script Extraction & Overrides', async () => {
    const director = await loadDirector();
    const capabilitiesJson = JSON.parse(fs.readFileSync(CAPABILITIES_PATH, 'utf8'));

    assert.equal(
        director.extractExplicitNarrationScript('Create a clean reel explaining why clean audio retains 2x viewers.'),
        null,
    );
    assert.equal(
        director.extractExplicitNarrationScript('Explain SaaS retention loop with white orange clean cards'),
        null,
    );
    assert.equal(
        director.extractExplicitNarrationScript('Create a video with a button saying "Click here to subscribe now" in blue'),
        null,
    );
    assert.equal(
        director.extractExplicitNarrationScript('Create a reel.\nScript: Stop losing viewers in second two. Keep frame zero fast.\nVisuals: Dark obsidian card.'),
        'Stop losing viewers in second two. Keep frame zero fast.',
    );

    const modes = ['video', 'script', 'audio'] as const;
    const tiers = ['normal', '2d', '3d'] as const;

    for (const inputMode of modes) {
        for (const renderMode of tiers) {
            // Pass raw inputMode (including 'audio' directly) into Backend deterministic planner
            const plan = await decideToolsForVideoJob({
                prompt: 'Clean talking head insight reel with punchy subtitles',
                inputMode,
                renderMode,
                styleId: `official_${renderMode}_test`,
                hasVideoClip: inputMode === 'video',
                hasAudioClip: inputMode === 'audio',
                useStockImages: false,
                useBackgroundMusic: true,
                useSoundEffects: true,
                useVideoEffects: false,
            });
            assert.ok(Array.isArray(plan.skillSlugs) && plan.skillSlugs.length >= 1, `Missing skillSlugs for ${inputMode}/${renderMode}`);
            assert.ok(Array.isArray(plan.selectedTools) && plan.selectedTools.length >= 1);
            if (inputMode === 'audio') {
                assert.equal(plan.respectOptOuts.keepOriginalAudio, true, 'Raw audio mode must preserve original audio');
            }

            const { directorPlan } = director.buildSurgicalDirectorPlan({
                request: {
                    prompt: 'Clean talking head insight reel with punchy subtitles',
                    instructions: {
                        inputMode,
                        renderMode,
                        useBackgroundMusic: true,
                        useSoundEffects: true,
                        toolPlan: plan,
                    },
                },
                capabilitiesJson,
                hasCaptions: true,
                captions: { duration: 12, words: [] },
                durationSec: 12,
                hasTemplateMemory: false,
            });

            assert.equal(directorPlan.inputMode, inputMode === 'audio' ? 'voice' : inputMode);
            assert.equal(directorPlan.renderMode, renderMode);
            if (renderMode === 'normal') {
                assert.equal(directorPlan.executionRoute, 'fast_ffmpeg_ass', `Expected fast_ffmpeg_ass route for normal/${inputMode}`);
            } else {
                assert.notEqual(directorPlan.executionRoute, 'fast_ffmpeg_ass');
            }
            if (renderMode !== '3d') {
                assert.ok(!directorPlan.toolsAllowedForThisJob.includes('threejs_r3f_postprocessing'));
            }
        }
    }

    // Negation-aware "No 3D" keeps Normal route + toolOverrides force_on/force_off + --force-cli transitions off fast_ffmpeg_ass
    const negPlan = director.buildSurgicalDirectorPlan({
        request: {
            prompt: 'No 3D please, keep my voice clear with simple captions',
            instructions: {
                inputMode: 'video',
                renderMode: 'normal',
                toolOverrides: { auto_editor: false, hyperframes: true },
                toolPlan: { selectedTools: ['ffmpeg', 'auto_editor'], skillSlugs: [] },
            },
        },
        capabilitiesJson,
        hasCaptions: true,
        captions: { duration: 10, words: [] },
        durationSec: 10,
        hasTemplateMemory: false,
    });
    assert.equal(negPlan.directorPlan.executionRoute, 'fast_ffmpeg_ass');
    assert.equal(negPlan.directorPlan.toolsAllowedForThisJob.includes('auto_editor'), false, 'force_off auto_editor must apply');
    assert.equal(negPlan.directorPlan.toolsAllowedForThisJob.includes('hyperframes'), true, 'force_on hyperframes must apply');

    const cliFallbackPlan = director.buildSurgicalDirectorPlan({
        request: {
            prompt: 'Simple reel',
            instructions: { inputMode: 'video', renderMode: 'normal', toolPlan: { selectedTools: ['ffmpeg'], skillSlugs: [] } },
        },
        capabilitiesJson,
        hasCaptions: true,
        captions: { duration: 10, words: [] },
        durationSec: 10,
        hasTemplateMemory: false,
        forceCliFallback: true,
    });
    assert.equal(cliFallbackPlan.directorPlan.executionRoute, 'creative_build');
    assert.ok(cliFallbackPlan.directorPlan.toolsAllowedForThisJob.includes('remotion'));
});

test('Phase 5.5 — Live End-to-End FFmpeg + Python normal-fast-render.py Simulation across Video, Audio, Script Modes', async (t) => {
    const pyBin = resolvePythonBin();
    if (!pyBin || !commandExists('ffmpeg') || !commandExists('ffprobe')) {
        t.skip('ffmpeg/ffprobe or python3 not installed on host');
        return;
    }

    const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'trimqa-phase5-ffmpeg-'));
    const fontsDir = path.join(tmpRoot, 'fonts');
    fs.mkdirSync(fontsDir, { recursive: true });

    // Create tiny HyperFrame node stub returning an FFmpeg-rendered transparent RGBA card
    const fakeHyperframeJs = path.join(tmpRoot, 'fake-hyperframe.mjs');
    fs.writeFileSync(
        fakeHyperframeJs,
        `import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
const args = process.argv.slice(2);
const outIdx = args.indexOf('--out-dir');
const outDir = outIdx >= 0 ? args[outIdx + 1] : process.cwd();
fs.mkdirSync(outDir, { recursive: true });
const pngPath = path.join(outDir, 'card_01.png');
execFileSync('ffmpeg', ['-y', '-f', 'lavfi', '-i', 'color=c=#FF6B2C@0.9:s=480x120:d=0.1', '-frames:v', '1', '-pix_fmt', 'rgba', pngPath], { stdio: 'ignore' });
process.stdout.write(JSON.stringify({ pngPath }));
`,
        'utf8',
    );

    const runScenario = (name: string, setup: (ws: string, proj: string, pub: string, stock: string) => void) => {
        const ws = path.join(tmpRoot, name);
        const proj = path.join(ws, 'project');
        const pub = path.join(proj, 'public');
        const assets = path.join(ws, 'assets');
        const stock = path.join(assets, 'stock');
        const outDir = path.join(ws, 'out');
        fs.mkdirSync(pub, { recursive: true });
        fs.mkdirSync(stock, { recursive: true });
        fs.mkdirSync(outDir, { recursive: true });

        setup(ws, proj, pub, stock);

        const pyArgs = [
            ...(pyBin === 'py' ? ['-3'] : []),
            FAST_RENDER_PATH,
        ];
        const res = spawnSync(pyBin, pyArgs, {
            env: {
                ...process.env,
                TRIMQA_WORKSPACE: ws,
                OUT_DIR: outDir,
                REQUEST_JSON: path.join(ws, 'REQUEST.json'),
                CAPTION_FONTS_DIR: fontsDir,
                HYPERFRAME_NODE_SCRIPT: fakeHyperframeJs,
                PYTHONIOENCODING: 'utf-8',
            },
            encoding: 'utf8',
            timeout: 60_000,
        });
        assert.equal(res.status, 0, `${name} fast render failed (code=${res.status}):\n${res.stderr}\n${res.stdout}`);

        const finalMp4 = path.join(outDir, 'final.mp4');
        const thumbJpg = path.join(outDir, 'thumb.jpg');
        const probeJson = path.join(outDir, 'probe.json');
        const memoryMd = path.join(proj, 'TEMPLATE_MEMORY.md');
        assert.ok(fs.existsSync(finalMp4) && fs.statSync(finalMp4).size > 2000, `${name}: missing final.mp4`);
        assert.ok(fs.existsSync(thumbJpg) && fs.statSync(thumbJpg).size > 500, `${name}: missing thumb.jpg`);
        assert.ok(fs.existsSync(probeJson), `${name}: missing probe.json`);
        assert.ok(fs.existsSync(memoryMd), `${name}: missing TEMPLATE_MEMORY.md`);

        const probe = JSON.parse(fs.readFileSync(probeJson, 'utf8'));
        const vStream = (probe.streams || []).find((s: any) => s.codec_type === 'video');
        const aStream = (probe.streams || []).find((s: any) => s.codec_type === 'audio');
        const formatDur = Number(probe?.format?.duration || 0);
        assert.equal(vStream?.codec_name, 'h264');
        assert.equal(aStream?.codec_name, 'aac');
        return { vStream, aStream, formatDur, memory: fs.readFileSync(memoryMd, 'utf8') };
    };

    // Stub returning pngPath: null (must fall back cleanly instead of passing "." to ffmpeg)
    const nullHyperframeJs = path.join(tmpRoot, 'null-hyperframe.mjs');
    fs.writeFileSync(
        nullHyperframeJs,
        `process.stdout.write(JSON.stringify({ pngPath: null }));`,
        'utf8',
    );

    try {
        // Scenario 1: Video Mode (2 clips concatenated + captions.json + HyperFrames PNG callout + stabilizeVideo)
        const sVideo = runScenario('mode_video', (ws, proj, pub) => {
            execFileSync('ffmpeg', ['-y', '-f', 'lavfi', '-i', 'testsrc=size=360x640:rate=30:duration=1.2', '-f', 'lavfi', '-i', 'sine=frequency=440:duration=1.2', '-c:v', 'libx264', '-c:a', 'aac', path.join(pub, 'clip1.mp4')], { stdio: 'ignore' });
            execFileSync('ffmpeg', ['-y', '-f', 'lavfi', '-i', 'color=c=#1E293B:size=360x640:rate=30:duration=1.2', '-f', 'lavfi', '-i', 'sine=frequency=520:duration=1.2', '-c:v', 'libx264', '-c:a', 'aac', path.join(pub, 'clip2.mp4')], { stdio: 'ignore' });
            fs.writeFileSync(path.join(proj, 'captions.json'), JSON.stringify({
                words: [
                    { word: 'Hook', start: 0.1, end: 0.5 },
                    { word: 'Retain', start: 0.6, end: 1.0 },
                    { word: 'Scale.', start: 1.1, end: 1.6 },
                ],
            }));
            fs.writeFileSync(path.join(ws, 'director_plan.json'), JSON.stringify({
                executionRoute: 'fast_ffmpeg_ass',
                toolsAllowedForThisJob: ['ffmpeg', 'hyperframes'],
                beatSheet: [{ beatIndex: 1, startSec: 0.2, endSec: 1.8, headline: '3x Viewer Retention', toolHint: 'hyperframes' }],
            }));
            fs.writeFileSync(path.join(ws, 'REQUEST.json'), JSON.stringify({
                prompt: 'Keep clean framing and captions',
                instructions: {
                    inputMode: 'video',
                    renderMode: 'normal',
                    aspectRatio: '9:16',
                    stabilizeVolume: true,
                    stabilizeVideo: true,
                    sourceAssets: [
                        { category: 'video', publicFile: 'clip1.mp4' },
                        { category: 'video', publicFile: 'clip2.mp4' },
                    ],
                },
            }));
        });
        assert.equal(sVideo.vStream.width, 1080);
        assert.equal(sVideo.vStream.height, 1920);
        assert.ok(fs.existsSync(path.join(tmpRoot, 'mode_video', 'project', 'public', 'cards', 'card_01.png')));

        // Scenario 2: Audio Mode ('audio' alias + BGM + SFX + 4:5 Instagram ratio)
        const sAudio = runScenario('mode_audio', (ws, proj, pub, stock) => {
            execFileSync('ffmpeg', ['-y', '-f', 'lavfi', '-i', 'sine=frequency=330:duration=2.0', '-ar', '44100', '-ac', '2', path.join(pub, 'voiceover.wav')], { stdio: 'ignore' });
            execFileSync('ffmpeg', ['-y', '-f', 'lavfi', '-i', 'sine=frequency=220:duration=2.0', path.join(stock, 'bgm.mp3')], { stdio: 'ignore' });
            execFileSync('ffmpeg', ['-y', '-f', 'lavfi', '-i', 'sine=frequency=880:duration=0.3', path.join(stock, 'sfx.mp3')], { stdio: 'ignore' });
            fs.writeFileSync(path.join(stock, 'STOCK_MANIFEST.json'), JSON.stringify({
                music: [{ localPath: path.join(stock, 'bgm.mp3') }],
                sfx: [{ localPath: path.join(stock, 'sfx.mp3') }],
            }));
            fs.writeFileSync(path.join(ws, 'director_plan.json'), JSON.stringify({
                executionRoute: 'fast_ffmpeg_ass',
                toolsAllowedForThisJob: ['ffmpeg', 'sfx_tonejs'],
            }));
            fs.writeFileSync(path.join(ws, 'REQUEST.json'), JSON.stringify({
                prompt: 'Audio reel with crisp captions',
                instructions: {
                    inputMode: 'audio',
                    renderMode: 'normal',
                    aspectRatio: '4:5',
                    useBackgroundMusic: true,
                    useSoundEffects: true,
                    stabilizeVolume: true,
                    sourceAssets: [{ category: 'audio', publicFile: 'voiceover.wav' }],
                },
            }));
        });
        assert.equal(sAudio.vStream.width, 1080);
        assert.equal(sAudio.vStream.height, 1350);

        // Scenario 3: Script Mode (Pre-Flight vo.wav + image slide + captions.json -> 9:16 + EXACT duration check against zoompan bug!)
        const sScript = runScenario('mode_script', (ws, proj, pub) => {
            execFileSync('ffmpeg', ['-y', '-f', 'lavfi', '-i', 'sine=frequency=390:duration=2.0', '-ar', '44100', '-ac', '2', path.join(proj, 'vo.wav')], { stdio: 'ignore' });
            execFileSync('ffmpeg', ['-y', '-f', 'lavfi', '-i', 'color=c=#0F172A:s=640x640:d=0.1', '-frames:v', '1', path.join(pub, 'slide1.png')], { stdio: 'ignore' });
            fs.writeFileSync(path.join(proj, 'captions.json'), JSON.stringify({
                words: [
                    { word: 'Script', start: 0.1, end: 0.6 },
                    { word: 'Fast', start: 0.7, end: 1.2 },
                    { word: 'Path.', start: 1.3, end: 1.8 },
                ],
            }));
            fs.writeFileSync(path.join(ws, 'director_plan.json'), JSON.stringify({
                executionRoute: 'fast_ffmpeg_ass',
                toolsAllowedForThisJob: ['ffmpeg'],
            }));
            fs.writeFileSync(path.join(ws, 'REQUEST.json'), JSON.stringify({
                prompt: 'Turn this script into a clean reel',
                instructions: {
                    inputMode: 'script',
                    renderMode: 'normal',
                    aspectRatio: '9:16',
                    sourceAssets: [{ category: 'image', publicFile: 'slide1.png' }],
                },
            }));
        });
        assert.equal(sScript.vStream.width, 1080);
        assert.equal(sScript.vStream.height, 1920);
        assert.ok(sScript.formatDur > 1.3 && sScript.formatDur < 3.0, `Expected ~2.0s output (no zoompan explosion), got ${sScript.formatDur}s`);
        assert.ok(sScript.memory.includes('Mode: script'));

        // Scenario 4: Silent Single Video Clip (proves anullsrc d= + -shortest completes quickly without infinite hang)
        const sSilentVid = runScenario('mode_silent_video', (ws, proj, pub) => {
            execFileSync('ffmpeg', ['-y', '-f', 'lavfi', '-i', 'testsrc=size=720x1280:rate=30:duration=1.5', '-c:v', 'libx264', '-an', path.join(pub, 'silent_clip.mp4')], { stdio: 'ignore' });
            fs.writeFileSync(path.join(ws, 'director_plan.json'), JSON.stringify({
                executionRoute: 'fast_ffmpeg_ass',
                toolsAllowedForThisJob: ['ffmpeg'],
            }));
            fs.writeFileSync(path.join(ws, 'REQUEST.json'), JSON.stringify({
                prompt: 'No 3d please, simple clean export',
                instructions: {
                    inputMode: 'video',
                    renderMode: 'normal',
                    aspectRatio: 'original',
                    sourceAssets: [{ category: 'video', publicFile: 'silent_clip.mp4' }],
                },
            }));
        });
        assert.equal(sSilentVid.vStream.width, 1080);
        assert.equal(sSilentVid.vStream.height, 1920);
        assert.ok(sSilentVid.formatDur > 1.0 && sSilentVid.formatDur < 2.5, `Silent clip should finish at ~1.5s, got ${sSilentVid.formatDur}s`);

        // Scenario 5: HyperFrames pngPath: null fallback + ASS escaping + Silent 2-image 16:9 'original' slideshow + Run #2 TEMPLATE_MEMORY update
        const ws5 = path.join(tmpRoot, 'mode_silent_slides_run2');
        const proj5 = path.join(ws5, 'project');
        const pub5 = path.join(proj5, 'public');
        const out5 = path.join(ws5, 'out');
        fs.mkdirSync(pub5, { recursive: true });
        fs.mkdirSync(out5, { recursive: true });
        execFileSync('ffmpeg', ['-y', '-f', 'lavfi', '-i', 'color=c=#0F172A:s=1280x720:d=0.1', '-frames:v', '1', path.join(pub5, 's1.png')], { stdio: 'ignore' });
        execFileSync('ffmpeg', ['-y', '-f', 'lavfi', '-i', 'color=c=#1E293B:s=1280x720:d=0.1', '-frames:v', '1', path.join(pub5, 's2.png')], { stdio: 'ignore' });
        fs.writeFileSync(path.join(proj5, 'TEMPLATE_MEMORY.md'), '# Normal Fast-Path Template Memory\n- Aspect Ratio: 9:16\n- Mode: script\n- Custom Rule: Always keep amber highlight.\n');
        fs.writeFileSync(path.join(proj5, 'captions.json'), JSON.stringify({
            words: [
                { word: '{Test}\\nEscape', start: 0.1, end: 0.8 },
                { word: 'Carry', start: 59.996, end: 60.5 },
            ],
        }));
        fs.writeFileSync(path.join(ws5, 'director_plan.json'), JSON.stringify({
            executionRoute: 'fast_ffmpeg_ass',
            toolsAllowedForThisJob: ['ffmpeg', 'hyperframes'],
        }));
        fs.writeFileSync(path.join(ws5, 'REQUEST.json'), JSON.stringify({
            prompt: 'Clean 2-slide silent recap',
            instructions: {
                inputMode: 'script',
                renderMode: 'normal',
                aspectRatio: 'original',
                voiceMode: 'silent',
                durationSec: 2.0,
                sourceAssets: [
                    { category: 'image', publicFile: 's1.png' },
                    { category: 'image', publicFile: 's2.png' },
                ],
            },
        }));
        const res5 = spawnSync(pyBin, [...(pyBin === 'py' ? ['-3'] : []), FAST_RENDER_PATH], {
            env: {
                ...process.env,
                TRIMQA_WORKSPACE: ws5,
                OUT_DIR: out5,
                REQUEST_JSON: path.join(ws5, 'REQUEST.json'),
                CAPTION_FONTS_DIR: fontsDir,
                HYPERFRAME_NODE_SCRIPT: nullHyperframeJs,
                PYTHONIOENCODING: 'utf-8',
            },
            encoding: 'utf8',
            timeout: 60_000,
        });
        assert.equal(res5.status, 0, `Scenario 5 failed: ${res5.stderr}`);
        const probe5 = JSON.parse(fs.readFileSync(path.join(out5, 'probe.json'), 'utf8'));
        const v5 = (probe5.streams || []).find((s: any) => s.codec_type === 'video');
        assert.equal(v5.width, 1920);
        assert.equal(v5.height, 1080);
        const assText = fs.readFileSync(path.join(out5, 'captions.ass'), 'utf8');
        assert.ok(assText.includes('0:01:00.00'), '59.996s must carry cleanly to 0:01:00.00');
        assert.ok(!assText.includes('Test\\nEscape'), 'Backslashes must be escaped cleanly from ASS');
        const mem5 = fs.readFileSync(path.join(proj5, 'TEMPLATE_MEMORY.md'), 'utf8');
        assert.ok(mem5.includes('- Aspect Ratio: original'), 'Run #2 must update TEMPLATE_MEMORY.md');
        assert.ok(mem5.includes('- Custom Rule: Always keep amber highlight.'), 'Run #2 must preserve custom memory rules');
    } finally {
        fs.rmSync(tmpRoot, { recursive: true, force: true });
    }
});

test('Phase 5.6 — Real compile-runtime.mjs build, dual-root tsc verification & Warm Capsule non-clobbering seeding', (t) => {
    const templateDir = path.join(SANDBOX_DIR, 'template-remotion');
    const templateNm = path.join(templateDir, 'node_modules');
    if (!fs.existsSync(templateNm)) {
        t.skip('template-remotion/node_modules not installed on host');
        return;
    }

    const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'trimqa-phase5-runtime-'));
    const tmpTemplate = path.join(tmpRoot, 'template-remotion');
    const tmpBackup = path.join(tmpRoot, 'trimqa-runtime-src');
    try {
        fs.mkdirSync(tmpTemplate, { recursive: true });
        for (const entry of ['src', 'package.json', 'tsconfig.json', 'remotion.config.ts']) {
            fs.cpSync(path.join(templateDir, entry), path.join(tmpTemplate, entry), { recursive: true });
        }
        // Link existing workspace dependencies cleanly without mutating repo node_modules
        const dstNm = path.join(tmpTemplate, 'node_modules');
        fs.mkdirSync(dstNm, { recursive: true });
        for (const pkg of fs.readdirSync(templateNm)) {
            if (pkg === '@trimqa' || pkg === '.bin') continue;
            const srcPkg = path.join(templateNm, pkg);
            const dstPkg = path.join(dstNm, pkg);
            fs.symlinkSync(srcPkg, dstPkg, process.platform === 'win32' ? 'junction' : 'dir');
        }
        if (fs.existsSync(path.join(templateNm, '.bin'))) {
            fs.cpSync(path.join(templateNm, '.bin'), path.join(dstNm, '.bin'), { recursive: true });
        }

        // 1. Execute compile-runtime.mjs end-to-end (builds @trimqa/runtime + replaces src/lib shims + runs tsc --noEmit across Root.tsx & CaptionEditorRoot.tsx)
        const compileRes = spawnSync(process.execPath, [COMPILE_RUNTIME_PATH], {
            env: {
                ...process.env,
                TRIMQA_TEMPLATE_REMOTION_ROOT: tmpTemplate,
                TRIMQA_RUNTIME_BACKUP_DIR: tmpBackup,
            },
            encoding: 'utf8',
            timeout: 120_000,
        });
        assert.equal(compileRes.status, 0, `compile-runtime.mjs failed:\n${compileRes.stdout}\n${compileRes.stderr}`);
        assert.ok(fs.existsSync(path.join(tmpTemplate, 'node_modules', '@trimqa', 'runtime', 'package.json')));
        assert.ok(fs.existsSync(path.join(tmpBackup, 'captionTemplates.ts')));

        // 2. Measure post-compile workspace source line count (< 1,200 lines vs ~24,693 lines baseline)
        let compiledSrcLines = 0;
        const walkCount = (dir: string) => {
            for (const d of fs.readdirSync(dir, { withFileTypes: true })) {
                const full = path.join(dir, d.name);
                if (d.isDirectory()) {
                    walkCount(full);
                } else if (
                    /\.(ts|tsx)$/.test(d.name) &&
                    !['CaptionEditorComp.tsx', 'CaptionEditorRoot.tsx', 'caption-editor-index.ts'].includes(d.name)
                ) {
                    compiledSrcLines += fs.readFileSync(full, 'utf8').split(/\r?\n/).length;
                }
            }
        };
        walkCount(path.join(tmpTemplate, 'src'));
        const capShimLines = fs.readFileSync(path.join(tmpTemplate, 'src', 'lib', 'captionTemplates.ts'), 'utf8').split(/\r?\n/).length;
        assert.ok(capShimLines <= 3, `captionTemplates.ts shim must be <=3 lines, got ${capShimLines}`);
        assert.ok(compiledSrcLines < 1200, `Post-compile workspace src must stay <1200 lines, got ${compiledSrcLines}`);

        // 3. Simulate Warm Capsule seeding (package.json already restored -> preserve user scenes & TEMPLATE_MEMORY.md; strip CaptionEditor* + 3D shims for 2d)
        const proj = path.join(tmpRoot, 'warm-proj');
        fs.mkdirSync(path.join(proj, 'src', 'scenes'), { recursive: true });
        fs.writeFileSync(path.join(proj, 'package.json'), fs.readFileSync(path.join(tmpTemplate, 'package.json'), 'utf8'));
        fs.writeFileSync(path.join(proj, 'TEMPLATE_MEMORY.md'), '# Learned\n- User hook card radius: 28px\n');
        fs.writeFileSync(
            path.join(proj, 'src', 'scenes', 'CustomHook.tsx'),
            "import React from 'react';\nimport { AbsoluteFill } from 'remotion';\nimport { CaptionOverlay } from '../lib/CaptionOverlay';\nexport const CustomHook: React.FC = () => <AbsoluteFill><CaptionOverlay words={[]} templateId='SPOTLIGHT_WORD' /></AbsoluteFill>;\n"
        );

        // Non-clobbering merge (same contract as run-job.sh cp -rn)
        const mergeNonClobber = (src: string, dst: string) => {
            fs.mkdirSync(dst, { recursive: true });
            for (const entry of fs.readdirSync(src, { withFileTypes: true })) {
                if (entry.name === 'node_modules') continue;
                const s = path.join(src, entry.name);
                const d = path.join(dst, entry.name);
                if (entry.isDirectory()) {
                    mergeNonClobber(s, d);
                } else if (!fs.existsSync(d)) {
                    fs.copyFileSync(s, d);
                }
            }
        };
        mergeNonClobber(tmpTemplate, proj);

        // Link @trimqa/runtime + deps into proj and apply run-job.sh 2d + AI Studio cleanup
        fs.symlinkSync(dstNm, path.join(proj, 'node_modules'), process.platform === 'win32' ? 'junction' : 'dir');
        for (const rmFile of [
            'CaptionEditorComp.tsx',
            'CaptionEditorRoot.tsx',
            'caption-editor-index.ts',
            path.join('lib', 'threeStage.ts'),
            path.join('lib', 'threeCinematicFx.ts'),
            path.join('lib', 'realStage.ts'),
            path.join('lib', 'rapierRig.ts'),
        ]) {
            fs.rmSync(path.join(proj, 'src', rmFile), { force: true });
        }

        // Preserve user's Warm Capsule files and verify tsc --noEmit passes cleanly after CaptionEditor & 3D removal
        assert.ok(fs.readFileSync(path.join(proj, 'TEMPLATE_MEMORY.md'), 'utf8').includes('28px'));
        assert.ok(fs.existsSync(path.join(proj, 'src', 'scenes', 'CustomHook.tsx')));
        assert.ok(!fs.existsSync(path.join(proj, 'src', 'CaptionEditorRoot.tsx')));
        assert.ok(!fs.existsSync(path.join(proj, 'src', 'lib', 'threeStage.ts')));

        const tscProj = process.platform === 'win32'
            ? spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', 'npx.cmd', 'tsc', '--noEmit'], {
                cwd: proj,
                encoding: 'utf8',
                timeout: 60_000,
            })
            : spawnSync('npx', ['tsc', '--noEmit'], {
                cwd: proj,
                encoding: 'utf8',
                timeout: 60_000,
            });
        assert.equal(tscProj.status, 0, `Warm Capsule + 2D stripped tsc failed:\n${tscProj.stdout}\n${tscProj.stderr}`);
    } finally {
        fs.rmSync(tmpRoot, { recursive: true, force: true });
    }
});
